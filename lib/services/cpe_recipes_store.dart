import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';

import '../api/api_client.dart';
import '../api/company_route.dart';
import '../api/device_config_api.dart';
import '../core/net/cpe_recipe.dart';
import 'auth_storage.dart';
import 'permissions_service.dart';

/// وصفات «الكاشف» من الخادم (`GET /api/v2/cpe/recipes`) — راوترٌ جديد يصل التطبيق بلا تحديث.
///
/// المرجع الخادم وحده: لا وصفة مدمجة في التطبيق، ومفتاح إيقافه يُفرغ القائمة هنا وعلى القرص. المحفوظ لصفحته وحدها، ويخدم حين
/// تتأخّر الشبكة أو تنقطع. تُسأل للشركة المفتوحة دائماً (الوصفات واحدةٌ للجميع، و«كل الشركات» لا يوجّه هذا المسار).
class CpeRecipesStore {
  CpeRecipesStore._();

  static const path = '/api/v2/cpe/recipes';
  static const _fileName = 'cpe_recipes_v1.json';

  /// قائمةٌ أكّدها الخادم لا تُسأل قبلها (والسؤال بعدها 304 بلا جسم)؛ وبعد انقطاعٍ يُعاد بعدها؛ وبعد رفضٍ صريح ساعة.
  static const freshFor = Duration(minutes: 10);
  static const refusedFor = Duration(hours: 1);

  /// أطول ما تنتظره أوّل قراءةٍ بالجلسة جواب الخادم قبل أن تُخدم بالمحفوظ — مرّةً واحدة لا لكلّ جهاز.
  @visibleForTesting
  static Duration firstWait = const Duration(seconds: 3);

  /// محفوظٌ لم يؤكّده الخادم أطول من هذا لا يُستعمل.
  static const keepFor = Duration(days: 7);

  static List<CpeRecipe> _list = const [];
  static String? _etag, _rev;
  static DateTime? _next, _waitEnds;
  static Future<void>? _busy;
  static bool _loaded = false;
  static int _gen = 0;

  /// الساعة ومجلّد الحفظ (يُحقنان في الاختبار).
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;
  @visibleForTesting
  static Future<Directory> Function() dir = getApplicationCacheDirectory;

  /// الوصفات الآن، بلا انتظار — ويبدأ جلبها بالخلفيّة إن حان.
  static List<CpeRecipe> get recipes {
    unawaited(_refresh());
    return _list;
  }

  /// الوصفات بعد أن يُسأل الخادم: أوّل مرّةٍ بالجلسة تنتظره [firstWait] بالأكثر ثمّ المحفوظ، وبعدها فوراً. لا ترمي.
  static Future<List<CpeRecipe>> ready() async {
    final f = _refresh(), now = clock(), left = (_waitEnds ??= now.add(firstWait)).difference(now);
    if (left > Duration.zero) await f.timeout(left, onTimeout: () {});
    return _list;
  }

  /// هل يجمع الخادم بصمات المجهول الآن؟ — وصلت قائمته (أو المحفوظ منها) وميزته غير مطفأة. بلا قائمةٍ لا يُقال عن جهازٍ «مجهول».
  static bool get collecting => _rev != null && _rev != 'off';

  /// الجلب الجاري ومعه حفظه، إن وُجد (الاختبار ينتظره ولا يخمّن زمنه).
  @visibleForTesting
  static Future<void> get settled => _busy ?? Future.value();

  /// للاختبار: قائمةٌ وصلت الآن (بلا خادم).
  @visibleForTesting
  static void debugSet(List<CpeRecipe> list) {
    reset();
    _loaded = true;
    _list = list;
    _rev = 'test';
    _next = clock().add(freshFor);
  }

  static void reset() {
    _gen++;
    _list = const [];
    _raw = null;
    _etag = _rev = null;
    _next = _waitEnds = null;
    _busy = null;
    _loaded = false;
  }

  static Future<void> _refresh() {
    final next = _next;
    if (_busy != null) return _busy!;
    if (next != null && clock().isBefore(next)) return Future.value();
    if (!Perms.hasAny(DeviceConfigApi.devicePerms)) return Future.value();
    final gen = _gen;
    late final Future<void> f;
    f = _ask(gen).whenComplete(() {
      if (identical(_busy, f)) _busy = null;
    });
    return _busy = f;
  }

  static Future<void> _ask(int gen) async {
    if (!_loaded) {
      final saved = await _read();
      if (gen != _gen) return;
      _loaded = true;
      if (saved != null) _take(_raw = saved['recipes'] as List, '${saved['rev'] ?? ''}', saved['etag'] as String?);
    }
    var wait = freshFor;
    try {
      final tag = _etag;
      final r = await ApiClient.dio.get<dynamic>(path, options: CompanyRoute.explicit(null, Options(headers: {if (tag != null) 'If-None-Match': tag})));
      if (gen != _gen) return;
      final d = r.data;
      switch (r.statusCode) {
        case 304 when tag != null:
          await _save(_raw);
        case 200 when d is Map && d['success'] == true && d['recipes'] is List:
          _take(d['recipes'] as List, '${d['rev'] ?? ''}', r.headers.value('etag'));
          await _save(d['recipes'] as List);
        case 403 || 404: // لا صلاحيّة، أو خادمٌ بلا الميزة: لا وصفة تبقى تعمل من المحفوظ
          _take(const [], null, null);
          await _save(null);
          wait = refusedFor;
        case final s? when s >= 400:
          wait = refusedFor;
      }
    } catch (_) {/* انقطاع أو عطل خادم: يبقى المحفوظ ويُعاد لاحقاً */}
    if (gen == _gen) _next = clock().add(wait);
  }

  /// من القائمة الخام ما يُشغَّل: المفعّلة للقراءة والمفهومة كاملةً، وأعلى مراجعةٍ لكلّ معرّف.
  static void _take(List raw, String? rev, String? etag) {
    final best = <String, CpeRecipe>{};
    for (final e in raw) {
      final r = e is Map ? CpeRecipe.parse(Map<String, dynamic>.from(e)) : null;
      if (r == null || !r.caps.enabled || !r.caps.read || !r.supported) continue;
      if ((best[r.id]?.rev ?? -1) < r.rev) best[r.id] = r;
    }
    _list = List.unmodifiable(best.values);
    _rev = rev;
    _etag = etag;
  }

  // ───────── القرص ─────────

  /// القائمة كما أرسلها الخادم — تُحفظ خاماً: تطبيقٌ أحدث يفهم منها ما لم يفهمه سابقه ولو ردّ الخادم 304.
  static List? _raw;

  static Future<File> _file() async => File('${(await dir()).path}/$_fileName');

  /// المحفوظ إن كان لهذه الصفحة ومن هذا الإصدار ولم يقدم.
  static Future<Map?> _read() async {
    try {
      final f = await _file(), page = await AuthStorage.readAdminId();
      if (page == null || !await f.exists()) return null;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map || j['v'] != 1 || j['page'] != page || j['recipes'] is! List || j['etag'] is! String?) return null;
      final at = DateTime.tryParse('${j['at']}'), age = at == null ? null : clock().difference(at);
      return age == null || age.isNegative || age > keepFor ? null : j;
    } catch (_) {
      return null; // ملفٌّ معطوب = لا محفوظ
    }
  }

  /// [raw] ما أكّده الخادم الآن، وnull ⇒ لا يبقى محفوظ. يكتب حال المخزن وقت الكتابة باسم صفحته وقتها، فالتبديل أثناءه لا يخلط. لا ترمي.
  static Future<void> _save(List? raw) async {
    try {
      _raw = raw;
      final f = await _file(), page = await AuthStorage.readAdminId();
      if (_raw == null) {
        if (await f.exists()) await f.delete();
        return;
      }
      await f.writeAsString(jsonEncode({'v': 1, 'page': page, 'at': clock().toIso8601String(), 'rev': _rev, 'etag': _etag, 'recipes': _raw}));
    } catch (_) {/* القرص مقفل أو ممتلئ — تبقى بالذاكرة */}
  }
}

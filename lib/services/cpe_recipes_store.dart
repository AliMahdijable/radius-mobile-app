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
  static Future<void>? _busy, _disk;
  static bool _confirmed = false;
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
    final gen = _gen, f = _refresh();
    if (!_confirmed && _next == null) {
      final now = clock(), left = (_waitEnds ??= now.add(firstWait)).difference(now);
      if (left > Duration.zero) await f.timeout(left, onTimeout: () {});
      await _disk;
    }
    return gen == _gen ? _list : const [];
  }

  /// هل يجمع الخادم بصمات المجهول الآن؟ — وصلت قائمته (أو المحفوظ منها) وميزته غير مطفأة. بلا قائمةٍ لا يُقال عن جهازٍ «مجهول».
  static bool get collecting => _rev != null && _rev != 'off';

  static void reset() {
    _gen++;
    _list = const [];
    _raw = null;
    _etag = _rev = null;
    _next = _waitEnds = null;
    _busy = _disk = null;
    _confirmed = false;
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
    await (_disk ??= _load(gen));
    if (gen != _gen) return;
    var wait = freshFor;
    try {
      final tag = _etag;
      final r = await ApiClient.dio.get<dynamic>(path, options: CompanyRoute.explicit(null, Options(headers: {if (tag != null) 'If-None-Match': tag})));
      if (gen != _gen) return;
      final d = r.data;
      switch (r.statusCode) {
        case 304 when tag != null:
          _confirmed = true;
          await _save(gen, null);
        case 200 when d is Map && d['success'] == true && d['recipes'] is List:
          _take(d['recipes'] as List, '${d['rev'] ?? ''}', r.headers.value('etag'));
          _confirmed = true;
          await _save(gen, d['recipes'] as List);
        case 403 || 404: // لا صلاحيّة، أو خادمٌ بلا الميزة: لا وصفة تبقى تعمل من المحفوظ
          _take(const [], null, null);
          await _save(gen, null, drop: true);
          wait = refusedFor;
        case final s? when s >= 400 && s != 401:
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

  static Future<void> _load(int gen) async {
    try {
      final f = await _file(), page = await AuthStorage.readAdminId();
      if (page == null || !await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (gen != _gen || j is! Map || j['v'] != 1 || j['page'] != page || j['recipes'] is! List) return;
      final at = DateTime.tryParse('${j['at']}'), age = at == null ? null : clock().difference(at);
      if (age == null || age.isNegative || age > keepFor) return;
      _raw = j['recipes'] as List;
      _take(_raw!, '${j['rev'] ?? ''}', j['etag'] as String?);
    } catch (_) {/* ملفٌّ معطوب = لا محفوظ */}
  }

  /// [raw] قائمةٌ جديدة، وnull ⇒ المحفوظ نفسه أكّده الخادم الآن. لا ترمي.
  static Future<void> _save(int gen, List? raw, {bool drop = false}) async {
    try {
      _raw = drop ? null : raw ?? _raw;
      final f = await _file(), page = await AuthStorage.readAdminId();
      if (gen != _gen) return;
      if (_raw == null || page == null) {
        if (await f.exists()) await f.delete();
        return;
      }
      await f.writeAsString(jsonEncode({'v': 1, 'page': page, 'at': clock().toIso8601String(), 'rev': _rev, 'etag': _etag, 'recipes': _raw}));
    } catch (_) {/* القرص مقفل أو ممتلئ — تبقى بالذاكرة */}
  }
}

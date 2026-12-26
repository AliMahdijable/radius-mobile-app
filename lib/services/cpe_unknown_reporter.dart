import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../api/api_client.dart';
import '../api/company_route.dart';
import '../core/net/cpe_fingerprint.dart';
import '../core/net/cpe_recipe_engine.dart' show CpeHello, CpeLook, CpeMiss;
import '../core/net/zte_ont_service.dart' show ZteOntParse;
import 'cpe_recipes_store.dart';

/// راوترٌ لم يعرفه أيّ قارئٍ ولا وصفة ⇒ تصل بصمة صفحته ([CpeFingerprint] — بلا شيءٍ يخصّ صاحبه) إلى الخادم، فتُكتب له وصفةٌ تصل
/// التطبيقات بلا تحديث. يُسأل الجهاز عن صفحة دخوله مرّةً باليوم، وتُرسل البصمة مرّةً باليوم، واحدةً واحدة بفاصل، وعند أيّ رفضٍ أو
/// انقطاعٍ تسكت.
class CpeUnknownReporter {
  CpeUnknownReporter._();

  static const path = '/api/v2/cpe/unknown';
  static const maxPerDay = 60, maxDevices = 150;
  static const quietFor = Duration(minutes: 10), refusedFor = Duration(hours: 1);

  static final _seen = <String>{}, _asked = <String>{}; // بصماتُ اليوم المرسلة، والأجهزة التي سُئلت فيه
  static final _queue = <({CpeHello page, CpeMiss? miss})>[];
  static String _day = '';
  static DateTime? _quiet;
  static bool _sending = false;
  static Future<void> _work = Future.value();
  static int _gen = 0;

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;
  @visibleForTesting
  static Duration gap = const Duration(seconds: 2);

  /// ما رآه `CpeRecipeEngine.look` من جهازٍ لم يعرفه أيّ قارئ. لا ترمي ولا تنتظر، ولا ترسل إلّا مجهولاً له صفحة — ومن لم يكتمل
  /// سؤاله ([CpeMiss.unsure]) ليس مجهولاً: وصفته قد تكون عندنا.
  static void note(CpeLook seen) {
    final page = seen.page, now = clock();
    if (seen.recipe != null || page == null || seen.miss == CpeMiss.unsure || !CpeRecipesStore.collecting) return;
    if (_quiet?.isAfter(now) ?? false) return;
    final day = '${now.year}-${now.month}-${now.day}';
    if (day != _day) {
      _day = day;
      _seen.clear();
      _asked.clear();
    }
    if (_asked.length >= maxDevices || !_asked.add(page.host)) return;
    _queue.add((page: page, miss: seen.miss));
    if (!_sending) _work = _send();
  }

  static final _ours = RegExp(r'txt_username|airos|<title>\s*(?:ubiquiti|routeros)', caseSensitive: false);

  /// صفحةُ عائلةٍ لها قارئٌ مدمج (airOS، هواوي، ZTE، ميكروتك): لم تُقرأ لأنّ كلمة مرورها غلط أو دخولها مقفول، فلا وصفة تنقصها.
  static bool _known(CpeHello p) =>
      (p.headers['location'] ?? '').contains('cookiechecker') || ZteOntParse.isZte(p.headers['server'], p.body) || _ours.hasMatch(p.body);

  /// بصمته بعد أن يُفتح ما تأخذ إليه صفحته — بالخلفيّة، فلا ينتظرها الفحص. null ⇒ ليس مجهولاً، أو لا بصمة له. لا ترمي.
  static Future<Map<String, Object>?> _print(({CpeHello page, CpeMiss? miss}) x) async {
    try {
      if (_known(x.page)) return null;
      final pages = await CpeFingerprint.trail(x.page);
      return pages.any(_known) ? null : CpeFingerprint.of(pages, miss: x.miss);
    } catch (_) {
      return null;
    }
  }

  /// الإرسال الجاري حتى يفرغ الطابور (الاختبار ينتظره ولا يخمّن زمنه).
  @visibleForTesting
  static Future<void> get settled => _work;

  static void reset() {
    _gen++;
    _queue.clear();
    _day = ''; // يُفرغ ما أُرسل وما سُئل مع أوّل ما يأتي
    _quiet = null;
    _sending = false;
  }

  static Future<void> _send() async {
    _sending = true;
    final gen = _gen;
    while (_queue.isNotEmpty) {
      final fp = await _print(_queue.removeAt(0));
      if (gen != _gen) return;
      if (fp == null || _seen.length >= maxPerDay || !_seen.add(CpeFingerprint.key(fp))) continue;
      int? status;
      try {
        final r = await ApiClient.dio.post<dynamic>(path, data: {'fp': fp}, options: CompanyRoute.explicit(null));
        status = r.statusCode;
      } on DioException catch (e) {
        status = e.response?.statusCode;
      } catch (_) {/* كانقطاع */}
      if (gen != _gen) return;
      if (status != 200) {
        // ما لم يُرسل يُنسى: فحصٌ لاحق يعيده، والخادم لا يعدّ البصمة مرّتين بيومها
        _queue.clear();
        _seen.clear();
        _asked.clear();
        _quiet = clock().add(status != null && status < 500 ? refusedFor : quietFor);
        break;
      }
      await Future<void>.delayed(gap);
      if (gen != _gen) return;
    }
    _sending = false;
  }
}

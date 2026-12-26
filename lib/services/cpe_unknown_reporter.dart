import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../api/api_client.dart';
import '../api/company_route.dart';
import '../core/net/cpe_fingerprint.dart';
import '../core/net/cpe_recipe_engine.dart' show CpeLook;
import 'cpe_recipes_store.dart';

/// راوترٌ لم يعرفه أيّ قارئٍ ولا وصفة ⇒ تصل بصمة صفحته ([CpeFingerprint] — بلا شيءٍ يخصّ صاحبه) إلى الخادم، فتُكتب له وصفةٌ تصل
/// التطبيقات بلا تحديث. مرّةً باليوم لكلّ بصمة، واحدةً واحدة بفاصل، وعند أيّ رفضٍ أو انقطاعٍ تسكت.
class CpeUnknownReporter {
  CpeUnknownReporter._();

  static const path = '/api/v2/cpe/unknown';
  static const maxPerDay = 60;
  static const quietFor = Duration(minutes: 10), refusedFor = Duration(hours: 1);

  static final _seen = <String>{};
  static final _queue = <Map<String, Object>>[];
  static String _day = '';
  static DateTime? _quiet;
  static bool _sending = false;
  static int _gen = 0;

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;
  @visibleForTesting
  static Duration gap = const Duration(seconds: 2);

  /// ما رآه `CpeRecipeEngine.look` من جهازٍ لم يعرفه أيّ قارئ. لا ترمي ولا تنتظر، ولا ترسل إلّا مجهولاً له صفحة.
  static void note(CpeLook seen) {
    try {
      final page = seen.page, now = clock();
      if (seen.recipe != null || page == null || !CpeRecipesStore.collecting) return;
      if (_quiet?.isAfter(now) ?? false) return;
      final day = '${now.year}-${now.month}-${now.day}';
      if (day != _day) {
        _day = day;
        _seen.clear();
      }
      if (_seen.length >= maxPerDay) return;
      final fp = CpeFingerprint.of(page, miss: seen.miss);
      if (fp == null || !_seen.add(CpeFingerprint.key(fp))) return;
      _queue.add(fp);
      unawaited(_send());
    } catch (_) {/* البصمة لا توقف فحصاً */}
  }

  static void reset() {
    _gen++;
    _seen.clear();
    _queue.clear();
    _day = '';
    _quiet = null;
    _sending = false;
  }

  static Future<void> _send() async {
    if (_sending) return;
    _sending = true;
    final gen = _gen;
    while (_queue.isNotEmpty) {
      int? status;
      try {
        final r = await ApiClient.dio.post<dynamic>(path, data: {'fp': _queue.first}, options: CompanyRoute.explicit(null));
        status = r.statusCode;
      } on DioException catch (e) {
        status = e.response?.statusCode;
      } catch (_) {/* كانقطاع */}
      if (gen != _gen) return;
      if (status != 200) {
        // ما لم يُرسل يُنسى: فحصٌ لاحق يعيده، والخادم لا يعدّ البصمة مرّتين بيومها
        _queue.clear();
        _seen.clear();
        _quiet = clock().add(status != null && status < 500 ? refusedFor : quietFor);
        break;
      }
      _queue.removeAt(0);
      await Future<void>.delayed(gap);
      if (gen != _gen) return;
    }
    _sending = false;
  }
}

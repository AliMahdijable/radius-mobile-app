import '../../api/main_traffic_api.dart';
import '../../core/util/bidi.dart' show iso;
import '../../core/util/format.dart' show arHours, arMinutes;
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// نصوص «حركة المرور»: المعدّل والحجم ووقت بغداد و«قبل…» — صرفة (تُختبر وحدها).
abstract final class MtText {
  /// بت/ث ⇒ (الرقم، الوحدة): «268» «Mbps» · «1.25» «Gbps» · «—» «».
  static (String, String) rate(int? bps) {
    if (bps == null) return ('—', '');
    if (bps >= 1000000000) return ((bps / 1e9).toStringAsFixed(bps >= 10e9 ? 1 : 2), 'Gbps');
    if (bps >= 1000000) return ((bps / 1e6).toStringAsFixed(bps >= 100e6 ? 0 : 1), 'Mbps');
    if (bps >= 1000) return ('${(bps / 1e3).round()}', 'Kbps');
    return ('$bps', 'bps');
  }

  /// «268 Mbps» · «—»
  static String rateLine(int? bps) {
    final (v, u) = rate(bps);
    return u.isEmpty ? v : '$v $u';
  }

  /// محور الرسمة: «100M» · «1.5G» · «800K».
  static String axis(int bps) {
    if (bps >= 1000000000) {
      final g = bps / 1e9;
      return '${g == g.roundToDouble() ? g.toStringAsFixed(0) : g.toStringAsFixed(1)}G';
    }
    if (bps >= 1000000) return '${(bps / 1e6).round()}M';
    return '${(bps / 1e3).round()}K';
  }

  /// بايتات ⇒ «1.7 TB» · «820 GB» · «45 MB».
  static String bytes(int b) {
    if (b >= 1000000000000) return '${(b / 1e12).toStringAsFixed(b >= 10e12 ? 0 : 1)} TB';
    if (b >= 1000000000) return '${(b / 1e9).toStringAsFixed(b >= 100e9 ? 0 : 1)} GB';
    if (b >= 1000000) return '${(b / 1e6).round()} MB';
    return '${(b / 1e3).round()} KB';
  }

  /// ساعة بغداد (UTC+3 بلا صيفيّ — يوم الخادم نفسه): «21:10».
  static String hhmm(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(const Duration(hours: 3));
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  /// «قبل دقيقة» · «قبل 5 دقائق» · «قبل ساعتين».
  static String ago(int ms, int nowMs) {
    final s = ((nowMs - ms) / 1000).round();
    if (s < 90) return tl('قبل دقيقة');
    final m = (s / 60).round();
    if (m < 60) return tl('قبل {0}', [arMinutes(m)]);
    return tl('قبل {0}', [arHours((m / 60).floor())]);
  }

  /// «سيرفر التوزيع · CCR1009-7G-1C-1S+» · الاسم وحده بلا موديل.
  static String device(MtConfig c) {
    final name = c.deviceName ?? '#${c.deviceId}';
    final model = c.deviceModel;
    // الموديل معزولٌ بعد نقطةٍ وسطيّة: «CCR1009-7G-1C-1S+» لاتينيّ بعلامة «+» آخره — القوس في سطرٍ عربيّ ينقلب، والنقطة لا
    return model == null || model.isEmpty ? name : '$name · ${iso(model)}';
  }

  /// نسبة التغطية «80٪» (للسطر الصادق حين لم تُقرأ دقائق كثيرة).
  static String pct(double v) => '${(v * 100).round()}٪';
}

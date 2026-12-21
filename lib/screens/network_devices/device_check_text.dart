import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/device_reach.dart';
import '../../core/util/bidi.dart';
import '../../models/network_device.dart';
import '../../theme/colors.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// سطر الفحص بالكلام — عنوانٌ وتفصيلٌ ونغمة.
@immutable
class DeviceCheckNote {
  const DeviceCheckNote({required this.title, required this.detail, required this.tone, required this.icon});
  final String title;
  final String detail;
  final AppTone tone;
  final IconData icon;

  /// سطرٌ واحد: «العنوان — التفصيل».
  String get line => '$title — $detail';
}

/// ما يقوله «فحص الآن (ping)» للوكيل — مكانٌ واحد للصياغة (شاشة الجهاز، شيت الإضافة/التعديل، البطاقات الكبيرة، البرج).
///
/// المالك (١ نوفمبر): «اذا الجهاز حتى لو ما مضيوف صح المفروض تخلي زر فحص الجهاز بالبنك يرد ويظهر شعار الجهاز يرد بنك اتصال
/// ping تاكد من الاعدادات الجهاز». فالجهاز الذي يردّ على الشبكة وقراءته/خدمته لا تردّ **ليس مفصولاً** — إعداداته هي الخطأ.
class DeviceCheckText {
  DeviceCheckText._();

  /// ما يُراجَع في إعدادات الجهاز بحسب بروتوكوله.
  static String fields(NetworkDevice d) => switch (d.protocol) {
        'snmp' => tl('الـcommunity والمنفذ'),
        null => tl('بروتوكول الإدارة والمنفذ'),
        _ => tl('اسم المستخدم وكلمة المرور والمنفذ'),
      };

  /// «تأكّد من إعدادات الجهاز: اسم المستخدم وكلمة المرور والمنفذ».
  static String checkSettings(NetworkDevice d) => tl('تأكّد من إعدادات الجهاز: {0}', [fields(d)]);

  /// «الجهاز يردّ على الاتصال (ping)» — وحين ثبت الردّ بمنفذٍ لا بـping (iOS، أو جهازٌ يحجب ping) يُسمّى المنفذ.
  static String reachableTitle({ReachVia? via, int? port}) =>
      via == ReachVia.port && port != null ? tl('الجهاز يردّ على الاتصال (المنفذ {0})', [port]) : tl('الجهاز يردّ على الاتصال (ping)');

  /// سطر البطاقة الكبيرة والبرج: يردّ على الفحص وقراءته تفشل.
  static String settingsLine(NetworkDevice d) => '${reachableTitle()} — ${checkSettings(d)}';

  /// «لا يردّ على ping» — وحيث لم يُرسل ping أصلاً (iOS) «لا يردّ على الاتصال»: لا نقول ما لم نفعل.
  static String unreachableTitle({required bool icmpTried}) => icmpTried ? tl('لا يردّ على ping') : tl('لا يردّ على الاتصال');

  // ⚠️ getter لا `static final`: الحقل يُحسب مرّةً عند أوّل استعمال ويبقى بلغة تلك اللحظة — ٢٠ ديسمبر شريطٌ نصفه عربيّ ونصفه
  // «Connection settings are fine…» بعد أن عاد التطبيق من الإنجليزيّة إلى العربيّة.
  static String get unreachableHint => tl('تأكّد من العنوان والشبكة');

  /// خطأ قراءةٍ أجاب فيه الجهاز وبياناته هي التي لم تُقرأ: جداوله لا تطابق ما نعرفه، أو انقطعت قراءته في منتصفها (رسائل قرّاء
  /// الأولت «قراءةٌ ناقصة…» و«… لا يكشف …» تُرمى بعد أن أجاب SNMP بهويّته). ليس إعداداً خاطئاً — ٢٠ نوفمبر: أولتٌ بجداول
  /// NSCRTV قيل لوكيله «تأكّد من الـcommunity والمنفذ» وإعداداته سليمة.
  static bool isDataError(String error) => error.startsWith('قراءةٌ ناقصة') || error.contains('لا يكشف');

  static String get dataErrorHint => tl('إعدادات الاتصال سليمة — بياناته لم تُقرأ كاملة');

  /// خدمة الإدارة المسجّلة: «SNMP:444» · «API (HTTP):8729» · «منفذ الإدارة 80».
  static String service(NetworkDevice d) {
    final port = d.apiPort ?? d.port;
    return d.protocol != null ? iso('${NetworkDeviceLabels.protocolLabel(d.protocol!)}:$port') : tl('منفذ الإدارة {0}', [port]);
  }

  /// السطر تحت الفحص، أو `null` حين لا شيء يُقال (لم يُفحص بعد، أو يردّ وخدمته وقراءته سليمتان).
  /// [readError] آخر قراءةٍ حيّة فاشلة (اللوحة/البطاقة — `DeviceReadHealth`)، و[readOk] قراءةٌ حيّة نجحت للتوّ (`okRecently`).
  static DeviceCheckNote? note(NetworkDevice d, DeviceCheck? c, {String? readError, bool readOk = false}) {
    if (c == null) return null;
    if (!c.reachable) {
      return DeviceCheckNote(
        title: unreachableTitle(icmpTried: c.icmpTried),
        detail: unreachableHint,
        tone: AppTone.danger,
        icon: LucideIcons.wifiOff300,
      );
    }
    final svcDown = _serviceDown(d, c);
    if (!svcDown && readError == null) return null;
    // قراءةٌ حيّة نجحت للتوّ أقوى من منفذٍ مسجّلٍ لا يردّ: قارئه وصل بطريقٍ آخر، فلا إعداد يُراجَع. ٢١ ديسمبر (المالك: «هي دائما تصير
    // كل الأجهزة»): قياسٌ على ٢٨٣ جهازاً لثلاثة وكلاء من خارج شبكاتهم (كـ«وضع VPN») — ٣٥ مايكروتك مسجّلة «API:8728» ومنفذا الـAPI
    // مقفلان من خارج الشبكة وSSH مفتوح: اللوحة تقرؤها حيّةً عبر SSH (طريقها الرابع) والسطر يقول «تأكّد من الإعدادات» فوق بياناتها.
    if (readOk && readError == null) return null;
    if (!svcDown && isDataError(readError!)) {
      return DeviceCheckNote(
        title: reachableTitle(via: c.via, port: c.port),
        detail: dataErrorHint,
        tone: AppTone.warning,
        icon: LucideIcons.triangleAlert300,
      );
    }
    return DeviceCheckNote(
      // ثبت الردّ بخدمته المسجّلة (منفذها يقبل والدخول يفشل) ⇒ المنفذ نفسه، فالخطأ في اسم المستخدم/كلمة المرور لا المنفذ.
      title: c.via == ReachVia.service
          ? (d.protocol == 'snmp' ? tl('الجهاز يردّ على الاتصال (SNMP)') : reachableTitle(via: ReachVia.port, port: d.apiPort ?? d.port))
          : reachableTitle(via: c.via, port: c.port),
      detail: svcDown ? tl('{0} — {1} لا يردّ', [checkSettings(d), service(d)]) : checkSettings(d),
      tone: AppTone.warning,
      icon: LucideIcons.triangleAlert300,
    );
  }

  /// خدمة إدارته المسجّلة لا تردّ — ولجهاز «ICMP فقط» (بلا بروتوكول) لا خدمة تُراجَع: منفذه الافتراضيّ (80) لم يختره أحد.
  static bool _serviceDown(NetworkDevice d, DeviceCheck c) => c.serviceOk == false && d.protocol != null;

  /// نتيجة فحص ما بعد الحفظ في سطرٍ واحد (إشعار الشيت).
  static String afterSave(NetworkDevice d, DeviceCheck c, {required bool created}) {
    final head = created ? tl('تمّت إضافة الجهاز') : tl('تمّ الحفظ');
    if (!c.reachable) return '$head — ${unreachableTitle(icmpTried: c.icmpTried)}: $unreachableHint';
    final ms = c.latencyMs == null ? '' : ' ${iso('${c.latencyMs} ms')}';
    if (_serviceDown(d, c)) {
      return tl('{0} — {1}{2}، لكن {3} لا يردّ: {4}', [head, reachableTitle(via: c.via, port: c.port), ms, service(d), checkSettings(d)]);
    }
    return tl('{0} — يردّ على الاتصال{1}', [head, ms]);
  }
}

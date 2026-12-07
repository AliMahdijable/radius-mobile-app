/// «معلومات الوكيل» في القوالب (٧ ديسمبر — المالك: «الوكيل من يفعل بوابه المشترك من يكون القوالب فارغه وينقر توليد النظام يسال هل
/// مفعل بوابه المشترك وطرق الدفع والتواصل ان وجد اي شي منها يضمنها ضمن القوالب» ثمّ «اي ابدي وضمنه الزر الاضافي»).
///
/// نسخة التطبيق من `server/templateAgentInfo.js` (الخادم e60f0fa3) حرفاً: أيّ كتلةٍ لأيّ قالب، وترتيبها، ومتى لا تُضاف. التطبيق
/// يولّد قوالبه بنصوصه الجاهزة ([TemplateDefaults]) ثمّ يُلحق بها الكتل المختارة هنا — والقيم نفسها لا تُكتب في القالب: متغيّرٌ
/// يملؤه الخادم لحظة الإرسال (يغيّر الوكيل رقمه فتتغيّر رسائله كلّها، ويمسحه فيُحذف سطره). «أضف معلوماتي للقوالب» يجري على
/// الخادم (`POST /api/v2/whatsapp/templates/add-info`) فلا يحتاج هذا الملفّ.
class TemplateAgentBlocks {
  TemplateAgentBlocks._();

  /// قوالب المشترك الثمانية — تنبيهات الاتصال و«إشعار مدير فرعي» لا تُمسّ.
  static const subscriberTypes = <String>[
    'debt_reminder', 'expiry_warning', 'activation_notice', 'payment_confirmation',
    'renewal', 'service_end', 'welcome_message', 'subscriber_info',
  ];

  /// الكتل بترتيبها في آخر القالب: الدفع، ثمّ البوّابة، ثمّ التواصل ذيلاً.
  static const order = <String>['pay', 'portal', 'contact'];

  /// متغيّر كلّ كتلة كما يُكتب في القالب.
  static const tokens = <String, String>{
    'pay': '{pay_methods}',
    'portal': '{portal_info}',
    'contact': '{contact}',
  };

  /// متغيّراتٌ تعني أنّ القالب يحمل الكتلة أصلاً (فلا تُكرَّر).
  static const related = <String, List<String>>{
    'pay': ['{pay_methods}', '{pay_zaincash}', '{pay_master}'],
    'portal': ['{portal_info}', '{portal_link}', '{agent_code}'],
    'contact': ['{contact}', '{support_phone}', '{whatsapp_number}', '{telegram}'],
  };

  /// ما وافق عليه المالك: طرق الدفع ⇒ تذكير الديون وتنبيه الانتهاء؛ البوّابة ⇒ إشعار التفعيل وتنبيه الانتهاء؛ التواصل ⇒ الثمانية.
  static const types = <String, List<String>>{
    'pay': ['debt_reminder', 'expiry_warning'],
    'portal': ['activation_notice', 'expiry_warning'],
    'contact': subscriberTypes,
  };

  /// اختيارٌ لا يحمل إلّا true صريحة (كـnormalizeInclude بالخادم).
  static Map<String, bool> normalize(Map<String, bool>? include) => {
        for (final k in order) k: include?[k] == true,
      };

  /// نصّ القالب [content] من نوع [type] وفي آخره الكتل المختارة في [include]، كلٌّ في سطرٍ بينها سطرٌ فارغ — لا تُضاف كتلةٌ لنوعٍ
  /// ليس لها، ولا لنصٍّ يحمل متغيّرها أو أخواته؛ لا تغيير ⇒ النصّ نفسه حرفاً، وتكرارها لا يضيف شيئاً.
  static String withBlocks(String type, String content, Map<String, bool>? include) {
    final inc = normalize(include);
    final add = order
        .where((k) =>
            inc[k] == true &&
            types[k]!.contains(type) &&
            !related[k]!.any(content.contains))
        .toList();
    if (add.isEmpty) return content;
    final trimmed = content.replaceAll(RegExp(r'\s+$'), '');
    return '$trimmed\n\n${add.map((k) => tokens[k]!).join('\n\n')}';
  }

  /// أنواع القوالب التي تذهب إليها الكتلة [key] (لسطر «تُضاف لـ: …»).
  static List<String> targetsOf(String key) => types[key] ?? const [];
}

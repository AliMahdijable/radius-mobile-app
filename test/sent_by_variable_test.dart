import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/broadcast_api.dart';
import 'package:rad_mysvcs/api/whatsapp_api.dart';
import 'support/lib_source.dart';

/// «بواسطة» `{sent_by}` في قوالب الرسائل (١٨ ديسمبر ٢٠٢٦ — المالك: «اضف اضافة جديده الرساله رسلت بواسطه من المدير او الموظف كمتغير
/// ونفس الوصل ياخذ الاسم من النظام»؛ الخادم server/sentBy.js + whatsapp/templateHelper.js).
///
/// العقد: الخادم يملؤه لحظة الإرسال باسم مَن نفّذ العمليّة كما في «أصدره» بالوصل (الموظف أو المدير)، وبلا اسمٍ يحذف سطره. التطبيق
/// يعرض شريحته في محرّر القوالب والتبليغات، ويتركه للخادم في كلّ ما يُرسَل عبره (رسالة الكارت والتبليغ والإشعارات)، ومن واتساب
/// الوكيل نفسه (اليدويّ — لا خادم) يحذف سطره: لا «{sent_by}» حرفيّاً للمشترك.
void main() {
  test('الشريحة في محرّر القوالب (بعد رمز الوكيل) وفي التبليغات', () {
    expect(WhatsAppApi.kSentByVariable, '{sent_by}');
    final i = BroadcastVariables.all.indexWhere((v) => v.token == '{sent_by}');
    expect(i, greaterThan(0));
    expect(BroadcastVariables.all[i].label, 'بواسطة');
    expect(BroadcastVariables.all[i - 1].token, '{agent_code}');
    final editor = libSource('lib/screens/whatsapp/whatsapp_templates_screen.dart');
    expect(editor.contains("'{sent_by}': 'بواسطة (الموظف أو المدير)'"), isTrue); // libSource يفكّ tl(…)
    final vars = RegExp(r'static const _subscriberVariables = <String>\[(.*?)\];', dotAll: true).firstMatch(editor)!.group(1)!;
    expect(vars.contains("'{sent_by}'"), isTrue);
    expect(vars.indexOf("'{agent_code}'") < vars.indexOf("'{sent_by}'"), isTrue);
  });

  group('اليدويّ (واتساب الوكيل نفسه — لا خادم يملؤه)', () {
    test('سطر «بواسطة» يُحذف كاملاً، بلا فجوة', () {
      expect(WhatsAppApi.manualText('تم تفعيل اشتراكك ✅\nبواسطة: {sent_by}'), 'تم تفعيل اشتراكك ✅');
      expect(WhatsAppApi.manualText('أ\n\nبواسطة: {sent_by}\n\nب'), 'أ\n\nب');
    });

    test('سطرٌ يحمل متغيّراً آخر يبقى و«-» مكانه (قاعدة _drop بالخادم)، والنصّ كلّه المتغيّر ⇒ «-»', () {
      expect(WhatsAppApi.manualText('{username} — بواسطة {sent_by}'), '{username} — بواسطة -');
      expect(WhatsAppApi.manualText('{sent_by}'), '-');
    });

    test('نصٌّ بلاه لا يُمسّ بحرف (ورمز الوكيل كما كان)', () {
      expect(WhatsAppApi.manualText('نصٌّ  بلا متغيّرات  '), 'نصٌّ  بلا متغيّرات  ');
      expect(WhatsAppApi.manualText('رمز الوكيل: {agent_code}\nأهلاً'), 'رمز الوكيل: \nأهلاً');
    });
  });

  test('ما يُرسَل عبر الخادم: التطبيق لا يعطيه قيمةً — يتركه للخادم يملؤه باسم المُرسِل', () {
    final api = libSource('lib/api/whatsapp_api.dart');
    expect(api.contains("'{sent_by}':"), isFalse, reason: 'لا قيمة محلّيّة في _renderTemplate');
    final ops = RegExp(r'static const _opOnlyVariables = \[(.*?)\];', dotAll: true).firstMatch(api)!.group(1)!;
    expect(ops.contains('{sent_by}'), isFalse, reason: 'ليس متغيّر عمليّةٍ يُحذف من الكارت — المُرسِل معروفٌ عند الإرسال');
  });
}

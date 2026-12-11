// «معلومات الوكيل» في رسالة الكارت = ما يصل من الخادم (١١ ديسمبر — المالك: «تاكد من بقية المتغيرات هم»): المعاينة والإرسال
// اليدويّ كانا يُريان {contact} و{portal_info} و{pay_methods} حرفيّاً (التلقائيّ يملؤها الخادم: applyAgentCode). العقد
// test/fixtures/wa_agent_info_contract.json يولّده كود الخادم الحقيقيّ (~/release_work/wa_card_vars_1211/contract/gen_agentinfo.js):
// ردّ GET /api/v2/whatsapp/templates/agent-info كما يبنيه المسار، والنصّ كما يصل (templateHelper.applyAgentInfoValues).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/whatsapp_api.dart';

void main() {
  final contract = jsonDecode(File('test/fixtures/wa_agent_info_contract.json').readAsStringSync()) as Map<String, dynamic>;
  final template = contract['template'] as String;
  final cases = (contract['cases'] as List).cast<Map<String, dynamic>>();

  for (final c in cases) {
    test('${c['id']}: قيم الحساب من ردّ المسار ⇒ النصّ كما يصل من الخادم', () {
      final info = TemplateAgentInfo.fromJson(c['route']);
      expect(WhatsAppApi.applyAgentInfoValues(template, info.values), c['server']);
    });
  }

  test('تعذّرت القراءة ⇒ اليدويّ يحذف سطورها كالخادم، و{agent_code} بلا رمزٍ فارغ', () {
    expect(WhatsAppApi.manualText(template), contract['unresolved']);
    expect(WhatsAppApi.manualText('رمز الوكيل: {agent_code}\nأهلاً'), 'رمز الوكيل: \nأهلاً');
    expect(WhatsAppApi.manualText('نصٌّ بلا متغيّرات  '), 'نصٌّ بلا متغيّرات  ', reason: 'لا يُمسّ');
  });

  test('رابط واتساب التواصل كالخادم', () {
    expect(TemplateAgentInfo.waLinkOf('07701234567'), 'wa.me/9647701234567');
    expect(TemplateAgentInfo.waLinkOf('7701234567'), 'wa.me/9647701234567');
    expect(TemplateAgentInfo.waLinkOf('00964 770 123 4567'), 'wa.me/9647701234567');
    expect(TemplateAgentInfo.waLinkOf('+44 20 7946 0958'), 'wa.me/442079460958');
    expect(TemplateAgentInfo.waLinkOf('12345'), '');
    expect(TemplateAgentInfo.waLinkOf(null), '');
    // بـwaPhone: الأرقام العربيّة والفارسيّة و96407… (الخادم لا يقرؤها — لا رابط هناك)
    expect(TemplateAgentInfo.waLinkOf('٠٧٧٠١٢٣٤٥٦٧'), 'wa.me/9647701234567');
    expect(TemplateAgentInfo.waLinkOf('۰۷۷۰۱۲۳۴۵۶۷'), 'wa.me/9647701234567');
    expect(TemplateAgentInfo.waLinkOf('964 07701234567'), 'wa.me/9647701234567');
  });
}

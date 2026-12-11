// «رسالة الكارت = رسالة الخادم» (١١ ديسمبر — المالك بعد «ليصبح سعر الاشتراك 45,000»: «تاكد من بقية المتغيرات هم حتى نرفع اصلاح
// واحد»). العقد test/fixtures/wa_card_server_contract.json يولّده كود الخادم الحقيقيّ (whatsapp/scheduler.js
// mapSubscriberToTemplateData + templateHelper.fillTemplate + server/iqdText — مسار «إرسال المعلومات» بالموقع) على المشتركين أنفسهم
// وبساعةٍ ثابتة: ~/release_work/wa_card_vars_1211/contract/gen_server.js. الفرق المقصود الوحيد: «الأيام المتبقية» بالعدد وتمييزه
// (الفصحى — قاعدة المالك ١٠ ديسمبر) بدل «5 يوم و 3 ساعة» — `app` في العقد = نصّ الخادم بعد هذا التحويل وحده.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/whatsapp_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';

Subscriber _subOf(Map<String, dynamic> c) {
  final s = (c['sub'] as Map).cast<String, dynamic>();
  final fixed = c['fixed'] as num?;
  return Subscriber(
    username: s['username'] as String,
    firstname: s['firstname'] as String,
    lastname: s['lastname'] as String,
    phone: s['phone'] as String,
    expiration: s['expiration'] as String,
    notes: s['notes'] as String,
    profileName: s['profile_name'] as String,
    remainingDays: s['remaining_days'] as int?,
    // صفّ القائمة كما يرسله الخادم: الثابت ⇒ user_price الثابت + price_source custom + base_package_price، وخصمه 0
    price: (fixed ?? s['price'] as num).toDouble(),
    discount: fixed != null ? 0 : (c['discount'] as num).toDouble(),
    isFixedPrice: fixed != null,
    basePackagePrice: fixed != null ? (s['base_price'] as num).toDouble() : null,
  );
}

void main() {
  final contract = jsonDecode(File('test/fixtures/wa_card_server_contract.json').readAsStringSync()) as Map<String, dynamic>;
  final now = DateTime.parse(contract['now'] as String);
  final template = contract['template'] as String;
  final cases = (contract['cases'] as List).cast<Map<String, dynamic>>();

  test('العقد مولَّدٌ من كود الخادم وفيه الحالات كلّها', () {
    expect(cases.length, greaterThanOrEqualTo(8));
    expect(contract['server_head'], isNotEmpty, reason: 'رأس الخادم الذي وُلِّد منه');
  });

  for (final c in cases) {
    test('${c['id']}: رسالة الكارت = رسالة الخادم', () {
      final app = WhatsAppApi.renderForSubscriber(template, _subOf(c), now: now);
      expect(app, c['app'], reason: 'الخادم:\n${c['server']}');
    });
  }
}

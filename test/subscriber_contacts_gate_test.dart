// «الأرقام الإضافيّة» لكلّ الحسابات (٣٠ نوفمبر — المالك عن حساب مديرٍ فرعيٍّ بالساس على «ftth.jt.iq» رأى «إضافة واتساب ثانٍ أو
// تلغرام» مقفولاً: «ليش ممفتوحته الميزه مال اضافة رقم اريدها للكل مفتوح لكل الشركات»). كان الزرّ بـ`subscribers.edit` — وهي
// للمدير الفرعيّ صلاحيّة الساس «تعديل المشترك» — والأرقام على خادمنا لا الساس، والخادم يقبلها للمالك أصلاً.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_contacts_card.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

void main() {
  tearDown(PermissionsService.debugReset);

  test('مديرٌ فرعيٌّ بالساس لا يعدّل المشترك هناك: الأرقام الإضافيّة مفتوحةٌ له (كانت مقفولة)', () {
    PermissionsService.debugSet(
      isEmployee: false,
      managerRestricted: true,
      managerCaps: const {'subscribers.edit': false, 'subscribers.view': true},
    );
    expect(PermissionsService.has('subscribers.edit'), isFalse, reason: 'تعديل المشترك بالساس يبقى مقفولاً كما هو');
    expect(canEditSubscriberContacts(null), isTrue);
  });

  test('صاحب الحساب غير المقيَّد: مفتوحة كما كانت', () {
    PermissionsService.debugSet(isEmployee: false);
    expect(canEditSubscriberContacts(null), isTrue);
  });

  test('الموظّف: بصلاحيّة «تعديل المشترك» وحدها', () {
    PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true});
    expect(canEditSubscriberContacts(null), isFalse);
    PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.edit': true});
    expect(canEditSubscriberContacts(null), isTrue);
  });

  test('حارس: زرّ «المزيد» يسأل canEditSubscriberContacts لا subscribers.edit', () {
    final src = File('lib/screens/subscribers/subscriber_detail_screen.dart').readAsStringSync();
    final i = src.indexOf("'إضافة واتساب ثانٍ أو تلغرام'");
    expect(i, isNot(-1));
    final entry = src.substring(i, src.indexOf('),', src.indexOf('onTap:', i)));
    expect(entry, contains('locked: !canEditSubscriberContacts(sub.companyKey)'));
    expect(entry, contains('onTap: !canEditSubscriberContacts(sub.companyKey)'));
    expect(entry, isNot(contains("'subscribers.edit'")));
  });
}

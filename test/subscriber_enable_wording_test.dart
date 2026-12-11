import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/screens/reports/widgets/report_log_tile.dart';

/// «تشغيل» عكس «تعطيل المشترك» في كلّ البرنامج (١٢ ديسمبر — المالك: «اضف لشي كلمه تعطيل المشترك بكل البرنامج معاكسها تشغيل لان
/// جاي تربك الوكلاء كلمة تفعيل»): «تفعيل» للاشتراك وحده (الدفع والتجديد)، وإرجاع حسابٍ معطّل = «تشغيل».
void main() {
  test('أزرار ورسائل تشغيل حساب المشترك كلّها «تشغيل» — لا «تفعيل»', () {
    final ar = jsonDecode(File('assets/translations/ar.json').readAsStringSync()) as Map<String, dynamic>;
    final s = ar['subscribers'] as Map<String, dynamic>;
    for (final k in ['enable', 'bulk_enable', 'enable_body', 'enable_ok', 'enable_failed']) {
      expect(s[k], contains('تشغيل'), reason: k);
      expect(s[k], isNot(contains('تفعيل')), reason: k);
    }
    // «تعطيل» نفسه باقٍ كما هو
    expect(s['disable'], 'تعطيل');
    expect(s['disable_ok'], 'تم تعطيل الحساب');
  });

  test('تشخيص الليف: «الساس رافض الاتصال لحين تشغيل الحساب» لا «تفعيل الحساب»', () {
    final src = File('lib/services/fiber/fiber_diagnosis.dart').readAsStringSync();
    expect(src, contains("tl('تشغيل الحساب')"));
    expect(src, isNot(contains("tl('تفعيل الحساب')")));
  });

  test('سجلّ الحركات: صفّ «تشغيل» قديم كُتب «تفعيل حساب المشترك …» يُعرض «تشغيل حساب المشترك …»، وغيره كما هو', () {
    expect(shownDescription('SUBSCRIBER_ENABLE', 'تفعيل حساب المشترك ali7'), 'تشغيل حساب المشترك ali7');
    expect(shownDescription('SUBSCRIBER_ENABLE', 'تشغيل حساب المشترك ali7'), 'تشغيل حساب المشترك ali7');
    expect(shownDescription('SUBSCRIBER_DISABLE', 'تعطيل حساب المشترك ali7'), 'تعطيل حساب المشترك ali7');
    // تفعيل الاشتراك (دفع) لا يُمسّ
    expect(shownDescription('SUBSCRIBER_ACTIVATE', 'تفعيل حساب المشترك ali7 بباقة 35'), 'تفعيل حساب المشترك ali7 بباقة 35');
    expect(shownDescription('SUBSCRIBER_ADD', 'إضافة وتفعيل ali7'), 'إضافة وتفعيل ali7');
  });
}

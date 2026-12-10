import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/util/order_rules.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_kit.dart';

/// ملفّات التقارير بالتسلسل (١٠ ديسمبر — المالك: «في جميع التقارير والتصدير pdf واكسل النظام جاي يبدي بالعكس… مفروض يبدي
/// بالتسلسل»): الشاشة الأحدث أوّلاً والملفّ من الأقدم — وما رتّبه المستخدم بغيره يبقى كما اختاره.
void main() {
  const newestFirst = ['اليوم', 'أمس', 'قبل أسبوع'];
  test('الترتيب الافتراضيّ (الأحدث أوّلاً) ونوافذ الأرقام ⇒ الملفّ من الأقدم', () {
    expect(rpFileOrder(newestFirst), ['قبل أسبوع', 'أمس', 'اليوم']);
    expect(rpFileOrder(newestFirst, sort: rpDateDesc), ['قبل أسبوع', 'أمس', 'اليوم']);
    expect(rpFileOrder(newestFirst, sort: const OrderValue('date', OrderDir.desc)), ['قبل أسبوع', 'أمس', 'اليوم'], reason: 'قيمةٌ مساوية لا الثابت نفسه');
  });
  test('ما اختاره المستخدم يبقى: «الأقدم أوّلاً» (مقلوبةٌ أصلاً) والمبلغ والاسم', () {
    const oldestFirst = ['قبل أسبوع', 'أمس', 'اليوم'];
    expect(rpFileOrder(oldestFirst, sort: const OrderValue('date', OrderDir.asc)), oldestFirst, reason: 'لا قلبٌ ثانٍ');
    expect(rpFileOrder(['30,000', '20,000', '5,000'], sort: const OrderValue('amount', OrderDir.desc)), ['30,000', '20,000', '5,000']);
    expect(rpFileOrder(['أحمد', 'باسم', 'جاسم'], sort: const OrderValue('name', OrderDir.asc)), ['أحمد', 'باسم', 'جاسم']);
    expect(rpFileOrder(const <String>[]), isEmpty);
  });
}

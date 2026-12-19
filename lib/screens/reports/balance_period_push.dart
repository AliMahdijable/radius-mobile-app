import 'package:flutter/material.dart';

import 'balance_reports_screen.dart';

/// نوع إشعار «الفترة جاهزة للإغلاق» (الخادم bc751eb0، server/balancePeriodNotifier.js).
const balancePeriodPushType = 'balance_period_ready';

/// «الفترة جاهزة للإغلاق» (١٩ ديسمبر — المالك: «يدزلي اشعار مباشرة ويكلي هل تحب غلق الفترة؟»): نقرة الإشعار (أو سطره في صندوق
/// الوارد) ⇒ «تقارير الأرصدة» وفوقها تفاصيل الفترة، ويُسأل «إغلاق الفترة؟» بحالها الآن ([BalanceReportsScreen.askClose]).
/// `data`: type = [balancePeriodPushType]، period_id، kind (ready | reminder)، ask_close = '1'. إشعارٌ لشركةٍ أخرى من شركات
/// الحساب يمرّ قبله بـCompanyPush فيصل هنا وشركته هي المفتوحة — لذا القسم بلا شريط «كل الشركات» (null = المفتوحة).
/// بلا رقم فترةٍ صالح ⇒ القسم وحده.
Future<bool> openBalancePeriodPush(NavigatorState nav, Map<String, String> data) async {
  if (data['type'] != balancePeriodPushType) return false;
  final id = int.tryParse((data['period_id'] ?? '').trim());
  await nav.push(MaterialPageRoute(
    builder: (_) => BalanceReportsScreen(focusPeriodId: id, askClose: id != null && data['ask_close'] == '1'),
  ));
  return true;
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/services/op_date.dart';
import 'package:rad_mysvcs/widgets/op_date_picker.dart';

/// «تاريخ العمليّة» — لا نصّ يخرج ولا رقم يُقصّ (ذوق المالك: 320–480 × خطّ 1.2): كلّ حالات الحقل بأضيق هاتفٍ وأكبر خطّ.
void main() {
  Future<void> pumpAt(WidgetTester t, double width, Widget child) async {
    t.view.physicalSize = Size(width * 3, 2400);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: Size(width, 800), textScaler: const TextScaler.linear(1.2)),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child)),
        ),
      ),
    ));
  }

  const can = OpDateCap(enabled: true, can: true, maxDays: 31);
  const locked = OpDateCap(enabled: true, can: false, maxDays: 0);
  final old = OpDateChoice.pick(DateTime.now().toUtc().subtract(const Duration(days: 3)));
  final tooOld = OpDateChoice.pick(DateTime.now().toUtc().subtract(const Duration(days: 40)));
  final closedCap = OpDateCap(enabled: true, can: true, maxDays: 31, closed: [
    OpClosedRange(DateTime.now().toUtc().subtract(const Duration(days: 8)), DateTime.now().toUtc().subtract(const Duration(hours: 10))),
  ]);
  final inOpen = OpDateChoice.pick(DateTime.now().toUtc().subtract(const Duration(hours: 2)));

  for (final w in [320.0, 360.0, 480.0]) {
    testWidgets('بعرض $w × 1.2: كلّ الحالات بلا قصّ', (t) async {
      final cases = <(OpDateCap, OpDateChoice, OpDateKind)>[
        (locked, OpDateChoice.now, OpDateKind.pay),
        (can, OpDateChoice.now, OpDateKind.pay),
        (can, OpDateChoice.yesterday, OpDateKind.pay),
        (can, old, OpDateKind.debt),
        (can, old, OpDateKind.sale),
        (can, tooOld, OpDateKind.credit),
        (closedCap, OpDateChoice.yesterday, OpDateKind.pay),
        (closedCap, OpDateChoice.yesterday, OpDateKind.sale),
        (closedCap, inOpen, OpDateKind.pay),
      ];
      for (final (cap, v, k) in cases) {
        await pumpAt(t, w, OpDatePicker(cap: cap, value: v, kind: k, onChanged: (_) {}));
        expect(t.takeException(), isNull, reason: '$w ${cap.can} ${v.mode} $k');
      }
    });
  }
}

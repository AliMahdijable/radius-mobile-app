import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/screens/dashboard/dashboard_screen.dart';
import 'package:rad_mysvcs/screens/setup/setup_guide.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «جهّز حسابك» — نموذج للموافقة (٢٩ نوفمبر): الكارت بأوّل الرئيسيّة الحقيقيّة (خادم الفحص الوهميّ للمدير) والورقة بالخطوات
/// السبع — بعرض شاشة المالك (٤٨٠) فاتحاً، وأضيق هاتف (٣٢٠) داكناً. حالان: وكيلٌ بنصف الطريق (القناة تمّت بتلغرام، الأسعار
/// تخطّاها) ووكيلٌ جديد (الكلّ باقٍ — زرّا واتساب وتلغرام). المخرجات: VISUAL_OUT.
const _wide = VisualDevice('480', Size(480, 1040), 3);
const _narrowDark = VisualDevice('320_dark', Size(320, 693), 3, dark: true);

const _mid = SetupGuideData([
  SetupStep(SetupStepId.channel, SetupStepState.done, detail: 'تلغرام مربوط'),
  SetupStep(SetupStepId.autoMessages, SetupStepState.todo),
  SetupStep(SetupStepId.prices, SetupStepState.skipped),
  SetupStep(SetupStepId.agentCode, SetupStepState.done, detail: 'مفعّل · 38 مشترك دخلوا التطبيق'),
  SetupStep(SetupStepId.devices, SetupStepState.done, detail: '12 جهاز · 3 أبراج'),
  SetupStep(SetupStepId.employees, SetupStepState.todo),
  SetupStep(SetupStepId.expenses, SetupStepState.todo),
]);

final _fresh = SetupGuideData([for (final id in SetupStepId.values) SetupStep(id, SetupStepState.todo)]);

Future<void> _shot(WidgetTester t, String name, VisualDevice d) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: d.dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('${visualOutDir()}/setup_guide_${name}_${d.tag}.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
  final ex = t.takeException();
  expect(ex, isNull, reason: 'استثناء في $name ${d.tag}:\n$ex');
}

void main() {
  setUpAll(visualSetUpAll);

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 4));
    await visualTearDown();
    SetupGuideState.reset();
  }

  Finder k(String key) => find.byKey(ValueKey(key));

  for (final d in [_wide, _narrowDark]) {
    for (final (tag, data) in [('mid', _mid), ('new', _fresh)]) {
      testWidgets('الرئيسيّة والورقة — $tag ${d.tag}', (t) async {
        await visualSetUp(s1bSasOwner);
        SetupGuideState.data.value = data;
        await pumpVisual(t, d, home: (_) => const DashboardScreen());
        await settle(t, seconds: 4);
        expect(k('setup-card'), findsOneWidget);
        await _shot(t, '1_home_$tag', d);

        await t.tap(k('setup-all'));
        await settle(t, seconds: 2);
        expect(find.byType(SetupGuideSheet), findsOneWidget);
        // الورقة كاملةً بطولها: الشاشة أطول بقدر الخطوات
        t.view.physicalSize = Size(d.size.width, d.size.width >= 400 ? 1500 : 1700) * d.dpr;
        await t.pump();
        await settle(t, seconds: 1);
        await _shot(t, '2_steps_$tag', d);
        await down(t);
      });
    }
  }
}

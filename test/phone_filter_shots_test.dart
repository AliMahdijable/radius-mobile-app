import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/platform/app_platform.dart';
import 'package:rad_mysvcs/screens/desktop/desktop_shell.dart';
import 'package:rad_mysvcs/screens/main_shell.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';

import 'support/phone_filter_demo.dart';
import 'visual_perm/visual_perm_harness.dart';

/// لقطات فلتر «رقم الهاتف» (١٢ ديسمبر — المالك: «…كلي مقترحك واعطي نماذج صوريه») من الشاشة الحقيقيّة بالوكيل التجريبيّ
/// (test/support/phone_filter_demo.dart): الهاتف بعرض 480 فاتحاً وداكناً و360 بخطٍّ ١٫٢ — القائمة، ورقة «تصفية القائمة» بقسمها، والقائمة
/// مصفّاةً بوسمها؛ والحاسبة 1440×900 داخل غلافها (الشريط الجانبيّ والرأس والجدول) — زرّ رأس عمود «الهاتف»، قائمته، والجدول مصفّى.
/// BEFORE=1 ⇒ لقطات «قبل» وحدها (تعمل على الكود قبل الميزة). المخرجات: VISUAL_OUT.
const _before = bool.fromEnvironment('BEFORE');
const _phones = [
  VisualDevice('480', Size(480, 1040), 2),
  VisualDevice('480_dark', Size(480, 1040), 2, dark: true),
  VisualDevice('360_x1.2', Size(360, 780), 3),
];
const _desks = [
  VisualDevice('desk', Size(1440, 900), 1.5),
  VisualDevice('desk_dark', Size(1440, 900), 1.5, dark: true),
];

Future<void> _shot(WidgetTester t, String name, VisualDevice d) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: d.dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('${visualOutDir()}/phonefilter_${name}_${d.tag}.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
  final ex = t.takeException();
  expect(ex, isNull, reason: 'استثناء في $name ${d.tag}:\n$ex');
}

void main() {
  setUpAll(visualSetUpAll);
  tearDown(pfTearDown);

  for (final d in _phones) {
    testWidgets('الهاتف ${d.tag}', (t) async {
      if (d.tag.contains('x1.2')) {
        t.platformDispatcher.textScaleFactorTestValue = 1.2;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      }
      await t.runAsync(pfSetUp);
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, d, home: (_) => SubscribersScreen(filterCmd: cmd));
      await pfSettle(t);
      await _shot(t, _before ? 'before_list' : 'list', d);
      await t.tap(find.byIcon(Icons.tune_rounded).first);
      await pfSettle(t);
      if (_before) {
        await _shot(t, 'before_sheet', d);
        await t.pumpWidget(const SizedBox());
        await pfSettle(t);
        return;
      }
      await t.ensureVisible(find.text('رقم الهاتف').last);
      await pfSettle(t);
      await _shot(t, 'sheet', d);
      await t.tap(find.byKey(const ValueKey('phone-sheet-none')));
      await t.pump(const Duration(milliseconds: 300));
      await _shot(t, 'sheet_picked', d);
      await t.tap(find.text('تطبيق').last);
      await pfSettle(t);
      expect(find.byKey(const ValueKey('result-filter-tag')), findsOneWidget);
      await _shot(t, 'filtered_none', d);
      // «لديه رقم ثانٍ»
      await t.tap(find.byIcon(Icons.tune_rounded).first);
      await pfSettle(t);
      await t.ensureVisible(find.byKey(const ValueKey('phone-sheet-second')));
      await pfSettle(t);
      await t.tap(find.byKey(const ValueKey('phone-sheet-second')));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('تطبيق').last);
      await pfSettle(t);
      await _shot(t, 'filtered_second', d);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });
  }

  for (final d in _desks) {
    testWidgets('الحاسبة ${d.tag}', (t) async {
      AppPlatform.debugIsDesktop = true;
      addTearDown(() => AppPlatform.debugIsDesktop = null);
      await t.runAsync(pfSetUp);
      await pumpVisual(t, d, home: (_) => const MainShell());
      await pfSettle(t);
      expect(find.byType(DesktopShell), findsOneWidget, reason: 'غلاف الحاسبة');
      await t.tap(find.descendant(of: find.byType(DesktopShell), matching: find.text('المشتركون')).first);
      await pfSettle(t);
      // شعار الشريط الجانبيّ يُفكّ خارج الزمن المزيّف — مهلةٌ حقيقيّة قصيرة قبل أوّل لقطة
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
      await pfSettle(t);
      await _shot(t, _before ? 'before_desk_list' : 'desk_list', d);
      if (_before) {
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 3));
        return;
      }
      await t.tap(find.byKey(const ValueKey('desk-phone-filter')));
      await pfSettle(t);
      await _shot(t, 'desk_menu', d);
      await t.tap(find.text('بلا رقم (4)').last);
      await pfSettle(t);
      await _shot(t, 'desk_filtered', d);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 3));
    });
  }
}

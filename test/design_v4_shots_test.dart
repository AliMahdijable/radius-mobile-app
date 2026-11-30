import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/screens/main_shell.dart';
import 'package:rad_mysvcs/screens/settings_screen.dart';
import 'package:rad_mysvcs/theme/app_look.dart';
import 'package:rad_mysvcs/theme/colors.dart';

import 'support/app_fonts.dart';
import 'visual_perm/visual_perm_harness.dart';

/// لقطات تصميم V4 للمالك (قبل/بعد يوميّاً — ~/release_work/design_v4/PLAN.md). تعمل حين يُعطى VISUAL_OUT وحده:
///   VISUAL_OUT=<مجلّد> flutter test test/design_v4_shots_test.dart
/// اليوم ١ (٣٠ نوفمبر): الإعدادات بصفَّي «نمط التصميم» و«الخطّ»، الورقتان، والرئيسيّة والمشتركون بكلّ خطٍّ من الستّة.
/// اليوم ٢ (٣٠ نوفمبر ليلاً): الأنماط الثلاثة (أساسي · زجاجي · مودرن) × فاتح/داكن — الرئيسيّة والمشتركون و«قوائم أخرى» والإعدادات.
/// الغلاف AppLookScope كما في main.dart (خلفيّة الشفق في «زجاجي»).
void main() {
  final out = Platform.environment['VISUAL_OUT'];
  final skip = out == null || out.isEmpty;

  setUpAll(() async {
    await loadAllAppFonts();
    await visualSetUpAll();
  });

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    AppLookPref.font.value = AppFont.ibmPlex;
    AppLookPref.style.value = AppStyle.classic;
  });

  tearDown(() {
    AppLookPref.font.value = AppFont.ibmPlex;
    AppLookPref.style.value = AppStyle.classic;
    AppColors.setStyle(AppStyle.classic);
  });

  Future<void> drain(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  void shot(String name, Future<void> Function(WidgetTester t, VisualServer server) body) {
    testWidgets('design_v4 · $name', (t) async {
      debugDisableShadows = false;
      final server = await visualSetUp(s1bSasOwner);
      try {
        await body(t, server);
        await drain(t);
      } finally {
        await visualTearDown();
        debugDisableShadows = true;
      }
    }, skip: skip);
  }

  Future<void> openSettings(WidgetTester t, VisualDevice d, {bool wrap = false}) async {
    final nav = GlobalKey<NavigatorState>();
    await pumpVisual(t, d,
        navigatorKey: nav,
        home: (_) => Scaffold(backgroundColor: AppColors.bg),
        wrap: wrap ? (c) => AppLookScope(child: c) : null);
    await settle(t, seconds: 1);
    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
    await settle(t, seconds: 2);
  }

  Future<void> showRow(WidgetTester t, String key) async {
    await t.scrollUntilVisible(find.byKey(ValueKey(key)), 120, scrollable: find.byType(Scrollable).first);
    await settle(t, seconds: 1);
  }

  for (final d in [phone, phoneDark]) {
    shot('settings${d.tag}', (t, server) async {
      await openSettings(t, d);
      await showRow(t, 'settings-display-size');
      await shoot(t, s1bSasOwner, 'day1_settings', d, server);
    });

    shot('font_sheet${d.tag}', (t, server) async {
      await openSettings(t, d);
      await showRow(t, 'settings-font');
      await t.tap(find.byKey(const ValueKey('settings-font')));
      await settle(t, seconds: 1);
      await shoot(t, s1bSasOwner, 'day1_font_sheet', d, server);
    });
  }

  shot('style_sheet', (t, server) async {
    await openSettings(t, phone);
    await showRow(t, 'settings-style');
    await t.tap(find.byKey(const ValueKey('settings-style')));
    await settle(t, seconds: 1);
    await shoot(t, s1bSasOwner, 'day1_style_sheet', phone, server);
  });

  for (final f in AppFont.values) {
    shot('home_${f.name}', (t, server) async {
      AppLookPref.font.value = f;
      await pumpVisual(t, phone, home: (_) => const MainShell());
      await settle(t);
      await shoot(t, s1bSasOwner, 'day1_home_${AppFont.values.indexOf(f) + 1}_${f.name}', phone, server);
    });

    shot('subs_${f.name}', (t, server) async {
      AppLookPref.font.value = f;
      await pumpVisual(t, phone, home: (_) => const MainShell());
      await settle(t, seconds: 2);
      await t.tap(find.text('nav.subscribers'.tr()).last);
      await settle(t, seconds: 3);
      await shoot(t, s1bSasOwner, 'day1_subs_${AppFont.values.indexOf(f) + 1}_${f.name}', phone, server);
    });
  }

  // ── اليوم ٢: الأنماط الثلاثة (النمط يُضبط مباشرةً — «ملوّن» و«عصري» لم يُفتحا للاختيار بعد) ──
  for (final style in AppStyle.values) {
    for (final d in [phone, phoneDark]) {
      final tag = 'day2_${AppStyle.values.indexOf(style) + 1}_${style.name}';
      void look() {
        AppLookPref.style.value = style;
        AppColors.setStyle(style);
      }

      shot('${tag}_home${d.tag}', (t, server) async {
        look();
        await pumpVisual(t, d, home: (_) => const MainShell(), wrap: (c) => AppLookScope(child: c));
        await settle(t);
        await shoot(t, s1bSasOwner, '${tag}_home', d, server);
      });

      shot('${tag}_subs${d.tag}', (t, server) async {
        look();
        await pumpVisual(t, d, home: (_) => const MainShell(), wrap: (c) => AppLookScope(child: c));
        await settle(t, seconds: 2);
        await t.tap(find.text('nav.subscribers'.tr()).last);
        await settle(t, seconds: 3);
        await shoot(t, s1bSasOwner, '${tag}_subs', d, server);
      });

      shot('${tag}_more${d.tag}', (t, server) async {
        look();
        await pumpVisual(t, d, home: (_) => const MainShell(), wrap: (c) => AppLookScope(child: c));
        await settle(t, seconds: 2);
        await t.tap(find.text('nav.more'.tr()).last);
        await settle(t, seconds: 2);
        await shoot(t, s1bSasOwner, '${tag}_more', d, server);
      });

      shot('${tag}_settings${d.tag}', (t, server) async {
        look();
        await openSettings(t, d, wrap: true);
        await showRow(t, 'settings-display-size');
        await shoot(t, s1bSasOwner, '${tag}_settings', d, server);
      });
    }
  }
}

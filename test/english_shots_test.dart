// الترجمة (٣ ديسمبر — المالك: «الترجمه هناك كثير من القوائم والازرار تبقى عربي في وضع الاجنبي»): الشاشات الرئيسيّة بالإنجليزيّ على
// أضيق هاتف (320) وحجم خطّ 1.2 — لقطاتٌ للعين، وأيّ قصٍّ أو فيضٍ يُفشل اللقطة (shoot يرفض أيّ استثناء). يعمل مع VISUAL_OUT وحده.
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/screens/main_shell.dart';
import 'package:rad_mysvcs/screens/reports/reports_hub_screen.dart';
import 'package:rad_mysvcs/screens/settings_screen.dart';
import 'package:rad_mysvcs/theme/app_look.dart';
import 'package:rad_mysvcs/theme/colors.dart';

import 'support/app_fonts.dart';
import 'visual_perm/visual_perm_harness.dart';

const _en320 = VisualDevice('_en320', Size(320, 1800), 3);
const _en430 = VisualDevice('_en430', Size(430, 1800), 3);

void main() {
  final out = Platform.environment['VISUAL_OUT'];
  final skip = out == null || out.isEmpty;

  setUpAll(() async {
    await loadAllAppFonts();
    await visualSetUpAll();
  });
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() => AppLang.code = 'ar');

  Future<void> drain(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  void shot(String name, VisualDevice d, Future<void> Function(WidgetTester t, VisualServer server) body) {
    testWidgets('english · $name${d.tag}', (t) async {
      AppLang.code = 'en';
      t.platformDispatcher.textScaleFactorTestValue = d == _en320 ? 1.2 : 1.0;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final server = await visualSetUp(s1bSasOwner);
      try {
        await body(t, server);
        await drain(t);
      } finally {
        await visualTearDown();
      }
    }, skip: skip);
  }

  Future<void> shell(WidgetTester t, VisualDevice d) async {
    await pumpVisual(t, d, home: (_) => const MainShell(), wrap: (c) => AppLookScope(child: c), startLocale: const Locale('en'));
    await settle(t, seconds: 3);
  }

  Future<void> pushed(WidgetTester t, VisualDevice d, Widget screen) async {
    final nav = GlobalKey<NavigatorState>();
    await pumpVisual(t, d,
        navigatorKey: nav,
        home: (_) => Scaffold(backgroundColor: AppColors.bg),
        wrap: (c) => AppLookScope(child: c),
        startLocale: const Locale('en'));
    await settle(t, seconds: 1);
    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => screen));
    await settle(t, seconds: 3);
  }

  for (final d in [_en320, _en430]) {
    shot('home', d, (t, server) async {
      await shell(t, d);
      await shoot(t, s1bSasOwner, 'en_home', d, server);
    });
    shot('subs', d, (t, server) async {
      await shell(t, d);
      await t.tap(find.text('nav.subscribers'.tr()).last);
      await settle(t, seconds: 3);
      await shoot(t, s1bSasOwner, 'en_subs', d, server);
    });
    shot('more', d, (t, server) async {
      await shell(t, d);
      await t.tap(find.text('nav.more'.tr()).last);
      await settle(t, seconds: 2);
      await shoot(t, s1bSasOwner, 'en_more', d, server);
    });
    shot('settings', d, (t, server) async {
      await pushed(t, d, const SettingsScreen());
      await shoot(t, s1bSasOwner, 'en_settings', d, server);
    });
    shot('reports', d, (t, server) async {
      await pushed(t, d, const ReportsHubScreen());
      await shoot(t, s1bSasOwner, 'en_reports', d, server);
    });
  }
}

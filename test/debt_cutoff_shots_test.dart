import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/debt_cutoff_api.dart';
import 'package:rad_mysvcs/screens/reports/debt_cutoff_screen.dart';
import 'package:rad_mysvcs/screens/reports/reports_hub_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'debt_cutoff/dc_server.dart';
import 'visual_perm/visual_perm_harness.dart';

/// «إيقاف المدينين» بالتطبيق — لقطاتٌ للمراجعة (٢٩ نوفمبر): المستحقّون، «الكلّ»، الموقوفون، الإعدادات، أيّامٌ معيّنة، بعد «أطفئ
/// الميزة»، وكرت «التقارير» — بعرض شاشة المالك (٤٨٠) فاتحاً، وأضيق هاتف (٣٢٠) داكناً. ردود **الخادم الحقيقيّ**
/// (debt_cutoff/server_contract_debt_cutoff.json) بأوقاتٍ مزاحة ٢٠ يوماً («يوم 10» = اليوم). كلّ لقطةٍ بطول محتواها ([_fit]) إلّا
/// والورقة مفتوحة. المخرجات: VISUAL_OUT (أو build/visual_perm المُتجاهَل بgit).
const _wide = VisualDevice('480', Size(480, 1040), 3);
const _narrowDark = VisualDevice('320_dark', Size(320, 693), 3, dark: true);

Future<void> _shot(WidgetTester t, String name, VisualDevice d) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: d.dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('${visualOutDir()}/debt_cutoff_${name}_${d.tag}.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
  final ex = t.takeException();
  expect(ex, isNull, reason: 'استثناء في $name ${d.tag}:\n$ex');
}

/// طول الشاشة = طول محتوى الصفحة (ولا أقصر من الهاتف) — كلقطات «تقارير الأرصدة».
Future<void> _fit(WidgetTester t, VisualDevice d) async {
  Future<void> resize(double h) async {
    t.view.physicalSize = Size(d.size.width, h) * d.dpr;
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
  }

  final lists = find.byType(Viewport);
  if (lists.evaluate().isEmpty) return resize(d.size.height);
  await resize(6000);
  final viewport = t.renderObject<RenderViewport>(lists.last);
  var content = 0.0;
  for (var s = viewport.firstChild; s != null; s = viewport.childAfter(s)) {
    content += s.geometry?.scrollExtent ?? 0;
  }
  final top = viewport.localToGlobal(Offset.zero).dy;
  final below = 6000 - (top + viewport.size.height);
  await resize(math.max(d.size.height, (top + content + below).ceilToDouble()));
}

void main() {
  setUpAll(visualSetUpAll);
  final c = jsonDecode(File('test/debt_cutoff/server_contract_debt_cutoff.json').readAsStringSync()) as Map<String, dynamic>;

  Future<DcFakeServer> up({String listKey = 'list_day10'}) async {
    await visualSetUp(s1bSasOwner);
    final server = DcFakeServer(c, shiftDays: 20)..listKey = listKey;
    ApiClient.dio.httpClientAdapter = server;
    PermissionsService.debugSet(isEmployee: false);
    DebtCutoffState.reset();
    return server;
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 5));
    await visualTearDown();
  }

  Finder k(String key) => find.byKey(ValueKey(key));
  Future<void> tap(WidgetTester t, Finder f) async {
    // ١٠ ديسمبر: «شلون تشتغل» و«مواعيد الإيقاف» أطالا رأس الصفحة — على ٣٢٠ يقع المرشّح خارج ما بُني من القائمة بعد ⇒ تمريرٌ حتى يُبنى
    if (f.evaluate().isEmpty) await t.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).first);
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settle(t, seconds: 2);
  }

  /// الجسم بظلاله الحقيقيّة (الاختبار يرسمها حلقةً سوداء)، وتُعاد قبل فحص ثوابت الإطار.
  void shots(String name, Future<void> Function(WidgetTester t) body) {
    testWidgets(name, (t) async {
      debugDisableShadows = false;
      try {
        await body(t);
        await down(t);
      } finally {
        debugDisableShadows = true;
      }
    });
  }

  for (final d in [_wide, _narrowDark]) {
    shots('المستحقّون و«الكلّ» ${d.tag}', (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => const DebtCutoffScreen());
      await settle(t, seconds: 2);
      await _fit(t, d);
      await _shot(t, '01_due', d);
      await tap(t, k('dc-filter-all'));
      await _fit(t, d);
      await _shot(t, '02_all', d);
    });

    shots('الموقوفون ${d.tag}', (t) async {
      await up(listKey: 'list_after_disable');
      await pumpVisual(t, d, home: (_) => const DebtCutoffScreen());
      await settle(t, seconds: 2);
      await tap(t, k('dc-filter-disabled'));
      await _fit(t, d);
      await _shot(t, '03_disabled', d);
    });

    shots('الإعدادات وأيّامٌ معيّنة ${d.tag}', (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => const DebtCutoffScreen());
      await settle(t, seconds: 2);
      await tap(t, k('dc-settings-open'));
      await settle(t, seconds: 2);
      // بالخطّ الحقيقيّ (خطّ الاختبار العاديّ أعرض): الخيارات الخمسة بسطرٍ واحد حتى على ٣٢٠ — لا «شهر» وحده بسطر (كالموقع)
      for (final c in const ['activation', 'sale', 'manual']) {
        final tops = {for (final x in const [0, 3, 7, 14, 30]) t.getTopLeft(k('dc-day-$c-$x')).dy.round()};
        expect(tops.length, 1, reason: '$c @${d.tag}: الخيارات بسطرٍ واحد');
      }
      await _shot(t, '04_settings', d);
      await t.enterText(k('dc-days-activation'), '10');
      await settle(t, seconds: 1);
      await t.enterText(k('dc-days-sale'), '١٥');
      await settle(t, seconds: 1);
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(t, seconds: 1);
      await _shot(t, '05_custom_days', d);
      await t.ensureVisible(k('dc-preview'));
      await settle(t, seconds: 1);
      await _shot(t, '06_preview', d);
    });

    // قناة رسالة التحذير (٢٩ نوفمبر): البلاطات الأربع بصفٍّ واحد بالخطّ الحقيقيّ حتى على ٣٢٠ — المحفوظ (تلغرام + التطبيق) ثمّ «تلقائي»
    shots('قناة رسالة التحذير ${d.tag}', (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => const DebtCutoffScreen());
      await settle(t, seconds: 2);
      await tap(t, k('dc-settings-open'));
      await settle(t, seconds: 2);
      await t.ensureVisible(k('dc-channels'));
      await settle(t, seconds: 1);
      final tops = {for (final x in const ['auto', 'whatsapp', 'telegram', 'app']) t.getTopLeft(k('channel-$x')).dy.round()};
      expect(tops.length, 1, reason: '@${d.tag}: البلاطات الأربع بصفٍّ واحد');
      await _shot(t, '09_channels', d);
      await tap(t, k('channel-auto'));
      await settle(t, seconds: 1);
      await _shot(t, '10_channels_auto', d);
    });

    shots('بعد «أطفئ الميزة» ${d.tag}', (t) async {
      await up(listKey: 'list_off');
      await pumpVisual(t, d, home: (_) => const DebtCutoffScreen());
      await settle(t, seconds: 2);
      await _fit(t, d);
      await _shot(t, '07_off_held', d);
    });

    shots('كرت «التقارير» ${d.tag}', (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => const ReportsHubScreen());
      await settle(t, seconds: 2);
      expect(k('report-debt-cutoff'), findsOneWidget);
      await _fit(t, d);
      await _shot(t, '08_hub', d);
    });
  }
}

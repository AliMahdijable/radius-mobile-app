import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/debt_cutoff_api.dart';
import 'package:rad_mysvcs/screens/reports/debt_cutoff_rules_screen.dart';
import 'package:rad_mysvcs/screens/reports/debt_cutoff_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'debt_cutoff/dc_server.dart';
import 'visual_perm/visual_perm_harness.dart';

/// «الإيقاف المجدول» بالتطبيق — لقطاتٌ للمراجعة (٥ ديسمبر): بطاقة الصفحة وشارة القاعدة على السطر، شاشة القواعد بسجلّها، ورقة قاعدةٍ
/// جديدة بمعاينتها، تعديل قاعدةٍ أسبوعيّة بتحذير، تواريخ الشهر، ومن–إلى — بعرض شاشة المالك (٤٨٠) فاتحاً، وأضيق هاتف (٣٢٠) داكناً.
/// ردود **الخادم الحقيقيّ** (debt_cutoff/server_contract_debt_cutoff_rules.json). المخرجات: VISUAL_OUT (أو build/visual_perm).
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
  final f = File('${visualOutDir()}/debt_cutoff_rules_${name}_${d.tag}.png');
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
  final rc = jsonDecode(File('test/debt_cutoff/server_contract_debt_cutoff_rules.json').readAsStringSync()) as Map<String, dynamic>;
  final merged = {...c, 'list_rule_due': rc['list_rule_due'], 'list_rule_all': rc['list_rule_all']};

  Future<DcFakeServer> up({String listKey = 'list_rule_due', String rulesKey = 'rules_full'}) async {
    await visualSetUp(s1bSasOwner);
    final server = DcFakeServer(merged, rules: rc)
      ..listKey = listKey
      ..rulesKey = rulesKey;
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
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settle(t, seconds: 2);
  }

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
    shots('الصفحة بالبطاقة والشارة ${d.tag}', (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => const DebtCutoffScreen());
      await settle(t, seconds: 2);
      await _fit(t, d);
      await _shot(t, '01_page', d);
    });

    shots('شاشة القواعد بالسجلّ ${d.tag}', (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => const DebtCutoffRulesScreen(canManage: true, masterEnabled: true));
      await settle(t, seconds: 2);
      await tap(t, k('dcr-log-2'));
      await _fit(t, d);
      await _shot(t, '02_rules', d);
    });

    shots('بلا قواعد، والموظّف بلا صلاحيّة ${d.tag}', (t) async {
      await up(rulesKey: 'rules_empty');
      await pumpVisual(t, d, home: (_) => const DebtCutoffRulesScreen(canManage: false, masterEnabled: false));
      await settle(t, seconds: 2);
      await _fit(t, d);
      await _shot(t, '03_empty_locked', d);
    });

    shots('قاعدة جديدة بمعاينتها ${d.tag}', (t) async {
      await up(rulesKey: 'rules_empty');
      await pumpVisual(t, d, home: (_) => const DebtCutoffRulesScreen(canManage: true, masterEnabled: true));
      await settle(t, seconds: 2);
      await tap(t, k('dcr-add'));
      await _shot(t, '04_new_top', d);
      await tap(t, k('dcr-cat-activation'));
      await t.enterText(k('dcr-min'), '30000');
      await settle(t, seconds: 2);
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(t, seconds: 1);
      await t.ensureVisible(k('dcr-age-30'));
      await settle(t, seconds: 1);
      await _shot(t, '05_new_who', d);
      await t.ensureVisible(k('dcr-preview'));
      await settle(t, seconds: 1);
      await _shot(t, '06_new_preview', d);
    });

    shots('تعديل قاعدةٍ أسبوعيّة، وتواريخ الشهر، ومن–إلى ${d.tag}', (t) async {
      final s = await up();
      await pumpVisual(t, d, home: (_) => const DebtCutoffRulesScreen(canManage: true, masterEnabled: true));
      await settle(t, seconds: 2);
      await tap(t, k('dcr-edit-2'));
      await _shot(t, '07_edit_week', d);
      await tap(t, k('dcr-kind-monthdays'));
      await tap(t, k('dcr-date-15'));
      await tap(t, k('dcr-date-31'));
      await _shot(t, '08_monthdays', d);
      s.rulePreviewKey = 'preview_time_problem';
      await tap(t, k('dcr-kind-range'));
      await t.ensureVisible(k('dcr-preview'));
      await settle(t, seconds: 1);
      await _shot(t, '09_range_time_problem', d);
    });
  }
}

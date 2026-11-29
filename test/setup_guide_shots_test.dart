import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/setup_guide_api.dart';
import 'package:rad_mysvcs/screens/dashboard/dashboard_screen.dart';
import 'package:rad_mysvcs/screens/settings_screen.dart';
import 'package:rad_mysvcs/screens/setup/section_help.dart';
import 'package:rad_mysvcs/screens/setup/setup_guide.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «جهّز حسابك» و«شرح الأقسام» — نماذج للموافقة (٢٩ نوفمبر): الشاشات الحقيقيّة (خادم الفحص الوهميّ للمدير) بعرض شاشة المالك (٤٨٠)
/// فاتحاً، وأضيق هاتف (٣٢٠) داكناً. المخرجات: VISUAL_OUT.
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

/// خادم الرئيسيّة الوهميّ + «جهّز حسابك» بحال النموذج (والإخفاء/الإظهار يُحفظان فيه).
class _GuideStub implements HttpClientAdapter {
  _GuideStub(this.inner, this.data);
  final HttpClientAdapter inner;
  final SetupGuideData? data;
  bool hidden = false;

  Map<String, Object?> _reply() => {
        'success': true,
        'data': data == null
            ? {'enabled': false}
            : {
                'enabled': true,
                'hidden': hidden,
                'steps': [
                  for (final s in data!.steps)
                    {'id': s.id.name, 'done': s.state == SetupStepState.done, 'skipped': s.state == SetupStepState.skipped, 'detail': s.detail},
                ],
              },
      };

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (o.path == SetupGuideApi.path) {
      if (o.method.toUpperCase() == 'PUT' && o.data is Map && (o.data as Map).containsKey('hidden')) hidden = (o.data as Map)['hidden'] == true;
      return ResponseBody.fromString(jsonEncode(_reply()), 200, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

Future<void> _shot(WidgetTester t, String name, VisualDevice d) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: d.dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('${visualOutDir()}/$name.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
  final ex = t.takeException();
  expect(ex, isNull, reason: 'استثناء في $name:\n$ex');
}

Future<void> _tall(WidgetTester t, VisualDevice d, double h) async {
  t.view.physicalSize = Size(d.size.width, h) * d.dpr;
  await t.pump();
  await settle(t, seconds: 1);
}

void main() {
  setUpAll(visualSetUpAll);

  Future<void> up({SetupGuideData? data, bool help = true, bool hidden = false}) async {
    final vs = await visualSetUp(s1bSasOwner);
    SetupGuideState.reset();
    SectionHelpState.reset();
    ApiClient.dio.httpClientAdapter = _GuideStub(vs, data)..hidden = hidden;
    SetupGuideState.data.value = data;
    SetupGuideState.hidden.value = hidden;
    SectionHelpState.enabled.value = help;
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 4));
    await visualTearDown();
    SetupGuideState.reset();
    SectionHelpState.reset();
  }

  Finder k(String key) => find.byKey(ValueKey(key));

  // ── ١) «جهّز حسابك» ──
  for (final d in [_wide, _narrowDark]) {
    for (final (tag, data) in [('mid', _mid), ('new', _fresh)]) {
      testWidgets('جهّز حسابك: الرئيسيّة والورقة — $tag ${d.tag}', (t) async {
        await up(data: data);
        await pumpVisual(t, d, home: (_) => const DashboardScreen());
        await settle(t, seconds: 4);
        expect(k('setup-card'), findsOneWidget);
        await _shot(t, 'A_${tag}_1_home_${d.tag}', d);
        await t.tap(k('setup-all'));
        await settle(t, seconds: 2);
        expect(find.byType(SetupGuideSheet), findsOneWidget);
        await _tall(t, d, d.size.width >= 400 ? 1500 : 1700);
        await _shot(t, 'A_${tag}_2_steps_${d.tag}', d);
        await down(t);
      });
    }
  }

  testWidgets('جهّز حسابك: أخفاه بالغلط ⇒ «تراجع»', (t) async {
    await up(data: _mid);
    await pumpVisual(t, _wide, home: (_) => const DashboardScreen());
    await settle(t, seconds: 4);
    await t.tap(k('setup-all'));
    await settle(t, seconds: 2);
    await t.ensureVisible(k('setup-hide'));
    await t.pump();
    await t.tap(k('setup-hide'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 900));
    expect(SetupGuideState.hidden.value, isTrue);
    expect(k('setup-card'), findsNothing);
    expect(find.text('تراجع'), findsOneWidget);
    await _shot(t, 'A_hide_1_undo_480', _wide);
    await t.tap(find.text('تراجع'));
    await settle(t, seconds: 2);
    expect(k('setup-card'), findsOneWidget, reason: '«تراجع» يرجعه');
    await down(t);
  });

  testWidgets('جهّز حسابك: من الإعدادات (أخفاه) ⇒ «جهّز حسابك وشرح الأقسام»', (t) async {
    await up(data: _mid, hidden: true);
    await pumpVisual(t, _wide, home: (_) => const SettingsScreen());
    await settle(t, seconds: 3);
    expect(k('settings-help-center'), findsOneWidget);
    await _shot(t, 'A_hide_2_settings_480', _wide);
    await t.tap(k('settings-help-center'));
    await settle(t, seconds: 2);
    expect(find.byType(HelpCenterSheet), findsOneWidget);
    await _tall(t, _wide, 1500);
    await _shot(t, 'A_hide_3_help_center_480', _wide);
    await down(t);
  });

  // ── ٢) «شرح الأقسام» ──
  testWidgets('شرح الأقسام: علامة «؟» جنب اسم القسم (ونقطة «جديد»)', (t) async {
    await up(data: _mid);
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await pumpVisual(t, _wide, home: (_) => SubscribersScreen(filterCmd: cmd));
    await settle(t, seconds: 4);
    expect(k('help-subscribers'), findsWidgets);
    await _shot(t, 'B_0_mark_subscribers_480', _wide);
    await t.tap(k('help-subscribers').first);
    await settle(t, seconds: 2);
    expect(find.byType(SectionHelpSheet), findsOneWidget);
    await down(t);
  });

  for (final d in [_wide, _narrowDark]) {
    for (final s in HelpSection.values) {
      testWidgets('شرح الأقسام: ${s.name} ${d.tag}', (t) async {
        await up(data: _mid);
        await pumpVisual(t, d, home: (_) => const DashboardScreen());
        await settle(t, seconds: 3);
        await _tall(t, d, d.size.width >= 400 ? 1650 : 2000);
        final ctx = t.element(find.byType(DashboardScreen));
        unawaitedOpen(ctx, s);
        await settle(t, seconds: 2);
        expect(find.byType(SectionHelpSheet), findsOneWidget);
        await _shot(t, 'B_${s.index + 1}_${s.name}_${d.tag}', d);
        await down(t);
      });
    }
  }
}

void unawaitedOpen(BuildContext ctx, HelpSection s) {
  showSectionHelpSheet(ctx, s);
}

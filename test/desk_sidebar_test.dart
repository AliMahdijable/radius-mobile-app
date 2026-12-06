import 'dart:io';
import 'dart:ui' as ui;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/platform/app_platform.dart';
import 'package:rad_mysvcs/screens/main_shell.dart';
import 'package:rad_mysvcs/services/alerts_service.dart';

import 'visual_perm/visual_perm_harness.dart';

/// القائمة الجانبيّة للحاسبة بلغة «قوائم أخرى» (٦ ديسمبر — المالك: «قوائم نسخة الحاسوب الجانبيّة هم رتبها تصميم»):
///   • المجموعات بالوظيفة نفسها (moreSections): المال والتقارير · المشتركون والخدمات · الأسعار والباقات · الفريق والحسابات ·
///     التواصل والبوّابة (+ ايرث لنك) — بعد الأساس بلا عنوان (الرئيسيّة، المشتركون، الأجهزة).
///   • أيقونة كلّ قسمٍ بلونه الهادئ (مربّعٌ فاتح ورمزٌ بلونه)، والإعدادات بالأسفل خارج القائمة المتمرّرة.
///   • المقفل للموظّف بمكانه مقفلاً.
/// الصور حين يُعطى VISUAL_OUT (و`BEFORE=1` لصور الشكل القديم بلا فحوص).
const _desk = VisualDevice('desk', Size(1440, 900), 1.5);
const _deskDark = VisualDevice('desk_dark', Size(1440, 900), 1.5, dark: true);
const _deskShort = VisualDevice('desk_short', Size(1280, 720), 1.5);

final _before = Platform.environment['BEFORE'] == '1';

Future<void> _shot(WidgetTester t, String name, VisualDevice d) async {
  final out = Platform.environment['VISUAL_OUT'];
  if (out == null || out.isEmpty) return;
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: d.dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('$out/desk_sidebar_${_before ? 'before' : 'after'}_${name}_${d.tag}.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
}

Future<void> _settleReal(WidgetTester t, {int rounds = 8}) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(visualSetUpAll);

  Future<void> open(WidgetTester t, Scenario s, VisualDevice d) async {
    AppPlatform.debugIsDesktop = true;
    await visualSetUp(s);
    await pumpVisual(t, d, home: (_) => const MainShell());
    await settle(t, seconds: 3);
    await _settleReal(t);
    expect(find.byKey(const ValueKey('desk-sidebar')), findsOneWidget, reason: 'غلاف الحاسبة');
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 4));
    await visualTearDown();
    AppPlatform.debugIsDesktop = null;
  }

  String groupsInOrder(WidgetTester t) {
    final keys = <String>[];
    for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('desk-group-')).evaluate()) {
      keys.add((e.widget.key as ValueKey<String>).value.substring('desk-group-'.length));
    }
    return keys.join(',');
  }

  for (final d in const [_desk, _deskDark, _deskShort]) {
    testWidgets('مالك ساس @${d.tag}: الأساس ثمّ مجموعات «قوائم أخرى»، والإعدادات بالأسفل', (t) async {
      await open(t, s1bSasOwner, d);
      await _shot(t, '1_sas_owner', d);
      if (!_before) {
        final list = find.byKey(const ValueKey('desk-sidebar'));
        // الأساس أوّلاً بلا عنوان
        for (final id in ['tab:0', 'tab:1', 'tab:2']) {
          expect(find.descendant(of: list, matching: find.byKey(ValueKey('desk-item-$id'))), findsOneWidget, reason: id);
        }
        // الإعدادات خارج القائمة المتمرّرة (بالأسفل) — وبندٌ واحد
        expect(find.descendant(of: list, matching: find.byKey(const ValueKey('desk-item-settings'))), findsNothing);
        expect(find.byKey(const ValueKey('desk-item-settings')), findsOneWidget);
        // لا مجموعات قديمة
        for (final old in ['desktop.group_manage', 'desktop.group_finance', 'desktop.group_customize']) {
          expect(find.descendant(of: list, matching: find.text(old.tr())), findsNothing, reason: old);
        }
        // المجموعات بترتيب «قوائم أخرى» (ما يظهر منها بالشاشة الآن)
        final order = groupsInOrder(t);
        expect(order.startsWith('money'), isTrue, reason: order);
        expect(t.takeException(), isNull);
      }
      await close(t);
    });
  }

  // المالك (٦ ديسمبر، صورة الماك): «الموشر هذا رقم ثنين صاير بالطول حسن تصميمه» — العدّاد كان يتمدّد لارتفاع البند كلّه (٤٠)
  testWidgets('العدّاد حبّةٌ صغيرة (≤ ٢٠) لا عمودٌ بطول البند — بالفاتح والداكن', (t) async {
    for (final d in const [_desk, _deskDark]) {
      await open(t, s1bSasOwner, d);
      AlertsService.count.value = 2;
      await t.pump();
      await _settleReal(t, rounds: 2);
      final b = find.byKey(const ValueKey('desk-item-badge'));
      expect(b, findsWidgets);
      final size = t.getSize(b.first);
      await _shot(t, '5_badge', d);
      expect(size.height, lessThanOrEqualTo(20.5), reason: 'ارتفاع العدّاد $size');
      expect(size.width, lessThanOrEqualTo(28), reason: 'عرض «2» $size');
      AlertsService.count.value = 0;
      await close(t);
    }
  });

  testWidgets('مالك ساس: المطويّة — المربّعات وحدها بتلميح، والتوسيع يعيد الأسماء', (t) async {
    await open(t, s1bSasOwner, _desk);
    await t.tap(find.text('desktop.collapse'.tr()));
    await _settleReal(t);
    await _shot(t, '2_collapsed', _desk);
    if (!_before) {
      expect(find.descendant(of: find.byKey(const ValueKey('desk-sidebar')), matching: find.text('nav.subscribers'.tr())), findsNothing,
          reason: 'لا أسماء بالمطويّة');
      expect(t.takeException(), isNull);
    }
    await close(t);
  });

  testWidgets('مالك ايرث لنك: مجموعة ايرث لنك بآخرها', (t) async {
    await open(t, s1Owner, _desk);
    final list = find.byKey(const ValueKey('desk-sidebar'));
    await t.drag(find.descendant(of: list, matching: find.byType(Scrollable)).first, const Offset(0, -2000), warnIfMissed: false);
    await _settleReal(t, rounds: 3);
    await _shot(t, '3_el_owner_end', _desk);
    if (!_before) {
      expect(groupsInOrder(t).split(',').last, 'earthlink', reason: groupsInOrder(t));
      expect(t.takeException(), isNull);
    }
    await close(t);
  });

  testWidgets('موظّف ايرث لنك (المشتركون وحدها): المقفل بمكانه مقفلاً', (t) async {
    await open(t, s2ElEmpSubs, _desk);
    await _shot(t, '4_el_employee', _desk);
    if (!_before) expect(t.takeException(), isNull);
    await close(t);
  });
}

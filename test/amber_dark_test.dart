import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/managers_api.dart';
import 'package:rad_mysvcs/api/whatsapp_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/managers/sheets/balance_op_sheet.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_groups_view.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:rad_mysvcs/services/manager_money.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/theme/app_look.dart';
import 'package:rad_mysvcs/theme/colors.dart';

import 'sim_el/sim_harness.dart';
import 'support/amber_scan.dart';

/// الأصفر يُقرأ بالوضع الداكن (٢٦ ديسمبر). المالك رأى بصورة «يستجيب» أنّ «54%» بصفّ السكتر باهت: نغمة التحذير كانت وحدها بين
/// النغمات تكتب بلون **التعبئة** الثابت (#97650B — ‏3.1:1 على الكرت الداكن). صار الرقم والأيقونة بـ`warning`، وما فوقه نصّ أبيض
/// (`AppTone.solid`) بقي بلونه حرفاً، والوضع الفاتح لا يتغيّر فيه شيء.
double _contrast(Color a, Color b) {
  double lum(Color c) {
    double ch(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
  }

  final la = lum(a), lb = lum(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

const _lightAmber = Color(0xFF97650B);

void _style(AppStyle s) {
  AppColors.setStyle(s);
  AppLookPref.style.value = s;
  addTearDown(() {
    AppColors.setStyle(AppStyle.classic);
    AppLookPref.style.value = AppStyle.classic;
  });
}

NetworkDevice _sector(int id) => NetworkDevice(
      id: id,
      adminId: '1',
      name: 'سكتر $id',
      type: 'sector',
      brand: 'ubnt',
      ip: '10.0.0.$id',
      port: 80,
      lastStatus: 'online',
      lastResponseMs: 9,
      hasCredentials: true,
      createdAt: DateTime.utc(2026, 9, 1),
    );

/// لون جزءٍ من نصٍّ مرسوم («54%» داخل «−72 · 54%»).
Color _inkOf(WidgetTester t, String part) {
  Color? found;
  for (final e in find.byType(RichText).evaluate()) {
    (e.renderObject! as RenderParagraph).text.visitChildren((sp) {
      if (sp is TextSpan && sp.text?.replaceAll(RegExp('[\u2066-\u2069]'), '') == part) found = sp.style?.color;
      return true;
    });
  }
  return found ?? (throw TestFailure('لا «$part» على الشاشة'));
}

void main() {
  setUpAll(simSetUpAll);

  group('صفّ السكتر بقائمة الأجهزة — «−72 · 54%»', () {
    tearDown(() => DeviceStatsCache.instance.clear());

    Future<void> pumpRow(WidgetTester t, {required bool dark}) async {
      // إشارةٌ ومعدّلٌ بدرجة «متوسّط» كلاهما ⇒ أصفران
      DeviceStatsCache.instance.putVitals(
          1,
          const [],
          const DeviceDetail(
            peers: [PeerLink(name: 'c0', signal: -72, txSignal: -72)],
            glance: DeviceGlance(peersKnown: true, isAp: true, sectorCcq: 54),
          ));
      await pumpSim(t, SimVariant(390, dark: dark),
          settle: false, home: (_) => Scaffold(body: DeviceRowTile(device: _sector(1), regionName: 'برج الشهداء', onTap: () {})));
      await t.pump(const Duration(milliseconds: 300));
    }

    for (final style in AppStyle.values) {
      testWidgets('${style.name}: الرقمان يُقرآن ليلاً، ولا أصفر باهت بالصفّ', (t) async {
        _style(style);
        await pumpRow(t, dark: true);
        expect(t.takeException(), isNull);
        final card = Color.alphaBlend(AppColors.card, AppColors.bgSolid);
        for (final n in ['−72', '54%']) {
          expect(_contrast(_inkOf(t, n), card), greaterThanOrEqualTo(4.5), reason: '«$n» على الكرت الداكن');
        }
        expect(dimAmberInk(t), isEmpty);
      });
    }

    testWidgets('نهاراً: اللون نفسه الذي كان حرفاً', (t) async {
      await pumpRow(t, dark: false);
      expect([_inkOf(t, '−72'), _inkOf(t, '54%')], [_lightAmber, _lightAmber]);
    });
  });

  group('الزرّ الأصفر يبقى بتعبئته — والأبيض فوقه يُقرأ', () {
    // الزرّ Material بلون الشيت؛ والنصّ فوقه أبيض
    Color footerFill(WidgetTester t) => t
        .widgetList<Material>(find.descendant(of: find.byType(SheetFooterBar), matching: find.byType(Material)))
        .map((m) => m.color)
        .whereType<Color>()
        .firstWhere((c) => c == AppColors.warning || c == AppColors.warningFill, orElse: () => fail('لا زرّ أصفر'));

    for (final style in AppStyle.values) {
      testWidgets('${style.name}: نافذة التأكيد (showConfirmSheet) ليلاً — الزرّ كما كان وأيقونة الرأس تفتح', (t) async {
        _style(style);
        await pumpSim(t, const SimVariant(390, dark: true),
            home: (ctx) => simLauncher((c) => showConfirmSheet(c,
                title: 'مصروف متكرّر', message: 'يُسجَّل كلّ شهر.', confirmLabel: 'نعم', tone: AppTone.warning, icon: Icons.repeat_rounded)));
        await simOpen(t);
        await t.pumpAndSettle();
        expect(footerFill(t), _lightAmber);
        expect(_contrast(AppColors.onBrand, footerFill(t)), greaterThanOrEqualTo(4.5));
        final icon = t.widget<Icon>(find.byIcon(Icons.repeat_rounded));
        expect(_contrast(icon.color!, Color.alphaBlend(AppColors.warningSoftBg, AppColors.surfaceSheet)), greaterThanOrEqualTo(4.5));
        expect([dimAmberInk(t), whiteOnLightAmber(t)], [isEmpty, isEmpty]);
      });
    }

    testWidgets('«سحب» من مديرٍ فرعيّ ليلاً: الزرّ كما كان، والأيقونة والرقم يُقرآن', (t) async {
      final s = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@popq'});
      WhatsAppApi.clearCaches();
      PermissionsService.debugSet(isEmployee: false);
      addTearDown(() {
        PermissionsService.debugReset();
        ManagerMoneyState.reset();
      });
      s.reply('GET', '/api/v2/manager-topup-fees/config', 200, {'success': true, 'enabled': false});
      s.reply('GET', '/api/admin/manager-debts/summary', 200, {'success': true, 'perDebtor': []});
      s.reply('GET', '/api/whatsapp/templates/2', 200, {'success': true, 'templates': []});
      const m = Manager(id: 41, username: 'mgr.north', mobile: '07700000001', balance: 400000);
      await pumpSim(t, const SimVariant(390, dark: true),
          home: (ctx) => simLauncher((c) => showBalanceOpSheet(c, m, preselected: BalanceOpKind.withdraw)));
      await simOpen(t);
      await t.pumpAndSettle();
      expect(t.widget<SheetFooterBar>(find.byType(SheetFooterBar)).color, _lightAmber);
      expect([dimAmberInk(t), whiteOnLightAmber(t)], [isEmpty, isEmpty]);
    });
  });
}

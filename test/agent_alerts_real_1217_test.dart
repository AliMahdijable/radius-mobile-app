import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/agent_alerts_api.dart';
import 'package:rad_mysvcs/api/agent_alerts_mt_api.dart';
import 'package:rad_mysvcs/screens/network_devices/agent_alerts_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/mt_watch_card.dart';

import 'sim_el/sim_harness.dart';

/// «تنبيهات أجهزتي» بردود الخادم الحقيقيّة (١٧ ديسمبر): الملفّ test/fixtures/agent_alerts_1217_real.json = ردود server.js من طقم
/// 1218alerts بالمحاكاة الكاملة (قاعدةٌ مؤقّتة بمخطّط الإنتاج، وكيلٌ بأجهزةٍ وهميّة: راوتر وسويج «مهمّان» افتراضاً، و«سكتر الكاميرات»
/// بلا تنبيه، وهاتفا المدير + موظّفٌ بمفتاح الإشعار ⇒ ٣ هواتف، ودرجة «حسّاس» محفوظة) — لا ردود مكتوبةٌ باليد. يحمي العقد بين
/// التطبيق والخادم: اسمٌ تغيّر بأحدهما يكسر هذا لا الوكيل.
Map<String, dynamic> _real() =>
    jsonDecode(File('test/fixtures/agent_alerts_1217_real.json').readAsStringSync()) as Map<String, dynamic>;

void main() {
  test('العقد: الحال (watch وphones) والأجهزة بأهمّيّتها والدرجات والسجلّ — كما يردّها الخادم الحقيقيّ', () {
    final r = _real();
    final st = AgentAlertsStatus.fromJson(Map<String, dynamic>.from((r['status'] as Map)['data'] as Map));
    expect(st.available, true);
    expect(st.watchMode, 'app');
    expect(st.watchOk, isA<bool>());
    expect(st.phones, 3, reason: 'هاتفا المدير + الموظّف بمفتاح الإشعار');
    final items = ((r['devices'] as Map)['data'] as Map)['items'] as List;
    final lv = {for (final d in items.map(AgentAlertDeviceLevel.fromJson).whereType<AgentAlertDeviceLevel>()) d.id: d};
    expect(lv[9001]!.level, 'important');
    expect(lv[9001]!.levelSet, false);
    expect(lv[9002]!.level, 'important');
    expect(lv[9003]!.level, 'normal');
    expect(lv[9006]!.level, 'mute');
    expect(lv[9006]!.levelSet, true);
    expect(lv[9006]!.levelDefault, 'normal');
    expect(lv.values.map((d) => d.state).toSet().difference({'up', 'down', 'stale', 'never'}), isEmpty);
    final v = AgentVitalsStatus.fromJson(Map<String, dynamic>.from((r['vitals'] as Map)['data'] as Map));
    expect(v.preset, 'sensitive');
    expect(v.presets.keys.toSet(), {'quiet', 'medium', 'sensitive'});
    expect(v.presets['medium']!.cpuMax, 90);
    expect(v.settings.ccqMin, 70);
    final log = ((r['log'] as Map)['data'] as Map)['items'] as List;
    final ev = log.map(AgentAlertEvent.fromJson).whereType<AgentAlertEvent>().toList();
    expect(ev.map((e) => e.push).toSet().containsAll({'sent', 'off'}), true);
    expect(ev.any((e) => e.title == '🟢 رجع «سكتر الشمال»' && e.push == 'off'), true, reason: 'رجوعٌ مجمَّع بلا إشعار');
  });

  group('الشاشة بالردود الحقيقيّة', () {
    late SimServer server;
    setUpAll(simSetUpAll);
    setUp(() async {
      AgentAlertsApi.forget();
      AgentAlertsScreen.phoneNotificationsOn = () async => true;
      MtWatchCard.loadStatus = () async => MtStatus.fromJson({'available': false});
      server = await simSetUp(secure: {'auth.admin_id': '2251', 'auth.admin_username': 'admin@sim'});
      final r = _real();
      server.reply('GET', '/api/v2/agent-alerts/status', 200, r['status']);
      server.reply('GET', '/api/v2/agent-alerts/devices', 200, r['devices']);
      server.reply('GET', '/api/v2/agent-alerts/log', 200, r['log']);
      server.reply('GET', '/api/v2/agent-alerts/vitals', 200, r['vitals']);
    });

    for (final v in [const SimVariant(390, dark: false), const SimVariant(320, dark: true)]) {
      testWidgets('التبويبات الثلاثة بلا فيضٍ ولا خطأ، والأهمّيّة والدرجة كما حفظها الخادم @${v.tag}', (t) async {
        await pumpSim(t, v, home: (_) => const AgentAlertsScreen());
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.byKey(const ValueKey('aa-watch-line')), findsOneWidget);
        expect(find.byKey(const ValueKey('aa-no-phone')), findsNothing, reason: '٣ هواتف تستلم');
        await t.tap(find.byKey(const ValueKey('aa-tab-1')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('بلا إشعار'), findsWidgets, reason: 'رجوعٌ مجمَّع وانقطاع المكتوم');
        await t.tap(find.byKey(const ValueKey('aa-tab-2')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(t.widget<Text>(find.byKey(const ValueKey('aa-levels-sub'))).data, startsWith('1 من '), reason: 'جهازٌ واحد مكتوم كما حفظه الخادم');
        await t.scrollUntilVisible(find.byKey(const ValueKey('aa-adv-head')), 300, scrollable: find.byType(Scrollable).first);
        await t.tap(find.byKey(const ValueKey('aa-adv-head')));
        await t.pumpAndSettle();
        await t.scrollUntilVisible(find.byKey(const ValueKey('aa-preset-card')), 300, scrollable: find.byType(Scrollable).first);
        expect(find.byKey(const ValueKey('aa-preset-check-sensitive')), findsOneWidget);
        await simDrain(t);
      });
    }
  });
}

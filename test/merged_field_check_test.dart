import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/field_team_api.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:rad_mysvcs/models/merged_company.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/field_team/field_check_send.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_check_screen.dart';
import 'package:rad_mysvcs/services/connection_alerts.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/subscribers_check.dart';
import 'package:rad_mysvcs/services/vpn_now.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «الفحص العامّ» في «كل الشركات» (١١ ديسمبر — «أرسل للصيانة» بلا تنقّل): كلّ صفٍّ بحال القسم في **شركته** — «أرسل للصيانة»
/// يظهر لصفّ شركةٍ يدير المستخدم قسمها ويقبل الخادم كتابتها الموجَّهة ويفتح النافذة بمفتاح شركته، وشارة مهمّته المفتوحة من قائمة
/// شركته؛ وشركةٌ مفتاحها مطفأ أو لم يُقرأ حالها ⇒ لا زرّ؛ والدفعة (غير موجَّهة) لا تظهر.
Subscriber _s(String u, String company, {String? idx}) => Subscriber.fromJson({
      if (idx != null) 'idx': idx,
      'username': u,
      'firstname': u,
      'lastname': '',
      'online_status': 1,
      'ip': '10.0.0.5',
    }).withCompany(company);

DeviceHealthSnapshot _weak() => const DeviceHealthSnapshot(
    kind: DeviceKind.ubiquiti,
    ip: '10.0.0.6',
    ubnt: UbiquitiStatus(
        hostname: 'Nano', firmware: 'XC.v8', uptimeSeconds: 1, ssid: 's', mode: 'sta', signalDbm: -85,
        noiseFloorDbm: -95, ccqPercent: 96, distanceMeters: 1, txRateKbps: 1, rxRateKbps: 1,
        lanPorts: [LanPort(name: 'eth0', speed: '100Mbps-Full', plugged: true)], peerMac: null, peerCount: 1,
        baseUrl: 'http://x'));

void main() {
  setUpAll(visualSetUpAll);

  const kS = 'c0000000000a1'; // المفتوحة — مفتاح الخادم مطفأٌ لها
  const kE = 'c0000000000e1'; // يدير قسمها والكتابة الموجَّهة مفتوحة
  const kX = 'c0000000000b1'; // لم يُقرأ حال قسمها

  testWidgets('صفّ شركةٍ مفتوحةٍ كتابتها ⇒ «أرسل للصيانة» بمفتاح شركته، وشارة مهمّته من قائمتها؛ والمطفأة وغير المقروءة بلا زرّ؛ ولا دفعة',
      (t) async {
    final origToken = AccountApi.tokenSource;
    final origLimits = ConnectionAlertSettings.current.value;
    await visualSetUp(s1bSasOwner);
    AccountApi.tokenSource = ({bool force = false}) async => 'acct-1';
    MergedMode.reset();
    FieldTeamState.reset();
    MergedMode.data.value = MergedCompaniesData.from({
      'routing': true,
      'writes': true,
      'companies': [
        {'key': kS, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': '12', 'ns': 'a', 'color_index': 0, 'home': true},
        {'key': kE, 'code': 'earthlink', 'username': 'u1', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'color_index': 3},
        {'key': kX, 'code': 'jt', 'username': 'u2', 'name': 'جي تي', 'status': 'ok', 'admin_id': 'jt:5', 'ns': 'j', 'color_index': 5},
      ],
    });
    MergedCompany co(String k) => MergedMode.companies.firstWhere((c) => c.key == k);
    final subs = [_s('s.weak', kS, idx: '11'), _s('e.weak', kE, idx: '21'), _s('e.task', kE, idx: '22'), _s('x.weak', kX, idx: '31')];
    final now = DateTime.now();
    SubscribersCheck.debugPeek = (s) => (snap: _weak(), stale: false, at: now);
    ConnectionAlertSettings.current.value = const ConnectionAlertThresholds(enabled: true, signalDbm: -70, ccqPct: 60, isDefault: false);
    FieldTeamState.debugSet(const FieldSummary(available: true, canManage: true));
    FieldTeamCompanies.debugSet(kS, const FieldSummary(available: true, canManage: true, routedWrites: false));
    FieldTeamCompanies.debugSet(kE, const FieldSummary(available: true, canManage: true, routedWrites: true));
    FieldOpenTasks.debugSetFor(kS, const {});
    FieldOpenTasks.debugSetFor(kE, const {'i:22': FieldOpenTask(id: 55, status: 'on_way', statusLabel: 'في الطريق', source: 'check')});
    addTearDown(() {
      SubscribersCheck.debugPeek = null;
      ConnectionAlertSettings.current.value = origLimits;
      AccountApi.tokenSource = origToken;
      VpnNow.subscribers.reset();
      VpnNow.clearCompanyReadings();
      FieldTeamState.reset();
      MergedMode.reset();
    });
    await pumpVisual(t, const VisualDevice('', Size(390, 1600), 3),
        home: (_) => SubscribersCheckScreen(
              subscribers: () => subs,
              viaVpn: false,
              companies: [co(kS), co(kE), co(kX)],
              openCompany: kS,
            ));
    await settle(t, seconds: 2);

    expect(find.byKey(const ValueKey('subs-check-maint-e.weak')), findsOneWidget, reason: 'صفّ ايرث لنك: يدير قسمها والكتابة مفتوحة');
    expect(find.byKey(const ValueKey('subs-check-field-open-e.task')), findsOneWidget, reason: 'شارة مهمّته من قائمة شركته');
    expect(find.text('بالصيانة #55 · في الطريق'), findsOneWidget);
    expect(find.byKey(const ValueKey('subs-check-maint-e.task')), findsNothing, reason: 'له مهمّةٌ مفتوحة');
    expect(find.byKey(const ValueKey('subs-check-maint-s.weak')), findsNothing, reason: 'المفتوحة: مفتاح الخادم مطفأٌ لها');
    expect(find.byKey(const ValueKey('subs-check-maint-x.weak')), findsNothing, reason: 'لم يُقرأ حال قسمها ⇒ لا شيء');
    expect(find.byKey(const ValueKey('subs-check-maint-bulk')), findsNothing, reason: 'الدفعة للشركة المفتوحة وحدها خارج «كل الشركات»');

    await t.ensureVisible(find.byKey(const ValueKey('subs-check-maint-e.weak')));
    await settle(t, seconds: 1);
    await t.tap(find.byKey(const ValueKey('subs-check-maint-e.weak')));
    await settle(t, seconds: 2);
    final sheet = find.byType(FieldCheckSendSheet);
    expect(sheet, findsOneWidget);
    final w = t.widget<FieldCheckSendSheet>(sheet);
    expect([w.companyKey, w.items.length, w.items.single.subscriber.idx, w.items.single.subscriber.username], [kE, 1, '21', 'e.weak'],
        reason: 'النافذة بمفتاح شركة الصفّ ومشتركه وحده');
    expect(find.textContaining('«ايرث لنك»'), findsWidgets, reason: 'اسم الشركة برأس النافذة');
    expect(t.takeException(), isNull);
    await settle(t, seconds: 4);
    await t.pumpWidget(const SizedBox());
    await visualTearDown();
  });
}

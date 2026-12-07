// «أجهزة مشتركيك بتطبيق المشترك» (٧ ديسمبر — المالك: «راوتر + نانو جسر… شوف لي وين المشاكل بالضبط» ثمّ «بلش بيهن كلهن»):
// البطاقة بـ«بوّابة المشترك» (خادمٌ أقدم ⇒ لا بطاقة، بلا صلاحيّة ⇒ مقفلة، بمشاكل ⇒ عددها) ⇒ القائمة بالسبب والإصلاح، والمسار الحقيقيّ
// عبر SimServer (الطلب نفسه)، و«إعدادات الجهاز» لما يصلحه الوكيل وحده، وبلا استثناءٍ ولا فيضٍ على ٣٢٠–٣٩٠ فاتحاً وداكناً.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/portal_device_issues_api.dart';
import 'package:rad_mysvcs/screens/portal_settings/portal_device_issues_screen.dart';

import 'sim_el/sim_harness.dart';

Map<String, dynamic> _reply({bool wifiOn = false, List<Map<String, dynamic>>? items}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  final list = items ??
      [
        {'idx': '14550', 'username': 'ali.hassan', 'kind': 'no_address', 'issue': 'noHost', 'via': '', 'gw': 'homeRouter', 'last_at': now - 3 * 60e3, 'app_ver': '2.0.19', 'has_ip': false, 'checks': 9},
        {'idx': '14520', 'username': 'mohammed.k', 'kind': 'address_dead', 'issue': 'unreachable', 'via': 'agent', 'last_at': now - 2 * 3600e3, 'has_ip': true, 'vpn': 'dead', 'checks': 4},
        {'idx': '96253', 'username': 'zainab77', 'kind': 'wrong_password', 'issue': 'rejected', 'via': 'agent', 'last_at': now - 26 * 3600e3, 'has_ip': true, 'vpn': 'auth', 'checks': 1},
        {'idx': '59085', 'username': 'hussein.a', 'kind': 'phone_cant_reach', 'issue': 'unreachable', 'via': 'agent', 'last_at': now - 40 * 60e3, 'has_ip': true, 'vpn': 'ok', 'checks': 1},
        {'idx': '30116', 'username': 'abbas.r', 'kind': 'wifi_password', 'issue': 'none', 'via': 'behind', 'last_at': now - 5 * 60e3, 'wifi': 'rejected', 'rf': 'tenda', 'checks': 12},
      ];
  return {
    'success': true,
    'days': 30,
    'wifi_on': wifiOn,
    'summary': {'checked': 61, 'ok': 52, 'problems': list.length, 'away': 4},
    'items': list,
  };
}

void main() {
  setUpAll(simSetUpAll);

  group('الردّ', () {
    test('تحويل الردّ: العناصر والملخّص، وعنصرٌ ناقص يُهمل', () {
      final r = DeviceIssuesReply.fromJson({
        ..._reply(wifiOn: true),
        'items': [
          ..._reply()['items'] as List,
          {'idx': null, 'kind': 'no_address'},
          {'idx': '9', 'kind': ''},
        ],
      });
      expect(r.state, DeviceIssuesState.ok);
      expect([r.checked, r.okCount, r.problems, r.away, r.wifiOn], [61, 52, 5, 4, true]);
      expect(r.items.map((i) => i.kind), ['no_address', 'address_dead', 'wrong_password', 'phone_cant_reach', 'wifi_password']);
      expect(r.items[1].vpn, 'dead');
      expect(r.items[4].routerFamily, 'tenda');
    });

    test('نصّ كلّ نوع: العنوان والإصلاح هنا لما يصلحه الوكيل وحده', () {
      DeviceIssueText t(String k, {String? vpn}) => DeviceIssueText.of(DeviceIssue(idx: '1', username: 'u', kind: k, issue: '', vpn: vpn));
      expect(t('no_address').fixHere, isTrue);
      expect(t('address_dead', vpn: 'dead').hint, contains('حتى من شبكتك'));
      expect(t('address_dead').hint, isNot(contains('حتى من شبكتك')));
      expect(t('phone_cant_reach').fixHere, isFalse);
      expect(t('subscriber_entry').fixHere, isFalse);
      expect(t('wifi_password').fixHere, isTrue);
      expect(t('wifi_router').fixHere, isFalse);
      expect(t('something_new').title, 'ما ينقرأ جهازه');
    });
  });

  group('البطاقة والقائمة (الطلب الحقيقيّ عبر SimServer)', () {
    late SimServer server;
    setUp(() async {
      server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@m'});
    });

    for (final v in simVariants) {
      testWidgets('بمشاكل: العدد بالبطاقة ⇒ القائمة بالسبب والإصلاح @${v.tag}', (t) async {
        debugDisableShadows = false;
        try {
          server.reply('GET', '/api/v2/portal/device-issues', 200, _reply());
          await pumpSim(t, v, home: (_) => const Scaffold(body: SingleChildScrollView(child: PortalDeviceIssuesCard())));
          await t.pumpAndSettle();
          expect(server.calls('GET', '/api/v2/portal/device-issues'), isNotEmpty);
          expect(find.textContaining('5 مشتركاً ما ينقرأ'), findsOneWidget);
          await t.tap(find.byKey(const ValueKey('dev-issues-card')));
          await t.pumpAndSettle();
          expect(find.text('ما لگينا جهازه — بلا عنوان'), findsOneWidget);
          expect(find.text('عنوان النانو ما يردّ'), findsOneWidget);
          expect(find.text('كلمة الجهاز غلط'), findsOneWidget);
          expect(find.byKey(const ValueKey('dev-issue-fix-14550')), findsOneWidget);
          expect(find.byKey(const ValueKey('dev-issue-fix-59085')), findsNothing, reason: 'يردّ من شبكته — ليس بإعداد جهاز');
          expect(find.byKey(const ValueKey('dev-issues-wifi-off')), findsOneWidget);
          await t.scrollUntilVisible(find.byKey(const ValueKey('dev-issue-30116')), 200);
          expect(find.text('كلمة واي فاي الراوتر ما تظهر'), findsOneWidget);
          expect(t.takeException(), isNull);
          await simDrain(t);
        } finally {
          debugDisableShadows = true;
        }
      });
    }

    testWidgets('خادمٌ أقدم (404) ⇒ لا بطاقة', (t) async {
      server.reply('GET', '/api/v2/portal/device-issues', 404, {'success': false});
      await pumpSim(t, simVariants[4], home: (_) => const Scaffold(body: SingleChildScrollView(child: PortalDeviceIssuesCard())));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('dev-issues-card')), findsNothing);
      expect(find.byKey(const ValueKey('dev-issues-locked')), findsNothing);
      await simDrain(t);
    });

    testWidgets('بلا صلاحيّة «الأجهزة» (403) ⇒ مقفلةٌ بمكانها لا مخفيّة', (t) async {
      server.reply('GET', '/api/v2/portal/device-issues', 403, {'success': false, 'code': 'FORBIDDEN'});
      await pumpSim(t, simVariants[4], home: (_) => const Scaffold(body: SingleChildScrollView(child: PortalDeviceIssuesCard())));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('dev-issues-locked')), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('لا مشاكل ⇒ «كلّ أجهزة مشتركيك تنقرأ»؛ و«إعدادات الجهاز» تفتح إعداد جهاز ذلك المشترك', (t) async {
      server.reply('GET', '/api/v2/portal/device-issues', 200, _reply(wifiOn: true, items: const []));
      await pumpSim(t, simVariants[4], home: (_) => const Scaffold(body: SingleChildScrollView(child: PortalDeviceIssuesCard())));
      await t.pumpAndSettle();
      expect(find.textContaining('كلّ أجهزة مشتركيك تنقرأ'), findsOneWidget);
      final opened = <String>[];
      server.reply('GET', '/api/v2/portal/device-issues', 200, _reply());
      await pumpSim(t, simVariants[4],
          home: (_) => PortalDeviceIssuesScreen(openDevice: (c, i) async {
                opened.add('${i.username}|${i.idx}');
                return true;
              }));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('dev-issue-fix-14550')));
      await t.pumpAndSettle();
      expect(opened, ['ali.hassan|14550']);
      expect(find.textContaining('يقرؤه «جهازي»'), findsOneWidget);
      await simDrain(t);
    });
  });
}

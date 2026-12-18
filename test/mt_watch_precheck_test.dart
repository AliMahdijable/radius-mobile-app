import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/agent_alerts_mt_api.dart';
import 'package:rad_mysvcs/screens/network_devices/mt_watch_card.dart';
import 'package:rad_mysvcs/services/mt_watch_installer.dart';

import 'sim_el/sim_harness.dart';

/// الفحص قبل تركيب «الإنذار الفوريّ من راوترك» (١٨ ديسمبر — المالك: «بس هي الراوترات كلها مابيها انترنت المن مخلي dns؟؟ احنه فحصنه
/// على الايبي فقط»، ثمّ «تمام سوي»): الإنذار يرسله الراوتر نفسه لخادمنا عبر الإنترنت، وراوتر البرج الداخليّ بلا إنترنت كان يُركَّب عليه
/// ثمّ يبقى «ينتظر الاتّصال» أبداً (٩ من ١٣ راوتراً). الآن: يُفحص الربط أوّلاً، ولا يُركَّب على راوترٍ لا يصل، ويُقال السبب والحلّ الأغلب
/// — الراوتر الرئيسيّ المتّصل بخطّ المزوّد، ومنه تُفحص كلّ الأجهزة بعناوينها.
void main() {
  test('reachNoInternet: DNS والطريق والمهلة والرفض ⇒ لا إنترنت؛ الاتّصال الآمن والحماية والصلاحيّة والفارغ ⇒ لا', () {
    for (final raw in [
      'failure: resolving error',
      'failure: unable to resolve hostname',
      'failure: connection timeout',
      'failure: connection refused',
      'failure: no route to host',
      'host unreachable',
    ]) {
      expect(MtWatchInstaller.reachNoInternet(raw), isTrue, reason: raw);
    }
    for (final raw in [
      'failure: SSL: handshake failed',
      'Status 403, Forbidden',
      'closing connection: <403 Forbidden>',
      'not enough permissions (9)',
      '',
      null,
    ]) {
      expect(MtWatchInstaller.reachNoInternet(raw), isFalse, reason: '$raw');
    }
  });

  group('البطاقة', () {
    setUpAll(simSetUpAll);
    setUp(() async {
      await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@m'});
      MtWatchCard.loadCreds = (id) async => {'user': 'admin', 'pass': 'x'};
    });

    int ago(Duration d) => DateTime.now().subtract(d).millisecondsSinceEpoch;
    // راوتر البرج الداخليّ أوّلاً (المقترح)، والرئيسيّ ثانياً
    Map<String, dynamic> cands({bool two = true}) => {
          'candidates': [
            {'id': 9, 'name': 'راوتر برج الحيّ', 'ip': '10.10.5.1', 'type': 'router', 'protocol': 'api', 'has_creds': true},
            if (two) {'id': 4, 'name': 'الراوتر الرئيسيّ', 'ip': '192.168.88.1', 'type': 'router', 'protocol': 'api', 'has_creds': true},
          ],
        };
    void serve(Map<String, dynamic> j) => MtWatchCard.loadStatus = () async => MtStatus.fromJson(j);
    var gen = 0;
    Future<void> pump(WidgetTester t) async {
      final k = ValueKey('card-${gen++}');
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [MtWatchCard(key: k)])));
      await t.pumpAndSettle();
    }

    const timeout = 'failure: connection timeout';
    ({bool ok, String? reason, String? raw}) fail(String raw) => (ok: false, reason: MtWatchInstaller.reachWhy(raw), raw: raw);
    const okReach = (ok: true, reason: null, raw: null);

    testWidgets('راوترٌ داخليّ لا يصل ⇒ لا تركيب، والسبب و«اختر الراوتر الرئيسيّ من تغيير»؛ والرئيسيّ يصل ⇒ يُركَّب عليه', (t) async {
      serve({'available': true, 'can_use': true, 'can_edit': true, ...cands()});
      final reached = <int>[];
      final installed = <int>[];
      MtWatchCard.runReach = (c, creds) async {
        reached.add(c.id);
        return c.id == 9 ? fail(timeout) : okReach;
      };
      MtWatchCard.runInstall = (c, creds, onStep) async {
        installed.add(c.id);
        return const MtInstallResult(entries: 6, beat: true, ros: '7.21.2');
      };
      await pump(t);
      expect(find.byKey(const ValueKey('mt-main-hint')), findsOneWidget, reason: 'الإرشاد قبل التركيب');
      expect(find.text('على «راوتر برج الحيّ»'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('mt-install')));
      await t.pumpAndSettle();
      expect(reached, [9]);
      expect(installed, isEmpty, reason: 'لا يُركَّب على راوترٍ لا يصل الإنترنت');
      expect(find.byKey(const ValueKey('mt-pre')), findsOneWidget);
      expect(find.textContaining('الراوتر نفسه لا يصل الإنترنت'), findsOneWidget);
      expect(find.textContaining('فاختر الراوتر الرئيسيّ المتّصل بخطّ المزوّد من «تغيير»'), findsOneWidget);
      expect(find.text(timeout), findsOneWidget, reason: 'رسالة الراوتر كما هي');
      // الرئيسيّ من «تغيير» ⇒ نتيجة الداخليّ تختفي
      await t.tap(find.byKey(const ValueKey('mt-choose')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('mt-cand-4')));
      await t.pumpAndSettle();
      expect(find.text('على «الراوتر الرئيسيّ»'), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-pre')), findsNothing);
      serve({
        'available': true, 'can_use': true, 'can_edit': true, ...cands(),
        'router': {'router_id': 4, 'state': 'active', 'last_hb_ms': ago(const Duration(seconds: 3)), 'fresh': true, 'entries': 6},
      });
      await t.tap(find.byKey(const ValueKey('mt-install')));
      await t.pumpAndSettle();
      expect(reached, [9, 4]);
      expect(installed, [4]);
      expect(find.text('فُعّل ✓ — راوترك يفحص 6 أجهزة ويخبرنا فوراً'), findsOneWidget);
      expect(find.text('يعمل'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('المرحلة «يتأكّد أنّ الراوتر يصل الإنترنت…» أثناء الفحص، ثمّ مراحل التركيب', (t) async {
      serve({'available': true, 'can_use': true, 'can_edit': true, ...cands(two: false)});
      final hold = Completer<({bool ok, String? reason, String? raw})>();
      MtWatchCard.runReach = (c, creds) => hold.future;
      final inst = Completer<MtInstallResult>();
      late void Function(MtInstallStep) push;
      MtWatchCard.runInstall = (c, creds, onStep) {
        push = onStep;
        return inst.future;
      };
      await pump(t);
      await t.tap(find.byKey(const ValueKey('mt-install')));
      await t.pump();
      expect(find.text('يتأكّد أنّ الراوتر يصل الإنترنت…'), findsOneWidget);
      hold.complete(okReach);
      await t.pump();
      await t.pump();
      expect(find.text('يقرأ الراوتر…'), findsOneWidget, reason: 'يصل ⇒ التركيب يبدأ');
      push(const MtInstallStep('add', done: 2, total: 6));
      await t.pump();
      expect(find.text('يضيف الفحص 2 من 6'), findsOneWidget);
      inst.complete(const MtInstallResult(entries: 6, beat: true, ros: '6.49.10'));
      await t.pumpAndSettle();
      await simDrain(t);
    });

    testWidgets('سببٌ ليس «لا إنترنت» (الحماية) ⇒ لا تركيب، ولا إرشاد الراوتر الرئيسيّ', (t) async {
      serve({'available': true, 'can_use': true, 'can_edit': true, ...cands()});
      var installs = 0;
      MtWatchCard.runReach = (c, creds) async => fail('Status 403, Forbidden');
      MtWatchCard.runInstall = (c, creds, onStep) async {
        installs++;
        return const MtInstallResult(entries: 6, beat: true, ros: '7.21.2');
      };
      await pump(t);
      await t.tap(find.byKey(const ValueKey('mt-install')));
      await t.pumpAndSettle();
      expect(installs, 0);
      expect(find.textContaining('الحماية رفضت طلبه'), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-main-fix')), findsNothing, reason: 'الراوتر وصل — العطل ليس إنترنته');
      await simDrain(t);
    });

    testWidgets('مايكروتك واحد بلا إنترنت ⇒ «أضف الراوتر الرئيسيّ في قسم الأجهزة»', (t) async {
      serve({'available': true, 'can_use': true, 'can_edit': true, ...cands(two: false)});
      MtWatchCard.runReach = (c, creds) async => fail('failure: resolving error');
      MtWatchCard.runInstall = (c, creds, onStep) async => throw StateError('لا يُركَّب');
      await pump(t);
      await t.tap(find.byKey(const ValueKey('mt-install')));
      await t.pumpAndSettle();
      expect(find.textContaining('أضف خادم DNS'), findsOneWidget);
      expect(find.textContaining('فأضف الراوتر الرئيسيّ المتّصل بخطّ المزوّد في قسم الأجهزة'), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-choose')), findsNothing);
      await simDrain(t);
    });

    testWidgets('تعذّر الدخول إلى الراوتر أثناء الفحص ⇒ لا تركيب ورسالته', (t) async {
      serve({'available': true, 'can_use': true, 'can_edit': true, ...cands(two: false)});
      var installs = 0;
      MtWatchCard.runReach = (c, creds) async => throw MtInstallException('اليوزر أو الباسورد غير صحيح');
      MtWatchCard.runInstall = (c, creds, onStep) async {
        installs++;
        return const MtInstallResult(entries: 1, beat: true, ros: '7.21.2');
      };
      await pump(t);
      await t.tap(find.byKey(const ValueKey('mt-install')));
      await t.pumpAndSettle();
      expect(installs, 0);
      expect(find.text('اليوزر أو الباسورد غير صحيح'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('«تحديث» لراوترٍ يعمل لا يفحص الربط؛ ولراوترٍ عالقٍ يفحصه أوّلاً ولا يُعيد التركيب إن لم يصل', (t) async {
      final reached = <int>[];
      final installed = <int>[];
      MtWatchCard.runInstall = (c, creds, onStep) async {
        installed.add(c.id);
        return const MtInstallResult(entries: 6, beat: true, ros: '7.21.2');
      };
      MtWatchCard.runReach = (c, creds) async {
        reached.add(c.id);
        return fail(timeout);
      };
      serve({
        'available': true, 'can_use': true, 'can_edit': true, ...cands(),
        'router': {'router_id': 4, 'state': 'active', 'last_hb_ms': ago(const Duration(seconds: 10)), 'fresh': true, 'entries': 6},
      });
      await pump(t);
      await t.tap(find.byKey(const ValueKey('mt-update')));
      await t.pumpAndSettle();
      expect(reached, isEmpty, reason: 'يعمل ⇒ لا فحص قبل التحديث');
      expect(installed, [4]);
      serve({'available': true, 'can_use': true, 'can_edit': true, ...cands(), 'router': {'router_id': 9, 'state': 'pending', 'entries': 6}});
      await pump(t);
      await t.tap(find.byKey(const ValueKey('mt-update')));
      await t.pumpAndSettle();
      expect(reached, [9]);
      expect(installed, [4], reason: 'العالق لا يصل ⇒ لا إعادة تركيب');
      expect(find.byKey(const ValueKey('mt-reach')), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-main-fix')), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('النصوص الجديدة لا تُقصّ: 320 × خطّ 1.2', (t) async {
      serve({'available': true, 'can_use': true, 'can_edit': true, ...cands()});
      MtWatchCard.runReach = (c, creds) async => fail(timeout);
      final k = ValueKey('narrow-${gen++}');
      await pumpSim(t, const SimVariant(320, dark: true),
          home: (_) => Builder(
              builder: (ctx) => MediaQuery(
                    data: MediaQuery.of(ctx).copyWith(textScaler: const TextScaler.linear(1.2)),
                    child: Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [MtWatchCard(key: k)])),
                  )));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('mt-install')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('mt-main-fix')), findsOneWidget);
      expect(t.takeException(), isNull, reason: 'لا فيض');
      await simDrain(t);
    });
  });
}

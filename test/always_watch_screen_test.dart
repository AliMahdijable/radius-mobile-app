import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/agent_alerts_api.dart';
import 'package:rad_mysvcs/api/agent_alerts_mt_api.dart';
import 'package:rad_mysvcs/screens/network_devices/agent_alerts_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/always_watch_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/mt_watch_card.dart';
import 'package:rad_mysvcs/screens/whatsapp/conn_vpn_screen.dart';
import 'package:rad_mysvcs/services/desk_device_watch.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'sim_el/sim_harness.dart';

/// شاشة «المراقبة الدائمة» (٢٠ ديسمبر — المالك: «الوكيل اريد يكون واضح يعرف شلون يفعل التنبيهات التلقائية… هسه كله مبهم» ثمّ «اي كمل
/// الحاسبة وخطوات الربط»): من يراقب الآن، ثمّ الطرق الثلاثة — الخادم (مفتاحٌ، أو ثلاث خطواتٍ لـVPN شبكته)، راوتره، وبرنامج الحاسبة.
const _v = SimVariant(390, dark: false);

int _ago(Duration d) => DateTime.now().subtract(d).millisecondsSinceEpoch;

Map<String, dynamic> _status({Map<String, dynamic>? watch, Map<String, dynamic>? remote, bool canEdit = true, int? deskMs, String? why}) => {
      'success': true,
      'data': {
        'available': true, 'dry_run': false, 'enabled': true, 'notify_up': true, 'can_use': true, 'can_edit': canEdit,
        'remote': remote, 'watch': watch ?? {'mode': 'app', 'ok': false}, 'phones': 2,
        'devices': 14, 'monitored': 14, 'down': [], 'down_stale': [], 'quiet': [], 'network_down': false,
        'last_app_ms': _ago(const Duration(minutes: 1)), 'last_vpn_ms': null, 'last_mt_ms': null,
        if (deskMs != null) 'last_desk_ms': deskMs,
        if (why != null) 'watch_why': why,
      },
    };

Map<String, dynamic> _vpn({bool saved = false, Map<String, dynamic>? test, Map<String, dynamic>? company}) => {
      'success': true,
      'data': {
        'company_tunnel': company,
        'profile': {'saved': saved, 'has_auth': saved, 'user': saved ? 'vpn-watch' : null, 'kind': saved ? 'ovpn' : null},
        'kinds': ['ovpn', 'forti', 'wg'],
        'reverse': false,
        'last_test': test,
      },
    };

void main() {
  test('النموذج: آخر بلاغٍ من الحاسبة وحداثته — وخادمٌ أقدم بلا الحقل', () {
    final now = DateTime.now();
    final fresh = AgentAlertsStatus.fromJson({'available': true, 'last_desk_ms': now.subtract(const Duration(seconds: 100)).millisecondsSinceEpoch});
    expect(fresh.deskFreshAt(now), isTrue);
    final old = AgentAlertsStatus.fromJson({'available': true, 'last_desk_ms': now.subtract(const Duration(minutes: 4)).millisecondsSinceEpoch});
    expect(old.deskFreshAt(now), isFalse, reason: 'أقدم من حداثة الخادم (٣ دقائق)');
    final none = AgentAlertsStatus.fromJson({'available': true});
    expect([none.lastDeskMs, none.deskFreshAt(now), none.deskSource], [null, false, false], reason: 'خادمٌ أقدم ⇒ الحاسبة لا تراقب بالخلفيّة');
    expect(AgentAlertsStatus.fromJson({'available': true, 'desk_source': true}).deskSource, isTrue);
  });

  group('الشاشة', () {
    late SimServer server;
    setUpAll(simSetUpAll);
    setUp(() async {
      AgentAlertsApi.forget();
      PermissionsService.debugReset();
      DeskDeviceWatch.debugReset();
      DeskDeviceWatch.writePref = (_) async {};
      AgentAlertsScreen.phoneNotificationsOn = () async => true;
      MtWatchCard.loadStatus = () async => MtStatus.fromJson({'available': false});
      server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@m'});
      server.reply('GET', '/api/v2/agent-alerts/log', 200, {'success': true, 'data': {'available': true, 'items': []}});
    });
    tearDown(() {
      DeskDeviceWatch.debugReset();
      PermissionsService.debugReset();
    });

    Future<void> open(WidgetTester t, {SimVariant v = _v, Widget Function(Widget)? wrap}) async {
      await pumpSim(t, v, home: (_) => (wrap ?? (w) => w)(AlwaysWatchScreen(key: UniqueKey())));
      await t.pumpAndSettle();
    }

    Finder inCard(String key, Finder f) => find.descendant(of: find.byKey(ValueKey(key)), matching: f);

    testWidgets('من يراقب الآن: راوترك · الخادم · الخادم لا يصل شبكتك · لا يصل أجهزتك · لا مراقبة دائمة بعد', (t) async {
      final cases = <(Map<String, dynamic>, String?, String, String)>[
        ({'mode': 'router', 'ok': true}, null, 'تعمل الآن', 'راوترك يفحص أجهزتك كلّ 10 ثوانٍ ولو كان التطبيق مغلقاً'),
        ({'mode': 'server', 'ok': true}, null, 'تعمل الآن', 'الخادم يفحص أجهزتك كلّ دقيقة ولو كان التطبيق مغلقاً'),
        ({'mode': 'server', 'ok': false}, null, 'الخادم لا يصل شبكتك الآن', 'يعيد الاتّصال وحده — وطريقٌ ثانٍ ممّا يأتي يغطّي انقطاعه'),
        ({'mode': 'server', 'ok': false}, 'no_reach', 'الخادم لا يصل أجهزتك', 'طريقه لا يبلغ شبكة أجهزتك — أضف طريقاً آخر ممّا يأتي'),
        ({'mode': 'app', 'ok': true}, null, 'لا مراقبة دائمة بعد', 'أجهزتك تُفحص فقط والتطبيق مفتوحٌ على شبكتك — شغّل طريقاً واحداً ممّا يأتي'),
      ];
      for (final (w, why, head, sub) in cases) {
        server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(watch: w, why: why));
        await open(t);
        expect(inCard('aw-state', find.text(head)), findsOneWidget, reason: '$w $why');
        expect(inCard('aw-state', find.text(sub)), findsOneWidget, reason: '$w $why');
      }
      expect(find.text('طرق المراقبة والتطبيق مغلق'), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-foot')), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-server')), findsNothing, reason: 'خادمٌ لا يقول حال الفحص عن بُعد ⇒ لا بطاقة له');
      await simDrain(t);
    });

    testWidgets('لا VPN بعد: الخطوة الأولى «أضف VPN شبكتك» بزرّها وحدها، وزرّها يفتح «ربط VPN»', (t) async {
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(remote: {'on': false, 'why': 'not_linked'}));
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _vpn());
      await open(t);
      expect(inCard('aw-server', find.text('يحتاج إعداداً')), findsOneWidget);
      expect(find.text('أضف VPN شبكتك'), findsOneWidget);
      expect(find.text('ملفّ ‎.ovpn أو فورتي أو WireGuard — من شركتك أو من راوترك'), findsOneWidget);
      expect(find.text('افحص الاتصال'), findsOneWidget, reason: 'الخطوة الثانية ظاهرةٌ بلا زرّ');
      expect(find.text('شغّل فحص الخادم'), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-vpn-add')), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-vpn-test')), findsNothing);
      expect(find.byKey(const ValueKey('aw-watch-on')), findsNothing);
      expect(find.byKey(const ValueKey('aw-step-done-1')), findsNothing);
      expect(find.byKey(const ValueKey('aa-switch-watch')), findsNothing, reason: 'لا مفتاح قبل أن يكون للخادم طريق');
      await t.tap(find.byKey(const ValueKey('aw-vpn-add')));
      await t.pumpAndSettle();
      expect(find.byType(ConnVpnScreen), findsOneWidget);
      // عاد وقد حفظ ملفّه ⇒ الحال تُقرأ من جديد والخطوة الثانية هي التالية
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _vpn(saved: true));
      final dynamic app = t.state(find.byType(WidgetsApp));
      await app.didPopRoute();
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('aw-step-done-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-vpn-add')), findsNothing);
      expect(find.byKey(const ValueKey('aw-vpn-test')), findsOneWidget);
      expect(find.text('نتأكّد أنّ خادمنا يدخل شبكتك'), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-watch-on')), findsNothing);
      await simDrain(t);
    });

    testWidgets('ملفٌّ محفوظ وآخر فحصٍ لم يتّصل ⇒ الخطوة الثانية تقول ذلك؛ ونجح ⇒ الثالثة بزرّها تشغّل الفحص (PUT watch) فيصير مفتاحاً يعمل', (t) async {
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(remote: {'on': false, 'why': 'reverse_off', 'via': 'own'}));
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _vpn(saved: true, test: {'connected': false, 'message': 'لم يتّصل', 'at_ms': 5}));
      await open(t);
      expect(find.byKey(const ValueKey('aw-step-done-1')), findsOneWidget);
      expect(find.text('آخر فحصٍ لم يتّصل — صحّح اليوزر أو الملفّ ثمّ افحص من جديد'), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-watch-on')), findsNothing, reason: 'لا تشغيل على VPN لم يتّصل');

      server.reply('GET', '/api/v2/conn-vpn/status', 200, _vpn(saved: true, test: {'connected': true, 'message': 'متّصل', 'at_ms': 9}));
      await open(t);
      expect(find.byKey(const ValueKey('aw-step-done-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-step-done-2')), findsOneWidget);
      expect(inCard('aw-server', find.text('جاهز')), findsOneWidget);
      expect(find.text('يتّصل بيوزر الـVPN نفسه — اجعل لنظامنا يوزراً مستقلّاً حتى لا ينقطع اتّصالك أنت'), findsOneWidget);
      server.reply('PUT', '/api/v2/agent-alerts/watch', 200, {'success': true, 'message': 'شُغّلت المراقبة الدائمة', 'data': {'on': true}});
      server.reply('GET', '/api/v2/agent-alerts/status', 200,
          _status(watch: {'mode': 'server', 'ok': true}, remote: {'on': true, 'via': 'own', 'healthy': true}));
      await t.tap(find.byKey(const ValueKey('aw-watch-on')));
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '/api/v2/agent-alerts/watch').single, {'on': true});
      expect(find.text('شُغّلت المراقبة الدائمة'), findsOneWidget);
      expect(inCard('aw-state', find.text('تعمل الآن')), findsOneWidget);
      expect(t.widget<Switch>(find.byKey(const ValueKey('aa-switch-watch'))).value, isTrue);
      expect(inCard('aw-server', find.text('يعمل')), findsOneWidget);
      expect(find.text('عبر VPN شبكتك — كلّ دقيقة ولو كان التطبيق مغلقاً'), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-step-1')), findsNothing, reason: 'تعمل ⇒ لا خطوات');
      await simDrain(t);
    });

    testWidgets('اتّصال الشركة يصل شبكته: مفتاحٌ واحد بلا خطوات — «جاهز» يُشغَّل، والتلقائيّ يُطفأ، والنفق المتعثّر «يعيد الاتّصال»', (t) async {
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(remote: {'on': false, 'why': 'user_off', 'via': 'company'}));
      server.reply('PUT', '/api/v2/agent-alerts/watch', 200, {'success': true, 'message': 'شُغّلت المراقبة الدائمة', 'data': {'on': true}});
      await open(t);
      expect(inCard('aw-server', find.text('جاهز')), findsOneWidget);
      expect(find.text('خادمنا يصل شبكتك من اتّصال شركتك — شغّله ليفحص أجهزتك كلّ دقيقة'), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-step-1')), findsNothing);
      expect(t.widget<Switch>(find.byKey(const ValueKey('aa-switch-watch'))).value, isFalse);
      await t.tap(find.byKey(const ValueKey('aa-switch-watch')));
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '/api/v2/agent-alerts/watch').single, {'on': true});

      server.reply('GET', '/api/v2/agent-alerts/status', 200,
          _status(watch: {'mode': 'server', 'ok': false}, remote: {'on': true, 'via': 'company', 'healthy': false}));
      await open(t);
      expect(inCard('aw-server', find.text('يعيد الاتّصال')), findsOneWidget);
      server.reply('GET', '/api/v2/agent-alerts/status', 200,
          _status(watch: {'mode': 'server', 'ok': true}, remote: {'on': true, 'via': 'own', 'healthy': true, 'backup': true}));
      await open(t);
      expect(find.text('اتّصال شركتك متوقّف الآن — يفحصها عبر VPN شبكتك احتياطاً'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('الفحص عن بُعد غير مفتوحٍ للحساب ⇒ «غير متاح» بلا زرّ؛ وبطاقة الراوتر تظهر حين تكون مفتوحةً له', (t) async {
      MtWatchCard.loadStatus = () async => MtStatus.fromJson({
            'available': true, 'can_use': true, 'can_edit': true,
            'candidates': [{'id': 4, 'name': 'راوتر البرج', 'ip': '192.168.88.1', 'type': 'router', 'protocol': 'api', 'has_creds': true}],
          });
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(remote: {'on': false, 'why': 'off'}));
      await open(t);
      expect(inCard('aw-server', find.text('غير متاح')), findsOneWidget);
      expect(find.text('فحص الخادم عن بُعد غير مفتوحٍ لحسابك بعد'), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-vpn-add')), findsNothing);
      expect(find.byKey(const ValueKey('aa-switch-watch')), findsNothing);
      await t.scrollUntilVisible(find.byKey(const ValueKey('mt-install')), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('الإنذار الفوريّ من راوترك'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('الهاتف: بطاقة الحاسبة تشرح، ومع بلاغٍ حديث من حاسبته «حاسبتك تراقبها الآن» و«يعمل»؛ وبلاغٌ قديم سطرٌ رماديّ بلا دعوى', (t) async {
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status());
      await open(t);
      expect(find.text('برنامج الحاسبة يراقب'), findsOneWidget);
      expect(find.text('افتح برنامج الحاسبة على حاسبةٍ في شبكتك واتركه مفتوحاً — يفحص أجهزتك كلّ 20 ثانية'), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-desk-limit')), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-desk-line')), findsNothing, reason: 'لا حاسبة بلّغت');
      expect(find.byKey(const ValueKey('aw-switch-desk')), findsNothing, reason: 'مفتاحها على الحاسبة نفسها');

      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(deskMs: _ago(const Duration(seconds: 40))));
      await open(t);
      expect(inCard('aw-state', find.text('حاسبتك تراقبها الآن')), findsOneWidget);
      expect(inCard('aw-desk', find.text('يعمل')), findsOneWidget);
      expect(find.textContaining('حاسبتك تفحصها الآن — آخر فحص'), findsOneWidget);

      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(deskMs: _ago(const Duration(hours: 5))));
      await open(t);
      expect(inCard('aw-state', find.text('لا مراقبة دائمة بعد')), findsOneWidget);
      expect(inCard('aw-desk', find.text('يعمل')), findsNothing);
      expect(find.textContaining('آخر فحصٍ من حاسبتك'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('الحاسبة: مفتاحها هنا وحالها بأرقامها؛ «لا تصل» حين ليست على شبكة الأجهزة؛ والإطفاء يُحفظ عليها', (t) async {
      final saved = <String>[];
      DeskDeviceWatch.writePref = (v) async => saved.add(v);
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status());
      DeskDeviceWatch.state.value = DeskWatchState(
          supported: true, enabled: true, phase: DeskWatchPhase.watching, devices: 14, reached: 13,
          lastRoundAt: DateTime.now().subtract(const Duration(seconds: 12)));
      await open(t);
      expect(inCard('aw-state', find.text('حاسبتك تراقبها الآن')), findsOneWidget);
      expect(find.text('هذه الحاسبة تفحص أجهزتك كلّ 20 ثانية ما دام البرنامج مفتوحاً، في أيّ قسمٍ كنت'), findsOneWidget);
      expect(inCard('aw-desk', find.text('يعمل')), findsOneWidget);
      expect(find.textContaining('تفحص 14 جهازاً · ردّ 13 · آخر فحص'), findsOneWidget);
      expect(t.widget<Switch>(find.byKey(const ValueKey('aw-switch-desk'))).value, isTrue);

      DeskDeviceWatch.state.value = DeskDeviceWatch.state.value.copyWith(phase: DeskWatchPhase.offNet, reached: 0);
      await t.pumpAndSettle();
      expect(inCard('aw-desk', find.text('لا تصل')), findsOneWidget);
      expect(find.text('هذه الحاسبة لا تصل أيّ جهازٍ من أجهزتك الآن — ليست على شبكتها'), findsOneWidget);
      expect(inCard('aw-state', find.text('لا مراقبة دائمة بعد')), findsOneWidget, reason: 'لا تراها ⇒ لا تُقال «تراقبها»');

      await t.ensureVisible(find.byKey(const ValueKey('aw-switch-desk')));
      await t.tap(find.byKey(const ValueKey('aw-switch-desk')));
      await t.pumpAndSettle();
      expect(saved, ['0']);
      expect(t.widget<Switch>(find.byKey(const ValueKey('aw-switch-desk'))).value, isFalse);
      expect(find.text('مطفأة على هذه الحاسبة'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('aw-switch-desk')));
      await t.pumpAndSettle();
      expect(saved, ['0', '1']);
      expect(find.text('تبدأ خلال لحظات'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('الموظّف: لا يُسأل عن «ربط VPN»، زرّه مقفلٌ بسببه، ومن لا يعدّل يرى بلا تشغيل', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: const {'devices.view': true, 'agent_alerts.view': true});
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(remote: {'on': false, 'why': 'not_linked'}, canEdit: false));
      await open(t);
      expect(server.calls('GET', '/api/v2/conn-vpn/status'), isEmpty, reason: 'أسرار شبكة صاحب الحساب');
      expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('aw-vpn-add'))).onPressed, isNull);
      expect(find.byKey(const ValueKey('aw-vpn-owner')), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-readonly')), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('تعذّر جلب الحال ⇒ سطرٌ يقول ذلك بلا بطاقاتٍ فارغة', (t) async {
      server.reply('GET', '/api/v2/agent-alerts/status', 500, {'success': false});
      await open(t);
      expect(find.text('تعذّر جلب الحال الآن — اسحب للأسفل لإعادة المحاولة'), findsOneWidget);
      expect(find.byKey(const ValueKey('aw-desk')), findsNothing);
      await simDrain(t);
    });

    for (final (w, scale, dark) in [(320.0, 1.2, false), (360.0, 1.1, true), (480.0, 1.0, false)]) {
      testWidgets('بلا فيضٍ ولا نصٍّ مقصوص بعرض ${w.toInt()} وخطٍّ ×$scale ${dark ? 'داكن' : 'فاتح'} — أثقل حال (الخطوات + الراوتر + الحاسبة)', (t) async {
        MtWatchCard.loadStatus = () async => MtStatus.fromJson({
              'available': true, 'can_use': true, 'can_edit': true,
              'candidates': [
                {'id': 4, 'name': 'راوتر البرج الرئيسيّ الطويل الاسم جدّاً', 'ip': '192.168.88.1', 'type': 'router', 'protocol': 'api', 'has_creds': true},
                {'id': 5, 'name': 'راوتر 2', 'ip': '192.168.88.2', 'type': 'router', 'protocol': 'api', 'has_creds': true},
              ],
            });
        final v = SimVariant(w, dark: dark);
        Widget big(Widget c) => MediaQuery(data: MediaQueryData(size: Size(w, 2600), textScaler: TextScaler.linear(scale)), child: c);
        // الخطوة الثالثة بتنبيه اليوزر الخاصّ + الحاسبة لا تصل
        server.reply('GET', '/api/v2/agent-alerts/status', 200,
            _status(watch: {'mode': 'server', 'ok': false}, why: 'no_reach', remote: {'on': false, 'why': 'reverse_off', 'via': 'own'}, canEdit: false));
        server.reply('GET', '/api/v2/conn-vpn/status', 200, _vpn(saved: true, test: {'connected': true, 'message': 'متّصل', 'at_ms': 9}));
        DeskDeviceWatch.state.value = DeskWatchState(
            supported: true, enabled: true, phase: DeskWatchPhase.offNet, devices: 214, reached: 0, lastRoundAt: DateTime.now());
        t.view.physicalSize = Size(w, 2600);
        await open(t, v: v, wrap: big);
        t.view.physicalSize = Size(w, 2600);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final cut = <String>{
          for (final p in t.allRenderObjects.whereType<RenderParagraph>())
            if (p.didExceedMaxLines) p.text.toPlainText(),
        };
        expect(cut, isEmpty, reason: 'نصٌّ مقصوص');
        expect(find.byKey(const ValueKey('aw-watch-on')), findsOneWidget);
        expect(find.byKey(const ValueKey('mt-install')), findsOneWidget);
        // الخطوة الأولى بتلميحها + الحاسبة تعمل
        server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(remote: {'on': false, 'why': 'not_linked'}));
        server.reply('GET', '/api/v2/conn-vpn/status', 200, _vpn());
        DeskDeviceWatch.state.value = DeskWatchState(
            supported: true, enabled: true, phase: DeskWatchPhase.watching, devices: 214, reached: 198, lastRoundAt: DateTime.now());
        await open(t, v: v, wrap: big);
        t.view.physicalSize = Size(w, 2600);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final cut2 = <String>{
          for (final p in t.allRenderObjects.whereType<RenderParagraph>())
            if (p.didExceedMaxLines) p.text.toPlainText(),
        };
        expect(cut2, isEmpty, reason: 'نصٌّ مقصوص');
        await simDrain(t);
      });
    }

    testWidgets('من «تنبيهات أجهزتي»: الحاسبة تراقب ⇒ البطاقة تقولها بلونٍ هادئ والزرّ باقٍ، وسطر الإعدادات يقولها ويفتح الشاشة', (t) async {
      server.reply('GET', '/api/v2/agent-alerts/vitals', 200, {'success': true, 'data': {'available': false}});
      server.reply('GET', '/api/v2/agent-alerts/devices', 200, {'success': true, 'data': {'available': true, 'can_edit': true, 'items': []}});
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(deskMs: _ago(const Duration(seconds: 30))));
      await pumpSim(t, _v, home: (_) => AgentAlertsScreen(key: UniqueKey()));
      await t.pumpAndSettle();
      expect(find.text('حاسبتك تراقبها الآن'), findsOneWidget);
      expect(find.text('تبقى مراقَبةً ما دام برنامج الحاسبة مفتوحاً على شبكتك'), findsOneWidget);
      expect(find.text('تُراقَب الآن من تطبيقك فقط'), findsNothing);
      expect(find.byKey(const ValueKey('aa-watch-always')), findsOneWidget, reason: 'الطريق الدائم ما زال معروضاً');
      await t.tap(find.byKey(const ValueKey('aa-tab-2')));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.byKey(const ValueKey('aa-always-row')), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('حاسبتك تراقبها ما دام برنامجها مفتوحاً'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('aa-always-row')));
      await t.pumpAndSettle();
      expect(find.byType(AlwaysWatchScreen), findsOneWidget);
      expect(inCard('aw-state', find.text('حاسبتك تراقبها الآن')), findsOneWidget);
      await simDrain(t);
    });
  });
}

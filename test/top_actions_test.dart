import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/core/widgets/permission_locked.dart';
import 'package:rad_mysvcs/models/app_notification.dart';
import 'package:rad_mysvcs/screens/assistant/assistant_consent_sheet.dart';
import 'package:rad_mysvcs/screens/assistant/assistant_sheet.dart';
import 'package:rad_mysvcs/screens/main_shell.dart';
import 'package:rad_mysvcs/screens/network_devices/network_devices_screen.dart';
import 'package:rad_mysvcs/screens/notifications/inbox_screen.dart';
import 'package:rad_mysvcs/screens/settings_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/top_actions.dart';
import 'package:rad_mysvcs/screens/voice/voice_command_sheet.dart';
import 'package:rad_mysvcs/services/ai_assistant_state.dart';
import 'package:rad_mysvcs/services/ai_consent.dart';
import 'package:rad_mysvcs/services/alerts_service.dart';
import 'package:rad_mysvcs/services/app_resumed_signal.dart';
import 'package:rad_mysvcs/services/inbox_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sim_el/sim_harness.dart';
import 'support/ai_status_overlay.dart';
import 'visual_perm/visual_perm_harness.dart';

/// شاشة الأجهزة تطلب صلاحيّة الإشعارات المحلّيّة عند فتحها — لا منصّة في
/// الاختبار، فالمنفّذ الوهميّ يردّ «لا شيء» بدل `LateInitializationError`.
class _NoLocalNotifications extends FlutterLocalNotificationsPlatform {}

/// أزرار الأعلى (٢٠ أكتوبر، طلب المالك): **المساعد الذكيّ · الإشعارات ·
/// الإعدادات** بمكانها نفسه في رأس كلّ تبويب، والمساعد جنب الجرس.
///
/// المساعد يتبع حال الخادم كبطاقة «كيف أسوّي؟» حرفيّاً: مطفأٌ ⇒ لا زرّ؛
/// موظّفٌ بلا الصلاحيّة ⇒ مقفلٌ بمكانه والنقر رسالةٌ بلا طلب؛ وإلّا يفتح الورقة
/// نفسها والموافقة أوّلاً. الخادم وهميّ (لا شبكة ولا نموذج).
void main() {
  setUpAll(() async {
    await simSetUpAll();
    FlutterLocalNotificationsPlatform.instance = _NoLocalNotifications();
  });

  late AiStatusOverlay server;

  /// موظّف ساس بلا «المساعد الذكي» — يعرض المشتركين والتقارير.
  const sasEmployee = Scenario(
    id: 'T_sas_emp',
    title: 'موظّف ساس — بلا المساعد',
    actor: Actor.elEmployee,
    provider: null,
    keys: {
      'subscribers.view': true,
      'reports.financial': true,
      'reports.daily_activations': true,
    },
  );

  final assistant = find.byKey(const ValueKey('top-actions-assistant'));
  final bell = find.byKey(const ValueKey('top-actions-notifications'));
  final gear = find.byKey(const ValueKey('top-actions-settings'));

  Future<void> setUpActor(Scenario s, Map<String, dynamic>? ai) async {
    final inner = await visualSetUp(s);
    server = AiStatusOverlay(inner, status: ai);
    ApiClient.dio.httpClientAdapter = server;
    AiAssistantState.reset();
    AiAssistantState.now = DateTime.now;
    AiConsent.debugReset();
    AlertsService.reset();
  }

  /// يُفكّك الشجرة ويُفرغ المؤقّتات (رسالة القفل، استطلاع المشتركين، فحص
  /// الأجهزة، تبريد الرئيسيّة) ثمّ يُعيد الحال العامّة.
  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 25));
    await visualTearDown();
    AiAssistantState.reset();
    AiConsent.debugReset();
    AlertsService.reset();
    // ⚠️ خارج الوقت الوهميّ: صندوق الإشعارات يسأل المنصّة عن مجلّده، وطلب
    // المنصّة لا يُجاب داخل `testWidgets` فيعلق الاختبار.
    if (InboxService.all.isNotEmpty) await t.runAsync(InboxService.clear);
  }

  /// سلسلة سؤال الحال (الخزنة ← Dio ← الخادم الوهميّ) ثمّ إعادة البناء.
  Future<void> settleFetch(WidgetTester t) async {
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle();
  }

  /// رأس تبويبٍ وحده (العنوان + أزرار الأعلى) بعرض [width].
  Future<void> pumpHeader(WidgetTester t, {double width = 390}) async {
    await pumpSim(
      t,
      SimVariant(width, dark: false),
      settle: false,
      home: (_) => const Scaffold(
        body: SafeArea(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: TabHeader(title: 'المشتركون'),
          ),
        ),
      ),
    );
    await settleFetch(t);
    expect(t.takeException(), isNull);
  }

  group('المساعد يتبع حال الخادم كبطاقة «كيف أسوّي؟»', () {
    testWidgets('مطفأ ⇒ لا زرّ للمساعد، والجرس والترس بمكانيهما', (t) async {
      await setUpActor(s1bSasOwner, aiStatusOff);
      await pumpHeader(t);
      expect(assistant, findsNothing);
      expect(find.byIcon(LucideIcons.sparkles300), findsNothing);
      expect(bell, findsOneWidget);
      expect(gear, findsOneWidget);
      expect(server.statusCalls, 1, reason: 'الاستماع يسأل مرّة');
      expect(server.aiCalls, isEmpty);
      await finish(t);
    });

    testWidgets('خادمٌ أقدم بلا المسار (٤٠٤) ⇒ لا زرّ كذلك', (t) async {
      await setUpActor(s1bSasOwner, null);
      await pumpHeader(t);
      expect(assistant, findsNothing);
      expect(bell, findsOneWidget);
      expect(gear, findsOneWidget);
      await finish(t);
    });

    testWidgets('مفتوح ⇒ المساعد جنب الجرس (يمينه بالعربيّة) والترس بالزاوية',
        (t) async {
      await setUpActor(s1bSasOwner, aiStatusOn);
      await pumpHeader(t);
      expect(assistant, findsOneWidget);
      expect(
          find.descendant(
              of: assistant, matching: find.byIcon(LucideIcons.sparkles300)),
          findsOneWidget);
      expect(find.byType(PermLockIcon), findsNothing, reason: 'لا قفل للمالك');
      // من اليمين: المساعد ← الجرس ← الترس، متجاورةً بفراغٍ واحد.
      final a = t.getRect(assistant);
      final b = t.getRect(bell);
      final g = t.getRect(gear);
      expect(a.left, greaterThan(b.right));
      expect(b.left, greaterThan(g.right));
      expect(a.left - b.right, moreOrLessEquals(b.left - g.right));
      // الترس في الزاوية: على حشوة الرأس من الحافّة اليسرى.
      expect(g.left, moreOrLessEquals(16));
      expect(a.top, g.top);
      expect(b.top, g.top);
      await finish(t);
    });

    testWidgets('🚨 موظّفٌ بلا الصلاحيّة ⇒ بمكانه مقفلاً، والنقر رسالةٌ بلا طلب',
        (t) async {
      await setUpActor(sasEmployee, aiStatusLocked);
      await pumpHeader(t);
      expect(assistant, findsOneWidget, reason: 'مقفلٌ لا مخفيّ');
      expect(find.descendant(of: assistant, matching: find.byType(PermLockIcon)),
          findsOneWidget);
      final before = server.requests.length;
      await t.tap(find.byIcon(LucideIcons.sparkles300));
      await t.pump();
      expect(find.byType(AssistantConsentSheet), findsNothing);
      expect(find.byType(AssistantSheet), findsNothing);
      expect(find.textContaining('اطلبها من مديرك'), findsOneWidget);
      expect(server.requests.length, before, reason: 'المقفل لا يجلب');
      await t.pump(const Duration(seconds: 3)); // مؤقّت رسالة القفل
      await finish(t);
    });

    testWidgets('شُغّل من الخادم بعد الفتح ⇒ يظهر بالعودة للتطبيق (بعد المهلة)',
        (t) async {
      await setUpActor(s1bSasOwner, aiStatusOff);
      var at = DateTime(2026, 10, 20, 10);
      AiAssistantState.now = () => at;
      await pumpHeader(t);
      expect(assistant, findsNothing);
      expect(server.statusCalls, 1);
      // المالك شغّله الآن؛ والعودة قبل المهلة لا تسأل.
      server.status = aiStatusOn;
      AppResumedSignal.bump();
      await settleFetch(t);
      expect(server.statusCalls, 1, reason: 'المهلة');
      expect(assistant, findsNothing);
      at = at.add(const Duration(minutes: 6));
      AppResumedSignal.bump();
      await settleFetch(t);
      expect(server.statusCalls, 2);
      expect(assistant, findsOneWidget);
      await finish(t);
    });
  });

  // ٧ نوفمبر (المالك بعد تجربة «أمر صوتي داخل المساعد»: «تحسها صارت طويله مال الامر صوتي… لوتخلي الامر الصوتي مجرد نقر والمساعد
  // الذكاء نخلي هو الثانوي»): حسابٌ له «أمر صوتي» ⇒ المايك مكان المساعد بالرأس (نقرةٌ واحدة)، والمساعد صفٌّ ثانويٌّ داخل ورقته.
  group('«أمر صوتي» بنقرة — والمساعد ثانويٌّ داخل ورقته', () {
    const voiceOn = <String, dynamic>{...aiStatusOn, 'voice': true};
    final voiceChip = find.byKey(const ValueKey('top-actions-voice'));
    final assistantRow = find.byKey(const ValueKey('voice-assistant'));

    setUp(() {
      // المايك يبدأ بنفسه حين تُفتح ورقة الأمر — لا منصّة تعرّف هنا.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('plugin.csdcorp.com/speech_to_text'), (call) async => false);
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('plugin.csdcorp.com/speech_to_text'), null);
    });

    testWidgets('مفتوحٌ للحساب ⇒ المايك مكان المساعد (ثلاثة مربّعات)، ونقرةٌ واحدة تفتح ورقة الأمر', (t) async {
      await setUpActor(s1bSasOwner, voiceOn);
      await pumpHeader(t);
      expect(voiceChip, findsOneWidget);
      expect(assistant, findsNothing, reason: 'المساعد ثانويّ — داخل ورقة الأمر');
      expect(find.byType(TopActionChip), findsNWidgets(3));
      // بمكان المساعد: يمين الجرس بفراغٍ واحد.
      final v = t.getRect(voiceChip);
      final b = t.getRect(bell);
      final g = t.getRect(gear);
      expect(v.left, greaterThan(b.right));
      expect(v.left - b.right, moreOrLessEquals(b.left - g.right));
      await t.tap(voiceChip);
      await t.pumpAndSettle();
      expect(find.byType(VoiceCommandSheet), findsOneWidget);
      expect(find.byType(AssistantSheet), findsNothing);
      expect(find.byType(AssistantConsentSheet), findsNothing, reason: 'الأمر الصوتيّ لا يحتاج موافقة المساعد');
      expect(assistantRow, findsOneWidget);
      expect(server.aiCalls, isEmpty);
      await finish(t);
    });

    testWidgets('المساعد من ورقة الأمر: يغلقها ويفتح «كيف أسوّي؟» — والموافقة أوّلاً', (t) async {
      await setUpActor(s1bSasOwner, voiceOn);
      SharedPreferences.setMockInitialValues({});
      await pumpHeader(t);
      await t.tap(voiceChip);
      await t.pumpAndSettle();
      await t.tap(assistantRow);
      await t.pumpAndSettle();
      expect(find.byType(VoiceCommandSheet), findsNothing);
      expect(find.byType(AssistantConsentSheet), findsOneWidget);
      await t.tap(find.text('موافق، كمّل'));
      await t.pumpAndSettle();
      expect(find.byType(AssistantSheet), findsOneWidget);
      expect(server.aiCalls, isEmpty, reason: 'لا سؤال قبل أن يكتب المدير');
      await finish(t);
    });

    testWidgets('غير مفتوحٍ للحساب ⇒ المساعد بمكانه بالرأس ولا مايك', (t) async {
      await setUpActor(s1bSasOwner, aiStatusOn);
      await pumpHeader(t);
      expect(voiceChip, findsNothing);
      expect(assistant, findsOneWidget);
      expect(find.byType(TopActionChip), findsNWidgets(3));
      await finish(t);
    });

    testWidgets('🚨 موظّفٌ مساعده مقفل ⇒ المايك بالرأس، والمساعد بورقته مقفلاً: رسالةٌ بلا طلب والورقة باقية', (t) async {
      await setUpActor(sasEmployee, <String, dynamic>{...aiStatusLocked, 'voice': true});
      await pumpHeader(t);
      expect(voiceChip, findsOneWidget);
      expect(assistant, findsNothing);
      await t.tap(voiceChip);
      await t.pumpAndSettle();
      expect(find.descendant(of: assistantRow, matching: find.byType(PermLockIcon)), findsOneWidget,
          reason: 'مقفلٌ لا مخفيّ');
      final before = server.requests.length;
      await t.tap(assistantRow);
      await t.pump();
      expect(find.byType(VoiceCommandSheet), findsOneWidget, reason: 'الورقة باقية');
      expect(find.byType(AssistantConsentSheet), findsNothing);
      expect(find.byType(AssistantSheet), findsNothing);
      expect(find.textContaining('اطلبها من مديرك'), findsOneWidget);
      expect(server.requests.length, before, reason: 'المقفل لا يجلب');
      await t.pump(const Duration(seconds: 3)); // مؤقّت رسالة القفل
      await finish(t);
    });
  });

  group('النقر يفتح ورقة «كيف أسوّي؟» نفسها — والموافقة أوّلاً', () {
    testWidgets('بلا موافقةٍ سابقة ⇒ الموافقة ثمّ المحادثة، بلا سؤالٍ مرسَل',
        (t) async {
      await setUpActor(s1bSasOwner, aiStatusOn);
      SharedPreferences.setMockInitialValues({});
      await pumpHeader(t);
      await t.tap(find.byIcon(LucideIcons.sparkles300));
      await t.pumpAndSettle();
      expect(find.byType(AssistantConsentSheet), findsOneWidget);
      expect(find.byType(AssistantSheet), findsNothing);
      await t.tap(find.text('موافق، كمّل'));
      await t.pumpAndSettle();
      expect(find.byType(AssistantSheet), findsOneWidget);
      expect(find.text('شلون أفعّل مشترك بالكارت؟'), findsOneWidget);
      expect(server.aiCalls, isEmpty, reason: 'لا سؤال قبل أن يكتب المدير');
      await finish(t);
    });

    testWidgets('«مو هسه» ⇒ لا ورقة ولا طلب', (t) async {
      await setUpActor(s1bSasOwner, aiStatusOn);
      SharedPreferences.setMockInitialValues({});
      await pumpHeader(t);
      await t.tap(find.byIcon(LucideIcons.sparkles300));
      await t.pumpAndSettle();
      await t.tap(find.text('مو هسه'));
      await t.pumpAndSettle();
      expect(find.byType(AssistantSheet), findsNothing);
      expect(server.aiCalls, isEmpty);
      await finish(t);
    });

    testWidgets('موافقٌ من قبل ⇒ المحادثة مباشرةً', (t) async {
      await setUpActor(s1bSasOwner, aiStatusOn);
      AiConsent.debugAccepted = true;
      await pumpHeader(t);
      await t.tap(find.byIcon(LucideIcons.sparkles300));
      await t.pumpAndSettle();
      expect(find.byType(AssistantConsentSheet), findsNothing);
      expect(find.byType(AssistantSheet), findsOneWidget);
      expect(server.aiCalls, isEmpty);
      await finish(t);
    });
  });

  group('الجرس والترس كما كانا في الرئيسيّة', () {
    testWidgets('الشارة = غير المقروء + المشتركون في خطر، والنقر يفتح الإشعارات',
        (t) async {
      await setUpActor(s1bSasOwner, aiStatusOff);
      await pumpHeader(t);
      // المشتركون في خطر الذين دخلوا القائمتين بعد آخر «تعليم الكلّ كمقروء» (٦ ديسمبر — رقم الجرس [AlertsService.fresh])
      AlertsService.fresh.value = 2;
      await t.runAsync(() => InboxService.add(AppNotification(
            id: 'n1',
            kind: NotificationKind.other,
            title: 'إشعار',
            body: 'نصّ',
            receivedAt: DateTime(2026, 10, 20, 9),
          )));
      await t.pump();
      expect(find.descendant(of: bell, matching: find.text('3')),
          findsOneWidget);
      await t.tap(bell);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(InboxScreen), findsOneWidget);
      await finish(t);
    });

    testWidgets('بلا شيءٍ جديد ⇒ لا شارة', (t) async {
      await setUpActor(s1bSasOwner, aiStatusOff);
      await pumpHeader(t);
      expect(find.descendant(of: bell, matching: find.byType(Text)),
          findsNothing);
      await finish(t);
    });

    testWidgets('الترس يفتح الإعدادات', (t) async {
      await setUpActor(s1bSasOwner, aiStatusOff);
      await pumpHeader(t);
      await t.tap(gear);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(SettingsScreen), findsOneWidget);
      await finish(t);
    });

    // ⚠️ `Semantics(excludeSemantics: true)` يُسقط نقرة الـInkWell تحته: زرٌّ
    // مسمّى بلا نقرة لا يفعّله TalkBack (كان الجرس والترس القديمان يُفعَّلان).
    testWidgets('قارئ الشاشة: الأزرار الثلاثة مسمّاةٌ ولها نقرة', (t) async {
      final semantics = t.ensureSemantics();
      await setUpActor(s1bSasOwner, aiStatusOn);
      await pumpHeader(t);
      for (final (f, name) in [
        (assistant, 'المساعد الذكي'),
        (bell, 'الإشعارات'),
        (gear, 'الإعدادات'),
      ]) {
        final data = t.getSemantics(f).getSemanticsData();
        expect(data.label, name);
        expect(data.flagsCollection.isButton, isTrue, reason: name);
        expect(data.hasAction(SemanticsAction.tap), isTrue, reason: name);
      }
      // نقرة قارئ الشاشة تفتح الإعدادات كالإصبع.
      t.semantics.tap(find.semantics.byLabel('الإعدادات'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(SettingsScreen), findsOneWidget);
      semantics.dispose();
      await finish(t);
    });

    testWidgets('قارئ الشاشة: المساعد المقفل «— مقفل» ونقرته رسالةٌ بلا طلب',
        (t) async {
      final semantics = t.ensureSemantics();
      await setUpActor(sasEmployee, aiStatusLocked);
      await pumpHeader(t);
      final data = t.getSemantics(assistant).getSemanticsData();
      expect(data.label, 'المساعد الذكي — مقفل');
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      final before = server.requests.length;
      t.semantics.tap(find.semantics.byLabel('المساعد الذكي — مقفل'));
      await t.pump();
      expect(find.textContaining('اطلبها من مديرك'), findsOneWidget);
      expect(find.byType(AssistantConsentSheet), findsNothing);
      expect(server.requests.length, before, reason: 'المقفل لا يجلب');
      await t.pump(const Duration(seconds: 3)); // مؤقّت رسالة القفل
      semantics.dispose();
      await finish(t);
    });

    testWidgets('شاشةٌ ضيّقة (٣٢٠) ⇒ المربّعات ٣٨ والفراغ ٦، وإلّا ٤٢ و٨',
        (t) async {
      await setUpActor(s1bSasOwner, aiStatusOn);
      await pumpHeader(t, width: 320);
      expect(t.getSize(gear), const Size(38, 38));
      expect(t.getRect(bell).left - t.getRect(gear).right, moreOrLessEquals(6));
      await finish(t);

      await setUpActor(s1bSasOwner, aiStatusOn);
      await pumpHeader(t, width: 390);
      expect(t.getSize(gear), const Size(42, 42));
      expect(t.getRect(bell).left - t.getRect(gear).right, moreOrLessEquals(8));
      await finish(t);
    });
  });

  testWidgets('المشتركون أثناء أوّل تحميل: العنوان والأزرار فوق الدوّارة',
      (t) async {
    await setUpActor(s1bSasOwner, aiStatusOn);
    final list = Completer<void>();
    server.holds['GET /api/v2/subscribers'] = list;
    await pumpSim(t, const SimVariant(390, dark: false),
        settle: false,
        home: (_) => SubscribersScreen(isActive: ValueNotifier<bool>(true)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    expect(find.text('المشتركون'), findsOneWidget);
    expect(assistant, findsOneWidget);
    expect(bell, findsOneWidget);
    final loading = [t.getRect(assistant), t.getRect(bell), t.getRect(gear)];
    list.complete();
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(t.takeException(), isNull);
    expect(find.byType(TopActions), findsOneWidget);
    expect([t.getRect(assistant), t.getRect(bell), t.getRect(gear)], loading,
        reason: 'الموضع نفسه قبل وصول القائمة وبعده');
    await finish(t);
  });

  // البحث صار يتشارك سطره مع الأزرار فيُختار أطول تلميحٍ يتّسع ([fittingHint]).
  // ⚠️ كان يُقاس بلا تباعد الحروف الموروث من bodyLarge (‎0.5) فيُختار ما «يتّسع»
  // ثمّ يُبتر: «اسم أو I…» في الأجهزة على ‎360.
  group('تلميح البحث يُقرأ كاملاً بكلّ عرضٍ وسلّم خطّ', () {
    for (final screen in ['subscribers', 'devices']) {
      testWidgets(screen, (t) async {
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        for (final w in [320.0, 340.0, 360.0, 375.0, 390.0, 414.0]) {
          for (final scale in [1.0, 1.2]) {
            t.platformDispatcher.textScaleFactorTestValue = scale;
            await setUpActor(s1bSasOwner, aiStatusOn);
            await pumpSim(t, SimVariant(w, dark: false),
                settle: false,
                home: (_) => screen == 'devices'
                    ? NetworkDevicesScreen(isActive: ValueNotifier<bool>(true))
                    : SubscribersScreen(isActive: ValueNotifier<bool>(true)));
            for (var i = 0; i < 20; i++) {
              await t.pump(const Duration(milliseconds: 100));
            }
            expect(t.takeException(), isNull, reason: '$screen @$w×$scale');
            final hints = [
              for (final e in find
                  .descendant(
                      of: find.byType(TextField).first,
                      matching: find.byType(RichText))
                  .evaluate())
                if ((e.renderObject! as RenderParagraph)
                        .text
                        .toPlainText()
                        .runes
                        .length >
                    1) // لا رمز أيقونة البحث
                  e.renderObject! as RenderParagraph,
            ];
            expect(hints, hasLength(1), reason: '$screen @$w×$scale');
            expect(hints.single.didExceedMaxLines, isFalse,
                reason: '$screen @$w×$scale: '
                    '«${hints.single.text.toPlainText()}» مبتور');
            await finish(t);
          }
        }
      });
    }
  });

  group('التبويبات الأربعة: الأزرار نفسها بالموضع نفسه', () {
    Future<void> settleShell(WidgetTester t, {int seconds = 3}) async {
      for (var i = 0; i < seconds * 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> openTab(WidgetTester t, String navKey) async {
      await t.tap(find.text(navKey.tr()).last);
      await settleShell(t);
    }

    /// موضع الأزرار الثلاثة في التبويب المعروض.
    Future<List<Rect>> rects(WidgetTester t) async {
      expect(find.byType(TopActions), findsOneWidget,
          reason: 'شريطٌ واحد في التبويب المعروض');
      return [t.getRect(assistant), t.getRect(bell), t.getRect(gear)];
    }

    testWidgets('المالك: الرئيسيّة والمشتركون والأجهزة و«قوائم أخرى»',
        (t) async {
      await setUpActor(s1bSasOwner, aiStatusOn);
      await pumpSim(t, const SimVariant(390, dark: false),
          settle: false, home: (_) => const MainShell());
      await settleShell(t);
      expect(t.takeException(), isNull);
      final home = await rects(t);
      // «الصفحات» في الرئيسيّة وفي كلّ تبويب (المالك ٢٢ أكتوبر: «زرّ التبديل بين الأدمنية والصفحات مو موجود بكلّ صفحات
      // التطبيق») — منذ ٧ نوفمبر سطر الشركة تحت العنوان (زرّ التبديل) لا مربّعٌ بجنب المساعد (المالك: «بتزاحم كبير»).
      final line = find.byKey(const ValueKey('header-switch'));
      expect(find.byIcon(Icons.swap_horiz_rounded), findsNothing);
      expect(line, findsOneWidget);
      expect(find.byType(TopActionChip), findsNWidgets(3), reason: 'المساعد · الجرس · الترس');

      for (final tab in ['nav.subscribers', 'nav.devices', 'nav.more']) {
        await openTab(t, tab);
        expect(t.takeException(), isNull, reason: tab);
        expect(await rects(t), home, reason: '$tab: الموضع نفسه حرفيّاً');
        expect(find.byIcon(Icons.swap_horiz_rounded), findsNothing, reason: '$tab: لا مربّع «الصفحات»');
        expect(line, findsOneWidget, reason: '$tab: سطر التبديل بكلّ تبويب');
        expect(t.getRect(line).top, greaterThan(home[0].top), reason: '$tab: تحت العنوان');
        expect(find.byType(TopActionChip), findsNWidgets(3), reason: tab);
      }
      // «قوائم أخرى»: لا بطاقة «كيف أسوّي؟» — المساعد زرّ الأعلى وحده (المالك ٢٠ أكتوبر).
      expect(find.text('كيف أسوّي؟'), findsNothing);
      // أربعة تبويبات لا تعني أربعة طلبات (مهلة الحال ٥ دقائق).
      expect(server.statusCalls, 1);
      expect(server.aiCalls, isEmpty);
      await finish(t);
    });

    testWidgets('موظّفٌ بلا مفاتيح: التبويبان المقفلان يحملان الأزرار بمكانها',
        (t) async {
      await setUpActor(s3ElEmpNone, aiStatusLocked);
      await pumpSim(t, const SimVariant(390, dark: false),
          settle: false, home: (_) => const MainShell());
      await settleShell(t);
      final home = await rects(t);
      for (final tab in ['nav.subscribers', 'nav.devices', 'nav.more']) {
        await openTab(t, tab);
        expect(t.takeException(), isNull, reason: tab);
        expect(await rects(t), home, reason: tab);
        expect(
            find.descendant(
                of: assistant, matching: find.byType(PermLockIcon)),
            findsOneWidget,
            reason: '$tab: المساعد مقفلٌ بمكانه');
      }
      await finish(t);
    });
  });
}

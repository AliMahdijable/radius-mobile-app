import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/archive_info.dart';
import 'package:rad_mysvcs/api/cards_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/core/widgets/permission_locked.dart';
import 'package:rad_mysvcs/screens/comms/comms_screen.dart';
import 'package:rad_mysvcs/screens/more_modules_screen.dart';
import 'package:rad_mysvcs/screens/reports/reports_hub_screen.dart';
import 'package:rad_mysvcs/screens/settlements/widgets/archive_bar.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

/// حرّاس الحجب بالصلاحيّة — **على الودجت لا على نصّ المصدر**.
///
/// ⚠️ كلّ حرّاس الصلاحيّات قبل اليوم كانت تقرأ نصّ الملفّ: تُمسك حذف
/// سطرٍ ولا تُمسك منطقاً يكذب. وهذه تبني الشجرة فعلاً وتسأل: هل يرى
/// هذا الموظّفُ هذا العنصر؟
///
/// والحالات منقولةٌ من فحصٍ حيٍّ على `admin@poox` (‏2026-10-04) بثلاثة
/// موظّفين حقيقيّين: الخادم يردّ 403 `PERMISSION_DENIED` لمن لا يملك
/// `settlements.view` — فالإخفاء هنا يوافق الخادم لا يسبقه.
void main() {
  tearDown(PermissionsService.debugReset);

  /// العدّ بالنوع لا بالنصّ: الترجمة لا تُحمَّل في بيئة الاختبار،
  /// ومطابقةُ نصٍّ تجعل الحارس رهينةَ ملفّ ترجمة.
  Future<void> show(WidgetTester t, {ArchiveInfo? archive}) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Directionality(
            textDirection: TextDirection.rtl,
            child: SingleChildScrollView(
              child: ArchiveBar(
                archive: archive,
                includeArchived: false,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
  }

  const full = ArchiveInfo(
    hidden: true,
    included: false,
    settlements: 3,
    lastNumber: 4,
  );

  group('حبّة «تسوية الحساب» في شريط الأرشيف', () {
    testWidgets('🚨 تختفي عن موظّفٍ بلا settlements.view', (t) async {
      // `qa_none` في الفحص الحيّ: يملك `reports.expenses` فيرى الصرفيات
      // والشريط، ولا يملك `settlements.view` فيردّ الخادم 403.
      PermissionsService.debugSet(
        isEmployee: true,
        permissions: const {'reports.expenses': true},
      );
      await show(t, archive: full);
      // حبّتان: «الحاليّة» و«مع الأرشيف». والثالثة محجوبة.
      expect(find.byType(ToneChip), findsNWidgets(2));
      // والشريط نفسه ظاهرٌ — الحجب للحبّة وحدها لا للسياق الذي يشرح
      // لماذا نقصت القائمة.
      expect(find.byType(ArchiveBar), findsOneWidget);
      expect(find.byType(Text), findsWidgets);
    });

    testWidgets('وتظهر لمن يملكها', (t) async {
      // `qa_view` في الفحص الحيّ.
      PermissionsService.debugSet(
        isEmployee: true,
        permissions: const {
          'reports.expenses': true,
          'settlements.view': true,
        },
      );
      await show(t, archive: full);
      expect(find.byType(ToneChip), findsNWidgets(3));
    });

    testWidgets('والمدير يراها دائماً', (t) async {
      PermissionsService.debugSet(isEmployee: false);
      await show(t, archive: full);
      expect(find.byType(ToneChip), findsNWidgets(3));
    });
  });

  group('الشريط لا يظهر بلا تسويات', () {
    testWidgets('🚨 صفر تسوياتٍ = لا شريط إطلاقاً', (t) async {
      PermissionsService.debugSet(isEmployee: false);
      await show(
        t,
        archive: const ArchiveInfo(
            hidden: false, included: false, settlements: 0),
      );
      expect(find.byType(ToneChip), findsNothing);
    });

    testWidgets('وغيابُ الوصف كلّه كذلك', (t) async {
      PermissionsService.debugSet(isEmployee: false);
      await show(t, archive: null);
      expect(find.byType(ToneChip), findsNothing);
    });
  });

  group('منفذ الاختبار نفسه', () {
    test('🚨 قبل الضبط تُرجع has قيمة true — فاختبارٌ ينسى الضبط يمرّ كاذباً',
        () {
      PermissionsService.debugReset();
      expect(PermissionsService.has('settlements.view'), isTrue,
          reason: 'سلوكٌ مقصود في الإنتاج، ومصيدةٌ في الاختبار');
    });

    test('وبعده يُحجب غير الممنوح', () {
      PermissionsService.debugSet(
        isEmployee: true,
        permissions: const {'reports.expenses': true},
      );
      expect(PermissionsService.has('reports.expenses'), isTrue);
      expect(PermissionsService.has('settlements.view'), isFalse);
      expect(PermissionsService.has('managers.edit'), isFalse);
    });

    test('والمدير يملك كلّ شيء', () {
      PermissionsService.debugSet(isEmployee: false);
      expect(PermissionsService.has('settlements.create'), isTrue);
      expect(PermissionsService.has('أيّ مفتاحٍ كان'), isTrue);
    });
  });

  // Pro: المدير الفرعيّ يُضبَط بصلاحيّات الساس المعياريّة (لا كامل الصلاحيّات).
  // دلالةٌ مختلفةٌ عن الموظّف: مفتاحٌ خارج خريطة الساس = مسموح (ميزةٌ تطبيقيّة).
  group('المدير الفرعيّ مقيَّدٌ بصلاحيّات الساس (Pro)', () {
    test('يختفي الممنوع، يظهر المسموح، والمفتاح خارج الخريطة مسموح', () {
      PermissionsService.debugSet(
        isEmployee: false,
        managerRestricted: true,
        managerCaps: const {
          'subscribers.delete': false,
          'subscribers.show_password': true,
          'subscribers.pay_debt': true,
        },
      );
      expect(PermissionsService.has('subscribers.delete'), isFalse);
      expect(PermissionsService.has('subscribers.show_password'), isTrue);
      expect(PermissionsService.has('subscribers.pay_debt'), isTrue);
      // خارج خريطة الساس (ميزةٌ تطبيقيّة لا يحكمها الساس) → مسموح افتراضاً
      expect(PermissionsService.has('settlements.view'), isTrue);
      expect(PermissionsService.isEmployee, isFalse);
    });

    test('hasAll/hasAny للمدير المقيَّد', () {
      PermissionsService.debugSet(
        isEmployee: false,
        managerRestricted: true,
        managerCaps: const {
          'subscribers.delete': false,
          'subscribers.edit': true,
        },
      );
      expect(
          PermissionsService.hasAll(
              const ['subscribers.edit', 'subscribers.delete']),
          isFalse);
      expect(
          PermissionsService.hasAny(
              const ['subscribers.delete', 'subscribers.edit']),
          isTrue);
      expect(PermissionsService.hasAll(const ['x.one', 'x.two']), isTrue);
    });

    test('super-admin غير مقيَّدٍ ولو مرّت خريطة', () {
      PermissionsService.debugSet(isEmployee: false);
      expect(PermissionsService.has('subscribers.delete'), isTrue);
    });

    // ٢١ ديسمبر — المالك: «خلي التطبيق ما يقفل التمديد على المدراء الفرعيّين». قائمة الساس قد تمنع prm_users_extend والساس يسمح.
    test('«التمديد» لا يُقفل على المدير الفرعيّ ولو منعه الساس، وبقيّة الصلاحيّات تبقى كما يقول الساس', () {
      PermissionsService.debugSet(
        isEmployee: false,
        managerRestricted: true,
        managerCaps: const {
          'subscribers.extend': false, // الساس يمنعه — ومع ذلك لا يُقفل عندنا
          'subscribers.activate': false, // التفعيل يبقى مقيَّداً (لم يُطلب فتحه)
          'subscribers.delete': false,
        },
      );
      expect(PermissionsService.has('subscribers.extend'), isTrue);
      expect(PermissionsService.has(PermissionsService.kExtend), isTrue);
      expect(PermissionsService.has('subscribers.activate'), isFalse);
      expect(PermissionsService.has('subscribers.delete'), isFalse);
      // «الكارتات» لا تُفتح بفتح التمديد — تبقى على القيمة الخام للساس (activate=false و extend=false ⇒ لا)
      expect(PermissionsService.canViewCards, isFalse);
    });

    test('مديرٌ فرعيّ مسموحٌ له التفعيل يرى الكارتات (القيمة الخام)، والتمديد مفتوحٌ دائماً', () {
      PermissionsService.debugSet(
        isEmployee: false,
        managerRestricted: true,
        managerCaps: const {'subscribers.activate': true, 'subscribers.extend': false},
      );
      expect(PermissionsService.canViewCards, isTrue);
      expect(PermissionsService.has('subscribers.extend'), isTrue);
    });

    test('استثناء التمديد للمدير الفرعيّ وحده — الموظّف ما زال محكوماً بصلاحيّاته', () {
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.activate': true});
      expect(PermissionsService.has('subscribers.extend'), isFalse);
    });
  });

  // ── بلاغ 2026-10-14: القوائم لا تختفي بالصلاحيّة — تبقى مقفلة بمكانها ──
  // العدّ بالنوع: البطاقتان خاصّتان بملفّيهما، فتُعرفان باسم نوعهما.
  Finder byTypeName(String name) =>
      find.byWidgetPredicate((w) => w.runtimeType.toString() == name);
  // ٣ ديسمبر («التصميم الاحترافي»): القسم صفٌّ (MoreRow) بلوحة مجموعته — وصفّه المكرَّر بـ«بانتظارك» لا يُعدّ
  final moduleCards = find.byWidgetPredicate((w) => w is MoreRow && !w.attention);

  /// بطاقة «واتساب وتلغرام» في «قوائم أخرى» (٢٠ نوفمبر): التبليغات وحالة الرسائل وتلغرام بنودٌ داخل «التواصل».
  Finder commsTile() => find.ancestor(of: find.byIcon(LucideIcons.messagesSquare300), matching: moduleCards);

  /// بنود «التواصل» بأقفالها: id ⇒ مقفل؟
  Map<String, bool> commsLocks() => {for (final e in buildCommsEntries()) e.module.id: e.module.isLocked};
  final reportCards = byTypeName('_ReportCard');

  /// المسارات المدفوعة بعد الأوّل — النقر المقفل يجب ألّا يزيدها.
  Future<List<Route<dynamic>>> showScreen(WidgetTester t, Widget screen) async {
    // شاشةٌ طويلة كي تُبنى كلّ البطاقات (ListView يبني الظاهر وحده).
    t.view.physicalSize = const Size(800, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final pushed = <Route<dynamic>>[];
    await t.pumpWidget(MaterialApp(
      navigatorObservers: [_PushSpy(pushed)],
      home: Directionality(textDirection: TextDirection.rtl, child: screen),
    ));
    await t.pump();
    pushed.clear(); // مسار home نفسه
    return pushed;
  }

  group('«قوائم أخرى» — المقفل يبقى بمكانه', () {
    tearDown(() {
      ProviderService.debugSet(null);
      CardsState.badge.value = null;
    });

    testWidgets('🚨 موظّف ساس بـreports.expenses: البقيّة مقفلة لا مخفيّة',
        (t) async {
      PermissionsService.debugSet(
        isEmployee: true,
        permissions: const {'reports.expenses': true},
      );
      await showScreen(t, const MoreModulesScreen());
      // كلّ بطاقات المدير الـ10 حاضرة (ساس: كلّ مفتاحٍ يُمنح؛ «التواصل» بطاقةٌ واحدة مكان ثلاث — ٢٠ نوفمبر)…
      expect(moduleCards, findsNWidgets(10));
      // …مفتوحٌ منها «التقارير» (expenses مفتاح تقرير) و«الصرفيات»، و«بوابة
      // المشترك» لكلّ موظّف (رمز الوكيل — ١٨ أكتوبر).
      expect(find.byType(PermLockIcon), findsNWidgets(10 - 3));
      // و«واتساب وتلغرام» مقفلةٌ بمكانها: كلّ بنودها مقفلة بلا مفاتيحها.
      expect(find.descendant(of: commsTile(), matching: find.byType(PermLockIcon)), findsOneWidget);
      expect(commsLocks().values, everyElement(isTrue));
      // ولا «لا صلاحيّات» فارغة.
      expect(find.text('more.empty_perms'), findsNothing);
    });

    testWidgets('🚨 النقر على بطاقةٍ مقفلة لا يفتح شاشة', (t) async {
      PermissionsService.debugSet(isEmployee: true);
      final pushed = await showScreen(t, const MoreModulesScreen());
      // كلّها مقفلة إلّا «بوابة المشترك» (رمز الوكيل لكلّ موظّف).
      expect(find.byType(PermLockIcon), findsNWidgets(9));
      await t.tap(moduleCards.first);
      await t.pump();
      expect(pushed, isEmpty, reason: 'المقفل لا يتنقّل ولا يطلب شيئاً');
      await t.pump(const Duration(seconds: 3)); // مؤقّت رسالة القفل
    });

    testWidgets('المدير: لا قفل، والبطاقات نفسها كما كانت', (t) async {
      PermissionsService.debugSet(isEmployee: false);
      await showScreen(t, const MoreModulesScreen());
      // + «استيراد / تصدير الديون» (٢٣ نوفمبر) — للمدير وحده، لا يظهر للموظّف (فعدّه في الاختبار أعلاه كما كان)
      expect(moduleCards, findsNWidgets(11));
      expect(find.byType(PermLockIcon), findsNothing);
      expect(commsTile(), findsOneWidget);
      expect(commsLocks().values, everyElement(isFalse));
      // والكارتات حين يقول الخادم enabled.
      CardsState.badge.value = const CardsBadge(enabled: true, remaining: 4);
      await t.pump();
      expect(moduleCards, findsNWidgets(12));
      expect(find.byType(PermLockIcon), findsNothing);
    });

    testWidgets('الكارتات مقفلةً بلا تفعيل/تمديد', (t) async {
      PermissionsService.debugSet(isEmployee: true);
      CardsState.badge.value = const CardsBadge(enabled: true, remaining: 4);
      await showScreen(t, const MoreModulesScreen());
      final tile = find.ancestor(
          of: find.byIcon(LucideIcons.tickets300), matching: moduleCards);
      expect(tile, findsOneWidget);
      expect(find.descendant(of: tile, matching: find.byType(PermLockIcon)),
          findsOneWidget);
      // بلا عدد المخزون — رقمٌ لا يملك أن يراه (٣ ديسمبر: الصفّ لا يعرض الوصف الثابت، ولا رقم بالمقفل).
      expect(find.descendant(of: tile, matching: find.textContaining(RegExp(r'[0-9٠-٩]'))), findsNothing);
    });

    testWidgets('🚨 موظّف ايرث لنك: «المدراء» مقفلٌ بمكانه (مفتاحاه يُمنحان منذ ٢٠ نوفمبر) ولا موظّفون',
        (t) async {
      ProviderService.debugSet('earthlink');
      PermissionsService.debugSet(isEmployee: true);
      await showScreen(t, const MoreModulesScreen());
      // «المدراء» لايرث لنك (el_managers.view/topup — لا managers.* التي كانت تفتح شاشة الساس): بمكانه مقفلاً
      final managers = find.ancestor(of: find.byIcon(LucideIcons.userCog300), matching: moduleCards);
      expect(managers, findsOneWidget);
      expect(find.descendant(of: managers, matching: find.byType(PermLockIcon)), findsOneWidget);
      expect(find.byIcon(LucideIcons.users300), findsNothing); // الموظّفون
      // وتحويل الرصيد لصاحب الحساب، والتبليغات (البثّ لا يُمنح له).
      expect(find.byIcon(LucideIcons.arrowRightLeft300), findsNothing);
      expect(commsLocks().containsKey('broadcast'), isFalse);
      // وتلغرام لصاحب الحساب كالويب (لا مفتاح صريح له — الدفعة ① ١٨ أكتوبر)، ولا قسم الواتساب (مفتاحاه لا يُمنحان).
      expect(commsLocks().keys, isNot(contains('telegram')));
      expect(commsLocks().keys, isNot(contains('wa_templates')));
      // و«بوابة المشترك» مفتوحةٌ له (رمز الوكيل — وسيط البوّابة ١٨ أكتوبر)…
      final portal = find.ancestor(
          of: find.byIcon(LucideIcons.smartphone300), matching: moduleCards);
      expect(portal, findsOneWidget);
      expect(find.descendant(of: portal, matching: find.byType(PermLockIcon)),
          findsNothing);
      // …والباقي (9، منها «المدراء») مقفلٌ كلّه بمكانه.
      expect(moduleCards, findsNWidgets(10));
      expect(find.byType(PermLockIcon), findsNWidgets(9));
    });

    // تدقيق ١٨ أكتوبر: تلغرام كان يظهر لموظّف ايرث لنك بـ`whatsapp.send` الضمنيّ
    // (تابعٌ لـ«إرسال واتساب») ويفتح إعداد البوت، والويب يخفيه (ownerOnly).
    // القاعدة الواحدة: لصاحب الحساب ما لم يوجد مفتاحٌ صريح.
    testWidgets('🚨 موظّف ايرث لنك بـ«إرسال واتساب»: لا تلغرام (لصاحب الحساب)',
        (t) async {
      ProviderService.debugSet('earthlink');
      PermissionsService.debugSet(isEmployee: true, permissions: const {
        'subscribers.send_whatsapp': true,
        'whatsapp.send': true,
      });
      await showScreen(t, const MoreModulesScreen());
      expect(commsLocks().keys, isNot(contains('telegram')));
      // «حالة الرسائل» تبقى له — رسائله هو: بندٌ مفتوح، فبطاقة «واتساب وتلغرام» مفتوحة.
      expect(commsLocks()['message_logs'], isFalse);
      expect(commsTile(), findsOneWidget);
      expect(find.descendant(of: commsTile(), matching: find.byType(PermLockIcon)), findsNothing);
    });

    testWidgets('موظّف ساس: تلغرام بمكانه في «التواصل» (مقفلاً بلا مفاتيحه) كما كان',
        (t) async {
      _offline();
      PermissionsService.debugSet(isEmployee: true);
      await showScreen(t, const CommsScreen());
      // شعار تلغرام (٦ ديسمبر — رموز القنوات «ب») بدل طائرة الورق العامّة
      final tile = find.ancestor(
          of: find.byIcon(ChannelIcons.telegram), matching: moduleCards);
      expect(tile, findsOneWidget);
      expect(find.descendant(of: tile, matching: find.byType(PermLockIcon)),
          findsOneWidget);
      await t.pump(const Duration(seconds: 3)); // ردود الخادم الوهميّ (المستثنون)
    });

    // الدفعة ①: «التبليغات» لايرث لنك كباقي الشركات — كانت مخفيّة (١٤ أكتوبر).
    testWidgets('🚨 مالك ايرث لنك: «التبليغات» بمكانها مفتوحةً حين يمنحها الخادم',
        (t) async {
      ProviderService.debugSet('earthlink');
      PermissionsService.debugSet(
        isEmployee: false,
        managerRestricted: true,
        managerCaps: const {'whatsapp.broadcast': true},
      );
      _offline();
      await showScreen(t, const CommsScreen());
      final tile =
          find.ancestor(of: find.byIcon(LucideIcons.megaphone300), matching: moduleCards);
      expect(tile, findsOneWidget, reason: 'لا مخفيّة');
      expect(find.descendant(of: tile, matching: find.byType(PermLockIcon)),
          findsNothing, reason: 'مفتوحة — لا قفل');
      expect(find.descendant(of: tile, matching: find.text('more.broadcast')), findsOneWidget);
      await t.pump(const Duration(seconds: 3)); // ردود الخادم الوهميّ (القنوات والمستثنون)
    });

    testWidgets('مالك ايرث لنك وخادمٌ لم يمنح البثّ بعد: بمكانها مقفلة',
        (t) async {
      ProviderService.debugSet('earthlink');
      PermissionsService.debugSet(
        isEmployee: false,
        managerRestricted: true,
        managerCaps: const {'whatsapp.broadcast': false},
      );
      _offline();
      await showScreen(t, const CommsScreen());
      final tile =
          find.ancestor(of: find.byIcon(LucideIcons.megaphone300), matching: moduleCards);
      expect(tile, findsOneWidget);
      expect(find.descendant(of: tile, matching: find.byType(PermLockIcon)),
          findsOneWidget);
    });

    // تدقيق البوّابة ٢٠٢٦-١٠-١٧ §2.7: لا بوّابة مشتركين لـFTTH، فإعدادات
    // «بوابة المشترك» تُحفظ ولا يقرؤها أحد. البطاقة تبقى بمكانها مقفلةً
    // **بالسبب** — لا مخفيّة، ولا «اطلبها من مديرك». (وايرث لنك كانت مثلها
    // حتى وسيط البوّابة ١٨ أكتوبر — الحالة التالية.)
    testWidgets(
        '🚨 مالك ftth: «بوابة المشترك» بمكانها «غير متوفّرة لشركتك بعد»',
        (t) async {
      ProviderService.debugSet('ftth');
      PermissionsService.debugSet(isEmployee: false);
      final pushed = await showScreen(t, const MoreModulesScreen());
      final tile = find.ancestor(
          of: find.byIcon(LucideIcons.smartphone300), matching: moduleCards);
      expect(tile, findsOneWidget, reason: 'بمكانها لا مخفيّة');
      expect(find.descendant(of: tile, matching: find.byType(PermLockIcon)),
          findsOneWidget);
      expect(
          find.descendant(
              of: tile, matching: find.text('portal.unavailable_company')),
          findsOneWidget,
          reason: 'السبب مكان الوصف');
      // المالك يملك كلّ شيء — لا قفل غيرها.
      expect(find.byType(PermLockIcon), findsOneWidget);

      await t.tap(tile);
      await t.pump();
      expect(pushed, isEmpty, reason: 'لا شاشة تحفظ ما لا يُقرأ');
      // الإشعار يقول السبب (البطاقة + الإشعار) لا «اطلبها من مديرك».
      expect(find.text('portal.unavailable_company'), findsNWidgets(2));
      expect(find.text('locked.toast'), findsNothing);
      await t.pump(const Duration(seconds: 3)); // مؤقّت رسالة القفل
    });

    // وسيط البوّابة (١٨ أكتوبر، الخادم fdcc2d7): البوّابة موحّدة لكلّ
    // المزوّدين — مشتركو ايرث لنك يدخلون برمز وكيلهم. فالبطاقة مفتوحة.
    testWidgets('🚨 مالك ايرث لنك: «بوابة المشترك» مفتوحةٌ وتفتح الشاشة',
        (t) async {
      _offline();
      ProviderService.debugSet('earthlink');
      PermissionsService.debugSet(isEmployee: false);
      final pushed = await showScreen(t, const MoreModulesScreen());
      final tile = find.ancestor(
          of: find.byIcon(LucideIcons.smartphone300), matching: moduleCards);
      expect(tile, findsOneWidget);
      expect(find.descendant(of: tile, matching: find.byType(PermLockIcon)),
          findsNothing);
      expect(find.text('portal.unavailable_company'), findsNothing);
      // ٣ ديسمبر («التصميم الاحترافي»): الصفّ اسمٌ وحاله الحيّ — الوصف الثابت يجده البحث لا الصفّ.
      expect(find.descendant(of: tile, matching: find.text('portal.subtitle_more')), findsNothing);
      await t.tap(tile);
      await t.pump();
      expect(pushed, hasLength(1), reason: 'تُفتح «بوابة المشترك»');
      await t.pump(const Duration(seconds: 1)); // ردود الخادم الوهميّ
    });

    // رمز الوكيل يحتاجه كلّ موظّف ليعطيه للمشترك، والخادم يعطيه بلا
    // صلاحيّة — فالبطاقة مفتوحة، والتخصيص داخلها مقفلٌ بـsettings.edit.
    testWidgets('موظّف ساس بلا settings.edit: البوّابة مفتوحة (رمز الوكيل)',
        (t) async {
      _offline();
      PermissionsService.debugSet(isEmployee: true);
      final pushed = await showScreen(t, const MoreModulesScreen());
      final tile = find.ancestor(
          of: find.byIcon(LucideIcons.smartphone300), matching: moduleCards);
      expect(find.descendant(of: tile, matching: find.byType(PermLockIcon)),
          findsNothing);
      // ٣ ديسمبر («التصميم الاحترافي»): الصفّ اسمٌ وحاله الحيّ — الوصف الثابت يجده البحث لا الصفّ.
      expect(find.descendant(of: tile, matching: find.text('portal.subtitle_more')), findsNothing);
      expect(find.text('portal.unavailable_company'), findsNothing);
      await t.tap(tile);
      await t.pump();
      expect(pushed, hasLength(1));
      await t.pump(const Duration(seconds: 1)); // ردود الخادم الوهميّ
    });
  });

  group('للشركة بوّابة مشتركين؟', () {
    tearDown(() => ProviderService.debugSet(null));

    test('SAS4 وايرث لنك نعم (وسيط البوّابة) · FTTH لا', () {
      // SAS4 (ومنه ساس `ftth` فايبر الجزيرة) بلا provider في `/api/auth/me`.
      ProviderService.debugSet(null);
      expect(ProviderService.hasSubscriberPortal, isTrue);
      ProviderService.debugSet('earthlink');
      expect(ProviderService.hasSubscriberPortal, isTrue);
      ProviderService.debugSet('ftth');
      expect(ProviderService.isFtth, isTrue);
      expect(ProviderService.hasSubscriberPortal, isFalse);
    });

    test('رمز QR/رابط المعلومات: كلّ شركةٍ لها بوّابة (٧ نوفمبر — «qr كود لبقية الشركات») · FTTH القديم لا', () {
      // الدخول بالرمز (/api/portal/qr-login) وبطاقة الرابط (/api/user-info — من جلسة الوسيط) لكلّ الشركات بالخادم.
      for (final p in [null, 'earthlink', 'fiberx', 'nabd', 'accessgate', 'watani']) {
        ProviderService.debugSet(p);
        expect(ProviderService.hasPortalQrCard, isTrue, reason: '$p');
      }
      ProviderService.debugSet('ftth');
      expect(ProviderService.hasPortalQrCard, isFalse);
    });
  });

  group('مركز التقارير — المقفل يبقى بمكانه', () {
    // المدير يسأل الخادم عن بطاقة «ديون المحذوفين» (تظهر حين تُفعَّل) — ٤٠٤ هنا ⇒ لا بطاقة.
    setUp(_offline);
    tearDown(() => ProviderService.debugSet(null));

    bool lockedCard(IconData icon) {
      final card = find.ancestor(of: find.byIcon(icon), matching: reportCards);
      return find
          .descendant(of: card, matching: find.byType(PermLockIcon))
          .evaluate()
          .isNotEmpty;
    }

    testWidgets(
        '🚨 موظّف ايرث لنك بلا reports.activations: بطاقتان من ثلاث مقفلتان',
        (t) async {
      ProviderService.debugSet('earthlink');
      PermissionsService.debugSet(
        isEmployee: true,
        permissions: const {'reports.activity_log': true},
      );
      final pushed = await showScreen(t, const ReportsHubScreen());
      // 6 تقارير عامّة («توزيع الباقات» #٥ بمفتاح الماليّ؛ «التفعيلات» و«اليوميّة» بطاقةٌ واحدة منذ ٢٢ نوفمبر؛ و«ديون المدراء» تخدم
      // ايرث لنك منذ ٢٣ نوفمبر — مقفلةٌ بمكانها بلا مفتاحها، كانت مخفيّة) + 2 لايرث لنك («سجلّ ايرث لنك» أُلغي ٣ نوفمبر 929c76eb).
      expect(reportCards, findsNWidgets(8));
      expect(lockedCard(LucideIcons.flaskConical300), isTrue); // التجريبي
      expect(lockedCard(LucideIcons.package300), isTrue); // حسب الباقة
      expect(lockedCard(LucideIcons.chartPie300), isTrue); // توزيع الباقات (reports.financial)
      expect(lockedCard(LucideIcons.users300), isTrue); // ديون المدراء (reports.manager_debts)
      // السجلّ العامّ مفتوحٌ بـactivity_log.
      expect(find.byType(PermLockIcon), findsNWidgets(7));
      await t.tap(find.ancestor(
          of: find.byIcon(LucideIcons.flaskConical300), matching: reportCards));
      await t.pump();
      expect(pushed, isEmpty);
      await t.pump(const Duration(seconds: 3));
    });

    // «التفعيلات» و«التفعيلات اليوميّة» بطاقةٌ واحدة منذ ٢٢ نوفمبر (التقرير الموحّد) ⇒ ستٌّ لا سبع
    testWidgets('موظّف ساس بلا مفاتيح: كلّ التقارير الستّ مقفلة', (t) async {
      PermissionsService.debugSet(isEmployee: true);
      await showScreen(t, const ReportsHubScreen());
      expect(reportCards, findsNWidgets(6));
      expect(find.byType(PermLockIcon), findsNWidgets(6));
      expect(find.text('reports.empty_perms'), findsNothing);
      // «تقارير الأرصدة» تسأل الخادم للموظّف أيضاً (كرتها يظهر له مقفلاً حين تُفتح لصفحته) — مؤقّت Dio الصفريّ يحتاج زمناً يمضي.
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(reportCards, findsNWidgets(6));
    });

    testWidgets('المدير: لا قفل', (t) async {
      PermissionsService.debugSet(isEmployee: false);
      await showScreen(t, const ReportsHubScreen());
      // ردّ بطاقة ديون المحذوفين — مؤقّتات Dio الصفريّة تحتاج زمناً يمضي.
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(reportCards, findsNWidgets(6));
      expect(find.byType(PermLockIcon), findsNothing);
    });
  });
}

class _PushSpy extends NavigatorObserver {
  _PushSpy(this.pushed);
  final List<Route<dynamic>> pushed;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      pushed.add(route);
}

/// بلا شبكة: الشاشة التي يفتحها النقر تسأل خادمها فتأخذ ٤٠٤ فوراً — لا
/// نداء حقيقيّ ولا مؤقّتٌ معلَّق بعد نهاية الاختبار.
class _Offline implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async =>
      ResponseBody.fromString('{"success":false}', 404, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  void close({bool force = false}) {}
}

/// ما تحتاجه شاشةٌ تُفتح بالنقر: خزنةٌ وهميّة وخادمٌ بلا شبكة.
void _offline() {
  FlutterSecureStorage.setMockInitialValues({});
  ApiClient.dio.httpClientAdapter = _Offline();
}

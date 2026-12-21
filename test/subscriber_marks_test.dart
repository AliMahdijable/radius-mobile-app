import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/auto_activate_api.dart';
import 'package:rad_mysvcs/api/auto_extend_api.dart';
import 'package:rad_mysvcs/api/debt_cutoff_api.dart';
import 'package:rad_mysvcs/api/debt_cutoff_schedule_api.dart';
import 'package:rad_mysvcs/api/disable_schedule_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_mode.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/services/subscriber_marks.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'employee_ledger/ledger_fixture.dart' show LedgerDiskLoader;

/// علامات المشترك بجانب اسمه (١٧ ديسمبر — المالك: «اضافة علامة امام المشتركين الي بيه اطفاء مجدول الي بي اطفاء محدد الي بي تفعيل تلقائي…
/// مع امكانيه النقر ع العلامه وشرح شنو تخص»، ثمّ «تمام هاهيه اشتغل» ⇒ ستّ): العلامات من مصادرها الحقيقيّة (بوّابات الأقسام وقائمة
/// «مواعيد الإيقاف»)، والمختصر والمتوسط والكارت، والنقر يشرح، ولا نداءَ «مواعيد الإيقاف» لمن لا يراها.
final _h = DateTime.now().millisecondsSinceEpoch;
const _day = 86400000;

Subscriber _sub(String idx, String user, {String first = 'علي', String last = 'حسن', String? company, num balance = 0}) {
  final s = Subscriber.fromJson({
    'idx': idx,
    'username': user,
    'firstname': first,
    'lastname': last,
    'expiration': '2027-01-20 10:00:00',
    'remaining_days': 30,
    'profile_name': 'FIBER 35',
    'enabled': 1,
    'balance': balance,
  });
  return company == null ? s : s.withCompany(company);
}

void _seed({bool dcView = true, bool dcOn = true, bool aaOn = true, bool axOn = true, bool dsOn = true}) {
  // ٢١ ديسمبر: العلامات من القائمة الكاملة ([DsMarksList]) — البوّابة تسأل بلا صفوف (`?idx=-`)
  DisableScheduleState.gate.value = DsList(available: dsOn, supported: true);
  DsMarksList.current.value = DsList.fromJson({
    'data': {
      'available': dsOn,
      'supported': true,
      'items': [
        {'id': 1, 'idx': '101', 'username': 'a@x', 'kind': 'daily', 'start': '22:00', 'end': '06:00', 'status': 'active', 'state': 'waiting', 'summary': 'يوميّاً 10:00 م ⇠ 6:00 ص', 'state_text': 'ينتظر موعده'},
        {'id': 2, 'idx': '105', 'username': 'gone@x', 'kind': 'once', 'status': 'done', 'state': 'done', 'summary': 'مرّة واحدة', 'state_text': 'انتهى'},
      ],
    },
  });
  AutoActivateState.gate.value = AaList.fromJson({
    'enabled': aaOn,
    'supported': true,
    'rules': [
      {'idx': '103', 'username': 'c@x', 'mode': 'expiry', 'payment': 'cash', 'enabled': true, 'nextAt': DateTime.fromMillisecondsSinceEpoch(_h + 3 * _day).toUtc().toIso8601String(), 'skipped': false},
      {'idx': '106', 'username': 'off@x', 'mode': 'expiry', 'payment': 'cash', 'enabled': false},
    ],
  });
  AutoExtendState.gate.value = AxList.fromJson({
    'enabled': axOn,
    'supported': true,
    'rules': [
      {'idx': '104', 'username': 'd@x', 'enabled': true, 'hour': 23, 'times': 3, 'done': 1, 'nextAt': DateTime.fromMillisecondsSinceEpoch(_h + _day).toUtc().toIso8601String()},
    ],
  });
  DebtCutoffState.gate.value = DcMe.fromJson({'feature_enabled': dcOn, 'can_manage': true, 'can_toggle': true, 'can_view': dcView});
  DcUpcomingMarks.current.value = DcSchedule.fromJson({
    'enabled': true,
    'items': [
      // «إيقاف بتاريخ» لـ102، و«موعد تسديد — تذكير فقط» لـ107، ومهلة الدين لـ108 ولـ101 (ومعه جدوله)
      {'kind': 'manual', 'status': 'pending', 'bucket': 'upcoming', 'sub': '102', 'idx': '102', 'username': 'b@x', 'id': 7, 'at': DateTime.fromMillisecondsSinceEpoch(_h + 2 * _day).toUtc().toIso8601String(), 'mode': 'disable'},
      {'kind': 'due', 'status': 'pending', 'bucket': 'upcoming', 'sub': '107', 'idx': '107', 'username': 'e@x', 'id': 8, 'at': DateTime.fromMillisecondsSinceEpoch(_h + 5 * _day).toUtc().toIso8601String(), 'mode': 'remind'},
      {'kind': 'grace', 'status': 'warn', 'bucket': 'today', 'sub': '108', 'idx': '108', 'username': 'f@x', 'at': DateTime.fromMillisecondsSinceEpoch(_h + 3600000).toUtc().toIso8601String(), 'mode': 'auto'},
      {'kind': 'grace', 'status': 'disabled', 'bucket': 'disabled', 'sub': '101', 'idx': '101', 'username': 'a@x', 'at': DateTime.fromMillisecondsSinceEpoch(_h - _day).toUtc().toIso8601String(), 'mode': 'auto'},
    ],
  });
}

void _reset() {
  DisableScheduleState.reset();
  AutoActivateState.reset();
  AutoExtendState.reset();
  DebtCutoffState.reset();
  DcUpcomingMarks.reset();
  DcUpcomingMarks.debugFetch = null;
  SubscriberMarks.debugOverride = null;
  SubscriberMarks.resetCompanies();
  SubscriberMarks.debugInvalidate();
}

List<SubMarkKind> _kinds(Subscriber s) => SubscriberMarks.of(s).map((m) => m.kind).toList();

void main() {
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    _reset();
  });
  tearDown(_reset);

  group('الفهرس من المصادر', () {
    test('كلّ علامةٍ من مصدرها — بالرقم أو باليوزر، وبترتيبٍ ثابت (الإيقاف أوّلاً ثمّ التلقائيّ)', () {
      _seed();
      expect(_kinds(_sub('101', 'a@x')), [SubMarkKind.disableSchedule, SubMarkKind.debtAuto]);
      expect(_kinds(_sub('102', 'b@x')), [SubMarkKind.dcManual]);
      expect(_kinds(_sub('103', 'c@x')), [SubMarkKind.autoActivate]);
      expect(_kinds(_sub('104', 'd@x')), [SubMarkKind.autoExtend]);
      expect(_kinds(_sub('107', 'e@x')), [SubMarkKind.dueRemind]);
      expect(_kinds(_sub('108', 'f@x')), [SubMarkKind.debtAuto]);
      // باليوزر وحده (رقمٌ آخر) — والحروف الكبيرة لا تهمّ
      expect(_kinds(_sub('999', 'C@X')), [SubMarkKind.autoActivate]);
    });

    test('بلا علامة: جدولٌ انتهى، قاعدةٌ متوقّفة، مشتركٌ بلا شيء، وصفّ «كل الشركات»', () {
      _seed();
      expect(SubscriberMarks.of(_sub('105', 'gone@x')), isEmpty);
      expect(SubscriberMarks.of(_sub('106', 'off@x')), isEmpty);
      expect(SubscriberMarks.of(_sub('200', 'none@x')), isEmpty);
      expect(SubscriberMarks.of(_sub('101', 'a@x', company: 'supernet:2')), isEmpty);
    });

    test('قسمٌ مطفأ لصفحتي أو «مواعيد الإيقاف» لا أراها ⇒ علاماته غائبة والبقيّة كما هي', () {
      _seed(dcView: false, aaOn: false);
      expect(_kinds(_sub('101', 'a@x')), [SubMarkKind.disableSchedule]);
      expect(SubscriberMarks.of(_sub('102', 'b@x')), isEmpty);
      expect(SubscriberMarks.of(_sub('103', 'c@x')), isEmpty);
      expect(_kinds(_sub('104', 'd@x')), [SubMarkKind.autoExtend]);
      _reset();
      _seed(dsOn: false, axOn: false, dcOn: false);
      expect(SubscriberMarks.of(_sub('101', 'a@x')), isEmpty);
      expect(SubscriberMarks.of(_sub('104', 'd@x')), isEmpty);
      expect(_kinds(_sub('103', 'c@x')), [SubMarkKind.autoActivate]);
    });

    test('سطر كلّ علامة: الموعد بكلماته، و«تذكير فقط» بلا إيقاف، والموقوف بالدين منذ، وملخّص الجدول من الخادم', () {
      _seed();
      String line(Subscriber s, SubMarkKind k) => SubscriberMarks.of(s).firstWhere((m) => m.kind == k).line;
      expect(line(_sub('101', 'a@x'), SubMarkKind.disableSchedule), 'يوميّاً 10:00 م ⇠ 6:00 ص · ينتظر موعده');
      expect(line(_sub('101', 'a@x'), SubMarkKind.debtAuto), startsWith('موقوفٌ بسبب الدين منذ'));
      expect(line(_sub('102', 'b@x'), SubMarkKind.dcManual), allOf(startsWith('يُوقَف '), contains('إن لم يسدّد')));
      expect(line(_sub('107', 'e@x'), SubMarkKind.dueRemind), allOf(startsWith('تذكيرٌ بالتسديد'), endsWith('(بلا إيقاف)')));
      expect(line(_sub('108', 'f@x'), SubMarkKind.debtAuto), contains('(مهلة الدين)'));
      expect(line(_sub('103', 'c@x'), SubMarkKind.autoActivate), startsWith('يتفعّل تلقائياً'));
    });

    test('الفهرس يتبع المصدر فوراً، و[SubscriberMarks.warm] يبلّغ الكروت بعد الجلب — والكرت لا يستمع للبوّابات (لا جلب منه)', () async {
      _seed();
      expect(_kinds(_sub('102', 'b@x')), [SubMarkKind.dcManual]);
      DcUpcomingMarks.current.value = DcSchedule.fromJson({'enabled': true, 'items': <Object>[]});
      expect(SubscriberMarks.of(_sub('102', 'b@x')), isEmpty);
      expect(identical(SubscriberMarks.changes, SubscriberMarks.version), isTrue);
      DcUpcomingMarks.debugFetch = () async => DcResult(data: DcSchedule.fromJson({'enabled': true, 'items': <Object>[]})!);
      final before = SubscriberMarks.version.value;
      await SubscriberMarks.warm(force: true);
      expect(SubscriberMarks.version.value, greaterThan(before));
    });

    test('«مواعيد الإيقاف» لا تُطلب لمن لا يراها أو قسمه مطفأ — وتُطلب مرّةً بمدّتها لمن يراها', () async {
      var calls = 0;
      DcUpcomingMarks.debugFetch = () async {
        calls++;
        return DcResult(data: DcSchedule.fromJson({'enabled': true, 'items': <Object>[]})!);
      };
      DebtCutoffState.gate.value = DcMe.fromJson({'feature_enabled': true, 'can_view': false});
      await DcUpcomingMarks.ensureFresh();
      DebtCutoffState.gate.value = DcMe.fromJson({'feature_enabled': false, 'can_view': true});
      await DcUpcomingMarks.ensureFresh();
      expect(calls, 0);
      DebtCutoffState.gate.value = DcMe.fromJson({'feature_enabled': true, 'can_view': true});
      await DcUpcomingMarks.ensureFresh();
      await DcUpcomingMarks.ensureFresh();
      expect(calls, 1, reason: 'المرّة الثانية ضمن مدّتها');
      await DcUpcomingMarks.ensureFresh(force: true);
      expect(calls, 2);
    });
  });

  group('الكرت والنقر', () {
    Widget app(Widget child, {double textScale = 1}) => EasyLocalization(
          supportedLocales: const [Locale('ar'), Locale('en')],
          path: 'assets/translations',
          startLocale: const Locale('ar'),
          fallbackLocale: const Locale('ar'),
          saveLocale: false,
          assetLoader: const LedgerDiskLoader(),
          child: Builder(
            builder: (c) => MaterialApp(
              locale: c.locale,
              supportedLocales: c.supportedLocales,
              localizationsDelegates: c.localizationDelegates,
              builder: (ctx, w) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(textScale)), child: w!),
              home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: child)),
            ),
          ),
        );

    Future<void> pump(WidgetTester t, Widget w, {double width = 400, double textScale = 1}) async {
      await EasyLocalization.ensureInitialized();
      t.view.physicalSize = Size(width, 1800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(w, textScale: textScale));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    for (final mode in SubscriberCardMode.values) {
      testWidgets('${mode.name}: العلامات بجانب الاسم، ونقرتها تشرح ولا تفتح المشترك — و«فتح صفحة المشترك» من الورقة', (t) async {
        _seed();
        SubscriberCardModePref.mode.value = mode;
        addTearDown(() => SubscriberCardModePref.mode.value = SubscriberCardMode.card);
        var opened = 0;
        final s = _sub('101', 'a@x', first: 'منتظر', last: 'عادل');
        await pump(t, ListView(children: [SubscriberCardV3(sub: s, selected: false, onLongPress: () {}, onTap: () => opened++, mode: mode)]));
        expect(find.byKey(const ValueKey('sub-mark-disableSchedule')), findsOneWidget);
        expect(find.byKey(const ValueKey('sub-mark-debtAuto')), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('sub-marks')));
        await t.pumpAndSettle();
        expect(opened, 0, reason: 'نقرة العلامة تشرح، لا تفتح المشترك');
        expect(find.byKey(const ValueKey('sub-marks-sheet')), findsOneWidget);
        expect(find.text('تعطيل مجدول'), findsWidgets);
        expect(find.text('إيقاف تلقائي للدين'), findsWidgets);
        expect(find.text('يوميّاً 10:00 م ⇠ 6:00 ص · ينتظر موعده'), findsOneWidget);
        await t.tap(find.text('فتح صفحة المشترك'));
        await t.pumpAndSettle();
        expect(opened, 1);
        expect(find.byKey(const ValueKey('sub-marks-sheet')), findsNothing);
        // النقر على الاسم نفسه يفتح المشترك كما كان
        await t.tap(find.textContaining('منتظر'));
        await t.pumpAndSettle();
        expect(opened, 2);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('أضيق هاتف بخطٍّ ×1.2: ستّ علامات بالأنماط الثلاثة بلا فيضٍ ولا قصّ للاسم', (t) async {
      _seed();
      SubscriberMarks.debugOverride = {
        'a@x': [
          for (final k in SubMarkKind.values) SubMark(k, 'سطر'),
        ],
      };
      addTearDown(() => SubscriberCardModePref.mode.value = SubscriberCardMode.card);
      final s = _sub('101', 'a@x', first: 'عبد الرحمن عبد الكريم', last: 'الموسوي', balance: -25000);
      for (final mode in SubscriberCardMode.values) {
        SubscriberCardModePref.mode.value = mode;
        await pump(t, ListView(children: [SubscriberCardV3(sub: s, selected: false, onLongPress: () {}, onTap: () {}, mode: mode)]), width: 320, textScale: 1.2);
        expect(t.takeException(), isNull, reason: mode.name);
        for (final k in SubMarkKind.values) {
          expect(find.byKey(ValueKey('sub-mark-${k.name}')), findsOneWidget, reason: '${mode.name} ${k.name}');
        }
      }
    });

    testWidgets('بلا علامات: لا شيء جديد بالكرت (لا مساحة ولا نقر)', (t) async {
      _seed();
      await pump(t, ListView(children: [SubscriberCardV3(sub: _sub('200', 'none@x'), selected: false, onLongPress: () {}, onTap: () {})]));
      expect(find.byKey(const ValueKey('sub-marks')), findsNothing);
    });
  });
}

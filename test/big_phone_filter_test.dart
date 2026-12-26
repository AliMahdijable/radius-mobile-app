// فلتر «رقم الهاتف» للحساب الكبير (٢٥ ديسمبر ٢٠٢٦ — المالك: «تمام موافق كمل»): القائمة صفحةٌ من الساس فلا تُعدّ على الجهاز — الخادم يعدّ
// لتبويب الشاشة وبحثها (`/api/v2/subscribers-summary?phone_tab=`) والصفحة تُرشَّح عنده (`?phone=`). «بلا رقم» هناك = حقل الهاتف فارغٌ
// بالشركة ولا رقم ثانٍ عندنا.
// - الطلب والقراءة (BigSubscribersApi): الاستعلام، وكلّ حالٍ يجيب بها الخادم — ولا صفر مزعوم.
// - القاعدة (PhoneFilters.bigView): ما تعرضه الورقة ورأس العمود.
// - الشاشة: القسم يظهر بعد جواب الخادم وحده، والفلتر صفحةٌ منه، وما لا يدعمه التبويب لا يُرسل.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/phone_filter_head.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_table_row.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/phone_filter.dart';
import 'package:rad_mysvcs/services/subscriber_contacts_index.dart';
import 'package:rad_mysvcs/models/subscriber.dart';

import 'support/phone_filter_demo.dart';
import 'visual_perm/visual_perm_harness.dart';

Finder get _sheet => find.byWidgetPredicate((w) => w.runtimeType.toString() == '_ManagerFilterSheet');
const _tagKey = ValueKey('result-filter-tag');
const _noteKey = ValueKey('phone-sheet-note');
const _bigNote = 'بالقائمة الكبيرة: «بلا رقم» = حقل الهاتف فارغ بالشركة ولا رقم ثانٍ له، ومع الفلتر تُرتَّب القائمة برقم الهاتف';

Map<String, Object?> _counts(Map<String, String> q, {bool approx = false}) =>
    {'tab': q['phone_tab'], 'total': 6000, 'none': 1702, 'has': 4298, 'second': 22, if (approx) 'approx': true};

Future<void> _openSheet(WidgetTester t) async {
  await t.tap(find.byIcon(Icons.tune_rounded).first);
  await pfSettle(t);
  expect(_sheet, findsOneWidget);
}

/// فتحٌ بلا انتظارٍ طويل (طلبٌ معلَّق بالخلفيّة).
Future<void> _openSheetQuick(WidgetTester t) async {
  await t.tap(find.byIcon(Icons.tune_rounded).first);
  for (var i = 0; i < 3; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
  expect(_sheet, findsOneWidget);
}

Future<void> _pick(WidgetTester t, PhoneFilter f) async {
  final chip = find.byKey(ValueKey('phone-sheet-${f.name}'));
  await t.ensureVisible(chip);
  await t.pump();
  await t.tap(chip);
  await t.pump(const Duration(milliseconds: 300));
}

Future<void> _apply(WidgetTester t) async {
  await t.tap(find.text('تطبيق').last);
  await pfSettle(t);
}

Set<String> _shownUsers(WidgetTester t) => {
      for (final c in t.widgetList<SubscriberCardV3>(find.byType(SubscriberCardV3))) c.sub.username,
      for (final r in t.widgetList<SubscriberTableRow>(find.byType(SubscriberTableRow))) r.sub.username,
    };

String _noteText(WidgetTester t) => t.widget<Text>(find.byKey(_noteKey)).data ?? '';
Finder get _phoneBtn => find.byKey(PhoneFilterHeadButton.buttonKey);

/// حسابٌ كبير (٦٠٠٠) على الخادم التجريبيّ؛ [phone] ما يجيب به عن `phone_tab` (null ⇒ خادمٌ أقدم).
Future<void> _big(WidgetTester t, {Map<String, Object?> Function(Map<String, String> q)? phone}) async {
  await t.runAsync(pfSetUp);
  PfServer.bigTotal = 6000;
  PfServer.bigPhone = phone;
  BigSubscribersApi.debugSetBig(6000);
}

void main() {
  group('القاعدة', () {
    tearDown(pfTearDown);

    test('ما تعرضه الورقة ورأس العمود: قبل الوصول، غير مدعوم، تعذّر، دقيق، تقريبيّ («≈»)', () {
      var v = PhoneFilters.bigView(null);
      expect([v.ready, v.counts, v.note], [false, null, 'جارٍ عدّ أرقام الهواتف…']);
      expect(v.labelOf(PhoneFilter.none), 'بلا رقم', reason: 'بلا عدٍّ ما دام غير معروف');

      v = PhoneFilters.bigView(BigPhoneCounts.fromJson({'tab': 'near_expiry', 'unsupported': true}));
      expect([v.ready, v.note], [false, 'لا يعمل مع هذا التبويب بالقوائم الكبيرة — اختر «الكل» أو تبويب حالة']);

      v = PhoneFilters.bigView(BigPhoneCounts.fromJson({'tab': 'all', 'unavailable': true}));
      expect([v.ready, v.note], [false, 'تعذّر الآن عدّ أرقام الهواتف من الشركة — حدّث القائمة']);
      v = PhoneFilters.bigView(const BigPhoneCounts.failed());
      expect([v.ready, v.note], [false, 'تعذّر الآن عدّ أرقام الهواتف من الشركة — حدّث القائمة']);

      v = PhoneFilters.bigView(BigPhoneCounts.fromJson({'tab': 'all', 'total': 6000, 'none': 1702, 'has': 4298, 'second': 22}));
      expect(v.ready, isTrue);
      expect(v.counts, {PhoneFilter.has: 4298, PhoneFilter.none: 1702, PhoneFilter.second: 22});
      expect([for (final f in PhoneFilter.values) v.labelOf(f)], ['لديه رقم (4298)', 'بلا رقم (1702)', 'لديه رقم ثانٍ (22)']);
      expect(v.note, _bigNote);

      v = PhoneFilters.bigView(BigPhoneCounts.fromJson({'tab': 'all', 'total': 10, 'none': 4, 'has': 6, 'second': 1, 'approx': true}));
      expect([for (final f in PhoneFilter.values) v.labelOf(f)], ['لديه رقم (≈6)', 'بلا رقم (≈4)', 'لديه رقم ثانٍ (≈1)']);
      expect(v.note, '$_bigNote — والأعداد تقريبيّة');
    });

    test('ردٌّ بلا الأعداد الثلاثة وبلا سببٍ ⇒ «تعذّر» لا أصفار؛ وعددٌ سالب كذلك', () {
      for (final j in <Map<String, dynamic>>[
        {'tab': 'all'},
        {'tab': 'all', 'none': 3},
        {'tab': 'all', 'none': 3, 'has': 4},
        {'tab': 'all', 'none': 'x', 'has': 4, 'second': 1},
        {'tab': 'all', 'none': -1, 'has': 4, 'second': 1},
      ]) {
        final c = BigPhoneCounts.fromJson(j);
        expect([c.usable, c.unavailable, c.requestFailed], [false, true, false], reason: '$j');
      }
      final ok = BigPhoneCounts.fromJson({'tab': 'all', 'none': '3', 'has': 4.0, 'second': 0});
      expect([ok.usable, ok.none, ok.has, ok.second], [true, 3, 4, 0]);
    });

    test('أين يُعرض: الكبير حين يعدّ له الخادم وحده — ولمن يرى الهواتف', () {
      bool shown({bool server = false}) => PhoneFilters.shownFor(big: true, bigServer: server, table: false, phoneColumn: true);
      expect(shown(), isFalse);
      expect(shown(server: true), isTrue);
      expect(PhoneFilters.shownFor(big: true, bigServer: true, table: true, phoneColumn: false), isFalse, reason: 'عمود الهاتف مخفيّ بالحاسبة');
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true}, hidden: const {'phones'});
      addTearDown(PermissionsService.debugReset);
      expect(shown(server: true), isFalse, reason: 'موظّفٌ أُخفيت عنه الهواتف');
    });
  });

  group('الطلب', () {
    setUpAll(visualSetUpAll);
    tearDown(pfTearDown);

    testWidgets('العدّادات بتبويبها وبحثها ومديرها وباقتها؛ والقراءة بكلّ حال؛ والصفحة تحمل phone حين يُمرَّر وحده', (t) async {
      await t.runAsync(() async {
        await pfSetUp();
        PfServer.bigTotal = 6000;
        PfServer.bigPhone = _counts;
        final c = (await BigSubscribersApi.phoneCounts(tab: 'active_all', query: ' علي ', parentId: 7, profileId: 20))!;
        expect([c.none, c.has, c.second, c.approx, c.usable, c.requestFailed], [1702, 4298, 22, false, true, false]);
        expect(PfServer.phoneCountRequests.single.queryParameters,
            {'for': 'app', 'phone_tab': 'active_all', 'q': 'علي', 'parent_id': '7', 'profile_id': '20'});
        PfServer.log.clear();
        await BigSubscribersApi.phoneCounts(tab: 'all');
        expect(PfServer.phoneCountRequests.single.queryParameters, {'for': 'app', 'phone_tab': 'all'}, reason: 'بلا بحثٍ ولا مدير: لا مفاتيح فارغة');

        PfServer.bigPhone = (q) => _counts(q, approx: true);
        expect((await BigSubscribersApi.phoneCounts(tab: 'all'))!.approx, isTrue);
        PfServer.bigPhone = (q) => {'tab': q['phone_tab'], 'unsupported': true};
        var x = (await BigSubscribersApi.phoneCounts(tab: 'near_expiry'))!;
        expect([x.unsupported, x.unavailable, x.usable], [true, false, false]);
        PfServer.bigPhone = (q) => {'tab': q['phone_tab'], 'unavailable': true};
        x = (await BigSubscribersApi.phoneCounts(tab: 'all'))!;
        expect([x.unsupported, x.unavailable, x.usable, x.requestFailed], [false, true, false, false]);

        // خادمٌ أقدم: ملخّصٌ بلا phone ⇒ null (لا قسم) — غير «تعذّر الطلب»
        PfServer.bigPhone = null;
        expect(await BigSubscribersApi.phoneCounts(tab: 'all'), isNull);
        PfServer.bigPhone = _counts;
        PfServer.bigPhoneFail = true;
        x = (await BigSubscribersApi.phoneCounts(tab: 'all'))!;
        expect([x.requestFailed, x.unavailable, x.usable], [true, true, false]);
        PfServer.bigPhoneFail = false;

        PfServer.log.clear();
        final p = await BigSubscribersApi.page(page: 1, tab: 'all', phone: 'none');
        expect(PfServer.pageRequests.single.queryParameters['phone'], 'none');
        expect(p.rows.map((s) => s.username).toSet(), pfNone.toSet());
        PfServer.log.clear();
        await BigSubscribersApi.page(page: 1, tab: 'all');
        await BigSubscribersApi.page(page: 1, tab: 'all', phone: '');
        expect([for (final u in PfServer.pageRequests) u.queryParameters.containsKey('phone')], [false, false]);
      });
    });
  });

  group('الشاشة', () {
    setUpAll(visualSetUpAll);
    tearDown(pfTearDown);

    const tall = VisualDevice('390', Size(390, 3600), 1);
    Future<void> pumpPhone(WidgetTester t, {SubscriberFilter tab = SubscriberFilter.all}) async {
      final cmd = ValueNotifier<SubscriberFilter?>(tab);
      await pumpVisual(t, tall, home: (_) => SubscribersScreen(filterCmd: cmd));
      await pfSettle(t);
    }

    testWidgets('الهاتف: القسم بأعداد الخادم وسطره؛ «بلا رقم» صفحةٌ من الخادم بـphone=none ووسمٌ؛ «تحميل المزيد» يكمل بالفلتر؛ × تعيد القائمة', (t) async {
      await _big(t, phone: _counts);
      PfServer.bigPages = 2;
      await pumpPhone(t);
      expect(_shownUsers(t).length, 12);
      expect(PfServer.phoneCountRequests.length, 1, reason: 'عدّادات التبويب تُسأل مع أوّل صفحةٍ مرّة');
      expect(PfServer.phoneCountRequests.single.queryParameters['phone_tab'], 'all');
      expect(PfServer.pageRequests.every((u) => !u.queryParameters.containsKey('phone')), isTrue);

      await _openSheet(t);
      expect(find.descendant(of: _sheet, matching: find.text('رقم الهاتف')), findsOneWidget);
      for (final s in ['لديه رقم (4298)', 'بلا رقم (1702)', 'لديه رقم ثانٍ (22)']) {
        expect(find.text(s), findsOneWidget, reason: s);
      }
      expect(_noteText(t), _bigNote);

      await _pick(t, PhoneFilter.none);
      await _apply(t);
      final first = PfServer.pageRequests.last.queryParameters;
      expect([first['page'], first['tab'], first['phone']], ['1', 'all', 'none']);
      expect(_shownUsers(t), pfNone.toSet());
      expect(find.descendant(of: find.byKey(_tagKey), matching: find.text('بلا رقم')), findsOneWidget);

      final more = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_LoadMoreButton');
      expect(more, findsOneWidget);
      await t.ensureVisible(more);
      await t.pump();
      await t.tap(more);
      await pfSettle(t);
      final second = PfServer.pageRequests.last.queryParameters;
      expect([second['page'], second['phone']], ['2', 'none'], reason: 'الصفحة التالية بالفلتر نفسه');
      expect(_shownUsers(t), {...pfNone, 'page2.user@demo'});

      await t.tap(find.byKey(_tagKey));
      await pfSettle(t);
      final cleared = PfServer.pageRequests.last.queryParameters;
      expect([cleared['page'], cleared.containsKey('phone')], ['1', false]);
      expect(_shownUsers(t).length, 12);
      expect(find.byKey(_tagKey), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الهاتف: الفلتر مختارٌ ثمّ تبويبٌ لا يدعمه الخادم ⇒ لا يُرسل ولا وسم، والقسم باهتٌ بسطر السبب؛ وبالرجوع يعود', (t) async {
      await _big(t, phone: (q) => q['phone_tab'] == 'near_expiry' ? {'tab': 'near_expiry', 'unsupported': true} : _counts(q));
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, tall, home: (_) => SubscribersScreen(filterCmd: cmd));
      await pfSettle(t);
      await _openSheet(t);
      await _pick(t, PhoneFilter.has);
      await _apply(t);
      expect(PfServer.pageRequests.last.queryParameters['phone'], 'has');

      PfServer.log.clear();
      cmd.value = SubscriberFilter.nearExpiry; // تبويب «قارب الانتهاء» (near_expiry): الخادم لا يرشّحه بالهاتف
      await pfSettle(t);
      expect(PfServer.phoneCountRequests.last.queryParameters['phone_tab'], 'near_expiry', reason: 'عدّادات التبويب الجديد تُسأل قبل صفحته');
      final page = PfServer.pageRequests.last.queryParameters;
      expect([page['tab'], page.containsKey('phone')], ['near_expiry', false]);
      expect(PfServer.log.indexOf(PfServer.phoneCountRequests.last) < PfServer.log.indexOf(PfServer.pageRequests.last), isTrue,
          reason: 'الصفحة تنتظر العدّادات حين الفلتر مختار (لا صفحة بالفلتر ثمّ بلاه)');
      expect(find.byKey(_tagKey), findsNothing);
      await _openSheet(t);
      expect(_noteText(t), 'لا يعمل مع هذا التبويب بالقوائم الكبيرة — اختر «الكل» أو تبويب حالة');
      expect(find.text('بلا رقم'), findsOneWidget, reason: 'الخيارات بلا عدّ');
      expect(find.textContaining('بلا رقم ('), findsNothing);
      await _apply(t);

      PfServer.log.clear();
      cmd.value = SubscriberFilter.all;
      await pfSettle(t);
      expect(PfServer.pageRequests.last.queryParameters['phone'], 'has', reason: 'الاختيار باقٍ ويعود مع تبويبٍ يدعمه');
      expect(find.descendant(of: find.byKey(_tagKey), matching: find.text('لديه رقم')), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الهاتف: خادمٌ أقدم (ملخّصٌ بلا العدّادات) ⇒ لا قسم ولا فلتر يُرسل؛ وتعذّر الطلب ⇒ لا قسم كذلك (لم يُعرف بعد)', (t) async {
      await _big(t);
      await pumpPhone(t);
      expect(PfServer.phoneCountRequests.length, 1);
      await _openSheet(t);
      expect(find.descendant(of: _sheet, matching: find.text('رقم الهاتف')), findsNothing);
      expect(find.byKey(const ValueKey('phone-sheet-none')), findsNothing);
      await _apply(t);
      expect(PfServer.phoneCountRequests.length, 1, reason: 'خادمٌ قال «بلا العدّادات» لا يُسأل ثانيةً');
      expect(PfServer.pageRequests.every((u) => !u.queryParameters.containsKey('phone')), isTrue);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);

      pfTearDown();
      await _big(t, phone: _counts);
      PfServer.bigPhoneFail = true;
      await pumpPhone(t);
      await _openSheet(t);
      expect(find.byKey(const ValueKey('phone-sheet-none')), findsNothing, reason: 'لا جواب من الخادم بعد ⇒ لا قسم يظهر ثمّ يختفي');
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الهاتف: العدّ تعذّر عند الشركة ⇒ القسم باهتٌ بسطر «تعذّر» ولا خيار يُختار؛ وتقريبيٌّ ⇒ «≈» وسطره', (t) async {
      var mode = 'unavailable';
      await _big(t, phone: (q) => mode == 'unavailable' ? {'tab': q['phone_tab'], 'unavailable': true} : _counts(q, approx: true));
      await pumpPhone(t);
      await _openSheet(t);
      expect(_noteText(t), 'تعذّر الآن عدّ أرقام الهواتف من الشركة — حدّث القائمة');
      await _pick(t, PhoneFilter.none);
      await _apply(t);
      expect(PfServer.pageRequests.every((u) => !u.queryParameters.containsKey('phone')), isTrue, reason: 'الخيارات لا تُختار');
      expect(find.byKey(_tagKey), findsNothing);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);

      pfTearDown();
      mode = 'approx';
      await _big(t, phone: (q) => _counts(q, approx: true));
      await pumpPhone(t);
      await _openSheet(t);
      expect(find.text('بلا رقم (≈1702)'), findsOneWidget);
      expect(_noteText(t), '$_bigNote — والأعداد تقريبيّة');
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الهاتف: الخادم رفض الصفحة بالفلتر بعد أن قبلته عدّاداته ⇒ يُرفع الفلتر ويُقال، وتُعاد القائمة بلاه', (t) async {
      await _big(t, phone: _counts);
      PfServer.bigPhoneRefuse = 'PHONE_FILTER_UNAVAILABLE';
      await pumpPhone(t);
      await _openSheet(t);
      await _pick(t, PhoneFilter.none);
      await t.tap(find.text('تطبيق').last);
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
      expect(find.textContaining('أزل فلتر «رقم الهاتف»'), findsOneWidget, reason: 'رسالة الخادم تُقال (تنبيهٌ عابر)');
      await pfSettle(t);
      final pages = PfServer.pageRequests;
      expect(pages[pages.length - 2].queryParameters['phone'], 'none');
      expect(pages.last.queryParameters.containsKey('phone'), isFalse);
      expect(find.byKey(_tagKey), findsNothing);
      expect(_shownUsers(t).length, 12);
      await t.pump(const Duration(seconds: 6));
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الهاتف: عدّادات تبويبٍ سابق لا تُعرض لتبويبٍ جديد قبل وصول عدّاداته — والورقة المفتوحة تتحدّث حين تصل', (t) async {
      await _big(t, phone: (q) => q['phone_tab'] == 'active_all'
          ? {'tab': 'active_all', 'total': 5000, 'none': 900, 'has': 4100, 'second': 7}
          : _counts(q));
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, tall, home: (_) => SubscribersScreen(filterCmd: cmd));
      await pfSettle(t);
      PfServer.bigPhoneDelay = const Duration(seconds: 6);
      cmd.value = SubscriberFilter.active;
      await t.pump(const Duration(milliseconds: 600));
      await t.pump(const Duration(milliseconds: 600));
      await _openSheetQuick(t);
      expect(_noteText(t), 'جارٍ عدّ أرقام الهواتف…');
      expect(find.textContaining('بلا رقم ('), findsNothing, reason: 'أعداد «الكل» (1702) ليست أعداد «فعّال»');
      for (var i = 0; i < 28; i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
      expect(find.text('بلا رقم (900)'), findsOneWidget, reason: 'الورقة المفتوحة تُعاد حين تصل العدّادات');
      expect(_noteText(t), _bigNote);
      await _apply(t);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الهاتف: مع الفلتر لا يُقدَّم صفٌّ من خارج ما رشّحه الخادم (من يطابق بحثَه الرقمُ الثاني)', (t) async {
      await _big(t, phone: _counts);
      final asked = <String>[];
      SubscriberContactsIndex.debugFindOne = (u) async {
        asked.add(u);
        return Subscriber.fromJson({'idx': 955, 'username': u, 'firstname': 'خارج', 'phone': '07701234502'});
      };
      addTearDown(() => SubscriberContactsIndex.debugFindOne = null);
      PfServer.bigOmit = const {'zainab.k@demo'}; // بحث الساس لا يعيدها: رقمها الثاني (0750111…) عندنا لا عنده
      await pumpPhone(t);
      await _openSheet(t);
      await _pick(t, PhoneFilter.none);
      await _apply(t);
      expect(_shownUsers(t), pfNone.toSet());
      await t.enterText(find.byType(TextField).first, '0750111');
      await pfSettle(t);
      expect(PfServer.pageRequests.last.queryParameters['phone'], 'none');
      expect(PfServer.pageRequests.last.queryParameters['q'], '0750111');
      expect(_shownUsers(t), pfNone.toSet(), reason: 'صاحبة الرقم الثاني 0750111… ليست «بلا رقم» — لا تُقدَّم فوق صفحة الخادم');
      expect(asked, isEmpty);
      // وبرفع الفلتر يعود التقديم كما كان
      await t.tap(find.byKey(_tagKey));
      await pfSettle(t);
      expect(asked, ['zainab.k@demo'], reason: 'بلا فلتر الهاتف: من يطابقه الرقم الثاني يُجلب ويُقدَّم (١ ديسمبر)');
      expect(_shownUsers(t), contains('zainab.k@demo'));
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الهاتف: تعذّر طلب العدّادات لتبويبٍ بعد أن عُرف الخادم ⇒ القسم يقول «تعذّر»، وإعادة فتح الورقة تسأل من جديد', (t) async {
      await _big(t, phone: _counts);
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, tall, home: (_) => SubscribersScreen(filterCmd: cmd));
      await pfSettle(t);
      PfServer.bigPhoneFail = true;
      cmd.value = SubscriberFilter.active;
      await pfSettle(t);
      PfServer.bigPhoneFail = false;
      final before = PfServer.phoneCountRequests.length;
      await _openSheet(t);
      expect(PfServer.phoneCountRequests.length, before + 1, reason: 'الفتح يعيد السؤال بعد تعذّر الطلب');
      expect(PfServer.phoneCountRequests.last.queryParameters['phone_tab'], 'active_all');
      expect(find.text('بلا رقم (1702)'), findsOneWidget, reason: 'وصلت والورقة مفتوحة');
      await _apply(t);
      await _openSheet(t);
      expect(PfServer.phoneCountRequests.length, before + 1, reason: 'عدّاداتٌ وصلت لا تُسأل مع كلّ فتح');
      await _apply(t);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الهاتف: موظّفٌ أُخفيت عنه الهواتف ⇒ لا تُسأل العدّادات ولا قسم ولا فلتر', (t) async {
      await _big(t, phone: _counts);
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true}, hidden: const {'phones'});
      addTearDown(PermissionsService.debugReset);
      await pumpPhone(t);
      expect(_shownUsers(t), isNotEmpty);
      expect(PfServer.phoneCountRequests, isEmpty);
      expect(PfServer.pageRequests.every((u) => !u.queryParameters.containsKey('phone')), isTrue);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الحاسبة: زرّ رأس «الهاتف» بأعداد الخادم؛ الاختيار صفحةٌ من الخادم وحبّةٌ باسمه؛ و«كلّ المشتركين» تعيد القائمة', (t) async {
      await _big(t, phone: _counts);
      const desk = VisualDevice('desk', Size(1500, 1800), 1);
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, desk, home: (_) => DesktopScope(child: SubscribersScreen(filterCmd: cmd)));
      await pfSettle(t);
      expect(_phoneBtn, findsOneWidget, reason: 'يظهر بعد جواب الخادم بالعدّادات');
      await t.tap(_phoneBtn);
      await pfSettle(t);
      for (final item in ['كلّ المشتركين', 'لديه رقم (4298)', 'بلا رقم (1702)', 'لديه رقم ثانٍ (22)']) {
        expect(find.text(item), findsOneWidget, reason: item);
      }
      await t.tap(find.text('لديه رقم ثانٍ (22)'));
      await pfSettle(t);
      expect(PfServer.pageRequests.last.queryParameters['phone'], 'second');
      expect(_shownUsers(t), pfSecond.toSet());
      expect(find.descendant(of: _phoneBtn, matching: find.text('رقم ثانٍ')), findsOneWidget);

      await t.tap(_phoneBtn);
      await pfSettle(t);
      await t.tap(find.text('كلّ المشتركين').last);
      await pfSettle(t);
      expect(PfServer.pageRequests.last.queryParameters.containsKey('phone'), isFalse);
      expect(_shownUsers(t).length, 12);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الحاسبة: خادمٌ أقدم ⇒ لا زرّ (كما كان للكبير)', (t) async {
      await _big(t);
      const desk = VisualDevice('desk', Size(1500, 1800), 1);
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, desk, home: (_) => DesktopScope(child: SubscribersScreen(filterCmd: cmd)));
      await pfSettle(t);
      expect(_shownUsers(t), isNotEmpty);
      expect(_phoneBtn, findsNothing);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    for (final (w, scale) in [(320.0, 1.2), (390.0, 1.0), (480.0, 1.2)]) {
      testWidgets('الهاتف $w × $scale: سطر القائمة الكبيرة الطويل وخياراتها بلا نصٍّ مقصوص', (t) async {
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await _big(t, phone: (q) => _counts(q, approx: true));
        final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
        await pumpVisual(t, VisualDevice('p', Size(w, 900), 1), home: (_) => SubscribersScreen(filterCmd: cmd));
        await pfSettle(t);
        await _openSheet(t);
        await t.ensureVisible(find.byKey(_noteKey));
        await t.pump();
        final clipped = [
          for (final p in t.renderObjectList<RenderParagraph>(find.descendant(of: _sheet, matching: find.byType(RichText))))
            if (p.didExceedMaxLines) p.text.toPlainText(),
        ];
        expect(clipped, isEmpty);
        final note = t.getRect(find.byKey(_noteKey));
        final sheet = t.getRect(_sheet);
        expect(note.left >= sheet.left && note.right <= sheet.right, isTrue, reason: 'السطر داخل الورقة: $note في $sheet');
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await pfSettle(t);
      });
    }
  });
}

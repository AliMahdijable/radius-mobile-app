// فلتر «رقم الهاتف» بقائمة المشتركين (١٢ ديسمبر — المالك: «اضف ميزة للتطبيق جديده والحاسوب كذلك فلتره معرفة اي مشترك لديه رقم وايهم ما
// لديه ولاتنسنى الرقم الثاني»): لديه رقم · بلا رقم · لديه رقم ثانٍ — رقم الشركة والرقم الثاني عندنا معاً.
// - القاعدة (PhoneFilters): ما «الرقم»، العدّ، وأين يُعرض؛ ولا عدّ ولا اختيار قبل أن تُعرف الأرقام الثانية.
// - الهاتف: قسمٌ بورقة «تصفية القائمة» ووسمٌ بسطر العدد. الحاسبة: زرٌّ برأس عمود «الهاتف» نفسه.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/phone_filter_head.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/sort_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_columns.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_table_row.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/phone_filter.dart';
import 'package:rad_mysvcs/services/subscriber_contacts_index.dart';

import 'support/phone_filter_demo.dart';
import 'visual_perm/visual_perm_harness.dart';

Subscriber _sub(String user, {String? phone, String? mobile}) => Subscriber.fromJson({
      'idx': user.hashCode & 0xffff,
      'username': user,
      'firstname': user,
      if (phone != null) 'phone': phone,
      if (mobile != null) 'mobile': mobile,
    });

List<Subscriber> _demoSubs() => [for (final r in pfRows()) Subscriber.fromJson(Map<String, dynamic>.from(r))];

Finder get _sheet => find.byWidgetPredicate((w) => w.runtimeType.toString() == '_ManagerFilterSheet');
const _tagKey = ValueKey('result-filter-tag');

Future<void> _openSheet(WidgetTester t) async {
  await t.tap(find.byIcon(Icons.tune_rounded).first);
  await pfSettle(t);
  expect(_sheet, findsOneWidget);
}

Future<void> _pick(WidgetTester t, PhoneFilter f) async {
  final chip = find.byKey(ValueKey('phone-sheet-${f.name}'));
  await t.ensureVisible(chip);
  await t.pump();
  await t.tap(chip);
  await t.pump(const Duration(milliseconds: 300));
}

/// زرّ «تصفية القائمة» بالرأس مضاءٌ (فلترٌ فعّال)؟
bool _filterLit(WidgetTester t) {
  final btn = t.widget(find
      .ancestor(of: find.byIcon(Icons.tune_rounded).first, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_HeaderIconButton'))
      .first);
  // ignore: avoid_dynamic_calls
  return (btn as dynamic).active as bool;
}

Future<void> _apply(WidgetTester t) async {
  await t.tap(find.text('تطبيق').last);
  await pfSettle(t);
}

/// يوزرات الصفوف الظاهرة (بطاقات الهاتف أو صفوف جدول الحاسبة).
Set<String> _shownUsers(WidgetTester t) => {
      for (final c in t.widgetList<SubscriberCardV3>(find.byType(SubscriberCardV3))) c.sub.username,
      for (final r in t.widgetList<SubscriberTableRow>(find.byType(SubscriberTableRow))) r.sub.username,
    };

/// كلّ نصٍّ مقصوص («…») تحت [root] — يجب ألّا يكون.
List<String> _clipped(WidgetTester t, Finder root) => [
      for (final p in t.renderObjectList<RenderParagraph>(find.descendant(of: root, matching: find.byType(RichText))))
        if (p.didExceedMaxLines) p.text.toPlainText(),
    ];

Finder get _head => find.byType(SubscriberTableHeader);
Finder get _phoneBtn => find.byKey(PhoneFilterHeadButton.buttonKey);

Future<void> _deskMenu(WidgetTester t, String item) async {
  await t.tap(_phoneBtn);
  await pfSettle(t);
  await t.tap(find.text(item).last);
  await pfSettle(t);
}

void main() {
  group('القاعدة', () {
    tearDown(pfTearDown);

    test('ما «الرقم»: سبع خاناتٍ فأكثر بعد حذف المفتاح — «0» و«-» والاسم والفارغ ليست رقماً', () {
      for (final ok in ['07801234567', '9647801234567', '+964 780 123 4567', '00964 7801234567', '٠٧٨٠١٢٣٤٥٦٧', '7801234', '0780-123-4567']) {
        expect(PhoneFilters.isNumber(ok), isTrue, reason: ok);
      }
      for (final no in <String?>[null, '', ' ', '0', '-', '—', 'علي', '07', '780123', '0780123', '964', '00']) {
        expect(PhoneFilters.isNumber(no), isFalse, reason: '$no');
      }
    });

    test('رقم الشركة: الهاتف أو الموبايل', () {
      expect(PhoneFilters.hasCompany(_sub('a', phone: '07801234567')), isTrue);
      expect(PhoneFilters.hasCompany(_sub('b', mobile: '9647722223333')), isTrue);
      expect(PhoneFilters.hasCompany(_sub('c', phone: '0', mobile: '')), isFalse);
      expect(PhoneFilters.hasCompany(_sub('d')), isFalse);
    });

    test('الرقم الثاني يُحسب: صاحبه وحده «لديه رقم» لا «بلا رقم»، والعدّ ٨ + ٤ = ١٢ و٣ برقمٍ ثانٍ', () async {
      SubscriberContactsIndex.debugFetchAll = () async => pfContacts();
      await SubscriberContactsIndex.ensure(fresh: true);
      final subs = _demoSubs();
      final noor = subs.firstWhere((s) => s.username == 'noor.s@demo'); // رقمها الثاني وحده
      final karrar = subs.firstWhere((s) => s.username == 'karrar.a@demo'); // «0» بالشركة
      expect(PhoneFilters.hasCompany(noor), isFalse);
      expect(PhoneFilters.hasSecond(noor), isTrue);
      expect(PhoneFilters.matches(PhoneFilter.has, noor), isTrue);
      expect(PhoneFilters.matches(PhoneFilter.none, noor), isFalse);
      expect(PhoneFilters.matches(PhoneFilter.second, noor), isTrue);
      expect(PhoneFilters.matches(PhoneFilter.none, karrar), isTrue);
      expect(PhoneFilters.matches(PhoneFilter.has, karrar), isFalse);

      final c = PhoneFilters.counts(subs);
      expect(c, {PhoneFilter.has: 8, PhoneFilter.none: 4, PhoneFilter.second: 3});
      expect(c[PhoneFilter.has]! + c[PhoneFilter.none]!, subs.length, reason: '«لديه رقم» + «بلا رقم» = الكلّ');
      for (final f in PhoneFilter.values) {
        expect(subs.where((s) => PhoneFilters.matches(f, s)).length, c[f], reason: 'العدّ = ما تُبقيه التصفية (${f.name})');
      }
      expect({for (final s in subs.where((s) => PhoneFilters.matches(PhoneFilter.none, s))) s.username}, pfNone.toSet());
      expect({for (final s in subs.where((s) => PhoneFilters.matches(PhoneFilter.second, s))) s.username}, pfSecond.toSet());
    });

    test('رقمٌ ثانٍ ليس رقماً («0») لا يُحسب رقماً ثانياً ولا يُخرج صاحبه من «بلا رقم»', () async {
      SubscriberContactsIndex.debugFetchAll = () async => (wa2: {'fatima.adel@demo': '0', 'mustafa.j@demo': '07700001111'}, primary: <String>{});
      await SubscriberContactsIndex.ensure(fresh: true);
      final subs = _demoSubs();
      final fatima = subs.firstWhere((s) => s.username == 'fatima.adel@demo');
      final mustafa = subs.firstWhere((s) => s.username == 'mustafa.j@demo');
      expect(PhoneFilters.hasSecond(fatima), isFalse);
      expect(PhoneFilters.matches(PhoneFilter.none, fatima), isTrue);
      expect(PhoneFilters.matches(PhoneFilter.second, fatima), isFalse);
      expect(PhoneFilters.hasSecond(mustafa), isTrue);
      expect(PhoneFilters.counts(subs), {PhoneFilter.has: 8, PhoneFilter.none: 4, PhoneFilter.second: 1});
    });

    test('لا عدّ قبل أن تُعرف الأرقام الثانية: جارٍ ⇒ تعذّر ⇒ معروفة (ولو فارغة) — ومن يستمع يُبلَّغ بكلّ انتقال', () async {
      SubscriberContactsIndex.reset();
      expect(PhoneFilters.ready, isFalse, reason: 'لم تُجلب بعد');
      var bumps = 0;
      void onBump() => bumps++;
      SubscriberContactsIndex.version.addListener(onBump);
      addTearDown(() => SubscriberContactsIndex.version.removeListener(onBump));

      // جلبٌ جارٍ
      final gate = Completer<({Map<String, String> wa2, Set<String> primary})?>();
      SubscriberContactsIndex.debugFetchAll = () => gate.future;
      final running = SubscriberContactsIndex.ensure(fresh: true);
      expect(PhoneFilters.ready, isFalse);
      expect(SubscriberContactsIndex.loading, isTrue);
      expect(PhoneFilters.waitingNote, 'جارٍ جلب الأرقام الثانية…');

      // تعذّر
      gate.complete(null);
      await running;
      expect(PhoneFilters.ready, isFalse, reason: 'فشل الجلب لا يجعلها معروفة');
      expect(SubscriberContactsIndex.loading, isFalse);
      expect(PhoneFilters.waitingNote, 'تعذّر جلب الأرقام الثانية — حدّث القائمة');
      expect(bumps, 1, reason: 'السطر «جارٍ» يصير «تعذّر»');

      // وصلت فارغة: معروفة (لا أحد له رقمٌ ثانٍ)
      SubscriberContactsIndex.debugFetchAll = () async => (wa2: <String, String>{}, primary: <String>{});
      await SubscriberContactsIndex.ensure(fresh: true);
      expect(PhoneFilters.ready, isTrue);
      expect(bumps, 2, reason: 'صارت معروفة ولو لم يتغيّر رقم');
      expect(PhoneFilters.counts(_demoSubs()), {PhoneFilter.has: 7, PhoneFilter.none: 5, PhoneFilter.second: 0});

      // تجديدٌ فاشل لاحق: آخر ما عُرف باقٍ
      SubscriberContactsIndex.debugFetchAll = () async => pfContacts();
      await SubscriberContactsIndex.ensure(fresh: true);
      expect(bumps, 3);
      SubscriberContactsIndex.debugFetchAll = () async => null;
      await SubscriberContactsIndex.ensure(fresh: true);
      expect(PhoneFilters.ready, isTrue, reason: 'فشل تجديدٍ لاحق لا يُسقط ما عُرف');
      expect(bumps, 3);
      expect(PhoneFilters.counts(_demoSubs())[PhoneFilter.second], 3);

      // خروجٌ أو تبديل شركة
      SubscriberContactsIndex.reset();
      expect(PhoneFilters.ready, isFalse);
      expect(bumps, 4);
    });

    test('أين يُعرض: لا الكبير ولا من لا يرى الهواتف؛ و«كل الشركات» أيضاً (٢١ ديسمبر)؛ وبجدول الحاسبة يتبع عمود «الهاتف»', () async {
      SubscriberContactsIndex.debugFetchAll = () async => pfContacts();
      await SubscriberContactsIndex.ensure(fresh: true);
      expect(PhoneFilters.ready, isTrue);
      bool shown({bool big = false, bool table = false, bool col = true}) =>
          PhoneFilters.shownFor(big: big, table: table, phoneColumn: col);
      expect(shown(), isTrue);
      expect(shown(big: true), isFalse);
      MergedMode.active.value = true;
      addTearDown(() => MergedMode.active.value = false);
      expect(shown(), isTrue, reason: '«كل الشركات» (٢١ ديسمبر — «كملهن»): كلّ صفٍّ بأرقام شركته');
      MergedMode.active.value = false;
      expect(shown(), isTrue);
      expect(shown(col: false), isTrue, reason: 'الهاتف: الورقة لا عمود لها');
      expect(shown(table: true), isTrue);
      expect(shown(table: true, col: false), isFalse, reason: 'أُخفي العمود من «الأعمدة» ⇒ لا زرّ ولا تصفية');
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true}, hidden: const {'phones'});
      addTearDown(PermissionsService.debugReset);
      expect(shown(), isFalse, reason: 'موظّفٌ أُخفيت عنه الهواتف');
      expect(PhoneFilters.ready, isFalse, reason: 'ولا أرقام ثانية تُعرف له ولو جُلبت قبلها');
    });

    test('خروجٌ أو تبديل شركة: «معروفةٌ فارغة» تُنسى ويُبلَّغ من يستمع، وجلبٌ جارٍ لا يبقى «جارياً»', () async {
      SubscriberContactsIndex.debugFetchAll = () async => (wa2: <String, String>{}, primary: <String>{});
      await SubscriberContactsIndex.ensure(fresh: true);
      expect(PhoneFilters.ready, isTrue);
      var bumps = 0;
      void onBump() => bumps++;
      SubscriberContactsIndex.version.addListener(onBump);
      addTearDown(() => SubscriberContactsIndex.version.removeListener(onBump));
      SubscriberContactsIndex.reset();
      expect(PhoneFilters.ready, isFalse);
      expect(bumps, 1, reason: 'كانت معروفةً (ولو بلا أرقام) فصارت غير معروفة');

      final gate = Completer<({Map<String, String> wa2, Set<String> primary})?>();
      SubscriberContactsIndex.debugFetchAll = () => gate.future;
      final old = SubscriberContactsIndex.ensure(fresh: true);
      expect(SubscriberContactsIndex.loading, isTrue);
      SubscriberContactsIndex.reset();
      expect(SubscriberContactsIndex.loading, isFalse, reason: 'جلب الجلسة السابقة لا يُبقي «جارٍ الجلب»');
      gate.complete(pfContacts());
      await old;
      expect(PhoneFilters.ready, isFalse, reason: 'جواب جلسةٍ سابقة لا يُعتمد');
    });

    test('الأسماء', () {
      expect([for (final f in PhoneFilter.values) PhoneFilters.label(f)], ['لديه رقم', 'بلا رقم', 'لديه رقم ثانٍ']);
      expect([for (final f in PhoneFilter.values) PhoneFilters.short(f)], ['لديه رقم', 'بلا رقم', 'رقم ثانٍ']);
    });
  });

  group('الشاشة', () {
    setUpAll(visualSetUpAll);
    tearDown(pfTearDown);

    // طويلٌ كي تُبنى الصفوف كلّها (القائمة تبني الظاهر وحده)
    const tall = VisualDevice('390', Size(390, 3600), 1);

    testWidgets('الهاتف: القسم بعدّه؛ «بلا رقم» تُبقي الأربعة وحدهم بوسمٍ يُلغى؛ والرقم الثاني يُحسب', (t) async {
      await t.runAsync(pfSetUp);
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, tall, home: (_) => SubscribersScreen(filterCmd: cmd));
      await pfSettle(t);
      expect(_shownUsers(t).length, 12);
      expect(find.byKey(_tagKey), findsNothing);
      expect(_filterLit(t), isFalse);

      await _openSheet(t);
      expect(find.descendant(of: _sheet, matching: find.text('رقم الهاتف')), findsOneWidget);
      expect(find.text('رقم الشركة أو الرقم الثاني'), findsOneWidget);
      expect(find.text('لديه رقم (8)'), findsOneWidget);
      expect(find.text('بلا رقم (4)'), findsOneWidget);
      expect(find.text('لديه رقم ثانٍ (3)'), findsOneWidget);

      await _pick(t, PhoneFilter.none);
      await _apply(t);
      expect(_shownUsers(t), pfNone.toSet());
      expect(_filterLit(t), isTrue, reason: 'زرّ التصفية يضيء بفلتر الهاتف وحده');
      expect(find.text('4 نتيجة'), findsOneWidget);
      expect(find.descendant(of: find.byKey(_tagKey), matching: find.text('بلا رقم')), findsOneWidget);

      // × على الوسم تُلغيه
      await t.tap(find.byKey(_tagKey));
      await pfSettle(t);
      expect(_shownUsers(t).length, 12);
      expect(find.byKey(_tagKey), findsNothing);

      // «لديه رقم ثانٍ»: الثلاثة، ومنهم صاحبة الرقم الثاني وحده
      await _openSheet(t);
      await _pick(t, PhoneFilter.second);
      await _apply(t);
      expect(_shownUsers(t), pfSecond.toSet());
      expect(find.descendant(of: find.byKey(_tagKey), matching: find.text('لديه رقم ثانٍ')), findsOneWidget);

      // «لديه رقم»: الثمانية — فيهم صاحبة الرقم الثاني وحده، وليس فيهم صاحب «0»
      await _openSheet(t);
      await _pick(t, PhoneFilter.has);
      await _apply(t);
      final has = _shownUsers(t);
      expect(has.length, 8);
      expect(has, contains('noor.s@demo'));
      expect(has, isNot(contains('karrar.a@demo')));
      expect(has.intersection(pfNone.toSet()), isEmpty);

      // لمسةٌ ثانية على المختار تُلغيه، و«إعادة تعيين» تمسحه
      await _openSheet(t);
      await _pick(t, PhoneFilter.has);
      await _apply(t);
      expect(_shownUsers(t).length, 12);
      await _openSheet(t);
      await _pick(t, PhoneFilter.none);
      await t.tap(find.text('إعادة تعيين'));
      await t.pump(const Duration(milliseconds: 300));
      await _apply(t);
      expect(_shownUsers(t).length, 12);
      expect(find.byKey(_tagKey), findsNothing);

      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الهاتف: قبل أن تُعرف الأرقام الثانية — لا عدّ ولا اختيار والسطر يقول السبب؛ وحين تصل والورقة مفتوحة يظهر العدّ', (t) async {
      final gate = Completer<({Map<String, String> wa2, Set<String> primary})?>();
      await t.runAsync(() => pfSetUp(contacts: () => gate.future, ensure: false));
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, tall, home: (_) => SubscribersScreen(filterCmd: cmd));
      await pfSettle(t);
      await _openSheet(t);
      expect(find.text('جارٍ جلب الأرقام الثانية…'), findsOneWidget);
      expect(find.text('رقم الشركة أو الرقم الثاني'), findsNothing);
      expect(find.text('بلا رقم'), findsOneWidget, reason: 'بلا عدّ');
      expect(find.textContaining('بلا رقم ('), findsNothing);

      // لا يُختار: لمسةٌ على «بلا رقم» وهي باهتة لا تختارها
      await t.tap(find.byKey(const ValueKey('phone-sheet-none')), warnIfMissed: false);
      await t.pump(const Duration(milliseconds: 300));

      // تصل والورقة مفتوحة (قبل مهلة الجلب) ⇒ العدّ يظهر، وما لُمس وهو باهتٌ لم يُختر
      gate.complete(pfContacts());
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('رقم الشركة أو الرقم الثاني'), findsOneWidget);
      expect(find.text('جارٍ جلب الأرقام الثانية…'), findsNothing);
      expect(find.text('بلا رقم (4)'), findsOneWidget);
      await _apply(t);
      expect(_shownUsers(t).length, 12);
      expect(find.byKey(_tagKey), findsNothing);

      await _openSheet(t);
      await _pick(t, PhoneFilter.none);
      await _apply(t);
      expect(_shownUsers(t), pfNone.toSet());

      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الهاتف: تعذّر جلب الأرقام الثانية ⇒ السطر يقولها ولا خيار يُعدّ', (t) async {
      await t.runAsync(() => pfSetUp(contacts: () async => null));
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, tall, home: (_) => SubscribersScreen(filterCmd: cmd));
      await pfSettle(t);
      await _openSheet(t);
      expect(find.text('تعذّر جلب الأرقام الثانية — حدّث القائمة'), findsOneWidget);
      expect(find.textContaining('بلا رقم ('), findsNothing);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الهاتف: موظّفٌ أُخفيت عنه الهواتف ⇒ لا قسم', (t) async {
      await t.runAsync(pfSetUp);
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true}, hidden: const {'phones'});
      addTearDown(PermissionsService.debugReset);
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, tall, home: (_) => SubscribersScreen(filterCmd: cmd));
      await pfSettle(t);
      expect(_shownUsers(t).length, 12);
      await _openSheet(t);
      expect(find.descendant(of: _sheet, matching: find.text('المدير الفرعي')), findsOneWidget, reason: 'الورقة مفتوحة بأقسامها الأخرى');
      expect(find.descendant(of: _sheet, matching: find.text('رقم الهاتف')), findsNothing);
      expect(find.byKey(const ValueKey('phone-sheet-none')), findsNothing);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الهاتف: وكيلٌ بلا مدراء فرعيّين ولا باقاتٍ مسمّاة ولا حالة تطبيق ⇒ زرّ «تصفية القائمة» يبقى لأجل فلتر الهاتف', (t) async {
      PfServer.rows = [for (final r in pfRows()) Map<String, Object?>.of(r)..remove('parent_username')..remove('profile_name')];
      PfServer.appEnabled = false;
      await t.runAsync(pfSetUp);
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, tall, home: (_) => SubscribersScreen(filterCmd: cmd));
      await pfSettle(t);
      expect(_shownUsers(t).length, 12);
      expect(find.byIcon(Icons.tune_rounded), findsWidgets, reason: 'الزرّ موجود');
      await _openSheet(t);
      expect(find.descendant(of: _sheet, matching: find.text('المدير الفرعي')), findsNothing);
      expect(find.descendant(of: _sheet, matching: find.text('رقم الهاتف')), findsOneWidget);
      await _pick(t, PhoneFilter.none);
      await _apply(t);
      expect(_shownUsers(t), pfNone.toSet());
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الهاتف: الوكيل نفسه لموظّفٍ أُخفيت عنه الهواتف ⇒ لا زرّ تصفية أصلاً (لا شيء يُصفّى به)', (t) async {
      PfServer.rows = [for (final r in pfRows()) Map<String, Object?>.of(r)..remove('parent_username')..remove('profile_name')];
      PfServer.appEnabled = false;
      await t.runAsync(pfSetUp);
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true}, hidden: const {'phones'});
      addTearDown(PermissionsService.debugReset);
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, tall, home: (_) => SubscribersScreen(filterCmd: cmd));
      await pfSettle(t);
      expect(_shownUsers(t).length, 12);
      expect(find.byIcon(Icons.tune_rounded), findsNothing);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    for (final w in [320.0, 360.0, 390.0, 480.0]) {
      for (final scale in [1.0, 1.2]) {
        testWidgets('الهاتف $w × $scale: لا نصّ مقصوص بقسم الورقة ولا بوسم سطر العدد', (t) async {
          t.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          await t.runAsync(pfSetUp);
          final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
          await pumpVisual(t, VisualDevice('p', Size(w, 900), 1), home: (_) => SubscribersScreen(filterCmd: cmd));
          await pfSettle(t);
          for (final f in PhoneFilter.values) {
            await _openSheet(t);
            await t.ensureVisible(find.byKey(ValueKey('phone-sheet-${f.name}')));
            await t.pump();
            expect(_clipped(t, _sheet), isEmpty, reason: 'الورقة');
            await _pick(t, f);
            await _apply(t);
            expect(find.byKey(_tagKey), findsOneWidget);
            expect(_clipped(t, find.byKey(_tagKey)), isEmpty, reason: 'الوسم «${PhoneFilters.label(f)}»');
            expect(t.takeException(), isNull);
          }
          await t.pumpWidget(const SizedBox());
          await pfSettle(t);
        });
      }
    }

    testWidgets('الهاتف 320 × 1.2: سطر «تعذّر الجلب» الطويل ينزل تحت العنوان كاملاً', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await t.runAsync(() => pfSetUp(contacts: () async => null));
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, const VisualDevice('p', Size(320, 900), 1), home: (_) => SubscribersScreen(filterCmd: cmd));
      await pfSettle(t);
      await _openSheet(t);
      await t.ensureVisible(find.byKey(const ValueKey('phone-sheet-note')));
      await t.pump();
      expect(_clipped(t, _sheet), isEmpty);
      final note = t.getRect(find.byKey(const ValueKey('phone-sheet-note')));
      expect(note.left, greaterThanOrEqualTo(0));
      expect(note.right, lessThanOrEqualTo(320));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    // ───────── الحاسبة ─────────
    const desk = VisualDevice('desk', Size(1440, 1700), 1);

    Future<void> pumpDesk(WidgetTester t) async {
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, desk, home: (_) => DesktopScope(child: SubscribersScreen(filterCmd: cmd)));
      await pfSettle(t);
    }

    FontWeight? phoneLabelWeight(WidgetTester t) =>
        t.widget<Text>(find.descendant(of: _head, matching: find.text('الهاتف'))).style?.fontWeight;

    testWidgets('الحاسبة: زرٌّ برأس عمود «الهاتف» — القائمة بعدّها، والاختيار يصفّي ويصير حبّةً باسمه، و«كلّ المشتركين» تُلغيه', (t) async {
      await t.runAsync(pfSetUp);
      await pumpDesk(t);
      expect(_shownUsers(t).length, 12);
      expect(find.descendant(of: _head, matching: _phoneBtn), findsOneWidget, reason: 'داخل رأس الجدول لا بصفّ البحث');
      expect(find.descendant(of: _phoneBtn, matching: find.byType(Text)), findsNothing, reason: 'بلا اختيار: رمزٌ وحده');

      await t.tap(_phoneBtn);
      await pfSettle(t);
      for (final item in ['كلّ المشتركين', 'لديه رقم (8)', 'بلا رقم (4)', 'لديه رقم ثانٍ (3)']) {
        expect(find.text(item), findsOneWidget, reason: item);
      }
      await t.tap(find.text('بلا رقم (4)'));
      await pfSettle(t);
      expect(_shownUsers(t), pfNone.toSet());
      expect(find.descendant(of: _phoneBtn, matching: find.text('بلا رقم')), findsOneWidget, reason: 'حبّةٌ باسم المختار');

      // القائمة تُعلّم المختار وحده بعلامة ✓
      await t.tap(_phoneBtn);
      await pfSettle(t);
      Finder checkOf(String item) => find.descendant(
          of: find.ancestor(of: find.text(item), matching: find.byWidgetPredicate((w) => w is PopupMenuItem<int>)),
          matching: find.byIcon(LucideIcons.check300));
      expect(checkOf('بلا رقم (4)'), findsOneWidget);
      expect(checkOf('كلّ المشتركين'), findsNothing);
      expect(checkOf('لديه رقم (8)'), findsNothing);
      await t.tap(find.text('لديه رقم ثانٍ (3)').last);
      await pfSettle(t);
      expect(_shownUsers(t), pfSecond.toSet());
      expect(find.descendant(of: _phoneBtn, matching: find.text('رقم ثانٍ')), findsOneWidget);

      await _deskMenu(t, 'لديه رقم (8)');
      expect(_shownUsers(t).length, 8);
      expect(_shownUsers(t), contains('noor.s@demo'));

      await _deskMenu(t, 'كلّ المشتركين');
      expect(_shownUsers(t).length, 12);
      expect(find.descendant(of: _phoneBtn, matching: find.byType(Text)), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الحاسبة: النقر على «الهاتف» يرتّب كما كان، والنقر على زرّ الفلتر لا يرتّب', (t) async {
      await t.runAsync(pfSetUp);
      await pumpDesk(t);
      expect(phoneLabelWeight(t), FontWeight.w500, reason: 'الترتيب الافتراضيّ ليس بالهاتف');

      // زرّ الفلتر: يفتح قائمته ولا يغيّر الترتيب
      await _deskMenu(t, 'بلا رقم (4)');
      expect(phoneLabelWeight(t), FontWeight.w500);
      await _deskMenu(t, 'كلّ المشتركين');
      expect(phoneLabelWeight(t), FontWeight.w500);

      // التسمية (وباقي الخليّة): ترتّب
      await t.tap(find.descendant(of: _head, matching: find.text('الهاتف')), warnIfMissed: false);
      await pfSettle(t);
      expect(phoneLabelWeight(t), FontWeight.w700, reason: 'النقر على التسمية يرتّب بالهاتف');
      expect(find.text('بلا رقم (4)'), findsNothing, reason: 'ولا يفتح قائمة الفلتر');
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الحاسبة: التسمية وسهم الترتيب وحبّة الفلتر تتّسع كلّها بعرض العمود الافتراضيّ — لا «…»', (t) async {
      await t.runAsync(pfSetUp);
      await pumpDesk(t);
      await t.tap(find.descendant(of: _head, matching: find.text('الهاتف')), warnIfMissed: false);
      await pfSettle(t);
      expect(phoneLabelWeight(t), FontWeight.w700);
      for (final f in PhoneFilter.values) {
        await _deskMenu(t, '${PhoneFilters.label(f)} (${{PhoneFilter.has: 8, PhoneFilter.none: 4, PhoneFilter.second: 3}[f]})');
        expect(find.descendant(of: _phoneBtn, matching: find.text(PhoneFilters.short(f))), findsOneWidget);
        expect(_clipped(t, _head), isEmpty, reason: 'رأس الجدول مع «${PhoneFilters.short(f)}» والترتيب بالهاتف');
        final label = t.getRect(find.descendant(of: _head, matching: find.text('الهاتف')));
        final btn = t.getRect(_phoneBtn);
        expect(btn.right, lessThanOrEqualTo(label.left), reason: 'الحبّة بعد التسمية (يسارها)');
        expect(label.left - btn.right, lessThan(28), reason: 'ملاصقةٌ لتسميتها (بينهما سهم الترتيب وحده)');
        expect(btn.left, greaterThan(t.getRect(find.descendant(of: _head, matching: find.text('الباقة'))).right),
            reason: 'داخل عمود «الهاتف» لا العمود الذي بعده');
        expect(btn.height, lessThanOrEqualTo(48));
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الحاسبة: من أخفى عمود «الهاتف» لا زرّ له ولا تصفية — ويرجعان مع العمود', (t) async {
      await t.runAsync(pfSetUp);
      addTearDown(() => SubscriberColumnPrefs.layout.value = SubscriberColumnPrefs.defaults);
      await pumpDesk(t);
      await _deskMenu(t, 'بلا رقم (4)');
      expect(_shownUsers(t), pfNone.toSet());

      SubscriberColumnPrefs.layout.value = [
        for (final e in SubscriberColumnPrefs.defaults) e.$1 == SubCol.phone ? (e.$1, false) : e,
      ];
      await pfSettle(t);
      expect(_phoneBtn, findsNothing);
      expect(_shownUsers(t).length, 12, reason: 'لا تصفية بلا زرّها الظاهر');

      SubscriberColumnPrefs.layout.value = SubscriberColumnPrefs.defaults;
      await pfSettle(t);
      expect(_phoneBtn, findsOneWidget);
      expect(_shownUsers(t), pfNone.toSet());
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الحاسبة: قبل أن تُعرف الأرقام الثانية — القائمة تقول السبب ولا خيار يُعدّ', (t) async {
      await t.runAsync(() => pfSetUp(contacts: () async => null));
      await pumpDesk(t);
      await t.tap(_phoneBtn);
      await pfSettle(t);
      expect(find.text('تعذّر جلب الأرقام الثانية — حدّث القائمة'), findsOneWidget);
      expect(find.text('كلّ المشتركين'), findsOneWidget);
      expect(find.textContaining('بلا رقم'), findsNothing);
      await t.tapAt(const Offset(5, 5));
      await pfSettle(t);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الحاسبة: موظّفٌ أُخفيت عنه الهواتف ⇒ لا زرّ (ولا عمود)', (t) async {
      await t.runAsync(pfSetUp);
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true}, hidden: const {'phones'});
      addTearDown(PermissionsService.debugReset);
      await pumpDesk(t);
      expect(_shownUsers(t).length, 12);
      expect(_phoneBtn, findsNothing);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الحاسبة: الحساب الكبير (صفحاتٌ من الساس) ⇒ لا زرّ', (t) async {
      await t.runAsync(pfSetUp);
      PfServer.bigTotal = 6000;
      BigSubscribersApi.debugSetBig(6000);
      await pumpDesk(t);
      expect(_head, findsOneWidget, reason: 'الجدول مرسومٌ بصفوف الصفحة الأولى');
      expect(_shownUsers(t), isNotEmpty);
      expect(_phoneBtn, findsNothing);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الحاسبة: رمز الزرّ بلا اختيار رمز التصفية', (t) async {
      await t.runAsync(pfSetUp);
      await pumpDesk(t);
      expect(find.descendant(of: _phoneBtn, matching: find.byIcon(LucideIcons.funnel300)), findsOneWidget);
      expect(SortField.phone, isNotNull);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });
  });
}

// «أعمدة الحاسبة حسب التبويب» (١٧ ديسمبر — المالك: «عند النقر على كارت كل حاله مثلا جيمع المشتركين يظهر كل الحقول طبعي
// المتصلين يظهر الاعمده الي تخص المتصلين المهمه الديون كذلك قرب الانتهاء كذلك … من يعدل ع قسم معين مفروض بقية الاقسام ماتتاثر
// وكذلك يحفظ النظام اذا قسم عدلو ع الاعمده يحفظ حسب تعديلهم»، ثمّ على المقترح: «تمام ابد اهم شي المدينيون الدين ( الرصيد)»).
// - القاعدة (SubscriberColumnPrefs): أعمدة كلّ تبويبٍ الافتراضيّة، حفظ كلٍّ وحده، «الافتراضيّ» للمفتوح وحده، والقديم لـ«الكل».
// - الشاشة: جدول الحاسبة يبدّل أعمدته مع التبويب (الشريحة أو أمر القائمة الرئيسيّة)، وقائمة «الأعمدة» تسمّي التبويب وتعدّله وحده.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_columns.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_columns_menu.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_table_row.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'support/phone_filter_demo.dart';
import 'visual_perm/visual_perm_harness.dart';

typedef _Layout = List<(SubCol, bool)>;

List<SubCol> _shownOf(_Layout l) => [for (final e in l) if (e.$2) e.$1];

/// المقترح كما وافق عليه المالك — مثبَّتٌ هنا عمداً: تغييره قرارٌ لا سهو.
const _approved = <SubscriberFilter, List<SubCol>>{
  SubscriberFilter.active: [
    SubCol.package, SubCol.expiration, SubCol.remaining, SubCol.phone, SubCol.manager, SubCol.usage, //
  ],
  SubscriberFilter.online: [
    SubCol.session, SubCol.mac, SubCol.device, SubCol.sector, SubCol.usage, SubCol.package, SubCol.remaining, //
  ],
  SubscriberFilter.offline: [
    SubCol.session, SubCol.phone, SubCol.device, SubCol.sector, SubCol.expiration, SubCol.remaining, //
  ],
  SubscriberFilter.onlineNoPlan: [
    SubCol.session, SubCol.mac, SubCol.expiration, SubCol.remaining, SubCol.phone, SubCol.balance, //
  ],
  SubscriberFilter.debtors: [
    SubCol.balance, SubCol.debtAge, SubCol.phone, SubCol.manager, SubCol.expiration, SubCol.package, //
  ],
  SubscriberFilter.nearExpiry: [
    SubCol.expiration, SubCol.remaining, SubCol.phone, SubCol.package, SubCol.manager, SubCol.balance, //
  ],
  SubscriberFilter.expired: [
    SubCol.expiration, SubCol.remaining, SubCol.phone, SubCol.balance, SubCol.manager, SubCol.package, //
  ],
  SubscriberFilter.disabled: [
    SubCol.phone, SubCol.manager, SubCol.balance, SubCol.debtAge, SubCol.expiration, //
  ],
  SubscriberFilter.neglected: [
    SubCol.expiration, SubCol.remaining, SubCol.phone, SubCol.balance, SubCol.manager, //
  ],
};

/// تخطيطٌ محفوظ بالصيغة القديمة (قبل اليوم كان واحداً لكلّ الجدول): الهاتف والماك وأيّام الدين مخفيّة.
const _oldGlobal =
    'phone:0,package:1,manager:1,expiration:1,remaining:1,session:1,mac:0,device:1,usage:1,sector:1,balance:1,debtAge:0';

Future<String?> _stored(String key) => const FlutterSecureStorage().read(key: key);

String _keyOf(SubscriberFilter f) => SubscriberColumnPrefs.storageKeyFor(f);

/// [base] بعمودٍ ظاهرٍ/مخفيٍّ غير ما كان.
_Layout _toggled(_Layout base, SubCol c) => [for (final e in base) e.$1 == c ? (e.$1, !e.$2) : e];

void main() {
  group('القاعدة', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
      SubscriberColumnPrefs.debugReset();
      ProviderService.debugSet('sas4');
    });

    tearDown(() {
      SubscriberColumnPrefs.debugReset();
      ProviderService.debugSet(null);
      PermissionsService.debugReset();
    });

    test('«الكل» كلّ الأعمدة ظاهرةً كما كان، والتطبيق يبدأ عليه', () {
      expect(SubscriberColumnPrefs.defaultsFor(SubscriberFilter.all), SubscriberColumnPrefs.defaults);
      expect(SubscriberColumnPrefs.defaults.every((e) => e.$2), isTrue);
      expect(SubscriberColumnPrefs.defaults.map((e) => e.$1).toSet(), SubCol.values.toSet());
      expect(SubscriberColumnPrefs.card.value, SubscriberFilter.all);
      expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.defaults);
    });

    test('كلّ تبويب: المقترح ظاهرٌ بترتيبه، والباقي مخفيٌّ بعده بترتيب «الكل»، وكلّ عمودٍ مرّةً واحدة', () {
      for (final f in SubscriberFilter.values) {
        if (f == SubscriberFilter.all) continue;
        final want = _approved[f];
        expect(want, isNotNull, reason: 'تبويبٌ جديد (${f.name}) يحتاج قراراً بأعمدته');
        final l = SubscriberColumnPrefs.defaultsFor(f);
        expect(_shownOf(l), want, reason: f.name);
        expect(l.length, SubCol.values.length, reason: f.name);
        expect(l.map((e) => e.$1).toSet(), SubCol.values.toSet(), reason: f.name);
        // الظاهر أوّلاً ثمّ المخفيّ بترتيب «الكل» (يُضاف من «الأعمدة» بمكانه المألوف)
        expect(l.take(want!.length).every((e) => e.$2), isTrue, reason: f.name);
        expect(l.skip(want.length).map((e) => e.$1).toList(),
            [for (final d in SubscriberColumnPrefs.defaults) if (!want.contains(d.$1)) d.$1],
            reason: f.name);
        expect(l.skip(want.length).any((e) => e.$2), isFalse, reason: f.name);
      }
    });

    test('«مدين»: الدين (الرصيد) أوّل الأعمدة ثمّ أيّام الدين — كلمة المالك', () {
      final l = SubscriberColumnPrefs.defaultsFor(SubscriberFilter.debtors);
      expect(l.take(2).toList(), [(SubCol.balance, true), (SubCol.debtAge, true)]);
    });

    test('تعديل تبويبٍ لا يمسّ غيره، والرجوع له يعيد تعديله', () async {
      SubscriberColumnPrefs.useCard(SubscriberFilter.online);
      expect(SubscriberColumnPrefs.card.value, SubscriberFilter.online);
      expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.defaultsFor(SubscriberFilter.online));
      final mine = _toggled(_toggled(SubscriberColumnPrefs.layout.value, SubCol.usage), SubCol.phone);
      await SubscriberColumnPrefs.set(mine);
      expect(SubscriberColumnPrefs.layout.value, mine);
      for (final f in SubscriberFilter.values) {
        if (f == SubscriberFilter.online) continue;
        SubscriberColumnPrefs.useCard(f);
        expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.defaultsFor(f), reason: f.name);
      }
      SubscriberColumnPrefs.useCard(SubscriberFilter.online);
      expect(SubscriberColumnPrefs.layout.value, mine);
    });

    test('يُحفظ كلّ تبويبٍ بمفتاحه ويرجع بعد إعادة فتح التطبيق — و«الكل» بمفتاحه القديم', () async {
      SubscriberColumnPrefs.useCard(SubscriberFilter.debtors);
      final debtors = _toggled(SubscriberColumnPrefs.layout.value, SubCol.usage);
      await SubscriberColumnPrefs.set(debtors);
      SubscriberColumnPrefs.useCard(SubscriberFilter.all);
      final all = _toggled(SubscriberColumnPrefs.layout.value, SubCol.mac);
      await SubscriberColumnPrefs.set(all);

      expect(await _stored(_keyOf(SubscriberFilter.debtors)), SubscriberColumnPrefs.encode(debtors));
      expect(_keyOf(SubscriberFilter.all), 'desk.subs.columns.v2', reason: 'ما حفظه الوكيل قبل اليوم يبقى لـ«الكل»');
      expect(await _stored('desk.subs.columns.v2'), SubscriberColumnPrefs.encode(all));
      expect(await _stored(_keyOf(SubscriberFilter.online)), isNull, reason: 'تبويبٌ لم يُعدَّل لا يُكتب');
      expect({for (final f in SubscriberFilter.values) _keyOf(f)}.length, SubscriberFilter.values.length,
          reason: 'لكلّ تبويبٍ مفتاحه');

      // إعادة فتح التطبيق: الذاكرة فارغة والخزنة كما هي — والتطبيق على «مدين» (من الرئيسيّة مثلاً)
      SubscriberColumnPrefs.debugReset();
      SubscriberColumnPrefs.useCard(SubscriberFilter.debtors);
      expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.defaultsFor(SubscriberFilter.debtors),
          reason: 'قبل القراءة: الافتراض');
      await SubscriberColumnPrefs.ensureLoaded();
      expect(SubscriberColumnPrefs.layout.value, debtors);
      SubscriberColumnPrefs.useCard(SubscriberFilter.all);
      expect(SubscriberColumnPrefs.layout.value, all);
      SubscriberColumnPrefs.useCard(SubscriberFilter.online);
      expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.defaultsFor(SubscriberFilter.online));
    });

    test('التخطيط الواحد المحفوظ قبل اليوم يبقى لـ«الكل» وحده — بقيّة التبويبات على افتراضها', () async {
      FlutterSecureStorage.setMockInitialValues({'desk.subs.columns.v2': _oldGlobal});
      await SubscriberColumnPrefs.ensureLoaded();
      expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.decode(_oldGlobal));
      SubscriberColumnPrefs.useCard(SubscriberFilter.nearExpiry);
      expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.defaultsFor(SubscriberFilter.nearExpiry),
          reason: 'إخفاء «الهاتف» من «الكل» لا يُخفيه من «قارب»');
      expect(SubscriberColumnPrefs.layout.value.contains((SubCol.phone, true)), isTrue);
    });

    test('عمودٌ يُضاف بعد اليوم يدخل كلّ تبويبٍ محفوظ بظهوره في افتراض ذلك التبويب', () {
      // «مدين» محفوظٌ قبل أن يوجد «أيّام الدين» (الصيغة بلا debtAge): يُلحق بمكانه في افتراض «مدين» ظاهراً
      final base = SubscriberColumnPrefs.defaultsFor(SubscriberFilter.debtors);
      final raw = SubscriberColumnPrefs.encode([for (final e in base) if (e.$1 != SubCol.debtAge) e]);
      final l = SubscriberColumnPrefs.decode(raw, base);
      expect(l, base);
      // وفي تبويبٍ يخفيه افتراضه يُلحق مخفيّاً
      final online = SubscriberColumnPrefs.defaultsFor(SubscriberFilter.online);
      final l2 = SubscriberColumnPrefs.decode(
          SubscriberColumnPrefs.encode([for (final e in online) if (e.$1 != SubCol.debtAge) e]), online);
      expect(l2.firstWhere((e) => e.$1 == SubCol.debtAge).$2, isFalse);
    });

    test('«الافتراضيّ» يرجع التبويب المفتوح وحده — والعروض باقية؛ وفي «الكل» العروض معه كما كان', () async {
      SubscriberColumnPrefs.setWidthsLive({SubCol.phone.name: 200});
      await SubscriberColumnPrefs.saveWidths();
      SubscriberColumnPrefs.useCard(SubscriberFilter.online);
      await SubscriberColumnPrefs.set(_toggled(SubscriberColumnPrefs.layout.value, SubCol.usage));
      SubscriberColumnPrefs.useCard(SubscriberFilter.debtors);
      final debtors = _toggled(SubscriberColumnPrefs.layout.value, SubCol.manager);
      await SubscriberColumnPrefs.set(debtors);
      SubscriberColumnPrefs.useCard(SubscriberFilter.all);
      final all = _toggled(SubscriberColumnPrefs.layout.value, SubCol.device);
      await SubscriberColumnPrefs.set(all);

      SubscriberColumnPrefs.useCard(SubscriberFilter.online);
      expect(SubscriberColumnPrefs.isDefault, isFalse);
      await SubscriberColumnPrefs.reset();
      expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.defaultsFor(SubscriberFilter.online));
      expect(SubscriberColumnPrefs.isDefault, isTrue);
      expect(await _stored(_keyOf(SubscriberFilter.online)), isNull);
      expect(SubscriberColumnPrefs.widths.value, {SubCol.phone.name: 200.0}, reason: 'العروض مشتركة — لا يمسّها تبويبٌ واحد');
      SubscriberColumnPrefs.useCard(SubscriberFilter.debtors);
      expect(SubscriberColumnPrefs.layout.value, debtors);
      expect(await _stored(_keyOf(SubscriberFilter.debtors)), SubscriberColumnPrefs.encode(debtors));
      SubscriberColumnPrefs.useCard(SubscriberFilter.online);
      expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.defaultsFor(SubscriberFilter.online),
          reason: 'الرجوع إليه بعد «الافتراضيّ» لا يعيد القديم');
      SubscriberColumnPrefs.useCard(SubscriberFilter.all);
      expect(SubscriberColumnPrefs.layout.value, all);

      // «الكل»: أعمدته وعروضه كما كان قبل اليوم — و«مدين» باقٍ على تعديله
      expect(SubscriberColumnPrefs.isDefault, isFalse);
      await SubscriberColumnPrefs.reset();
      expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.defaults);
      expect(SubscriberColumnPrefs.widths.value, isEmpty);
      expect(SubscriberColumnPrefs.isDefault, isTrue);
      expect(await _stored('desk.subs.columns.v2'), isNull);
      SubscriberColumnPrefs.useCard(SubscriberFilter.debtors);
      expect(SubscriberColumnPrefs.layout.value, debtors);
    });

    test('«الافتراضيّ» في «الكل»: العروض وحدها تكفي ليُفعَّل؛ وفي غيره العروض لا تُعدّ تعديلاً له', () async {
      SubscriberColumnPrefs.setWidthsLive({SubCol.balance.name: 150});
      expect(SubscriberColumnPrefs.isDefault, isFalse, reason: '«الكل» كما كان: الأعمدة والعروض');
      SubscriberColumnPrefs.useCard(SubscriberFilter.expired);
      expect(SubscriberColumnPrefs.isDefault, isTrue);
    });

    test('تعديلٌ قبل أن تصل القراءة من الخزنة لا تكتب القراءةُ القديمة فوقه', () async {
      FlutterSecureStorage.setMockInitialValues({'desk.subs.columns.v2': _oldGlobal});
      final loading = SubscriberColumnPrefs.ensureLoaded(); // سُئلت الخزنة والجواب القديم في طريقه
      final mine = _toggled(SubscriberColumnPrefs.defaults, SubCol.sector);
      final saving = SubscriberColumnPrefs.set(mine);
      await loading;
      await saving;
      expect(SubscriberColumnPrefs.layout.value, mine);
      SubscriberColumnPrefs.useCard(SubscriberFilter.online);
      SubscriberColumnPrefs.useCard(SubscriberFilter.all);
      expect(SubscriberColumnPrefs.layout.value, mine);
    });

    test('و«الافتراضيّ» قبل أن تصل القراءة يبقى افتراضيّاً', () async {
      FlutterSecureStorage.setMockInitialValues({'desk.subs.columns.v2': _oldGlobal});
      final loading = SubscriberColumnPrefs.ensureLoaded();
      final resetting = SubscriberColumnPrefs.reset();
      await loading;
      await resetting;
      expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.defaults);
    });

    test('تبويبٌ فُتح أثناء القراءة يأخذ أعمدته المحفوظة حين تصل', () async {
      final online = _toggled(SubscriberColumnPrefs.defaultsFor(SubscriberFilter.online), SubCol.phone);
      FlutterSecureStorage.setMockInitialValues({_keyOf(SubscriberFilter.online): SubscriberColumnPrefs.encode(online)});
      final loading = SubscriberColumnPrefs.ensureLoaded();
      SubscriberColumnPrefs.useCard(SubscriberFilter.online);
      expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.defaultsFor(SubscriberFilter.online));
      await loading;
      expect(SubscriberColumnPrefs.layout.value, online);
    });

    test('المفتوح يُعرض بأعمدته المحفوظة بعد قراءةٍ واحدة (قبل العروض وبقيّة التبويبات) — كما كان قبل اليوم', () async {
      FlutterSecureStorage.setMockInitialValues({
        'desk.subs.columns.v2': _oldGlobal,
        'desk.subs.colwidths.v1': 'phone:190',
      });
      final widthsAtLayout = <Map<String, double>>[];
      void seen() => widthsAtLayout.add(SubscriberColumnPrefs.widths.value);
      SubscriberColumnPrefs.layout.addListener(seen);
      addTearDown(() => SubscriberColumnPrefs.layout.removeListener(seen));
      await SubscriberColumnPrefs.ensureLoaded();
      expect(widthsAtLayout, [<String, double>{}], reason: 'الأعمدة وصلت قبل العروض، ومرّةً واحدة');
      expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.decode(_oldGlobal));
      expect(SubscriberColumnPrefs.widths.value, {'phone': 190.0});
    });

    test('خزنةٌ لا تُقرأ: كلّ تبويبٍ على افتراضه بلا خطأ', () async {
      FlutterSecureStorage.setMockInitialValues({
        'desk.subs.columns.v2': 'xx',
        SubscriberColumnPrefs.storageKeyFor(SubscriberFilter.online): ',,::bogus:1,',
      });
      await SubscriberColumnPrefs.ensureLoaded();
      expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.defaults);
      SubscriberColumnPrefs.useCard(SubscriberFilter.online);
      expect(SubscriberColumnPrefs.layout.value, SubscriberColumnPrefs.defaultsFor(SubscriberFilter.online));
    });

    test('موظّفٌ أُخفيت عنه الديون والهواتف: لا تظهر في أيّ تبويب ولو كانت من أعمدته', () {
      PermissionsService.debugSet(isEmployee: true, hidden: {'debts', 'phones'});
      for (final f in SubscriberFilter.values) {
        SubscriberColumnPrefs.useCard(f);
        final shown = SubscriberTableColumns.forWidth(2400).shown;
        for (final c in [SubCol.balance, SubCol.debtAge, SubCol.phone]) {
          expect(shown, isNot(contains(c)), reason: '${f.name}: ${c.name}');
        }
      }
      SubscriberColumnPrefs.useCard(SubscriberFilter.disabled);
      expect(SubscriberTableColumns.forWidth(2400).shown, [SubCol.manager, SubCol.expiration]);
    });

    test('الجدول يعرض أعمدة التبويب المفتوح بترتيبها', () {
      for (final f in SubscriberFilter.values) {
        SubscriberColumnPrefs.useCard(f);
        expect(SubscriberTableColumns.forWidth(2400).shown, f == SubscriberFilter.all ? _shownOf(SubscriberColumnPrefs.defaults) : _approved[f],
            reason: f.name);
      }
    });

    test('تبديل التبويب لا يُبلّغ الجدول إن لم تتغيّر أعمدته', () {
      var n = 0;
      void bump() => n++;
      SubscriberColumnPrefs.layout.addListener(bump);
      addTearDown(() => SubscriberColumnPrefs.layout.removeListener(bump));
      SubscriberColumnPrefs.useCard(SubscriberFilter.all);
      expect(n, 0);
      SubscriberColumnPrefs.useCard(SubscriberFilter.online);
      expect(n, 1);
      SubscriberColumnPrefs.useCard(SubscriberFilter.online);
      expect(n, 1);
    });
  });

  group('الشاشة على الحاسبة', () {
    setUpAll(visualSetUpAll);
    tearDown(() {
      pfTearDown();
      SubscriberColumnPrefs.debugReset();
    });

    const desk = VisualDevice('desk', Size(1440, 1700), 1);

    Future<ValueNotifier<SubscriberFilter?>> pumpDesk(WidgetTester t,
        {SubscriberFilter initial = SubscriberFilter.all}) async {
      await t.runAsync(pfSetUp);
      SubscriberColumnPrefs.debugReset();
      final cmd = ValueNotifier<SubscriberFilter?>(initial);
      await pumpVisual(t, desk, home: (_) => DesktopScope(child: SubscribersScreen(filterCmd: cmd)));
      await pfSettle(t);
      return cmd;
    }

    List<SubCol> headCols(WidgetTester t) => t.widget<SubscriberTableHeader>(find.byType(SubscriberTableHeader)).columns.shown;

    Finder chip(String label) => find.descendant(of: find.byType(FilterChipsBar), matching: find.text(label));

    Future<void> openColumns(WidgetTester t) async {
      await t.tap(find.byType(SubscriberColumnsButton));
      await pfSettle(t);
    }

    Future<void> closeColumns(WidgetTester t) async {
      await t.tapAt(const Offset(20, 1600));
      await pfSettle(t);
    }

    Finder editorRow(String label) =>
        find.descendant(of: find.byType(SubscriberColumnsEditor), matching: find.text(label));

    testWidgets('الشريحة تبدّل أعمدة الجدول: «متصل» أعمدة الاتّصال، «مدين» الرصيد أوّلاً، و«الكل» كلّها', (t) async {
      await pumpDesk(t);
      expect(headCols(t), _shownOf(SubscriberColumnPrefs.defaults));

      await t.tap(chip('متصل'));
      await pfSettle(t);
      expect(headCols(t), _approved[SubscriberFilter.online]);
      final head = find.byType(SubscriberTableHeader);
      expect(find.descendant(of: head, matching: find.text('الاتصال')), findsOneWidget);
      expect(find.descendant(of: head, matching: find.text('الهاتف')), findsNothing);

      await t.tap(chip('مدين'));
      await pfSettle(t);
      expect(headCols(t).first, SubCol.balance);
      expect(headCols(t), _approved[SubscriberFilter.debtors]);

      await t.tap(chip('الكل'));
      await pfSettle(t);
      expect(headCols(t), _shownOf(SubscriberColumnPrefs.defaults));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('الشاشة تُفتح على «مدين» (من الرئيسيّة): أعمدته من أوّل رسم', (t) async {
      await pumpDesk(t, initial: SubscriberFilter.debtors);
      expect(headCols(t), _approved[SubscriberFilter.debtors]);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('التبويب من الرئيسيّة (أمر القائمة) يبدّل الأعمدة كالشريحة', (t) async {
      final cmd = await pumpDesk(t);
      cmd.value = SubscriberFilter.nearExpiry;
      await pfSettle(t);
      expect(headCols(t), _approved[SubscriberFilter.nearExpiry]);
      cmd.value = SubscriberFilter.all;
      await pfSettle(t);
      expect(headCols(t), _shownOf(SubscriberColumnPrefs.defaults));
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('«الأعمدة» تسمّي التبويب وتعدّله وحده — ويبقى تعديله حين يُرجع له', (t) async {
      await pumpDesk(t);
      await t.tap(chip('متصل'));
      await pfSettle(t);

      await openColumns(t);
      expect(find.text('الأعمدة الظاهرة في «متصل»'), findsOneWidget);
      expect(find.text('لكلّ تبويبٍ أعمدته، والتعديل هنا لا يمسّ غيره.'), findsOneWidget);
      // إظهار «الهاتف» في «متصل»
      await t.tap(editorRow('الهاتف'));
      await pfSettle(t);
      expect(headCols(t), contains(SubCol.phone));
      await closeColumns(t);

      await t.tap(chip('غير متصل'));
      await pfSettle(t);
      expect(headCols(t), _approved[SubscriberFilter.offline]);
      await t.tap(chip('الكل'));
      await pfSettle(t);
      expect(headCols(t), _shownOf(SubscriberColumnPrefs.defaults));
      await openColumns(t);
      expect(find.text('الأعمدة الظاهرة في «الكل»'), findsOneWidget);
      await closeColumns(t);

      await t.tap(chip('متصل'));
      await pfSettle(t);
      expect(headCols(t), [..._approved[SubscriberFilter.online]!, SubCol.phone]);
      expect(await t.runAsync(() => _stored(_keyOf(SubscriberFilter.online))), isNotNull);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });

    testWidgets('عدّاد الزرّ لما أخفاه الوكيل بنفسه — لا لما يخفيه التبويب بطبعه', (t) async {
      await pumpDesk(t);
      Finder count() => find.descendant(of: find.byType(SubscriberColumnsButton), matching: find.byType(Text));
      expect(t.widgetList<Text>(count()).map((x) => x.data), ['الأعمدة']);

      await t.tap(chip('متصل'));
      await pfSettle(t);
      expect(t.widgetList<Text>(count()).map((x) => x.data), ['الأعمدة'], reason: 'افتراض التبويب ليس تنبيهاً');

      await openColumns(t);
      await t.tap(editorRow('الاستهلاك'));
      await pfSettle(t);
      await closeColumns(t);
      final hidden = SubCol.values.length - _approved[SubscriberFilter.online]!.length + 1;
      expect(t.widgetList<Text>(count()).map((x) => x.data), ['الأعمدة', '$hidden']);

      // «الافتراضيّ» في «متصل» يعيده ويطفئ العدّاد
      await openColumns(t);
      await t.tap(find.descendant(of: find.byType(SubscriberColumnsEditor), matching: find.text('الافتراضي')));
      await pfSettle(t);
      await closeColumns(t);
      expect(headCols(t), _approved[SubscriberFilter.online]);
      expect(t.widgetList<Text>(count()).map((x) => x.data), ['الأعمدة']);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await pfSettle(t);
    });
  });
}

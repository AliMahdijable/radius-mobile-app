import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';
import 'package:rad_mysvcs/services/known_slow_list.dart';
import 'package:rad_mysvcs/theme/look.dart';

import 'visual_perm/visual_perm_harness.dart';

/// شرائح الفلتر («الكل · متصل · غير متصل …») تختفي ولا ترجع إلّا بإعادة فتح التطبيق (١٧ ديسمبر — المالك بصورة: «حل مشكله اختفاء
/// الفتلرة بعد مال متصل والخ مرات جاي تختفي الا اطلع وادخل للبرنامج»).
/// السبب: الشريط المثبَّت يبدّل الشرائح بشريط بحثٍ مختصر حين ينزلق الرأس (`_compactHeader`، مستمعٌ على المتحكّم)، فإذا قصُرت القائمة
/// بعدها (بحثٌ أو فلترٌ يترك نتائج قليلة) صحّح Flutter موضع التمرير إلى أعلى **بلا إشعار المستمع** (correctPixels أثناء التخطيط) —
/// فبقي المختصر والقائمة في أعلاها، ولا تمرير يعيدها، و«^» يطلب الصعود إلى حيث هي أصلاً فلا يتحرّك شيء.
Future<void> _settle(WidgetTester t, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
}

/// هاتفٌ أطول قليلاً: القائمة كلّها (١٧) تتمرّر، و«متصل» (٤) تتّسع للشاشة بلا تمرير — حال صورة المالك (٣ نتائج والرأس كلّه ظاهر).
const _mid = VisualDevice('_mid', Size(430, 1100), 2);

Future<void> _open(WidgetTester t, ValueNotifier<SubscriberFilter?> cmd, [VisualDevice device = phone]) async {
  await visualSetUp(s1bSasOwner);
  KnownSlowList.adminId = () async => 'supernet:12';
  KnownSlowList.now = DateTime.now;
  SubscribersApi.clearAllCaches();
  BigSubscribersApi.reset();
  await pumpVisual(t, device, home: (_) => SubscribersScreen(filterCmd: cmd));
  await _settle(t);
}

Finder get _chips => find.byType(FilterChipsBar);
Finder get _backToTop => find.byIcon(Icons.keyboard_arrow_up_rounded);
Finder get _compactField => find.descendant(of: find.ancestor(of: _backToTop, matching: find.byType(LookBar)), matching: find.byType(TextField));

Future<void> _scrollDown(WidgetTester t) async {
  await t.drag(find.byType(CustomScrollView), const Offset(0, -700));
  await _settle(t, 6);
  expect(_backToTop, findsOneWidget, reason: 'بعد النزول: الشريط المختصر مكان الشرائح');
  expect(_chips, findsNothing);
}

void main() {
  setUpAll(visualSetUpAll);
  tearDown(visualTearDown);

  testWidgets('نزولٌ ثمّ بحثٌ من الشريط المختصر يترك نتيجةً واحدة ⇒ ترجع الشرائح (القائمة أقصر من الشاشة)', (t) async {
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await _open(t, cmd);
    expect(_chips, findsOneWidget);
    await _scrollDown(t);
    expect(_compactField, findsOneWidget);
    await t.enterText(_compactField, 'ali1@najaf');
    await _settle(t);
    expect(t.takeException(), isNull);
    expect(_chips, findsOneWidget, reason: 'القائمة صارت في أعلاها ⇒ الرأس الكامل بشرائحه');
    expect(_backToTop, findsNothing);
  });

  testWidgets('نزولٌ ثمّ فلترٌ يقصّر القائمة («متصل» — ٤ تتّسع للشاشة) ⇒ ترجع الشرائح', (t) async {
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await _open(t, cmd, _mid);
    await _scrollDown(t);
    cmd.value = SubscriberFilter.online;
    await _settle(t);
    expect(t.takeException(), isNull);
    final sc = t.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
    expect(sc.offset, lessThanOrEqualTo(40), reason: 'القائمة القصيرة في أعلاها');
    expect(_chips, findsOneWidget);
    expect(_backToTop, findsNothing);
  });

  testWidgets('فلترٌ يترك القائمة متمرّرةً فعلاً (٤ على هاتفٍ أقصر ⇒ ما زال تحت القمّة) ⇒ يبقى المختصر كما صُمّم، و«^» يعيد الشرائح', (t) async {
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await _open(t, cmd);
    await _scrollDown(t);
    cmd.value = SubscriberFilter.online;
    await _settle(t);
    final sc = t.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
    expect(sc.offset, greaterThan(56), reason: 'الرأس منزلقٌ فعلاً');
    expect(_backToTop, findsOneWidget);
    await t.tap(_backToTop);
    await _settle(t);
    expect(_chips, findsOneWidget);
    expect(_backToTop, findsNothing);
  });

  testWidgets('«^» يعيد الشرائح دائماً — حتى والقائمة لا تتحرّك', (t) async {
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await _open(t, cmd);
    await _scrollDown(t);
    await t.tap(_backToTop);
    await _settle(t);
    expect(_chips, findsOneWidget);
    expect(_backToTop, findsNothing);
  });

  testWidgets('السلوك المعتاد كما كان: نزولٌ ⇒ المختصر، وصعودٌ باليد ⇒ الشرائح، ونزولٌ ثانٍ ⇒ المختصر', (t) async {
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await _open(t, cmd);
    await _scrollDown(t);
    await t.drag(find.byType(CustomScrollView), const Offset(0, 900));
    await _settle(t, 6);
    expect(_chips, findsOneWidget);
    expect(_backToTop, findsNothing);
    await _scrollDown(t);
    // قائمةٌ ما زالت طويلة (لا قِصَر) ⇒ يبقى المختصر بعد إعادة البناء
    cmd.value = SubscriberFilter.all;
    await _settle(t, 4);
    expect(_backToTop, findsOneWidget);
  });
}

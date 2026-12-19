import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_mode.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/theme/typography.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_fonts.dart';

/// «عرض المشتركين» (١٥ ديسمبر — المالك: «ابدي بالثلاثة مثل ما هي وان امكن ترتب التصميم وبرز المعلومات اكثر»): الكارت · متوسط ·
/// مختصر. هنا: التفضيل (يُحفظ للجهاز، الكرت افتراضاً)، وما يعرضه كلّ شكل وما لا يعرضه، ولا نصّ يخرج أو يُقصّ بأيّ عرضٍ وخطّ.

String _two(int n) => n.toString().padLeft(2, '0');

String _ago(int days) => DateTime.now().subtract(Duration(days: days)).toUtc().toIso8601String();

Map<String, dynamic> _row(int i, String user, String first, String last,
    {int remaining = 20, bool online = false, int? debt, int? credit, bool enabled = true, Duration? left, Map<String, dynamic>? more}) {
  final exp = DateTime.now().add(left ?? Duration(days: remaining, hours: 3));
  return {
    'idx': '$i',
    'username': user,
    'firstname': first,
    'lastname': last,
    'profile_name': 'Economy--2',
    'profile_id': 40 + i,
    'package_price': 35000,
    'expiration': '${exp.year}-${_two(exp.month)}-${_two(exp.day)} ${_two(exp.hour)}:${_two(exp.minute)}:00',
    'remaining_days': remaining,
    'online_status': online ? 1 : 0,
    'enabled': enabled ? 1 : 0,
    if (online) 'session_time': 7200,
    if (debt != null) 'notes': '-$debt',
    if (credit != null) 'notes': '$credit',
    if (debt != null) 'debt_since': _ago(21),
    ...?more,
  };
}

final _subs = <String, Subscriber>{
  'healthy': Subscriber.fromJson(_row(1, 'ali.hasan@demo', 'علي', 'حسن جبار', online: true)),
  'debt': Subscriber.fromJson(_row(2, 'zainab.k@demo', 'زينب', 'كاظم', remaining: 3, debt: 25000)),
  'bigdebt': Subscriber.fromJson(_row(3, 'kareem.t@demo', 'كريم', 'طالب', debt: 1250000)),
  'expired': Subscriber.fromJson(_row(4, 'mustafa.j@demo', 'مصطفى', 'جاسم', remaining: -4, debt: 35000)),
  'expiredOnline': Subscriber.fromJson(_row(5, 'mohammed.r@demo', 'محمد', 'رضا', remaining: -1, online: true)),
  'hours': Subscriber.fromJson(_row(6, 'noor.s@demo', 'نور', 'الهدى صباح', remaining: 0, left: const Duration(hours: 5, minutes: 20))),
  'disabled': Subscriber.fromJson(_row(7, 'karrar.a@demo', 'كرار', 'عباس', enabled: false)),
  'long': Subscriber.fromJson(_row(8, 'abdulrahman.abdulkareem.almousawi@demo', 'عبد الرحمن عبد الكريم', 'عبد الواحد الموسوي', debt: 50000)),
  'oneDay': Subscriber.fromJson(_row(9, 'yaser.n@demo', 'ياسر', 'نعمة', remaining: 1)),
  // «الدين والرصيد بكلّ الأوضاع» (١٩ ديسمبر): رصيدٌ مدفوعٌ مقدّماً، صغيرٌ وكبير
  'credit': Subscriber.fromJson(_row(10, 'rusul.a@demo', 'رسل', 'أحمد', online: true, credit: 15000)),
  'bigcredit': Subscriber.fromJson(_row(11, 'hawra.b@demo', 'حوراء', 'باسم عبد الأمير الخفاجي', remaining: 2, credit: 1250000)),
};

Widget _card(Subscriber s, SubscriberCardMode mode,
        {bool telegram = false, bool muted = false, VoidCallback? onPay, VoidCallback? onRemind, bool noActions = false}) =>
    SubscriberCardV3(
      key: ValueKey('${mode.name}|${s.username}'),
      sub: s,
      selected: false,
      hasTelegram: telegram,
      messagesMuted: muted,
      onTap: () {},
      onLongPress: () {},
      onSendDebtReminder: s.hasDebt && !noActions ? (onRemind ?? () {}) : null,
      onPayDebt: s.hasDebt && !noActions ? (onPay ?? () {}) : null,
      onOpenLocation: () {},
      mode: mode,
    );

Future<void> _pump(WidgetTester t, Widget child, {required double width, double scale = 1.0}) async {
  t.view.devicePixelRatio = 1.0;
  t.view.physicalSize = Size(width, 1000);
  addTearDown(t.view.reset);
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  await t.pumpWidget(MaterialApp(
    theme: ThemeData(useMaterial3: true, textTheme: ThemeData.light().textTheme.apply(fontFamily: AppType.family)),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [child]),
      ),
    ),
  ));
  await t.pump();
}

List<String> _texts(WidgetTester t) {
  final out = <String>[];
  void walk(RenderObject o) {
    if (o is RenderParagraph) out.add(o.text.toPlainText());
    o.visitChildren(walk);
  }

  walk(t.renderObject(find.byType(SubscriberCardV3)));
  return out;
}

RenderParagraph _para(WidgetTester t, String text) {
  RenderParagraph? found;
  void walk(RenderObject o) {
    if (found == null && o is RenderParagraph && o.text.toPlainText() == text) found = o;
    if (found == null) o.visitChildren(walk);
  }

  walk(t.renderObject(find.byType(SubscriberCardV3)));
  return found ?? (throw StateError('لا نصّ «$text»'));
}

double _top(RenderBox b) => b.localToGlobal(Offset.zero).dy;

bool _cut(RenderParagraph p) =>
    p.didExceedMaxLines || (p.maxLines == 1 && p.getMaxIntrinsicWidth(double.infinity) > p.size.width + 0.5);

void main() {
  setUpAll(() async {
    await loadAppFonts();
    SharedPreferences.setMockInitialValues({});
  });
  setUp(() => AppColors.setDarkMode(false));

  group('التفضيل', () {
    test('الكرت افتراضاً — ولا مفتاح ⇒ الكرت، ومجهولٌ ⇒ الكرت', () async {
      FlutterSecureStorage.setMockInitialValues({});
      await SubscriberCardModePref.load();
      expect(SubscriberCardModePref.mode.value, SubscriberCardMode.card);
      FlutterSecureStorage.setMockInitialValues({SubscriberCardModePref.storageKey: 'giant'});
      await SubscriberCardModePref.load();
      expect(SubscriberCardModePref.mode.value, SubscriberCardMode.card);
    });

    test('يُحفظ للجهاز ويُقرأ بعد إعادة التشغيل؛ الكرت يحذف المفتاح', () async {
      FlutterSecureStorage.setMockInitialValues({});
      const storage = FlutterSecureStorage();
      await SubscriberCardModePref.set(SubscriberCardMode.compact);
      expect(await storage.read(key: SubscriberCardModePref.storageKey), 'compact');
      SubscriberCardModePref.mode.value = SubscriberCardMode.card; // «إعادة تشغيل»
      await SubscriberCardModePref.load();
      expect(SubscriberCardModePref.mode.value, SubscriberCardMode.compact);
      await SubscriberCardModePref.set(SubscriberCardMode.medium);
      expect(await storage.read(key: SubscriberCardModePref.storageKey), 'medium');
      await SubscriberCardModePref.set(SubscriberCardMode.card);
      expect(await storage.read(key: SubscriberCardModePref.storageKey), isNull);
      expect(SubscriberCardModePref.mode.value, SubscriberCardMode.card);
    });
  });

  group('ما يعرضه كلّ شكل', () {
    testWidgets('الكارت كما كان: الباقة والانتهاء وزرّا الدين', (t) async {
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.card), width: 390);
      final texts = _texts(t);
      expect(texts, contains('Economy--2'));
      expect(texts, contains('ينتهي'));
      expect(find.byKey(const ValueKey('sub-days-pill')), findsNothing);
      expect(find.byKey(const ValueKey('sub-debt-pill')), findsNothing);
    });

    testWidgets('متوسط: صفّ الهويّة (الاسم · الحالة · اليوزر · بلاطة الأيّام) + الدين وزرّاه للمدين وحده — بلا باقة', (t) async {
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.medium), width: 390);
      var texts = _texts(t);
      expect(texts, containsAll(['زينب كاظم', 'zainab.k@demo', 'دين']));
      expect(texts.where((x) => x == 'IQD 25,000' || x == '25,000'), hasLength(1), reason: 'المبلغ كاملاً (بـIQD أو مختصراً حين يضيق)');
      expect(texts.where((x) => x == 'Economy--2' || x == 'ينتهي'), isEmpty, reason: 'الباقة والانتهاء بصفحة المشترك');
      expect(find.byKey(const ValueKey('sub-debt-pill')), findsOneWidget);
      // المالك ١٩ ديسمبر («العمليات المهمة» — «تمام سوي»): «تذكير» و«تسديد» بسطر الدين نفسه كالكارت (كانا بالكارت وحده)
      expect(find.byIcon(Icons.payments_rounded), findsOneWidget, reason: 'زرّ «تسديد» بسطر الدين');
      expect(find.byIcon(Icons.notifications_active_rounded), findsOneWidget, reason: 'زرّ «تذكير» بسطر الدين');
      // الدرجات بالقياس: على 390 أيقونتان وشارةٌ مختصرة بسطرٍ واحد؛ على 480 الشارة كاملةً بـIQD؛ وحين يتّسع (560) بنصّيهما
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.medium), width: 480);
      expect(_texts(t), contains('IQD 25,000'), reason: 'الشارة كاملةً على 480');
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.medium), width: 560);
      expect(_texts(t), containsAll(['تذكير', 'تسديد', 'IQD 25,000']), reason: 'بنصّيهما حين يتّسع السطر');
      await _pump(t, _card(_subs['healthy']!, SubscriberCardMode.medium), width: 390);
      texts = _texts(t);
      expect(find.byKey(const ValueKey('sub-debt-pill')), findsNothing);
      expect(texts, contains('علي حسن جبار'));
    });

    testWidgets('متوسط: نصف الكارت تقريباً بالارتفاع', (t) async {
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.card), width: 390);
      final card = t.getSize(find.byType(SubscriberCardV3)).height;
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.medium), width: 390);
      final medium = t.getSize(find.byType(SubscriberCardV3)).height;
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.compact), width: 390);
      final compact = t.getSize(find.byType(SubscriberCardV3)).height;
      expect(medium, lessThan(card * 0.65), reason: 'متوسط $medium من $card');
      expect(compact, lessThan(medium * 0.65), reason: 'مختصر $compact من $medium');
      expect(compact, greaterThanOrEqualTo(44), reason: 'هدف لمسٍ مريح');
    });

    testWidgets('مختصر: الاسم والدين والأيّام بسطرٍ واحد — بلا يوزر ولا باقة', (t) async {
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.compact), width: 390);
      final texts = _texts(t);
      expect(texts, containsAll(['زينب كاظم', 'دين', '25,000', '3 أيام']));
      expect(texts.where((x) => x == 'zainab.k@demo' || x == 'Economy--2'), isEmpty);
      final name = _para(t, 'زينب كاظم');
      final amount = _para(t, '25,000');
      final days = _para(t, '3 أيام');
      // سطرٌ واحد: المراكز الرأسيّة متقاربة
      double mid(RenderParagraph p) => _top(p) + p.size.height / 2;
      expect((mid(name) - mid(amount)).abs(), lessThan(4));
      expect((mid(name) - mid(days)).abs(), lessThan(4));
      expect(find.byIcon(Icons.payments_rounded), findsNothing);
      // ولغير المدين أيضاً: الاسم والأيّام وحدهما
      await _pump(t, _card(_subs['healthy']!, SubscriberCardMode.compact), width: 390);
      final healthy = _texts(t);
      expect(healthy, containsAll(['علي حسن جبار', '20 يوماً']));
      expect(healthy.where((x) => x == 'ali.hasan@demo' || x == 'Economy--2' || x.startsWith('متصل')), isEmpty);
    });

    testWidgets('مختصر: الأيّام بكلماتها — منتهي، ساعات آخر يوم، يوم واحد، معطّل', (t) async {
      for (final (k, want) in [
        ('expired', 'منتهي'),
        ('expiredOnline', 'منتهي'),
        ('hours', '5 ساعات'),
        ('oneDay', 'يوم واحد'),
        ('disabled', 'معطّل'),
        ('healthy', '20 يوماً'),
      ]) {
        await _pump(t, _card(_subs[k]!, SubscriberCardMode.compact), width: 390);
        expect(_texts(t), contains(want), reason: k);
      }
    });

    testWidgets('مختصر: الدين يتحرّك تحت الاسم حين يضيق السطر (٣٢٠ بخطٍّ كبير) بدل اسمٍ يُقصّ', (t) async {
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.compact), width: 430);
      expect((_top(_para(t, '25,000')) - _top(_para(t, 'زينب كاظم'))).abs(), lessThan(6), reason: 'بجانب الاسم على 430');
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.compact), width: 320, scale: 1.2);
      final name = _para(t, 'زينب كاظم');
      final amount = _para(t, '25,000');
      expect(_top(amount), greaterThan(_top(name) + name.size.height - 2), reason: 'تحت الاسم على 320 × 1.2');
      expect(_cut(name), isFalse);
    });
  });

  group('الدين والرصيد بكلّ الأوضاع (المالك ١٩ ديسمبر — «تمام سوي»)', () {
    testWidgets('الرصيد: شارةٌ خضراء بالمختصر والمتوسط، وشريط «رصيد للمشترك» بالكارت — بلا شارة دين', (t) async {
      final s = _subs['credit']!;
      expect(s.hasCredit, isTrue);
      await _pump(t, _card(s, SubscriberCardMode.compact), width: 390);
      expect(find.byKey(const ValueKey('sub-credit-pill')), findsOneWidget);
      expect(find.byKey(const ValueKey('sub-debt-pill')), findsNothing);
      expect(_texts(t), containsAll(['رصيد', '15,000']));
      await _pump(t, _card(s, SubscriberCardMode.medium), width: 390);
      expect(find.byKey(const ValueKey('sub-credit-pill')), findsOneWidget);
      expect(_texts(t), containsAll(['رصيد', 'IQD 15,000']));
      expect(find.byIcon(Icons.payments_rounded), findsNothing, reason: 'لا تسديد لمن له رصيد');
      await _pump(t, _card(s, SubscriberCardMode.card), width: 390);
      expect(find.byKey(const ValueKey('sub-credit-bar')), findsOneWidget);
      expect(_texts(t), containsAll(['رصيد للمشترك', 'IQD 15,000']));
    });

    testWidgets('لا دين ولا رصيد ⇒ لا شيء بأيّ وضع (القائمة نظيفة)', (t) async {
      for (final mode in SubscriberCardMode.values) {
        await _pump(t, _card(_subs['healthy']!, mode), width: 390);
        expect(find.byKey(const ValueKey('sub-credit-pill')), findsNothing, reason: mode.name);
        expect(find.byKey(const ValueKey('sub-credit-bar')), findsNothing, reason: mode.name);
        expect(find.byKey(const ValueKey('sub-debt-pill')), findsNothing, reason: mode.name);
      }
    });

    testWidgets('«ما يراه الموظّف»: الديون مخفيّة ⇒ لا دين ولا رصيد بأيّ وضع', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true}, hidden: const {'debts'});
      addTearDown(PermissionsService.debugReset);
      for (final k in ['credit', 'debt']) {
        for (final mode in SubscriberCardMode.values) {
          await _pump(t, _card(_subs[k]!, mode), width: 390);
          expect(find.byKey(const ValueKey('sub-credit-pill')), findsNothing, reason: '$k ${mode.name}');
          expect(find.byKey(const ValueKey('sub-credit-bar')), findsNothing, reason: '$k ${mode.name}');
          expect(find.byKey(const ValueKey('sub-debt-pill')), findsNothing, reason: '$k ${mode.name}');
        }
      }
    });

    testWidgets('مختصر: نقرة شارة الدين ⇒ «تسديد» — وبلا صلاحيّة التسديد تبقى شارةً تفتح المشترك', (t) async {
      var paid = 0;
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.compact, onPay: () => paid++), width: 390);
      await t.tap(find.byKey(const ValueKey('sub-debt-pill')));
      await t.pump();
      expect(paid, 1);
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.compact, noActions: true), width: 390);
      expect(find.byKey(const ValueKey('sub-debt-pill')), findsOneWidget);
      expect(find.ancestor(of: find.byKey(const ValueKey('sub-debt-pill')), matching: find.byType(InkWell)), findsOneWidget,
          reason: 'InkWell الكرت وحده — لا نقرة تسديد');
    });

    testWidgets('متوسط: «تسديد» و«تذكير» يناديان دالّتيهما — وبلا صلاحيّتهما الشارات وحدها', (t) async {
      var paid = 0, reminded = 0;
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.medium, onPay: () => paid++, onRemind: () => reminded++), width: 390);
      await t.tap(find.byIcon(Icons.payments_rounded));
      await t.tap(find.byIcon(Icons.notifications_active_rounded));
      await t.pump();
      expect((paid, reminded), (1, 1));
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.medium, noActions: true), width: 390);
      expect(find.byIcon(Icons.payments_rounded), findsNothing);
      expect(find.byIcon(Icons.notifications_active_rounded), findsNothing);
      expect(find.byKey(const ValueKey('sub-debt-pill')), findsOneWidget);
    });

    testWidgets('متوسط على 320 × 1.2: الزرّان بسطرٍ تحت شارات الدين — والمبلغ كاملٌ لا يُقصّ', (t) async {
      await _pump(t, _card(_subs['bigdebt']!, SubscriberCardMode.medium), width: 320, scale: 1.2);
      expect(t.takeException(), isNull);
      final pill = t.getRect(find.byKey(const ValueKey('sub-debt-pill')));
      final pay = t.getRect(find.byIcon(Icons.payments_rounded));
      expect(pay.top, greaterThanOrEqualTo(pill.bottom - 0.5), reason: 'الدرجة الرابعة: الزرّان تحت الشارات');
      expect(_cut(_para(t, 'IQD 1,250,000')), isFalse);
      // وعلى 480: بجانب الشارات بالسطر نفسه
      await _pump(t, _card(_subs['bigdebt']!, SubscriberCardMode.medium), width: 480);
      final pill2 = t.getRect(find.byKey(const ValueKey('sub-debt-pill')));
      final pay2 = t.getRect(find.byIcon(Icons.payments_rounded));
      expect((pay2.center.dy - pill2.center.dy).abs(), lessThan(4), reason: 'بالسطر نفسه على 480');
    });
  });

  group('لا نصّ يخرج ولا يُقصّ', () {
    for (final mode in SubscriberCardMode.values) {
      for (final scale in [1.0, 1.2]) {
        for (final w in [320.0, 360.0, 390.0, 430.0, 480.0]) {
          testWidgets('${mode.name} · ${w.round()} · ×$scale', (t) async {
            for (final e in _subs.entries) {
              await _pump(t, _card(e.value, mode, telegram: e.key == 'long', muted: e.key == 'long'), width: w, scale: scale);
              final where = '${e.key} ${mode.name} ${w.round()} ×$scale';
              expect(t.takeException(), isNull, reason: 'فيضان في $where');
              final card = t.renderObject<RenderBox>(find.byType(SubscriberCardV3));
              final box = card.localToGlobal(Offset.zero) & card.size;
              // ما يصحّ قصّه: الاسم الطويل جدّاً (سطران ثمّ «…») واليوزر الطويل — مثل الكارت
              final mayCut = {e.value.fullName, e.value.username};
              void walk(RenderObject o) {
                if (o is RenderParagraph && o.hasSize) {
                  final text = o.text.toPlainText();
                  final r = MatrixUtils.transformRect(o.getTransformTo(null), Offset.zero & o.size);
                  expect(r.left >= box.left - 0.5 && r.right <= box.right + 0.5, isTrue, reason: '«$text» خارج الكرت في $where');
                  if (!mayCut.contains(text)) expect(_cut(o), isFalse, reason: '«$text» مقصوص في $where');
                }
                o.visitChildren(walk);
              }

              walk(card);
            }
          });
        }
      }
    }
  });

  group('نقرة شارة الأيّام ⇒ «تفعيل» (المالك ١٩ ديسمبر: «شاره الايام اي خلي النقر يفتح تفعيل»)', () {
    Widget card(Subscriber s, SubscriberCardMode mode,
            {VoidCallback? onActivate, VoidCallback? onTap, VoidCallback? onLongPress, VoidCallback? onPay}) =>
        SubscriberCardV3(
          key: ValueKey('days|${mode.name}|${s.username}'),
          sub: s,
          selected: false,
          onTap: onTap ?? () {},
          onLongPress: onLongPress ?? () {},
          onPayDebt: s.hasDebt ? (onPay ?? () {}) : null,
          onActivate: onActivate,
          mode: mode,
        );
    // الكارت والمتوسط: البلاطة بصفّ الهويّة؛ المختصر: الشارة آخر السطر
    Finder days(SubscriberCardMode m) =>
        find.byKey(ValueKey(m == SubscriberCardMode.compact ? 'sub-days-pill' : 'sub-days-tile'));
    const activate = ValueKey('sub-days-activate');

    for (final mode in SubscriberCardMode.values) {
      testWidgets('${mode.name}: نقرة الشارة ⇒ «تفعيل» وحده، وبقيّة الكارت تفتح المشترك كما كانت', (t) async {
        var act = 0, open = 0;
        await _pump(t, card(_subs['expired']!, mode, onActivate: () => act++, onTap: () => open++), width: 480);
        expect(days(mode), findsOneWidget);
        expect(find.byKey(activate), findsOneWidget);
        await t.tap(days(mode));
        await t.pump();
        expect((act, open), (1, 0), reason: 'الشارة لا تفتح المشترك');
        await t.tap(find.text('مصطفى جاسم'));
        await t.pump();
        expect((act, open), (1, 1), reason: 'الاسم يفتح المشترك كما كان');
      });

      testWidgets('${mode.name}: بلا «تفعيل» (صلاحيّة · وضع التحديد · قفل) ⇒ الشارة نقرة الكارت كما كانت', (t) async {
        var open = 0;
        await _pump(t, card(_subs['expired']!, mode, onTap: () => open++), width: 480);
        expect(find.byKey(activate), findsNothing);
        await t.tap(days(mode));
        await t.pump();
        expect(open, 1);
      });

      testWidgets('${mode.name}: الضغط المطوّل على الشارة يبقى للكارت (وضع التحديد) — لا تفعيل', (t) async {
        var act = 0, held = 0;
        await _pump(t, card(_subs['healthy']!, mode, onActivate: () => act++, onLongPress: () => held++), width: 480);
        await t.longPress(days(mode));
        await t.pump();
        expect((act, held), (0, 1));
      });

      testWidgets('${mode.name}: الشكل والمقاس كما كانا بالحرف (320 × 1.2 و480)', (t) async {
        for (final (w, scale) in [(320.0, 1.2), (480.0, 1.0)]) {
          for (final k in ['expired', 'long', 'hours', 'disabled']) {
            await _pump(t, card(_subs[k]!, mode), width: w, scale: scale);
            final before = t.getRect(days(mode));
            final cardBefore = t.getSize(find.byType(SubscriberCardV3));
            await _pump(t, card(_subs[k]!, mode, onActivate: () {}), width: w, scale: scale);
            expect(t.takeException(), isNull);
            expect(t.getRect(days(mode)), before, reason: '$k ${mode.name} $w ×$scale');
            expect(t.getSize(find.byType(SubscriberCardV3)), cardBefore, reason: '$k ${mode.name} $w ×$scale');
          }
        }
      });
    }

    testWidgets('مختصر: شارة الدين ⇒ «تسديد» وشارة الأيّام ⇒ «تفعيل» — هدفان منفصلان لا يتداخلان', (t) async {
      var act = 0, paid = 0, open = 0;
      await _pump(
          t,
          card(_subs['debt']!, SubscriberCardMode.compact,
              onActivate: () => act++, onPay: () => paid++, onTap: () => open++),
          width: 390);
      final debt = t.getRect(find.byKey(const ValueKey('sub-debt-pill')));
      final pill = t.getRect(days(SubscriberCardMode.compact));
      expect(debt.overlaps(pill), isFalse);
      await t.tap(find.byKey(const ValueKey('sub-debt-pill')));
      await t.pump();
      expect((act, paid, open), (0, 1, 0));
      await t.tap(days(SubscriberCardMode.compact));
      await t.pump();
      expect((act, paid, open), (1, 1, 0));
    });

    testWidgets('قارئ الشاشة: الشارة زرٌّ اسمه «تفعيل» حين تُتاح', (t) async {
      final h = t.ensureSemantics();
      await _pump(t, card(_subs['expired']!, SubscriberCardMode.compact, onActivate: () {}), width: 480);
      expect(find.bySemanticsLabel(RegExp('تفعيل')), findsOneWidget);
      await _pump(t, card(_subs['expired']!, SubscriberCardMode.compact), width: 480);
      expect(find.bySemanticsLabel(RegExp('تفعيل')), findsNothing);
      h.dispose();
    });
  });
}

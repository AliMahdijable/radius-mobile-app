import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_mode.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/theme/typography.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_fonts.dart';

/// «عرض المشتركين» (١٥ ديسمبر — المالك: «ابدي بالثلاثة مثل ما هي وان امكن ترتب التصميم وبرز المعلومات اكثر»): الكارت · متوسط ·
/// مختصر. هنا: التفضيل (يُحفظ للجهاز، الكرت افتراضاً)، وما يعرضه كلّ شكل وما لا يعرضه، ولا نصّ يخرج أو يُقصّ بأيّ عرضٍ وخطّ.

String _two(int n) => n.toString().padLeft(2, '0');

String _ago(int days) => DateTime.now().subtract(Duration(days: days)).toUtc().toIso8601String();

Map<String, dynamic> _row(int i, String user, String first, String last,
    {int remaining = 20, bool online = false, int? debt, bool enabled = true, Duration? left, Map<String, dynamic>? more}) {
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
};

Widget _card(Subscriber s, SubscriberCardMode mode, {bool telegram = false, bool muted = false}) => SubscriberCardV3(
      key: ValueKey('${mode.name}|${s.username}'),
      sub: s,
      selected: false,
      hasTelegram: telegram,
      messagesMuted: muted,
      onTap: () {},
      onLongPress: () {},
      onSendDebtReminder: s.hasDebt ? () {} : null,
      onPayDebt: s.hasDebt ? () {} : null,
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

    testWidgets('متوسط: صفّ الهويّة (الاسم · الحالة · اليوزر · بلاطة الأيّام) + الدين للمدين وحده — بلا باقة ولا أزرار', (t) async {
      await _pump(t, _card(_subs['debt']!, SubscriberCardMode.medium), width: 390);
      var texts = _texts(t);
      expect(texts, containsAll(['زينب كاظم', 'zainab.k@demo', 'دين', 'IQD 25,000']));
      expect(texts.where((x) => x == 'Economy--2' || x == 'ينتهي'), isEmpty, reason: 'الباقة والانتهاء بصفحة المشترك');
      expect(find.byKey(const ValueKey('sub-debt-pill')), findsOneWidget);
      expect(find.byIcon(Icons.payments_rounded), findsNothing, reason: 'زرّ «تسديد» بالكارت وحده');
      expect(find.byIcon(Icons.notifications_active_rounded), findsNothing, reason: 'زرّ «تذكير دين» بالكارت وحده');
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

  group('لا نصّ يخرج ولا يُقصّ', () {
    for (final mode in [SubscriberCardMode.medium, SubscriberCardMode.compact]) {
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
}

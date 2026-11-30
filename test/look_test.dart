import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/theme/app_look.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/theme/look.dart';

/// «زجاجي» (تصميم V4، المالك ٣٠ نوفمبر: «بدله سويه بنمط زجاجي … يصير أساسي وزجاجي ومودرن»؛ ثمّ «الخلفيه خففها اكثر الزجاجي
/// والشريط البتن بار هم زجاجي اريدك تحترف بي»).
///
/// يثبت: (١) النصّ مقروءٌ على الكرت الشفّاف فوق **أسوأ** موضعٍ من خلفيّة الشفق (كلّ بقعة، وكلّ تداخل بقعتين) وفوق البقعة مباشرةً
/// (العناوين)، بالوضعين؛ (٢) الكرت يُرى على الصفحة؛ (٣) الأغلفة تعيد ابنها حرفاً خارج «زجاجي» (الأساسي بالبكسل)؛ (٤) في «زجاجي»
/// كلّ صفحةٍ تُرسم فوق خلفيّتها هي (انتقال الصفحات) فلا تُرى السابقة من خلالها.
double _lum(Color c) {
  double ch(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double _contrast(Color a, Color b) {
  final la = _lum(a), lb = _lum(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

Color _over(Color fg, Color bg) => Color.alphaBlend(fg, bg);

void main() {
  tearDown(() {
    AppColors.setStyle(AppStyle.classic);
    AppColors.setDarkMode(false);
  });

  test('Look.glass بـ«زجاجي» وحده', () {
    for (final s in AppStyle.values) {
      AppColors.setStyle(s);
      expect(Look.glass, s == AppStyle.glass, reason: s.name);
    }
  });

  for (final dark in [false, true]) {
    group('زجاجي · ${dark ? 'داكن' : 'فاتح'}', () {
      setUp(() {
        AppColors.setStyle(AppStyle.glass);
        AppColors.setDarkMode(dark);
      });

      /// كلّ أرضيّةٍ قد يقع عليها كرت: الأساس، كلّ بقعة، وكلّ تداخل بقعتين.
      Map<String, Color> grounds() {
        final base = AppColors.bgSolid;
        final blobs = Look.blobs.map((b) => _over(b.$1, base)).toList();
        final out = <String, Color>{'الأساس': base};
        for (var i = 0; i < blobs.length; i++) {
          out['بقعة $i'] = blobs[i];
          for (var j = i + 1; j < blobs.length; j++) {
            out['بقعتا $i و$j'] = _over(Look.blobs[j].$1, blobs[i]);
          }
        }
        return out;
      }

      test('النصّ على الكرت الشفّاف فوق كلّ أرضيّة', () {
        const mins = {'textHi': 4.5, 'textBody': 4.5, 'textMid': 4.5, 'textLabel': 2.9, 'textLow': 2.6, 'textHint': 2.45};
        final texts = {
          'textHi': AppColors.textHi,
          'textBody': AppColors.textBody,
          'textMid': AppColors.textMid,
          'textLabel': AppColors.textLabel,
          'textLow': AppColors.textLow,
          'textHint': AppColors.textHint,
        };
        grounds().forEach((g, ground) {
          final card = _over(AppColors.card, ground);
          texts.forEach((name, c) {
            final r = _contrast(c, card);
            expect(r, greaterThanOrEqualTo(mins[name]!), reason: '$name على الكرت فوق $g = ${r.toStringAsFixed(2)}');
          });
        });
      });

      test('العناوين مباشرةً على الخلفيّة (بلا كرت)', () {
        grounds().forEach((g, ground) {
          for (final (name, c) in [('textHi', AppColors.textHi), ('textMid', AppColors.textMid)]) {
            final r = _contrast(c, ground);
            expect(r, greaterThanOrEqualTo(4.5), reason: '$name على $g = ${r.toStringAsFixed(2)}');
          }
        });
      });

      test('الكرت يُرى على الصفحة، والصفحة شفّافة فوق أساسٍ معتم', () {
        final base = AppColors.bgSolid;
        expect(base.a, 1.0);
        expect(AppColors.bg.a, 0.0, reason: 'الصفحة شفّافة فتظهر خلفيّة الشفق');
        expect(AppColors.card.a, lessThan(1.0), reason: 'الكرت زجاجيّ شفّاف');
        expect(AppColors.surface.a, 1.0, reason: 'النوافذ والأوراق معتمة للقراءة');
        expect(_contrast(_over(AppColors.card, base), base), greaterThanOrEqualTo(1.05));
      });
    });
  }

  group('شكل الكرت (Look.decor / radius / shadowed)', () {
    test('«أساسي»: الزخرفة نفسها حرفاً والزاوية كما هي (التطبيق كما كان)', () {
      for (final st in [AppStyle.classic]) {
        AppColors.setStyle(st);
        final d = BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.border));
        expect(identical(Look.decor(d), d), isTrue, reason: st.name);
        expect(Look.radius(12), 12);
        expect(Look.radius(20), 20);
      }
    });

    test('«زجاجي»: كرت المحتوى شبه صلبٍ بلمعةٍ وحافّةٍ متدرّجة وزاويةٍ وظلٍّ بالأهمّيّة؛ لون التحديد/الحالة يبقى', () {
      AppColors.setStyle(AppStyle.glass);
      final plain = Look.decor(BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.border)));
      expect(plain.color, isNull);
      expect(plain.gradient, Look.contentFill, reason: 'أرضيّة المحتوى المتدرّجة (لمعةٌ من فوق)');
      expect(plain.border, isA<GlassRim>(), reason: 'حافّةٌ متدرّجة');
      expect((plain.borderRadius! as BorderRadius).topLeft.x, 18);
      expect(plain.boxShadow, isNotEmpty);
      // الأهمّيّة: الكبير أعمق ظلّاً، والصفّ بلا ظلّ
      final big = Look.decor(BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(20)));
      final row = Look.decor(BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(12)));
      expect(big.boxShadow!.first.blurRadius, greaterThan(plain.boxShadow!.first.blurRadius));
      expect(row.boxShadow, isEmpty);
      // المحتوى طبقةٌ مقروءة: أرضيّته شبه صلبة (≥ ٩٠٪) لا زجاجٌ رقيق
      for (final c in (Look.contentFill as LinearGradient).colors) {
        expect(c.a, greaterThanOrEqualTo(0.9));
      }
      final selected = Look.decor(BoxDecoration(color: AppColors.brandSoftBg, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppColors.brand)));
      expect(selected.color, AppColors.brandSoftBg, reason: 'التحديد يبقى');
      expect((selected.border! as Border).top.color, AppColors.brand, reason: 'حدّ التحديد يبقى');
      expect((selected.borderRadius! as BorderRadius).topLeft.x, 22);
      expect(Look.decor(BoxDecoration(color: AppColors.surface), shadow: false).boxShadow, isNull);
      expect([Look.radius(10), Look.radius(12), Look.radius(16), Look.radius(20), Look.radius(26)], [14, 14, 18, 22, 22]);
    });

    testWidgets('الحافّة المتدرّجة ترسم بلا خطأ — مستطيلٌ بزوايا ودائرة', (t) async {
      AppColors.setStyle(AppStyle.glass);
      await t.pumpWidget(Directionality(
        textDirection: TextDirection.rtl,
        child: Column(children: [
          Container(width: 80, height: 40, decoration: BoxDecoration(border: Look.contentRim, borderRadius: BorderRadius.circular(18))),
          Container(width: 40, height: 40, decoration: BoxDecoration(shape: BoxShape.circle, border: Look.controlRim)),
        ]),
      ));
      expect(t.takeException(), isNull);
      expect(Look.contentRim, const GlassRim(hi: Color(0xFFFFFFFF), lo: Color(0x140B1220)));
    });

    test('الظلّ عاديّ لا «خارجيّ» (الخارجيّ رسم مستطيلاتٍ رماديّة داخل الكروت)، وليلاً بلا ظلّ', () {
      AppColors.setStyle(AppStyle.glass);
      AppColors.setDarkMode(false);
      expect(Look.cardShadow.every((b) => b.blurStyle == BlurStyle.normal), isTrue);
      AppColors.setDarkMode(true);
      expect(Look.cardShadow, isEmpty);
    });
  });

  group('«مودرن» (المالك: «اي كمّل بالمودرن»)', () {
    test('الكرت بلا حدٍّ محايد، بظلٍّ واسع وزاويةٍ من سلّمه (١٦/٢٠/٢٤)؛ التحديد يبقى بحدّه', () {
      AppColors.setStyle(AppStyle.modern);
      expect(Look.modern, isTrue);
      expect(Look.styled, isTrue);
      final plain = Look.decor(BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.border)));
      expect(plain.border, isNull, reason: 'الحدّ المحايد يُحذف — الظلّ يحدّد الكرت');
      expect(plain.color, AppColors.card);
      expect(plain.boxShadow, hasLength(2));
      expect((plain.borderRadius! as BorderRadius).topLeft.x, 20);
      final selected = Look.decor(BoxDecoration(color: AppColors.brandSoftBg, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppColors.brand)));
      expect((selected.border! as Border).top.color, AppColors.brand);
      expect([Look.radius(12), Look.radius(16), Look.radius(20)], [16, 20, 24]);
    });

    test('الأرقام الكبيرة أكبر بالخُمس بخطوات نصف نقطة؛ وخارجه كما هي', () {
      AppColors.setStyle(AppStyle.modern);
      expect(Look.num(17), 20.0);
      expect(Look.num(22), 26.0);
      expect(Look.num(19), 22.5);
      for (final st in [AppStyle.classic, AppStyle.glass]) {
        AppColors.setStyle(st);
        expect(Look.num(17), 17.0, reason: st.name);
      }
    });

    test('ليلاً بلا ظلّ وحافّة الشريط خافتة؛ نهاراً ظلّ الشريط', () {
      AppColors.setStyle(AppStyle.modern);
      AppColors.setDarkMode(true);
      expect(Look.cardShadow, isEmpty);
      expect(Look.modernBarShadow, isEmpty);
      expect(Look.modernBarEdge.a, greaterThan(0));
      AppColors.setDarkMode(false);
      expect(Look.modernBarShadow, isNotEmpty);
    });
  });

  group('الأغلفة', () {
    testWidgets('خارج «زجاجي» تعيد ابنها حرفاً (الأساسي بالبكسل؛ مودرن بلا شفق ولا طمس)', (t) async {
      for (final s in [AppStyle.classic, AppStyle.modern]) {
        AppColors.setStyle(s);
        await t.pumpWidget(const Directionality(
          textDirection: TextDirection.rtl,
          child: LookBackdrop(child: LookBar(child: SizedBox(key: ValueKey('kid')))),
        ));
        expect(find.byType(Stack), findsNothing, reason: s.name);
        expect(find.byType(BackdropFilter), findsNothing, reason: s.name);
        expect(find.byKey(const ValueKey('kid')), findsOneWidget);
      }
    });

    testWidgets('«زجاجي»: الخلفيّة تحت الابن، والشريط يطمس ما تحته', (t) async {
      AppColors.setStyle(AppStyle.glass);
      await t.pumpWidget(const MaterialApp(
        home: LookBackdrop(child: LookBar(child: SizedBox(key: ValueKey('kid')))),
      ));
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(find.byKey(const ValueKey('kid')), findsOneWidget);
      expect(find.descendant(of: find.byType(Stack), matching: find.byType(IgnorePointer)), findsWidgets);
    });

    testWidgets('«زجاجي»: كلّ صفحةٍ تُدفع تُرسم فوق خلفيّتها هي', (t) async {
      AppColors.setStyle(AppStyle.glass);
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(MaterialApp(
        navigatorKey: nav,
        theme: ThemeData(
          pageTransitionsTheme: const PageTransitionsTheme(builders: {
            TargetPlatform.android: LookPageTransitionsBuilder(CupertinoPageTransitionsBuilder()),
            TargetPlatform.iOS: LookPageTransitionsBuilder(CupertinoPageTransitionsBuilder()),
          }),
        ),
        home: const SizedBox(key: ValueKey('home')),
      ));
      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const SizedBox(key: ValueKey('page'))));
      await t.pumpAndSettle();
      expect(find.ancestor(of: find.byKey(const ValueKey('page')), matching: find.byType(LookBackdrop)), findsOneWidget);
    });
  });

  // ١ ديسمبر: الغلاف الزجاجيّ فوق «السحب للرجوع» (SwipeBack) — كلّ ما يعرّفه الباني الداخليّ يمرّ كما هو (حركة الصفحة السابقة، المدد).
  test('LookPageTransitionsBuilder يمرّر خصائص الباني الداخليّ', () {
    const inner = CupertinoPageTransitionsBuilder();
    const wrapped = LookPageTransitionsBuilder(inner);
    expect(wrapped.transitionDuration, inner.transitionDuration);
    expect(wrapped.reverseTransitionDuration, inner.reverseTransitionDuration);
    expect(wrapped.delegatedTransition, same(inner.delegatedTransition));
  });
}

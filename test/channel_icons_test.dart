import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';
import 'package:rad_mysvcs/widgets/delivery_channels.dart';

/// رموز القنوات (٦ ديسمبر — المالك اختار «ب»): شعارا واتساب وتلغرام الأصليّان برسمٍ رفيع (من مسار SVG بلا حزمة)، رماديّان ما لم
/// يُختارا ولون القناة مختاراً؛ «تلقائي» = ترتيب الأولويّة؛ والتطبيق جرس إشعار.
void main() {
  group('قارئ مسار SVG', () {
    test('الشعارات الثلاثة تُقرأ وتبقى داخل مربّع ٢٤', () {
      for (final k in BrandGlyphKind.values) {
        final b = brandGlyphPath(k).getBounds();
        expect(b.isEmpty, isFalse, reason: '$k');
        expect(b.left >= -0.5 && b.top >= -0.5 && b.right <= 24.5 && b.bottom <= 24.5, isTrue, reason: '$k $b');
      }
      // الطائرة وحدها أصغر من الشعار كاملاً (تُكبَّر عند الرسم لتملأ المربّع)
      expect(brandGlyphPath(BrandGlyphKind.telegramPlane).getBounds().width,
          lessThan(brandGlyphPath(BrandGlyphKind.telegramFull).getBounds().width));
    });

    test('المطلق والنسبيّ وH/V والانعكاس S', () {
      expect(parseSvgPath('M1 1l2 0l0 2z').getBounds(), parseSvgPath('M1 1L3 1L3 3Z').getBounds());
      final hv = parseSvgPath('M0 0H10V5').getBounds();
      expect([hv.width, hv.height], [10, 5]);
      expect(parseSvgPath('M0 0C0 10 10 10 10 0S20 -10 20 0').getBounds().width, closeTo(20, 1e-6));
      // أرقامٌ متلاصقة: «-.5.5» = -0.5 ثمّ 0.5
      expect(parseSvgPath('M0 0l-.5.5').getBounds().left, closeTo(-0.5, 1e-9));
    });

    test('أعلام القوس المتلاصقة («01-5») والقوس الصفريّ خطّ', () {
      final b = parseSvgPath('M10 10a5 5 0 01-5-5').getBounds();
      expect(b.left, closeTo(5, 0.6));
      expect(b.bottom, closeTo(10, 0.6));
      expect(parseSvgPath('M0 0a0 5 0 0 1 4 0').getBounds().width, closeTo(4, 1e-9));
    });

    test('التالف يُرفض بوضوح', () {
      expect(() => parseSvgPath('5 5'), throwsFormatException);
      expect(() => parseSvgPath('M0 0A5 5 0 2 1 1 1'), throwsFormatException);
      expect(() => parseSvgPath('M0 0L'), throwsA(anything));
    });
  });

  group('الشعار كأيقونة', () {
    testWidgets('بحجمه ولونه واسمه للقارئ', (t) async {
      await t.pumpWidget(const Directionality(
        textDirection: TextDirection.rtl,
        child: Center(child: BrandGlyph(BrandGlyphKind.whatsapp, size: 24, color: Color(0xFF25D366), semanticLabel: 'واتساب')),
      ));
      expect(t.getSize(find.byType(BrandGlyph)), const Size(24, 24));
      expect(find.bySemanticsLabel('واتساب'), findsOneWidget);
    });
  });

  group('بلاطات «قناة الإرسال»', () {
    Future<void> pump(WidgetTester t, DeliveryChoice v) => t.pumpWidget(MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: DeliveryChannelsPicker(value: v, onChanged: (_) {})),
          ),
        ));

    Color glyphColor(WidgetTester t, BrandGlyphKind k) =>
        t.widget<BrandGlyph>(find.byWidgetPredicate((w) => w is BrandGlyph && w.kind == k)).color;

    testWidgets('«تلقائي»: الشعاران رماديّان، و«تلقائي» بترتيب الأولويّة، والتطبيق جرس', (t) async {
      await pump(t, const DeliveryChoice.auto());
      expect(find.byType(BrandGlyph), findsNWidgets(2));
      expect(glyphColor(t, BrandGlyphKind.whatsapp), AppColors.textMid);
      expect(glyphColor(t, BrandGlyphKind.telegramPlane), AppColors.textMid);
      expect(find.descendant(of: find.byKey(const ValueKey('channel-auto')), matching: find.byIcon(LucideIcons.listOrdered300)),
          findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('channel-app')), matching: find.byIcon(LucideIcons.bellRing300)),
          findsOneWidget);
      // الرموز القديمة لم تعد
      for (final old in [LucideIcons.split300, LucideIcons.messageCircle300, LucideIcons.send300, LucideIcons.smartphone300]) {
        expect(find.byIcon(old), findsNothing, reason: '$old');
      }
    });

    testWidgets('المختار وحده يأخذ لون قناته', (t) async {
      await pump(t, const DeliveryChoice.only({DeliveryChannel.whatsapp}));
      expect(glyphColor(t, BrandGlyphKind.whatsapp), AppColors.channelWhatsApp);
      expect(glyphColor(t, BrandGlyphKind.telegramPlane), AppColors.textMid);
      await pump(t, const DeliveryChoice.only({DeliveryChannel.telegram, DeliveryChannel.app}));
      expect(glyphColor(t, BrandGlyphKind.telegramPlane), AppColors.channelTelegram);
      final bell = t.widget<Icon>(find.byIcon(LucideIcons.bellRing300));
      expect(bell.color, AppColors.channelApp);
    });

    testWidgets('بلا قصّ: 320 × خطّ 1.2', (t) async {
      t.view.physicalSize = const Size(320 * 3, 900);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(320, 300), textScaler: TextScaler.linear(1.2)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: DeliveryChannelsPicker(
                    value: const DeliveryChoice.only({DeliveryChannel.whatsapp}),
                    onChanged: (_) {},
                    reach: const {DeliveryChannel.whatsapp: 1412, DeliveryChannel.telegram: 87, DeliveryChannel.app: 153}),
              ),
            ),
          ),
        ),
      ));
      expect(t.takeException(), isNull);
    });
  });
}

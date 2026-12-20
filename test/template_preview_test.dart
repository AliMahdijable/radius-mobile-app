import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/whatsapp_api.dart';
import 'package:rad_mysvcs/core/util/wa_format.dart';
import 'package:rad_mysvcs/screens/whatsapp/widgets/template_preview_card.dart';

/// «هكذا تصل» في محرّر القوالب (٢٠ ديسمبر ٢٠٢٦ — المالك: «طريقة أضيف معاينة للقوالب حتى الوكيل يشوف شكل القالب شلون راح يرسل
/// بالرسائل» ثمّ «اي ابدي بالخمسة»). الخادم يملأ المسودّة كما يُرسل (اختباره tests/template-preview-v2.unit.test.js)؛ هنا:
///  • [waSpans] يرسم علامات واتساب كما يرسمها واتساب، ولا يمسّ ما لا يطابق قاعدته.
///  • البطاقة: معاينةٌ عند الفتح ثمّ بعد توقّف الكتابة وحده (طلبٌ واحد لآخر نصّ)، ردٌّ قديم لا يُرسم فوق الأحدث، المتغيّر المجهول
///    سطرٌ تحتها، النصّ الفارغ لا يطلب، والتعذّر سطرٌ بزرّ إعادة — وبلا فيضٍ على ٣٢٠ بخطّ ١٫٢.

/// المقاطع مسطّحةً: (النصّ، عريض؟، مائل؟، مشطوب؟) بالنمط الفعليّ لكلّ مقطع.
List<(String, bool, bool, bool)> _flat(List<InlineSpan> spans, [TextStyle parent = const TextStyle()]) {
  final out = <(String, bool, bool, bool)>[];
  for (final s in spans) {
    if (s is! TextSpan) continue;
    final st = parent.merge(s.style);
    if (s.text != null && s.text!.isNotEmpty) {
      out.add((
        s.text!,
        st.fontWeight == FontWeight.w700,
        st.fontStyle == FontStyle.italic,
        st.decoration?.contains(TextDecoration.lineThrough) ?? false,
      ));
    }
    if (s.children != null) out.addAll(_flat(s.children!, st));
  }
  return out;
}

void main() {
  group('waSpans — علامات واتساب كما يرسمها واتساب', () {
    const base = TextStyle(fontSize: 14);

    test('عريضٌ ومائلٌ ومشطوب، والمتداخل، والسطر «تسمية: *قيمة*» كما يكتبه سُمك الخطّ', () {
      expect(_flat(waSpans('مرحباً *محمد*', base)), [('مرحباً ', false, false, false), ('محمد', true, false, false)]);
      expect(_flat(waSpans('_مائل_ و ~مشطوب~', base)), [
        ('مائل', false, true, false),
        (' و ', false, false, false),
        ('مشطوب', false, false, true),
      ]);
      expect(_flat(waSpans('*عريض _ومائل_*', base)), [('عريض ', true, false, false), ('ومائل', true, true, false)]);
      expect(_flat(waSpans('السعر: *25,000 دينار عراقي*\nالانتهاء: *2027/01/06*', base)), [
        ('السعر: ', false, false, false),
        ('25,000 دينار عراقي', true, false, false),
        ('\nالانتهاء: ', false, false, false),
        ('2027/01/06', true, false, false),
      ]);
    });

    test('ما لا يطابق قاعدة واتساب يبقى كما كُتب', () {
      for (final s in ['5*3*2', '* وحدها *', '*سطر\nآخر*', 'اسم_بشرطة_سفلى', '**', 'نجمة* وحدها', 'IQD*']) {
        final f = _flat(waSpans(s, base));
        expect(f.map((x) => x.$1).join(), s, reason: s);
        expect(f.every((x) => !x.$2 && !x.$3 && !x.$4), isTrue, reason: s);
      }
    });

    test('waPlain: النصّ كما تقرؤه العين', () {
      expect(waPlain('مرحباً *محمد*\n_مائل_ و ~مشطوب~ و 5*3*2'), 'مرحباً محمد\nمائل و مشطوب و 5*3*2');
      expect(waPlain('*عريض _ومائل_*'), 'عريض ومائل');
    });
  });

  group('TemplatePreviewCard — «هكذا تصل»', () {
    const ok = TemplatePreview(wa: 'مرحباً *محمد*', text: 'مرحباً محمد');

    Future<TextEditingController> host(
      WidgetTester t, {
      required TemplatePreviewFetch fetch,
      String text = 'مرحباً {firstname}',
      double width = 390,
      double scale = 1,
    }) async {
      t.view.physicalSize = Size(width, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final c = TextEditingController(text: text);
      addTearDown(c.dispose);
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(width, 900), textScaler: TextScaler.linear(scale)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: TemplatePreviewCard(type: 'expiry_warning', controller: c, fetch: fetch),
              ),
            ),
          ),
        ),
      ));
      return c;
    }

    List<(String, bool, bool, bool)> bubble(WidgetTester t) =>
        _flat([t.widget<Text>(find.byKey(const ValueKey('tpl-preview-text'))).textSpan!]);

    testWidgets('عند الفتح طلبٌ للنصّ كما هو، ثمّ بعد توقّف الكتابة وحده — طلبٌ واحد لآخر نصّ', (t) async {
      final asked = <String>[];
      final c = await host(t, fetch: (type, content) async {
        asked.add('$type|$content');
        return (preview: ok, message: null);
      });
      await t.pump();
      await t.pump();
      expect(asked, ['expiry_warning|مرحباً {firstname}']);
      expect(bubble(t), [('مرحباً ', false, false, false), ('محمد', true, false, false)]);
      c.text = 'مرحباً {firstname}،';
      await t.pump(const Duration(milliseconds: 300));
      c.text = 'مرحباً {firstname}، باقتك';
      await t.pump(const Duration(milliseconds: 300));
      c.text = 'مرحباً {firstname}، باقتك {package_name}';
      await t.pump(const Duration(milliseconds: 699));
      expect(asked.length, 1, reason: 'لم يتوقّف بعد');
      await t.pump(const Duration(milliseconds: 2));
      await t.pump();
      expect(asked, ['expiry_warning|مرحباً {firstname}', 'expiry_warning|مرحباً {firstname}، باقتك {package_name}']);
      // تحريك المؤشّر وحده لا يطلب
      c.selection = const TextSelection.collapsed(offset: 3);
      await t.pump(const Duration(seconds: 1));
      expect(asked.length, 2);
    });

    testWidgets('ردٌّ قديم يصل بعد الأحدث لا يُرسم فوقه', (t) async {
      final pending = <String, Completer<({TemplatePreview? preview, String? message})>>{};
      final c = await host(t, fetch: (type, content) {
        final done = Completer<({TemplatePreview? preview, String? message})>();
        pending[content] = done;
        return done.future;
      });
      await t.pump();
      c.text = 'الأحدث';
      await t.pump(const Duration(milliseconds: 701));
      expect(pending.keys, ['مرحباً {firstname}', 'الأحدث']);
      pending['الأحدث']!.complete((preview: const TemplatePreview(wa: 'الأحدث *هنا*', text: 'الأحدث هنا'), message: null));
      await t.pump();
      pending['مرحباً {firstname}']!.complete((preview: ok, message: null));
      await t.pump();
      expect(bubble(t).map((x) => x.$1).join(), 'الأحدث هنا');
      expect(find.byKey(const ValueKey('tpl-preview-busy')), findsNothing);
    });

    testWidgets('المتغيّر المجهول سطرٌ تحت الفقاعة؛ والتعذّر سطرٌ بزرّ إعادة يطلب من جديد', (t) async {
      var fail = false;
      var calls = 0;
      final c = await host(t, fetch: (type, content) async {
        calls++;
        if (fail) return (preview: null, message: 'تعذّرت المعاينة الآن');
        return (preview: const TemplatePreview(wa: 'مرحباً {nmae}', text: 'مرحباً {nmae}', unknown: ['{nmae}']), message: null);
      }, text: 'مرحباً {nmae}');
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('tpl-preview-unknown')), findsOneWidget);
      expect(find.textContaining('متغيّرٌ غير معروف'), findsOneWidget);
      expect(find.textContaining('{nmae}'), findsWidgets);
      fail = true;
      c.text = 'نصٌّ آخر';
      await t.pump(const Duration(milliseconds: 701));
      await t.pump();
      // المعاينة السابقة باقية والتعذّر سطرٌ تحتها
      expect(find.byKey(const ValueKey('tpl-preview-bubble')), findsOneWidget);
      expect(find.text('تعذّرت المعاينة الآن'), findsOneWidget);
      fail = false;
      final before = calls;
      await t.tap(find.text('أعد المحاولة'));
      await t.pump();
      await t.pump();
      expect(calls, before + 1);
      expect(find.text('تعذّرت المعاينة الآن'), findsNothing);
    });

    testWidgets('نصٌّ فارغ: لا طلب وسطرٌ يدعو للكتابة', (t) async {
      var calls = 0;
      final c = await host(t, fetch: (type, content) async {
        calls++;
        return (preview: ok, message: null);
      }, text: '   ');
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(calls, 0);
      expect(find.text('اكتب نصّ الرسالة لترى كيف تصل'), findsOneWidget);
      c.text = 'مرحباً';
      await t.pump(const Duration(milliseconds: 701));
      await t.pump();
      expect(calls, 1);
      expect(find.byKey(const ValueKey('tpl-preview-bubble')), findsOneWidget);
      c.text = '';
      await t.pump(const Duration(milliseconds: 701));
      await t.pump();
      expect(calls, 1);
      expect(find.byKey(const ValueKey('tpl-preview-bubble')), findsNothing, reason: 'لا معاينة قديمة لنصٍّ مُسح');
    });

    for (final (w, s) in [(320.0, 1.2), (390.0, 1.0)]) {
      testWidgets('$w × $s: رسالةٌ طويلة بمتغيّرٍ مجهول — بلا فيض', (t) async {
        await host(t, width: w, scale: s, fetch: (type, content) async => (
              preview: TemplatePreview(
                wa: List.filled(8, 'السعر: *25,000 دينار عراقي* · الانتهاء: *الأربعاء 6 كانون الثاني 2027، 12:24 مساءً*').join('\n'),
                text: 'x',
                unknown: const ['{nmae}', '{package_nam}', '{الاسم}'],
              ),
              message: null,
            ));
        await t.pump();
        await t.pump();
        expect(t.takeException(), isNull);
        final card = t.getRect(find.byType(TemplatePreviewCard));
        final b = t.getRect(find.byKey(const ValueKey('tpl-preview-bubble')));
        expect(b.left >= card.left - 0.5 && b.right <= card.right + 0.5, isTrue, reason: 'الفقاعة داخل البطاقة');
      });
    }
  });
}

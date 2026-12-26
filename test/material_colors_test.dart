// ألوان الأدوات الجاهزة (ChoiceChip · FilterChip · SegmentedButton · شريط التقدّم · منتقي الوقت) من لوحة التطبيق — لا من Material.
// المالك ٢٦ ديسمبر: زرّ «عرض القناة» المختار فيروزيّ، ليس من ألوان التطبيق. السبب: الأدوار الثانويّة بـColorScheme لم تكن تُعطى فتأخذ
// `#03DAC6`؛ وسبقه منتقي التاريخ (٢٤ أكتوبر) وصفّ «كل يوم/كل أسبوع» بالنسخ. هذا الاختبار يفحص البكسل نفسه بالأنماط والوضعين.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/theme/app_look.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/theme/material_scheme.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'sim_el/sim_harness.dart';

final _root = GlobalKey();

double _lum(Color c) {
  double ch(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double _contrast(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// كلّ أداةٍ جاهزة تأخذ لونها الثانويّ من الثيم، كما تُستعمل بالشاشات.
Widget _tools() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 6, runSpacing: 6, children: [
        ChoiceChip(label: const Text('20'), selected: true, onSelected: (_) {}),
        ChoiceChip(label: const Text('40'), selected: false, onSelected: (_) {}),
        ChoiceChip(label: const Text('المفتوحة'), selected: true, showCheckmark: false, onSelected: (_) {}),
        const ChoiceChip(label: Text('معطَّل'), selected: true),
        FilterChip(label: Text('المتّصلون', style: AppType.micro()), selected: true, onSelected: (_) {}),
        FilterChip(label: const Text('الكلّ'), selected: false, onSelected: (_) {}),
        InputChip(label: const Text('2026/12/31'), onDeleted: () {}),
        InputChip(label: const Text('مختار'), selected: true, onSelected: (_) {}),
        ActionChip(label: const Text('المتابعة'), onPressed: () {}),
      ]),
      SegmentedButton<bool>(
        segments: const [ButtonSegment(value: true, label: Text('متصلون الآن'), icon: Icon(Icons.wifi)), ButtonSegment(value: false, label: Text('الكل'))],
        selected: const {true},
        onSelectionChanged: (_) {},
      ),
      const LinearProgressIndicator(value: 0.4),
      FilledButton.tonal(onPressed: () {}, child: const Text('أضف')),
      IconButton.filledTonal(onPressed: () {}, icon: const Icon(Icons.add)),
    ]);

Future<ui.Image> _paint(WidgetTester t) async => (await t.runAsync(() => (_root.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage()))!;

/// بكسلاتٌ من فيروزيّ Material (بنسختيه الفاتحة والداكنة) — تمزج الحوافّ فتُقبل قربه.
Future<int> _teal(WidgetTester t) async {
  final im = await _paint(t);
  final d = (await t.runAsync(() => im.toByteData()))!;
  var n = 0;
  for (var i = 0; i < d.lengthInBytes; i += 4) {
    final r = d.getUint8(i), g = d.getUint8(i + 1), b = d.getUint8(i + 2);
    if (r <= 40 && g >= 190 && g <= 230 && b >= 175 && b <= 215) n++;
  }
  return n;
}

void main() {
  setUpAll(simSetUpAll);

  void style(WidgetTester? t, AppStyle st, bool dark) {
    AppColors.setStyle(st);
    AppLookPref.style.value = st;
    AppColors.setDarkMode(dark);
  }

  tearDown(() {
    AppColors.setStyle(AppStyle.classic);
    AppLookPref.style.value = AppStyle.classic;
    AppColors.setDarkMode(false);
  });

  final looks = [
    for (final st in AppStyle.values)
      for (final dark in [false, true]) (st, dark)
  ];

  test('الأدوار الثانويّة كلّها من لوحة التطبيق ونصّها مقروءٌ فوقها، والباقي كما كان', () {
    for (final (st, dark) in looks) {
      style(null, st, dark);
      final why = '${st.name} ${dark ? 'داكن' : 'فاتح'}';
      final s = appColorScheme(dark ? Brightness.dark : Brightness.light);
      expect([s.brightness, s.primary, s.onPrimary, s.surface, s.onSurface, s.error],
          [dark ? Brightness.dark : Brightness.light, AppColors.brand, AppColors.onBrand, AppColors.surface, AppColors.textHi, AppColors.error], reason: why);
      expect([s.secondary, s.tertiary, s.secondaryContainer, s.tertiaryContainer],
          [AppColors.brand, AppColors.brand, AppColors.brandSoftBg, AppColors.brandSoftBg], reason: why);
      expect([s.onSecondary, s.onTertiary, s.onSecondaryContainer, s.onTertiaryContainer],
          [AppColors.onBrand, AppColors.onBrand, AppColors.brandOnSoft, AppColors.brandOnSoft], reason: why);
      // الزجاجيّ: الأرضيّة شفيفة فوق السطح
      final bg = Color.alphaBlend(s.secondaryContainer, Color.alphaBlend(s.surface, dark ? Colors.black : Colors.white));
      expect(_contrast(s.onSecondaryContainer, bg), greaterThanOrEqualTo(4.5), reason: why);
      // ما لا يُعطى يتبع ألواننا كما كان بالمُنشئ (نسخُ الافتراضيّ كان سيثبّته على بنفسجيّ Material)
      final was = dark
          ? ColorScheme.dark(primary: AppColors.brand, onPrimary: AppColors.onBrand, surface: AppColors.surface, onSurface: AppColors.textHi, error: AppColors.error)
          : ColorScheme.light(primary: AppColors.brand, onPrimary: AppColors.onBrand, surface: AppColors.surface, onSurface: AppColors.textHi, error: AppColors.error);
      expect([s.primaryContainer, s.onPrimaryContainer, s.outline, s.outlineVariant, s.onSurfaceVariant, s.inverseSurface, s.inversePrimary, s.surfaceContainerLow, s.surfaceContainerHighest, s.surfaceTint, s.onError, s.errorContainer, s.shadow],
          [was.primaryContainer, was.onPrimaryContainer, was.outline, was.outlineVariant, was.onSurfaceVariant, was.inverseSurface, was.inversePrimary, was.surfaceContainerLow, was.surfaceContainerHighest, was.surfaceTint, was.onError, was.errorContainer, was.shadow],
          reason: why);
    }
  });

  testWidgets('لا بكسل فيروزيّ بأيّ أداة، والمقاسات كما كانت بثيم Material — الأنماط الثلاثة بالوضعين', (t) async {
    Future<List<Size>> pump(ThemeData theme) async {
      await t.pumpWidget(RepaintBoundary(
        key: _root,
        child: MaterialApp(
          key: UniqueKey(),
          theme: theme,
          home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: _tools()))),
        ),
      ));
      await t.pump(const Duration(milliseconds: 400));
      return [for (final e in find.byWidgetPredicate((w) => w is RawChip || w is SegmentedButton<bool> || w is LinearProgressIndicator).evaluate()) e.size!];
    }

    for (final (st, dark) in looks) {
      style(t, st, dark);
      final b = dark ? Brightness.dark : Brightness.light;
      final why = '${st.name} ${dark ? 'داكن' : 'فاتح'}';
      final ours = simTheme(b);
      final sizes = await pump(ours);
      expect(await _teal(t), 0, reason: why);
      expect(sizes.length, 11);
      // حدّ الزرّ المختار بلون العلامة، وغير المختار هادئ، والمعطَّل كما كان
      OutlinedBorder shape(String label) =>
          t.widget<Material>(find.ancestor(of: find.text(label), matching: find.byType(Material)).first).shape! as OutlinedBorder;
      expect(shape('20').side, BorderSide(color: AppColors.brand), reason: why);
      expect(shape('40').side, BorderSide(color: AppColors.controlBorder), reason: why);
      expect(shape('2026/12/31').side, BorderSide(color: AppColors.controlBorder), reason: why);
      expect(shape('معطَّل').side.color, Colors.transparent, reason: why);
      // عدّةٌ تثبت أنّ الفاحص يرى الفيروزيّ حين يكون: الثيم القديم
      final old = ours.copyWith(
        colorScheme: dark
            ? ColorScheme.dark(primary: AppColors.brand, surface: AppColors.surface, onSurface: AppColors.textHi)
            : ColorScheme.light(primary: AppColors.brand, surface: AppColors.surface, onSurface: AppColors.textHi),
        chipTheme: const ChipThemeData(),
        segmentedButtonTheme: st == AppStyle.classic ? const SegmentedButtonThemeData() : ours.segmentedButtonTheme,
      );
      final before = await pump(old);
      expect(await _teal(t), greaterThan(1000), reason: '$why — الفاحص أعمى');
      expect(sizes, before, reason: '$why — تغيّرت المقاسات');
    }
  });

  testWidgets('منتقي الوقت: «ص/م» المختار بلون التطبيق', (t) async {
    for (final (st, dark) in looks) {
      style(t, st, dark);
      await t.pumpWidget(RepaintBoundary(
        key: _root,
        child: MaterialApp(
          key: UniqueKey(),
          theme: simTheme(dark ? Brightness.dark : Brightness.light),
          home: Builder(
            builder: (c) => Scaffold(
              body: Center(child: TextButton(onPressed: () => showTimePicker(context: c, initialTime: const TimeOfDay(hour: 9, minute: 30)), child: const Text('افتح'))),
            ),
          ),
        ),
      ));
      await t.tap(find.text('افتح'));
      await t.pumpAndSettle();
      expect(find.byType(TimePickerDialog), findsOneWidget);
      expect(await _teal(t), 0, reason: '${st.name} ${dark ? 'داكن' : 'فاتح'}');
      await t.pumpWidget(const SizedBox());
    }
  });

  test('ثيم التطبيق (main.dart) يأخذ ألوانه من المصدر نفسه الذي يفحصه هذا الاختبار', () {
    final main = File('lib/main.dart').readAsStringSync();
    for (final line in const [
      'colorScheme: appColorScheme(brightness),',
      'chipTheme: appChipTheme(),',
      'segmentedButtonTheme: lookSegmentedTheme(),',
      'progressIndicatorTheme: lookProgressTheme(),',
      'datePickerTheme: appDatePickerTheme(),',
    ]) {
      expect(main.contains(line), isTrue, reason: line);
    }
    expect(RegExp(r'ColorScheme\.(light|dark|fromSeed)\(').hasMatch(main), isFalse, reason: 'لا لوحة ثانية بـmain.dart');
  });

  test('زرٌّ صغير يعطي إطاره بيده يعطيه بـside لا داخل shape — إطار الثيم يغلب ما بداخل shape', () {
    final bad = <String>[];
    final call = RegExp(r'\b(ChoiceChip|FilterChip|InputChip|ActionChip|RawChip|Chip)(\.elevated)?\(');
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final s = f.readAsStringSync();
      for (final m in call.allMatches(s)) {
        // معاملات النداء على عمقٍ واحد
        var depth = 0, i = m.end - 1;
        final args = <String>[];
        var from = m.end;
        for (; i < s.length; i++) {
          final c = s[i];
          if ('([{'.contains(c)) depth++;
          if (')]}'.contains(c)) {
            depth--;
            if (depth == 0) {
              args.add(s.substring(from, i));
              break;
            }
          }
          if (c == ',' && depth == 1) {
            args.add(s.substring(from, i));
            from = i + 1;
          }
        }
        final names = [for (final a in args) a.trim()];
        final shape = names.where((a) => a.startsWith('shape:'));
        if (shape.any((a) => a.contains('side:')) && !names.any((a) => a.startsWith('side:'))) {
          bad.add('${f.path}:${s.substring(0, m.start).split('\n').length}');
        }
      }
    }
    expect(bad, isEmpty);
  });
}

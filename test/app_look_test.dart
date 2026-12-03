import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/screens/settings_screen.dart';
import 'package:rad_mysvcs/theme/app_look.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'support/app_fonts.dart';
import 'visual_perm/visual_perm_harness.dart';

/// «الخطّ» و«نمط التصميم» — تصميم V4 (المالك ٣٠ نوفمبر ٢٠٢٦: «يقدر يغير الخط مال التطبيق، أكثر من نوع من خط … يقدر يغير نمط
/// تصميم التطبيق … على انه لا يأثر هذا على اي عمليات»؛ ثمّ «اي خلي اقتراحك ١ و٢ و٣ و٤ و٥ و٨ وابدي»).
///
/// يثبت: (١) الافتراضي هو التطبيق كما كان — IBM Plex وكلاسيك؛ (٢) الخطوط الستّة مضمّنة بأوزانها ورخصها؛ (٣) الحفظ والقراءة
/// وقيمٌ مجهولة ⇒ الافتراضي، ونمطٌ غير جاهز لا يُختار؛ (٤) التبديل يصل كلّ نصّ — حتى ما لا يعتمد على الثيم — بلا فقد حالة؛
/// (٥) الإعدادات: الصفّان، ورقة الخطّ (كلّ خطٍّ بخطّه) وورقة النمط («قريباً» لا تُختار).
void main() {
  setUpAll(() async {
    await loadAllAppFonts();
  });

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    AppLookPref.font.value = AppFont.ibmPlex;
    AppLookPref.style.value = AppStyle.classic;
  });

  tearDown(() {
    AppLookPref.font.value = AppFont.ibmPlex;
    AppLookPref.style.value = AppStyle.classic;
    AppColors.setStyle(AppStyle.classic);
  });

  group('الافتراضي = التطبيق كما كان', () {
    test('IBM Plex وكلاسيك، وكلّ أنماط السلّم بخطّه', () {
      expect(AppLookPref.font.value, AppFont.ibmPlex);
      expect(AppLookPref.style.value, AppStyle.classic);
      expect(AppType.family, 'IBMPlexSansArabic');
      expect(AppType.defaultFamily, 'IBMPlexSansArabic');
      for (final s in [AppType.title(), AppType.subtitle(), AppType.label(), AppType.muted()]) {
        expect(s.fontFamily, 'IBMPlexSansArabic');
      }
      expect(AppColors.style, AppStyle.classic);
    });

    test('الخطّ المختار يصل أنماط السلّم، والرجوع يعيده', () {
      AppLookPref.font.value = AppFont.cairo;
      expect(AppType.family, 'Cairo');
      expect(AppType.title().fontFamily, 'Cairo');
      AppLookPref.font.value = AppFont.ibmPlex;
      expect(AppType.title().fontFamily, 'IBMPlexSansArabic');
    });
  });

  group('الخطوط الستّة مضمّنة', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();

    for (final f in AppFont.values) {
      test('${f.family}: بـpubspec بأوزان 500/600/700، ملفّات TrueType، ورخصة OFL', () {
        expect(pubspec, contains('- family: ${f.family}\n'), reason: 'العائلة غير مسجّلة');
        for (final w in const [500, 600, 700]) {
          final path = 'assets/fonts/${f.family}-$w.ttf';
          expect(pubspec, contains('- asset: $path\n          weight: $w'), reason: path);
          final bytes = File(path).readAsBytesSync();
          expect(bytes.length, greaterThan(40000), reason: path);
          expect(bytes.sublist(0, 4), [0, 1, 0, 0], reason: '$path ليس TrueType');
        }
        final lic = File('assets/fonts/licenses/${f.family}-OFL.txt');
        expect(lic.existsSync(), isTrue);
        expect(lic.readAsStringSync(), contains('SIL OPEN FONT LICENSE'));
      });
    }

    test('مجلّد الرخص مسجّل بالأصول', () {
      expect(pubspec, contains('    - assets/fonts/licenses/\n'));
    });
  });

  group('الحفظ والقراءة', () {
    test('خطٌّ محفوظ يُقرأ، ومجهولٌ ⇒ الافتراضي', () async {
      FlutterSecureStorage.setMockInitialValues({'app.font.v1': 'cairo'});
      await AppLookPref.load();
      expect(AppLookPref.font.value, AppFont.cairo);
      FlutterSecureStorage.setMockInitialValues({'app.font.v1': 'comic_sans'});
      await AppLookPref.load();
      expect(AppLookPref.font.value, AppFont.ibmPlex);
    });

    test('setFont يحفظ، والافتراضي يحذف المفتاح', () async {
      await AppLookPref.setFont(AppFont.tajawal);
      expect(await const FlutterSecureStorage().read(key: 'app.font.v1'), 'tajawal');
      AppLookPref.font.value = AppFont.ibmPlex;
      await AppLookPref.load();
      expect(AppLookPref.font.value, AppFont.tajawal);
      await AppLookPref.setFont(AppFont.ibmPlex);
      expect(await const FlutterSecureStorage().read(key: 'app.font.v1'), isNull);
    });

    test('الأنماط الثلاثة تُختار وتُحفظ؛ ومحفوظٌ مجهولٌ ⇒ أساسي', () async {
      expect(AppLookPref.ready, AppStyle.values.toSet());
      await AppLookPref.setStyle(AppStyle.glass);
      expect(AppLookPref.style.value, AppStyle.glass);
      expect(await const FlutterSecureStorage().read(key: 'app.style.v1'), 'glass');
      FlutterSecureStorage.setMockInitialValues({'app.style.v1': 'modern'});
      await AppLookPref.load();
      expect(AppLookPref.style.value, AppStyle.modern);
      FlutterSecureStorage.setMockInitialValues({'app.style.v1': 'colorful'});
      await AppLookPref.load();
      expect(AppLookPref.style.value, AppStyle.classic, reason: '«ملوّن» أُلغي — محفوظٌ قديمٌ يرجع أساسيّاً');
      await AppLookPref.setStyle(AppStyle.classic);
      expect(await const FlutterSecureStorage().read(key: 'app.style.v1'), isNull);
    });
  });

  group('التبديل يصل كلّ نصّ بلا فقد حالة', () {
    Future<_ProbeState> pumpProbe(WidgetTester t, {required bool scoped}) async {
      final key = GlobalKey<_ProbeState>();
      await t.pumpWidget(MaterialApp(
        builder: (_, child) => scoped ? AppLookScope(child: child!) : child!,
        home: _Probe(key: key),
      ));
      key.currentState!.bump();
      key.currentState!.bump();
      await t.pump();
      return key.currentState!;
    }

    Set<String?> families(WidgetTester t) => t
        .renderObjectList<RenderParagraph>(find.byType(RichText))
        .map((p) => (p.text as TextSpan).style?.fontFamily)
        .toSet();

    testWidgets('بـAppLookScope: كلّ النصوص بالخطّ الجديد فوراً، والعدّاد باقٍ', (t) async {
      final state = await pumpProbe(t, scoped: true);
      expect(families(t), {'IBMPlexSansArabic'});
      AppLookPref.font.value = AppFont.almarai;
      await t.pump();
      expect(families(t), {'Almarai'});
      expect(state.mounted, isTrue);
      expect(state.count, 2, reason: 'التبديل لا يعيد إنشاء الحالة');
      expect(find.text('2'), findsOneWidget);
      AppLookPref.font.value = AppFont.ibmPlex;
      await t.pump();
      expect(families(t), {'IBMPlexSansArabic'});
    });

    testWidgets('بلا AppLookScope يبقى ما لا يعتمد على الثيم بخطّه القديم (لهذا وُجد)', (t) async {
      await pumpProbe(t, scoped: false);
      AppLookPref.font.value = AppFont.almarai;
      await t.pump();
      expect(families(t), {'IBMPlexSansArabic'});
    });
  });

  group('الإعدادات', () {
    Future<void> openSettings(WidgetTester t) async {
      await visualSetUp(s1bSasOwner);
      addTearDown(visualTearDown);
      final nav = GlobalKey<NavigatorState>();
      await pumpVisual(t, phone, navigatorKey: nav, home: (_) => Scaffold(backgroundColor: AppColors.bg));
      await settle(t, seconds: 1);
      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
      await settle(t, seconds: 2);
    }

    Future<void> drain(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
    }

    testWidgets('«الخطّ»: ورقةٌ بستّة خطوط كلٌّ بخطّه، والاختيار يُطبَّق ويُغلقها', (t) async {
      await openSettings(t);
      final row = find.byKey(const ValueKey('settings-font'));
      await t.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
      await t.ensureVisible(row);
      await t.pumpAndSettle();
      expect(find.descendant(of: row, matching: find.text('آي بي إم بلكس')), findsOneWidget);
      await t.tap(row);
      await settle(t, seconds: 1);
      for (final f in AppFont.values) {
        final tile = find.byKey(ValueKey('font-${f.name}'));
        expect(tile, findsOneWidget, reason: f.name);
        // النصوص وحدها — علامة الاختيار أيقونةٌ (RichText بخطّ MaterialIcons).
        final fams = t
            .renderObjectList<RenderParagraph>(find.descendant(of: tile, matching: find.byType(RichText)))
            .map((p) => (p.text as TextSpan).style?.fontFamily)
            .where((f) => f != 'MaterialIcons')
            .toSet();
        expect(fams, {f.family}, reason: 'صفّ ${f.name} يُعرض بخطّه');
      }
      await t.tap(find.byKey(const ValueKey('font-cairo')));
      await settle(t, seconds: 1);
      expect(AppLookPref.font.value, AppFont.cairo);
      expect(find.byKey(const ValueKey('font-cairo')), findsNothing, reason: 'الورقة أُغلقت');
      expect(find.descendant(of: row, matching: find.text('كايرو')), findsOneWidget);
      expect(t.takeException(), isNull);
      await drain(t);
    });

    // لا نصّ يُقصّ ولا يفيض (قاعدة المالك: 320–480 × خطّ الهاتف 1.2) — الصفّان والورقتان، بأطول اسمٍ مختار.
    for (final w in const [320.0, 390.0]) {
      for (final scale in const [1.0, 1.2]) {
        testWidgets('لا قصّ ولا فيضان: الصفّان والورقتان @${w.toInt()} × $scale', (t) async {
          t.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          await visualSetUp(s1bSasOwner);
          addTearDown(visualTearDown);
          AppLookPref.font.value = AppFont.alexandria; // الأعرض بين الأسماء بالصفّ
          final nav = GlobalKey<NavigatorState>();
          await pumpVisual(t, VisualDevice('_w${w.toInt()}', Size(w, 760), 2), navigatorKey: nav,
              home: (_) => Scaffold(backgroundColor: AppColors.bg));
          await settle(t, seconds: 1);
          nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
          await settle(t, seconds: 2);
          List<String> clipped() => t
              .renderObjectList<RenderParagraph>(find.byType(RichText))
              .where((p) => p.didExceedMaxLines)
              .map((p) => p.text.toPlainText())
              .toList();
          for (final key in const ['settings-style', 'settings-font']) {
            await t.scrollUntilVisible(find.byKey(ValueKey(key)), 120, scrollable: find.byType(Scrollable).first);
            await settle(t, seconds: 1);
            final inRow = t
                .renderObjectList<RenderParagraph>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(RichText)))
                .where((p) => p.didExceedMaxLines)
                .map((p) => p.text.toPlainText());
            expect(inRow, isEmpty, reason: 'صفّ $key مقصوص');
          }
          for (final key in const ['settings-font', 'settings-style']) {
            await t.tap(find.byKey(ValueKey(key)));
            await settle(t, seconds: 1);
            expect(clipped(), isEmpty, reason: 'ورقة $key');
            expect(t.takeException(), isNull, reason: 'فيضان بورقة $key');
            await t.tapAt(const Offset(10, 10)); // خارج الورقة ⇒ تُغلق
            await settle(t, seconds: 1);
          }
          await drain(t);
        });
      }
    }

    testWidgets('«نمط التصميم»: الثلاثة تُختار — «زجاجي» يُطبَّق ويُغلق الورقة', (t) async {
      await openSettings(t);
      final row = find.byKey(const ValueKey('settings-style'));
      await t.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
      await t.ensureVisible(row);
      await t.pumpAndSettle();
      expect(find.descendant(of: row, matching: find.text('أساسي')), findsOneWidget);
      await t.tap(row);
      await settle(t, seconds: 1);
      for (final s in AppStyle.values) {
        expect(find.byKey(ValueKey('style-${s.name}')), findsOneWidget);
      }
      expect(find.textContaining('قريباً'), findsNothing);
      await t.tap(find.byKey(const ValueKey('style-glass')));
      await settle(t, seconds: 1);
      expect(AppLookPref.style.value, AppStyle.glass);
      expect(find.byKey(const ValueKey('style-glass')), findsNothing, reason: 'الورقة أُغلقت');
      expect(find.descendant(of: row, matching: find.text('زجاجي')), findsOneWidget);
      expect(t.takeException(), isNull);
      await drain(t);
    });
  });
}

/// نصّان لا يعتمدان على الثيم (يقرآن AppType مباشرةً) وعدّادٌ في الحالة.
class _Probe extends StatefulWidget {
  const _Probe({super.key});

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  int count = 0;

  void bump() => setState(() => count++);

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Column(
          children: [
            Text('المشتركون', style: AppType.title()),
            Text('$count', style: AppType.label()),
          ],
        ),
      );
}

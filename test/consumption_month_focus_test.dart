import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/traffic_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/consumption_sheet.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_fonts.dart';

/// «الاستهلاك» ⇒ «شهريّ» (٢٩ نوفمبر — المالك: «نطلع مجموع لكل شهر يعني القيم تصير مطابقة للكارت… مو مجموع سنوي» ثمّ
/// «وشهر مو اسم خلي يكتب رقم شهر بالاجنيبي»): المربّعات الثلاث لشهرٍ واحد — الجاري لسنته (= «الشهر» بكرت القائمة) وإلّا آخر شهرٍ
/// فيه استهلاك — بسطر «شهر N» فوقها، والنقر على عمودٍ يبدّله. «يوميّ» كما كان (مجموع الشهر).
const _gib = 1073741824;

TrafficReport _rep(int year, List<int> totalsGiB) => TrafficReport(
      type: 'monthly',
      month: 1,
      year: year,
      total: totalsGiB.fold(0, (a, b) => a + b) * _gib,
      buckets: [
        for (var i = 0; i < totalsGiB.length; i++)
          TrafficBucket(index: i + 1, rx: totalsGiB[i] * _gib * 9 ~/ 10, tx: totalsGiB[i] * _gib ~/ 10, total: totalsGiB[i] * _gib),
      ],
    );

void main() {
  group('monthFocusFor', () {
    test('السنة الجارية ⇒ الشهر الجاري ولو بلا استهلاكٍ بعد (يطابق الكرت)', () {
      final now = DateTime(2026, 11, 29);
      expect(monthFocusFor(_rep(2026, [0, 0, 0, 5, 7, 5, 10, 13, 11, 13, 18, 0]), now), 11);
      expect(monthFocusFor(_rep(2026, [5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]), now), 11, reason: 'الكرت يقول صفراً أيضاً');
    });
    test('سنةٌ ماضية ⇒ آخر شهرٍ فيه استهلاك، وبلا استهلاكٍ أبداً ⇒ آخر خانة؛ وبلا تقرير ⇒ null', () {
      final now = DateTime(2026, 11, 29);
      expect(monthFocusFor(_rep(2025, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 4, 0]), now), 11);
      expect(monthFocusFor(_rep(2025, List.filled(12, 0)), now), 12);
      expect(monthFocusFor(null, now), isNull);
      expect(monthFocusFor(_rep(2026, const []), now), isNull);
    });
  });

  group('الشيت', () {
    late _Server server;
    final now = DateTime.now();

    setUpAll(() async {
      await loadAppFonts();
      WidgetController.hitTestWarningShouldBeFatal = true;
    });

    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      ProviderService.debugSet(null);
      server = _Server();
      ApiClient.dio.httpClientAdapter = server;
    });
    tearDown(() => AppColors.setDarkMode(false));

    final sub = Subscriber.fromJson({'idx': '746', 'username': 'dest10@hu', 'firstname': 'علي'});

    Future<void> open(WidgetTester t, {double width = 390, double scale = 1.0}) async {
      t.view.physicalSize = Size(width, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(EasyLocalization(
        supportedLocales: const [Locale('ar'), Locale('en')],
        path: 'assets/translations',
        startLocale: const Locale('ar'),
        fallbackLocale: const Locale('ar'),
        saveLocale: false,
        assetLoader: const _DiskLoader(),
        child: Builder(
          builder: (ctx) => MaterialApp(
            locale: ctx.locale,
            supportedLocales: ctx.supportedLocales,
            localizationsDelegates: ctx.localizationDelegates,
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (c) => Center(child: TextButton(onPressed: () => showConsumptionSheet(c, sub), child: const Text('open'))),
              ),
            ),
          ),
        ),
      ));
      await t.pumpAndSettle();
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }

    String tile(WidgetTester t, String label) {
      final col = find.ancestor(of: find.text(label), matching: find.byType(Column)).first;
      final texts = find.descendant(of: col, matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).toList();
      return texts.last ?? '';
    }

    testWidgets('«شهريّ»: المربّعات للشهر الجاري (= الكرت) لا مجموع السنة، و«شهر N» رقماً؛ والنقر على عمودٍ يبدّلها', (t) async {
      await open(t);
      // «يوميّ» كما كان: مجموع أيّام الشهر، بلا سطر «شهر»
      expect(find.byKey(const ValueKey('cons-focus-label')), findsNothing);
      expect(tile(t, 'الإجمالي'), fmtBytes(server.dailyTotal));
      await t.tap(find.text('شهريّ'));
      await t.pumpAndSettle();
      final m = now.month;
      final label = t.widget<Text>(find.byKey(const ValueKey('cons-focus-label')));
      expect(label.textSpan!.toPlainText(), startsWith('شهر $m'), reason: 'رقمٌ لا اسم');
      expect(label.textSpan!.toPlainText(), contains('انقر على عمود شهرٍ'));
      expect(tile(t, 'الإجمالي'), fmtBytes(server.monthTotal(m)), reason: 'الشهر الجاري لا مجموع السنة');
      expect(tile(t, 'التحميل'), fmtBytes(server.monthTotal(m) * 9 ~/ 10));
      expect(tile(t, 'الرفع'), fmtBytes(server.monthTotal(m) ~/ 10));
      expect(fmtBytes(server.monthTotal(m)), isNot(fmtBytes(server.yearTotal)), reason: 'الاختبار يميّز الشهر عن السنة');
      // العمود المختار ظاهرٌ عند الفتح (الشهر ١١ كان خارج الشاشة والظاهر كلّه باهتاً)
      final bar = t.getRect(find.byKey(ValueKey('cons-bar-$m')));
      expect(bar.left >= 0 && bar.right <= 390, isTrue, reason: 'عمود الشهر $m ظاهر: $bar');
      final pick = m == 1 ? 2 : 1;
      // الأعمدة فُتحت على الشهر المختار (آخرها) ⇒ تمريرٌ إلى أوّلها كالمستخدم
      await t.scrollUntilVisible(find.byKey(ValueKey('cons-bar-$pick')), -200, scrollable: find.byType(Scrollable).last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey('cons-bar-$pick')));
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const ValueKey('cons-focus-label'))).textSpan!.toPlainText(), startsWith('شهر $pick'));
      expect(tile(t, 'الإجمالي'), fmtBytes(server.monthTotal(pick)));
      expect(tile(t, 'التحميل'), fmtBytes(server.monthTotal(pick) * 9 ~/ 10));
      // السنة الماضية: آخر شهرٍ فيه استهلاك (١١ — كانون الأوّل فارغ في المزيّف)
      await t.tap(find.widgetWithIcon(IconButton, LucideIcons.chevronRight300)); // السابق (يمين بالعربيّ)
      await t.pumpAndSettle();
      expect(server.lastYear, now.year - 1);
      expect(t.widget<Text>(find.byKey(const ValueKey('cons-focus-label'))).textSpan!.toPlainText(), startsWith('شهر 11'));
      expect(tile(t, 'الإجمالي'), fmtBytes(server.monthTotal(11)));
      // «يوميّ» مجدّداً ⇒ لا سطر «شهر» والمربّعات مجموع الشهر
      await t.tap(find.text('يوميّ'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('cons-focus-label')), findsNothing);
      expect(t.takeException(), isNull);
    });

    for (final dark in [false, true]) {
      testWidgets('٣٢٠ نقطة بخطٍّ ×١٫٢ (${dark ? 'غامق' : 'فاتح'}): السطر والمربّعات والأعمدة بلا فيضان', (t) async {
        AppColors.setDarkMode(dark);
        await open(t, width: 320, scale: 1.2);
        await t.tap(find.text('شهريّ'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.byKey(const ValueKey('cons-focus-label')), findsOneWidget);
        final r = t.getRect(find.byKey(const ValueKey('cons-focus-label')));
        expect(r.left, greaterThanOrEqualTo(0));
        expect(r.right, lessThanOrEqualTo(320));
      });
    }
  });
}

class _DiskLoader extends AssetLoader {
  const _DiskLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) =>
      Future.value(jsonDecode(File('assets/translations/${locale.languageCode}.json').readAsStringSync()) as Map<String, dynamic>);
}

/// خادمٌ مزيّف لـ`/api/v2/subscribers/746/traffic`: يوميّ = ٣٠ يوماً × ٢ GiB؛ شهريّ = الشهر m بـ m×١٠ GiB (٩٠٪ تحميل)،
/// وكانون الأوّل فارغ في السنة الماضية.
class _Server implements HttpClientAdapter {
  int lastYear = 0;
  int get dailyTotal => 30 * 2 * _gib;
  int monthTotal(int m) => m * 10 * _gib;
  int get yearTotal => List.generate(12, (i) => monthTotal(i + 1)).fold(0, (a, b) => a + b);

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final q = o.queryParameters;
    final type = '${q['type']}';
    final year = int.tryParse('${q['year']}') ?? DateTime.now().year;
    lastYear = year;
    final Map<String, dynamic> body;
    if (o.path == '/api/v2/subscribers/746/traffic' && type == 'monthly') {
      final past = year < DateTime.now().year;
      final buckets = [
        for (var m = 1; m <= 12; m++)
          {'i': m, 'rx': (past && m == 12) ? 0 : monthTotal(m) * 9 ~/ 10, 'tx': (past && m == 12) ? 0 : monthTotal(m) ~/ 10, 'total': (past && m == 12) ? 0 : monthTotal(m)},
      ];
      body = {'success': true, 'type': 'monthly', 'month': 1, 'year': year, 'buckets': buckets, 'total': buckets.fold<int>(0, (a, b) => a + (b['total'] as int))};
    } else if (o.path == '/api/v2/subscribers/746/traffic') {
      final buckets = [for (var d = 1; d <= 30; d++) {'i': d, 'rx': 2 * _gib * 9 ~/ 10, 'tx': 2 * _gib ~/ 10, 'total': 2 * _gib}];
      body = {'success': true, 'type': 'daily', 'month': q['month'], 'year': year, 'buckets': buckets, 'total': dailyTotal};
    } else {
      body = {'success': false, 'message': 'unexpected ${o.path}'};
    }
    return ResponseBody.fromString(jsonEncode(body), 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

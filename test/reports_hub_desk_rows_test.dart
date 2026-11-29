// «التقارير» على الحاسبة (٢٩ نوفمبر — صورة المالك: عمود «المال والديون» بستّ بطاقاتٍ طويلاً وبجانبه عمودا «التفعيلات» (بطاقة)
// و«الجلسات والنشاط» (بطاقتان) وفراغٌ تحتهما — «صلح هاي التقارير هيج تظهر»).
//
// الآن شبكةٌ واحدة تُملأ صفّاً صفّاً ([ReportGroupsDesk]): العائلة التي تبلغ عدد الأعمدة صفوفٌ كاملة تحت عنوانها، والأصغر تتجاور
// بصفٍّ واحد كلٌّ بعرض بطاقاتها؛ بطاقات الصفّ بطول أطولها، والأعمدة على حوافٍّ واحدة في الصفحة كلّها؛ والهاتف كما كان.
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/screens/reports/reports_hub_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'visual_perm/visual_perm_harness.dart';

class _Offline implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async =>
      ResponseBody.fromString('{"success":false}', 404, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  void close({bool force = false}) {}
}

Widget _tile(String key, {int lines = 1}) => Container(
      key: ValueKey(key),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: Colors.black12)),
      child: Text(List.filled(lines, 'وصف التقرير').join('\n')),
    );

/// كصورة المالك: المال ٦ (الثانية بوصفٍ من ثلاثة أسطر)، التفعيلات ١، النشاط ٢.
List<ReportGroup> _groups({int money = 6, int acts = 1, int activity = 2, int earthlink = 0}) => [
      (label: 'المال والديون', color: AppColors.success, tiles: [for (var i = 0; i < money; i++) _tile('m$i', lines: i == 1 ? 3 : 1)]),
      (label: 'التفعيلات', color: AppColors.brand, tiles: [for (var i = 0; i < acts; i++) _tile('a$i')]),
      (label: 'الجلسات والنشاط', color: AppColors.info, tiles: [for (var i = 0; i < activity; i++) _tile('s$i')]),
      if (earthlink > 0) (label: 'ايرث لنك', color: AppColors.anomaly, tiles: [for (var i = 0; i < earthlink; i++) _tile('e$i')]),
    ];

void main() {
  setUpAll(visualSetUpAll);

  group('الصفوف', () {
    test('العائلة التي تبلغ الأعمدة صفوفٌ كاملة، والأصغر تتجاور بترتيبها، والفارغة لا صفّ لها', () {
      expect(ReportGroupsDesk.pack([6, 1, 2], 3), [[0], [1, 2]], reason: 'صورة المالك: المال صفّان، ثمّ التفعيلات والنشاط بصفّ');
      expect(ReportGroupsDesk.pack([6, 1, 2, 3], 3), [[0], [1, 2], [3]], reason: 'وايرث لنك صفٌّ كامل');
      expect(ReportGroupsDesk.pack([2, 1], 3), [[0, 1]]);
      expect(ReportGroupsDesk.pack([1, 1, 1, 1], 3), [[0, 1, 2], [3]]);
      expect(ReportGroupsDesk.pack([2, 2], 3), [[0], [1]], reason: 'لا تتجاوز الأعمدة');
      expect(ReportGroupsDesk.pack([1, 3, 1], 3), [[0], [1], [2]], reason: 'الترتيب لا يتبدّل لملء فراغ');
      expect(ReportGroupsDesk.pack([0, 2, 1], 3), [[1, 2]]);
      expect(ReportGroupsDesk.pack([6, 1, 2], 2), [[0], [1], [2]]);
      expect(ReportGroupsDesk.pack([6, 1, 2], 1), [[0], [1], [2]]);
    });

    test('الأعمدة بالعرض كـDeskGrid: ٣ ثمّ ٢ ثمّ عمود', () {
      expect([for (final w in [1400.0, 1000.0, 900.0, 600.0, 500.0, 300.0]) ReportGroupsDesk.columnsFor(w)], [3, 3, 3, 2, 1, 1]);
    });
  });

  Future<void> pumpDesk(WidgetTester t, double width, Widget child, {double scale = 1.0, bool dark = false}) async {
    t.view.physicalSize = Size(width, 2400);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = scale;
    AppColors.setDarkMode(dark);
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => AppColors.setDarkMode(false));
    await t.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: AppType.family, brightness: dark ? Brightness.dark : Brightness.light),
      home: Directionality(textDirection: TextDirection.rtl, child: DesktopScope(child: child)),
    ));
    await t.pump();
  }

  Rect r(WidgetTester t, String k) => t.getRect(find.byKey(ValueKey(k)));

  testWidgets('صورة المالك على ١٢٠٠: المال صفّان من ثلاث، ثمّ التفعيلات والنشاط بصفٍّ واحد على أعمدته نفسها، والصفّ بطول أطوله', (t) async {
    await pumpDesk(t, 1200, Scaffold(body: ListView(children: [ReportGroupsDesk(groups: _groups())])));
    expect(t.takeException(), isNull);
    // صفّا المال
    expect([r(t, 'm1').top, r(t, 'm2').top], [r(t, 'm0').top, r(t, 'm0').top]);
    expect([r(t, 'm4').top, r(t, 'm5').top], [r(t, 'm3').top, r(t, 'm3').top]);
    expect(r(t, 'm3').top, greaterThan(r(t, 'm0').bottom));
    // بطول أطولها (الثانية بثلاثة أسطر)
    expect(r(t, 'm1').height, greaterThan(r(t, 'm3').height));
    expect([r(t, 'm0').height, r(t, 'm2').height], [r(t, 'm1').height, r(t, 'm1').height]);
    // التفعيلات والنشاط بصفٍّ واحد تحت المال، وعناوينهما على سطرٍ واحد
    expect([r(t, 's0').top, r(t, 's1').top], [r(t, 'a0').top, r(t, 'a0').top]);
    expect(r(t, 'a0').top, greaterThan(r(t, 'm5').bottom));
    expect(t.getRect(find.text('التفعيلات')).top, t.getRect(find.text('الجلسات والنشاط')).top);
    // الأعمدة واحدة: من اليمين (RTL) — المال ٠ و٣ والتفعيلات، ثمّ ١ و٤ والنشاط الأوّل، ثمّ ٢ و٥ والنشاط الثاني
    for (final col in [
      ['m0', 'm3', 'a0'],
      ['m1', 'm4', 's0'],
      ['m2', 'm5', 's1'],
    ]) {
      final rects = [for (final k in col) r(t, k)];
      expect(rects.map((x) => x.left.roundToDouble()).toSet().length, 1, reason: '$col على حافّةٍ واحدة');
      expect(rects.map((x) => x.width.roundToDouble()).toSet().length, 1, reason: '$col بعرضٍ واحد');
    }
    expect(r(t, 'm0').right, greaterThan(r(t, 'm1').right), reason: 'الأولى يميناً');
  });

  testWidgets('٦٠٠ (عمودان): المال صفوفٌ من اثنتين، والتفعيلات وحدها ثمّ النشاط صفٌّ كامل؛ و٥٠٠ عمودٌ واحد؛ ومع ايرث لنك', (t) async {
    await pumpDesk(t, 600, Scaffold(body: ListView(children: [ReportGroupsDesk(groups: _groups())])));
    expect(t.takeException(), isNull);
    expect(r(t, 'm1').top, r(t, 'm0').top);
    expect(r(t, 'm2').top, greaterThan(r(t, 'm0').bottom));
    expect(r(t, 'a0').left.round(), r(t, 'm0').left.round());
    expect(r(t, 's0').top, greaterThan(r(t, 'a0').bottom));
    expect(r(t, 's1').top, r(t, 's0').top);

    await pumpDesk(t, 500, Scaffold(body: ListView(children: [ReportGroupsDesk(groups: _groups())])));
    expect(t.takeException(), isNull);
    final keys = ['m0', 'm1', 'm2', 'm3', 'm4', 'm5', 'a0', 's0', 's1'];
    for (var i = 1; i < keys.length; i++) {
      expect(r(t, keys[i]).top, greaterThan(r(t, keys[i - 1]).top), reason: '${keys[i]} تحت ${keys[i - 1]}');
      expect(r(t, keys[i]).width.round(), r(t, 'm0').width.round());
    }

    await pumpDesk(t, 1200, Scaffold(body: ListView(children: [ReportGroupsDesk(groups: _groups(earthlink: 3))])));
    expect(t.takeException(), isNull);
    expect([r(t, 'e1').top, r(t, 'e2').top], [r(t, 'e0').top, r(t, 'e0').top]);
    expect(r(t, 'e0').top, greaterThan(r(t, 's0').bottom));
  });

  testWidgets('لا فيض: ٩٠٠–١٦٠٠ × ١٫٠/١٫٢، فاتح وداكن', (t) async {
    for (final w in [900.0, 1280.0, 1600.0]) {
      for (final s in [1.0, 1.2]) {
        for (final dark in [false, true]) {
          await pumpDesk(t, w, Scaffold(body: ListView(children: [ReportGroupsDesk(groups: _groups())])), scale: s, dark: dark);
          expect(t.takeException(), isNull, reason: '@$w × $s ${dark ? 'داكن' : 'فاتح'}');
        }
      }
    }
  });

  group('«التقارير» نفسها', () {
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
      ApiClient.dio.httpClientAdapter = _Offline();
      PermissionsService.debugSet(isEmployee: false);
    });
    tearDown(PermissionsService.debugReset);

    final cards = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_ReportCard');

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('الحاسبة: البطاقات على شبكةٍ واحدة — عرضٌ واحد، ثلاث حوافّ، بطاقات الصفّ بطولٍ واحد، والتفعيلات بجانب النشاط', (t) async {
      for (final s in [1.0, 1.2]) {
        await pumpDesk(t, 1260, const ReportsHubScreen(), scale: s);
        await settle(t);
        expect(t.takeException(), isNull, reason: '× $s');
        final rects = [for (final e in cards.evaluate()) t.getRect(find.byWidget(e.widget))];
        expect(rects.length, greaterThanOrEqualTo(6), reason: 'المال (الماليّ والباقات وديون المدراء) والتفعيلات والنشاط');
        expect(rects.map((x) => x.width.round()).toSet().length, 1, reason: 'عرضٌ واحد × $s');
        expect(rects.map((x) => x.left.round()).toSet().length, lessThanOrEqualTo(3), reason: 'ثلاث حوافّ × $s');
        final byTop = <int, Set<int>>{};
        for (final x in rects) {
          (byTop[x.top.round()] ??= {}).add(x.height.round());
        }
        for (final e in byTop.entries) {
          expect(e.value.length, 1, reason: 'صفّ ${e.key}: بطولٍ واحد × $s');
        }
        expect(t.getRect(find.text('reports.group_activations')).top, t.getRect(find.text('reports.group_activity')).top,
            reason: 'التفعيلات (١) والنشاط (٢) بصفٍّ واحد × $s');
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
      }
    });

    testWidgets('الهاتف كما كان: عائلةٌ تحت عائلة وبطاقةٌ تحت بطاقة', (t) async {
      t.view.physicalSize = const Size(390, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(const MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: ReportsHubScreen())));
      await settle(t);
      expect(find.byType(ReportGroupsDesk), findsNothing);
      final rects = [for (final e in cards.evaluate()) t.getRect(find.byWidget(e.widget))];
      for (var i = 1; i < rects.length; i++) {
        expect(rects[i].top, greaterThan(rects[i - 1].top));
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  });
}

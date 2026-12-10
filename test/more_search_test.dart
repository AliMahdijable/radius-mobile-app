// «قوائم أخرى» — البحث يصل الأقسام الفرعيّة (٣ ديسمبر — المالك: «البحث في قسم القوائم الاخرى مفروض يبحث حتى بالاقسام الفرعي»):
// بنود «واتساب وتلغرام» و«التقارير» تظهر تحت «من داخل الأقسام» باسم قسمها، وتُفتح مباشرةً؛ ولا نتيجة ⇒ جملةٌ واحدة.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/screens/more_modules_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/finance_report_v2_screen.dart';
import 'package:rad_mysvcs/theme/app_look.dart';

import 'design_v4_fixtures.dart';
import 'support/app_fonts.dart';
import 'visual_perm/visual_perm_harness.dart';

class _Fx implements HttpClientAdapter {
  _Fx(this.inner);
  final HttpClientAdapter inner;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final section = designV4Fixture(o.method, o.uri.path, o.queryParameters);
    if (section != null) {
      return ResponseBody.fromString(jsonEncode(section.$2), section.$1, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });
    }
    return inner.fetch(o, rs, cf);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() async {
    await loadAllAppFonts();
    await visualSetUpAll();
  });
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<void> open(WidgetTester t) async {
    final server = await visualSetUp(s1bSasOwner);
    ApiClient.dio.httpClientAdapter = _Fx(server);
    await pumpVisual(t, phoneTall, home: (_) => const MoreModulesScreen(), wrap: (c) => AppLookScope(child: c));
    await settle(t, seconds: 3);
  }

  Future<void> type(WidgetTester t, String q) async {
    await t.enterText(find.descendant(of: find.byKey(const ValueKey('more-search')), matching: find.byType(TextField)), q);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> done(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 6));
    await visualTearDown();
  }

  testWidgets('تقريرٌ باسمه: يظهر «من داخل الأقسام» باسم «التقارير» ويُفتح مباشرةً', (t) async {
    await open(t);
    await type(t, 'المالي');
    final row = find.byKey(const ValueKey('more-sub-r_financial'));
    expect(find.byKey(const ValueKey('more-group-sub')), findsOneWidget);
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('التقارير')), findsOneWidget, reason: 'اسم القسم تحت اسم البند');
    expect(find.byKey(const ValueKey('more-group-attention')), findsNothing, reason: '«بانتظارك» للقائمة بلا بحث');
    await t.tap(row);
    await settle(t, seconds: 2);
    expect(find.byType(FinanceReportV2Screen), findsOneWidget);
    await done(t);
  });

  testWidgets('بندٌ من «واتساب وتلغرام» (تلغرام) يظهر باسم قسمه', (t) async {
    await open(t);
    await type(t, 'تلغرام');
    final row = find.byKey(const ValueKey('more-sub-telegram'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('واتساب وتلغرام')), findsOneWidget);
    await done(t);
  });

  testWidgets('لا شيء يطابق ⇒ جملةٌ واحدة، والمسح يعيد القائمة', (t) async {
    await open(t);
    await type(t, 'ززززز');
    expect(find.text('لا يوجد قسمٌ بهذا الاسم'), findsOneWidget);
    expect(find.byKey(const ValueKey('more-group-sub')), findsNothing);
    await type(t, '');
    expect(find.text('لا يوجد قسمٌ بهذا الاسم'), findsNothing);
    expect(find.byKey(const ValueKey('more-group-attention')), findsOneWidget, reason: 'القائمة كاملةً بـ«بانتظارك» ثانيةً');
    await done(t);
  });
}

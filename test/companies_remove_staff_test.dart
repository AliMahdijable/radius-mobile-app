import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/screens/account/companies_screen.dart';
import 'package:rad_mysvcs/services/account_service.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «موظّفو الصفحة» (١٠ ديسمبر — حادثة moh883: مديرٌ أزال صفحته من «شركاتي» فرُفض دخول موظّفيه ولم يعرف لماذا):
/// نافذة «إزالة الشركة» تقول قبل الإزالة إنّ موظّفي الصفحة (N) لن يدخلوا حتى تُضاف من جديد — من عدّ الخادم
/// (`GET /api/account/companies/employees`). صفرٌ أو خادمٌ أقدم (404) أو صفّ موظّف ⇒ النافذة كما كانت.

class _Account implements HttpClientAdapter {
  _Account(this.companies, {this.staff});
  List<Map<String, Object?>> companies;
  List<Map<String, Object?>>? staff;
  int staffStatus = 200;
  final removed = <Map<String, dynamic>>[];
  int staffCalls = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    Object body = {'ok': false};
    var status = 200;
    if (o.path == '/api/account/companies') {
      body = {'success': true, 'companies': companies};
    } else if (o.path == '/api/account/companies/employees') {
      staffCalls += 1;
      status = staffStatus;
      body = staffStatus == 200 ? {'ok': true, 'pages': staff ?? const []} : {'error': 'not-found'};
    } else if (o.path == '/api/account/companies/remove') {
      final d = (o.data as Map).cast<String, dynamic>();
      removed.add(d);
      companies = [for (final x in companies) if (!(x['sasCode'] == d['sasCode'] && x['username'] == d['username'])) x];
      body = {'ok': true, 'companies': companies};
    }
    return ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});
  }

  @override
  void close({bool force = false}) {}
}

const _me = AccountMe(
  registered: true,
  email: 'agent@example.com',
  accountStatus: 'active',
  subscription: AccountSubscription(status: 'active', active: true, daysLeft: 300),
);

const _admin = {'sasCode': 'jt', 'sasUrl': 'https://jt.example', 'username': 'admin1@redax', 'label': 'JT Net', 'role': 'admin', 'locked': false};
const _empRow = {'sasCode': 'otto', 'sasUrl': 'https://otto.example', 'username': 'worker1', 'label': 'Otto', 'role': 'employee', 'locked': false};

const _small = VisualDevice('_320', Size(320, 640), 2);
const _smallDark = VisualDevice('_320_dark', Size(320, 640), 2, dark: true);

void main() {
  late _Account account;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    account = _Account([_admin, _empRow], staff: [
      {'sasCode': 'jt', 'username': 'admin1@redax', 'employees': 3},
      {'sasCode': 'otto', 'username': 'worker1', 'employees': 4}, // لا يكون من الخادم — احتياطٌ لصفّ الموظّف
    ]);
    AccountApi.dio.httpClientAdapter = account;
    AccountApi.tokenSource = ({bool force = false}) async => 'account-test';
  });
  tearDown(() => AccountApi.tokenSource = AccountService.idToken);

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> pump(WidgetTester t, {VisualDevice d = phone, double scale = 1}) async {
    await pumpVisual(t, d,
        home: (_) => const CompaniesScreen(me: _me),
        wrap: scale == 1
            ? null
            : (child) => Builder(
                  builder: (ctx) =>
                      MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)), child: child),
                ));
    await settle(t);
  }

  Future<void> openRemove(WidgetTester t, String label) async {
    await t.longPress(find.text(label));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('إزالة الشركة'), findsOneWidget, reason: 'النافذة مفتوحة');
  }

  final warning = find.byKey(const ValueKey('remove-staff-warning'));

  testWidgets('صفحةٌ لها ٣ موظّفين ⇒ التنبيه بعددهم قبل الإزالة، و«إزالة» تمضي كما كانت', (t) async {
    await pump(t);
    expect(account.staffCalls, 1, reason: 'يُسأل العدد مع تحميل الشاشة');
    await openRemove(t, 'JT Net');
    expect(warning, findsOneWidget);
    expect(find.text('موظّفو هذه الصفحة (3) لن يستطيعوا تسجيل الدخول حتى تضيفها من جديد.'), findsOneWidget);
    await t.tap(find.text('إزالة').last);
    await settle(t);
    expect(account.removed, [
      {'sasCode': 'jt', 'username': 'admin1@redax'}
    ]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('«إلغاء» لا يزيل شيئاً', (t) async {
    await pump(t);
    await openRemove(t, 'JT Net');
    await t.tap(find.text('إلغاء').last);
    await settle(t);
    expect(account.removed, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('صفر موظّفين ⇒ النافذة كما كانت', (t) async {
    account.staff = [
      {'sasCode': 'jt', 'username': 'admin1@redax', 'employees': 0}
    ];
    await pump(t);
    await openRemove(t, 'JT Net');
    expect(warning, findsNothing);
    expect(find.textContaining('إزالة JT Net (admin1@redax)'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('خادمٌ أقدم (404) ⇒ النافذة كما كانت بلا خطأ ظاهر', (t) async {
    account.staffStatus = 404;
    await pump(t);
    expect(find.text('JT Net'), findsOneWidget, reason: 'القائمة سليمة');
    await openRemove(t, 'JT Net');
    expect(warning, findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('صفّ الموظّف ⇒ لا تنبيه (إزالته لا توقف أحداً)', (t) async {
    await pump(t);
    await openRemove(t, 'Otto');
    expect(warning, findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  for (final d in [_small, _smallDark]) {
    testWidgets('٣٢٠ × خطّ ١٫٣ (${d.dark ? 'داكن' : 'فاتح'}): التنبيه كاملٌ بلا فيض', (t) async {
      await pump(t, d: d, scale: 1.3);
      await openRemove(t, 'JT Net');
      expect(warning, findsOneWidget);
      expect(t.takeException(), isNull);
      final box = t.getRect(warning);
      expect(box.left >= 0 && box.right <= 320, isTrue, reason: 'داخل الشاشة: $box');
      await t.pumpWidget(const SizedBox());
    });
  }

  test('AccountApi.companyEmployees: مفتاح «رمز|يوزر»، والصفوف التالفة تُهمَل', () async {
    account.staff = [
      {'sasCode': 'jt', 'username': 'admin1@redax', 'employees': 2},
      {'sasCode': 'jt', 'employees': 5},
      {'sasCode': 'x', 'username': 'y', 'employees': 'NaN'},
    ];
    expect(await AccountApi.companyEmployees(), {'jt|admin1@redax': 2});
    account.staffStatus = 500;
    expect(await AccountApi.companyEmployees(), isEmpty);
  });
}

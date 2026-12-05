import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/auth_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/edit_subscriber_sheet.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «كل الشركات» — حقل «تاريخ الانتهاء» في «تعديل المشترك» بصلاحيّة حسابك في شركة المشترك لا المفتوحة (٥ ديسمبر ٢٠٢٦ —
/// المالك: «خليه يتبع صلاحية الشركة مو الشركة المفتوحة»). قبلها: الحقل بقاعدة دخول المفتوحة لكلّ الصفوف — مديرٌ رئيسيّ بالمفتوحة
/// يراه لمشتركي شركةٍ هو فيها فرعيّ بلا صلاحيّة، وفرعيٌّ بالمفتوحة لا يراه لشركةٍ هو رئيسيّها.
/// الجواب: `GET /api/auth/me` موجَّهاً لشركة الصفّ (`canEditExpiration` من الخادم الأحدث، وإلّا قاعدة الدخول من الردّ)، سؤالٌ واحد
/// لكلّ شركة يُحفظ؛ تعذّره ⇒ حكم المفتوحة كما كان.
const _kOpen = 'c0000000000a1';
const _kRx = 'c0000000000b2'; // ساسٌ حسابك فيه فرعيّ بلا تعديل التاريخ
const _kJt = 'c0000000000c3'; // ساسٌ حسابك فيه يملك تعديل التاريخ
const _kLegacy = 'c0000000000d4'; // خادمٌ أقدم: قائمة الصلاحيّات بلا canEditExpiration
const _kFail = 'c0000000000f5'; // السؤال يتعذّر
const _kEl = 'c0000000000e6'; // ايرث لنك: الحقل لا يظهر أبداً

const _label = 'تاريخ الانتهاء';

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

class _Srv implements HttpClientAdapter {
  final asked = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    final path = o.uri.path;
    final m = o.method.toUpperCase();
    asked.add('$m $path ${key ?? '-'}');
    final h = key == null ? const <String, List<String>>{} : {'x-company-key': [key]};
    ResponseBody j(Object body, {int status = 200}) => _json(status, body, headers: h);
    if (path == '/api/auth/me') {
      switch (key) {
        case _kRx:
          return j({'success': true, 'user': {'id': 'rx:5', 'isSuperAdmin': false, 'permissions': <String>[], 'canEditExpiration': false}});
        case _kJt:
          return j({'success': true, 'user': {'id': 'jt:6836', 'isSuperAdmin': false, 'permissions': ['prm_users_advanced'], 'canEditExpiration': true}});
        case _kLegacy:
          return j({'success': true, 'user': {'id': 'lg:3', 'isSuperAdmin': false, 'permissions': ['prm_profiles_create']}});
        case _kFail:
          return j({'success': false, 'message': 'تعذّر'}, status: 500);
        default:
          return j({'success': true, 'user': {'id': 'supernet:12', 'isSuperAdmin': true}});
      }
    }
    final sub = RegExp(r'^/api/v2/subscribers/(\d+)(/[a-z-]+)?$').firstMatch(path);
    if (sub != null && m == 'GET') {
      final tail = sub.group(2) ?? '';
      if (tail == '/activation-data') {
        return j({'success': true, 'data': {'expiration': '2026-12-30 14:00:00', 'profile_id': 9, 'subscription_active': true}});
      }
      if (tail == '/password') return j({'success': true, 'password': 'pw'});
      if (tail.isEmpty) return j({'success': true, 'data': {'idx': sub.group(1), 'username': 'ali.x'}});
    }
    return j({'success': true, 'data': []});
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _companies() => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0},
        {'key': _kRx, 'code': 'rx', 'username': 'u1', 'name': 'ساس الفرعيّ', 'status': 'ok', 'admin_id': 'rx:5', 'ns': 'r', 'currency': 'IQD', 'color_index': 1},
        {'key': _kJt, 'code': 'jt', 'username': 'u2', 'name': 'الجزيرة', 'status': 'ok', 'admin_id': 'jt:6836', 'ns': 'j', 'currency': 'IQD', 'color_index': 2},
        {'key': _kLegacy, 'code': 'lg', 'username': 'u3', 'name': 'القديم', 'status': 'ok', 'admin_id': 'lg:3', 'ns': 'l', 'currency': 'IQD', 'color_index': 3},
        {'key': _kFail, 'code': 'fx', 'username': 'u4', 'name': 'المتعذّر', 'status': 'ok', 'admin_id': 'fx:4', 'ns': 'f', 'currency': 'IQD', 'color_index': 4},
        {'key': _kEl, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'u5', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'currency': 'IQD', 'color_index': 5},
      ],
    };

Subscriber _row(String? key, {String idx = '41'}) => Subscriber(
    idx: idx, username: 'ali.x', firstname: 'علي', lastname: 'س', phone: '07701234567', expiration: '2026-12-30 14:00:00', companyKey: key);

void main() {
  setUpAll(visualSetUpAll);
  late _Srv srv;

  Future<void> up(WidgetTester t, {required bool openCanEdit}) async {
    await visualSetUp(s1bSasOwner);
    const st = FlutterSecureStorage();
    await st.write(key: 'auth.can_access_managers', value: openCanEdit ? '1' : '0');
    await st.write(key: 'auth.can_access_packages', value: '0');
    srv = _Srv();
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    MergedMode.reset();
    MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
    expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    SubscribersApi.clearAllCaches();
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
    MergedMode.reset();
    MergedDateField.debugFetch = null;
    await visualTearDown();
  }

  Future<void> settleReal(WidgetTester t, {int rounds = 8}) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  /// يفتح «تعديل المشترك» لصفّ [s] ويعيد: هل ظهر حقل التاريخ؟
  Future<bool> openSheet(WidgetTester t, Subscriber s) async {
    late BuildContext ctx;
    await pumpVisual(t, const VisualDevice('', Size(390, 2400), 1),
        home: (_) => Scaffold(body: Builder(builder: (c) {
              ctx = c;
              return const SizedBox.expand();
            })));
    await settleReal(t);
    unawaited(showEditSubscriberSheet(ctx, s));
    await settleReal(t);
    expect(t.takeException(), isNull);
    final shown = find.text(_label, skipOffstage: false).evaluate().isNotEmpty;
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(milliseconds: 300));
    return shown;
  }

  int meAsks(String key) => srv.asked.where((a) => a == 'GET /api/auth/me $key').length;

  testWidgets('أ: مديرٌ رئيسيّ بالمفتوحة — شركةٌ حسابك فيها بلا تعديل التاريخ ⇒ لا حقل لمشتركها؛ والمفتوحة كما كانت (بلا سؤال)', (t) async {
    await up(t, openCanEdit: true);
    try {
      expect(await openSheet(t, _row(_kRx)), isFalse, reason: 'صلاحيّة شركة المشترك: ${srv.asked}');
      expect(meAsks(_kRx), 1, reason: 'سؤالٌ موجَّه لشركة الصفّ');
      expect(await openSheet(t, _row(_kOpen)), isTrue, reason: 'صفّ المفتوحة بحكمها');
      expect(await openSheet(t, _row(null)), isTrue, reason: 'صفٌّ بلا مفتاح = المفتوحة');
      expect(srv.asked.where((a) => a.startsWith('GET /api/auth/me') && !a.endsWith(_kRx)), isEmpty,
          reason: 'المفتوحة لا تُسأل: ${srv.asked}');
    } finally {
      await down(t);
    }
  });

  testWidgets('ب: فرعيٌّ بلا صلاحيّة بالمفتوحة — شركةٌ حسابك فيها يملك تعديل التاريخ ⇒ الحقل لمشتركها، ولا يظهر للمفتوحة', (t) async {
    await up(t, openCanEdit: false);
    try {
      expect(await openSheet(t, _row(_kJt)), isTrue, reason: 'صلاحيّة شركة المشترك: ${srv.asked}');
      expect(await openSheet(t, _row(_kOpen)), isFalse, reason: 'المفتوحة بحكمها');
      expect(await openSheet(t, _row(_kJt, idx: '42')), isTrue);
      expect(meAsks(_kJt), 1, reason: 'جوابٌ محفوظ لشركته: سؤالٌ واحد لمشتركَين');
    } finally {
      await down(t);
    }
  });

  testWidgets('ج: خادمٌ أقدم بلا canEditExpiration ⇒ قاعدة الدخول من الردّ؛ تعذّر السؤال ⇒ حكم المفتوحة ولا يُحفظ؛ ايرث لنك لا حقل', (t) async {
    await up(t, openCanEdit: false);
    try {
      expect(await openSheet(t, _row(_kLegacy)), isTrue, reason: 'prm_profiles_create كالدخول');
      expect(await openSheet(t, _row(_kFail)), isFalse, reason: 'تعذّر ⇒ حكم المفتوحة (لا)');
      expect(await openSheet(t, _row(_kFail, idx: '43')), isFalse);
      expect(meAsks(_kFail), 2, reason: 'التعذّر لا يُحفظ: يُسأل ثانيةً');
      expect(await openSheet(t, _row(_kEl)), isFalse, reason: 'ايرث لنك');
    } finally {
      await down(t);
    }
    await up(t, openCanEdit: true);
    try {
      expect(await openSheet(t, _row(_kFail)), isTrue, reason: 'تعذّر ⇒ حكم المفتوحة (نعم)');
    } finally {
      await down(t);
    }
  });

  testWidgets('د: خارج «كل الشركات» لا سؤال — الحقل بحكم الجلسة كما كان', (t) async {
    await up(t, openCanEdit: true);
    try {
      MergedMode.reset(); // خارج الوضع
      expect(await openSheet(t, _row(null)), isTrue);
      expect(srv.asked.where((a) => a.startsWith('GET /api/auth/me')), isEmpty, reason: '${srv.asked}');
    } finally {
      await down(t);
    }
  });

  test('هـ: قاعدة الردّ (صرفة) — الصريح أوّلاً، ثمّ الرئيسيّ، ثمّ قائمة الدخول؛ الموظّف لا نعرف', () {
    expect(AuthApi.dateFieldFromMe({'canEditExpiration': false, 'isSuperAdmin': true}), isFalse, reason: 'الصريح يغلب');
    expect(AuthApi.dateFieldFromMe({'canEditExpiration': true}), isTrue);
    expect(AuthApi.dateFieldFromMe({'isSuperAdmin': true}), isTrue);
    expect(AuthApi.dateFieldFromMe({'role': 'super_admin'}), isTrue);
    expect(AuthApi.dateFieldFromMe({'permissions': ['prm_managers_create']}), isTrue);
    expect(AuthApi.dateFieldFromMe({'permissions': ['prm_profiles_create']}), isTrue);
    expect(AuthApi.dateFieldFromMe({'permissions': ['prm_users_advanced']}), isFalse, reason: 'الأقدم لا يعرف تعديل الخادم');
    expect(AuthApi.dateFieldFromMe({'permissions': <String>[], 'isSuperAdmin': false}), isFalse, reason: 'ايرث لنك/المضافة كدخولها');
    expect(AuthApi.dateFieldFromMe({'isEmployee': true, 'permissions': ['prm_profiles_create']}), isNull);
    expect(AuthApi.dateFieldFromMe({'id': 'x'}), isNull, reason: 'لا قائمة ⇒ لا نعرف');
  });
}

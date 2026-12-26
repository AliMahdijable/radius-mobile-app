import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/renew_requests_api.dart';
import 'package:rad_mysvcs/screens/renew/renew_requests_screen.dart';
import 'package:rad_mysvcs/screens/renew/renew_widgets.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/transfer_pay.dart';
import 'package:rad_mysvcs/widgets/company_tag.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «طلبات التفعيل» من «كل الشركات» (١١ ديسمبر — الدفعة د؛ المالك: «بلش بيهن كلهن بالتسلسل، وكل ما تبلش بشغلة تأكد ودقق»):
///   • شركةٌ معروضة غير المفتوحة: للعرض بسببها ما لم تُعلن قائمتها قبول الخادم لقراراتها الموجَّهة (routed_writes ⇐ renew_routed) —
///     لا قبول ولا رفض ولا «تمّ» ولا صفحة مشترك ولا طلب كتابة.
///   • حين تعلنها: القبول والرفض بسببه و«تمّ» تذهب **بمفتاح شركتها وحدها** (لا شيء للمفتوحة، ولا يُكتب جرسها)، واسم شركتها ظاهرٌ
///     فوق الأزرار، وصورة التحويل تُقرأ بمفتاحها، ولا تُسقَط قائمة مشتركيها بكلّ قرار.
///   • «صفحة المشترك» من الطلب: صفّه من قائمة **شركته** بمفتاحها (الرقم نفسه في المفتوحة مشتركٌ آخر)، وبلا اختيار حوالةٍ مسبق.
///   • المفتاح أُطفئ بعد الفتح: رفض الخادم برسالته والطلب كما كان؛ والموظّف بصفحةٍ ليست صفحته الحاليّة: للعرض.
///   • الشركة المفتوحة في الوضع: كما كانت حرفاً (بلا مفتاح).
const _kOpen = 'c0000000000a1';
const _kEl = 'c0000000000e1';
const _base = '/api/v2/portal/renew-requests';
const _renewOff = 'قبول طلبات هذه الشركة ورفضها من صفحتها الآن — افتحها وحدها من «شركاتي» (لم يُحفظ شيء)';

/// صورةٌ صالحة ١×١ (PNG) — Image.memory يفكّها.
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

String _iso(Duration ago) => DateTime.now().toUtc().subtract(ago).toIso8601String();

Map<String, dynamic> _req(int id, String status, {required String name, required String user, String code = 'earthlink', String? reason}) => {
      'id': id,
      'status': status,
      'months': 1,
      'package': {'id': '12', 'name': 'Fiber 50', 'same': true},
      'unit_price': 35000,
      'amount': 35000,
      'pay_method': 'zaincash',
      'created_at': _iso(const Duration(minutes: 12)),
      'decided_at': status == 'pending' ? null : _iso(const Duration(minutes: 1)),
      'done_at': null,
      'reject_reason': reason,
      'company_code': code,
      // الرقم نفسه (900) في الشركتين مشتركان مختلفان — ما يُفتح باسم غيره خلطٌ يُكشف
      'subscriber': {'idx': '900', 'username': user, 'name': name},
      'current_package': 'Fiber 50',
      'note': null,
      'via': 'app',
      'image': {'available': true, 'expires_at': DateTime.now().toUtc().add(const Duration(hours: 20)).toIso8601String()},
      'decided_by': status == 'accepted' ? 'owner' : null,
      'done_source': null,
    };

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

/// خادمٌ لشركتين: المفتوحة (بلا مفتاح) طلبها #5 «مشترك سوبرنت»، وايرث لنك (بمفتاحها) طلبها #41 «مشترك ايرث». يحفظ كلّ طلبٍ
/// بمفتاحه، ويرفض القرار الموجَّه والمفتاح مطفأٌ بنصّ الخادم.
class _Srv implements HttpClientAdapter {
  final asked = <String>[];

  /// كلّ كتابة: (المسار، المفتاح أو null للمفتوحة، الجسم).
  final writes = <(String, String?, Object?)>[];

  /// ما تعلنه قائمة طلبات ايرث لنك: true/false، أو null = بلا الحقل (خادمٌ أقدم).
  bool? routedWrites = true;

  /// المفتاح أُطفئ بعد فتح القائمة: القرار يُرفض بنصّ الخادم.
  bool refuse = false;

  Map<String, dynamic> el = _req(41, 'pending', name: 'مشترك ايرث', user: 'el.user');
  Map<String, dynamic> open = _req(5, 'pending', name: 'مشترك سوبرنت', user: 'sn.user', code: 'supernet');

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    final path = o.uri.path;
    final m = o.method;
    asked.add('$m $path ${key ?? '-'}');
    if (m != 'GET') writes.add((path, key, o.data));
    final h = key == null ? const <String, List<String>>{} : {'x-company-key': [key]};
    final isEl = key == _kEl;

    if (path == '/api/v2/portal/renew-settings') {
      return _json(200, {
        'success': true, 'available': true, 'can_use': true, 'can_edit': true,
        'enabled': true, 'zaincash': '07801234567', 'master': null, 'note': null,
      }, headers: h);
    }
    if (path == _base && m == 'GET') {
      final row = isEl ? el : open;
      final shown = o.uri.queryParameters['status'] == 'open' ? [if (row['status'] == 'pending' || row['status'] == 'accepted') row] : [row];
      return _json(200, {
        'success': true,
        'items': shown,
        'counts': {'pending': row['status'] == 'pending' ? 1 : 0, 'accepted': row['status'] == 'accepted' ? 1 : 0},
        if (isEl && routedWrites != null) 'routed_writes': routedWrites,
      }, headers: h);
    }
    final one = RegExp(r'^/api/v2/portal/renew-requests/(\d+)/(image|accept|reject|done)$').firstMatch(path);
    if (one != null) {
      final id = one.group(1)!;
      final act = one.group(2)!;
      // كلّ طلبٍ لشركته وحدها: #41 بمفتاح ايرث لنك، و#5 للمفتوحة
      final mine = (id == '41' && isEl) || (id == '5' && key == null);
      if (!mine) return _json(404, {'success': false, 'code': 'REQUEST_NOT_FOUND', 'message': 'لم يُعثر على هذا الطلب'}, headers: h);
      if (act == 'image') {
        return ResponseBody.fromBytes(_png, 200, headers: {
          Headers.contentTypeHeader: ['image/png'],
          ...h,
        });
      }
      if (isEl && (refuse || routedWrites != true)) {
        return _json(409, {'success': false, 'code': 'RENEW_ROUTED_OFF', 'message': _renewOff}, headers: h);
      }
      final to = switch (act) { 'accept' => 'accepted', 'reject' => 'rejected', _ => 'done' };
      final body = o.data is Map ? Map<String, dynamic>.from(o.data as Map) : <String, dynamic>{};
      final next = {...(isEl ? el : open), 'status': to, 'reject_reason': to == 'rejected' ? body['reason'] : null, 'decided_by': 'owner'};
      if (isEl) {
        el = next;
      } else {
        open = next;
      }
      return _json(200, {'success': true, 'request': next}, headers: h);
    }
    // قائمة مشتركي الشركة (سؤال الحجم ثمّ القائمة): الرقم 900 في كلٍّ منهما مشتركٌ مختلف
    if (path == '/api/v2/subscribers' && m == 'GET') {
      final row = {
        'idx': '900',
        'username': isEl ? 'el.user' : 'sn.user',
        'firstname': isEl ? 'مشترك ايرث' : 'مشترك سوبرنت',
        'phone': '07700000000',
        'profile_name': 'Fiber 50',
        'expiration': '2026-12-20 18:00:00',
        'remaining_days': 9,
        'notes': '0',
      };
      if (o.uri.queryParameters['size'] == '1') return _json(200, {'success': true, 'paged': false, 'total': 1, 'data': [row]}, headers: h);
      return _json(200, {'success': true, 'data': [row]}, headers: h);
    }
    return _json(200, {'success': true, 'data': <Object>[], 'items': <Object>[]}, headers: h);
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _companies() => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0},
        {'key': _kEl, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'u1', 'name': 'ايرث لنك الرئيسيّة لمدينة البصرة', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'currency': 'IQD', 'color_index': 3},
      ],
    };

void main() {
  setUpAll(visualSetUpAll);
  late _Srv srv;
  final origToken = AccountApi.tokenSource;
  final origOnWrite = CompanyRoute.onWrite;

  Future<void> up(WidgetTester t, {String? focus = _kEl}) async {
    await visualSetUp(s1bSasOwner);
    srv = _Srv();
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    RenewRequestsApi.clearImages();
    RenewRequestsState.reset();
    TransferPay.reset();
    MergedMode.reset();
    MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
    expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    MergedMode.focus.value = focus;
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    AccountApi.tokenSource = origToken;
    CompanyRoute.onWrite = origOnWrite;
    RenewRequestsApi.clearImages();
    RenewRequestsState.reset();
    TransferPay.reset();
    MergedMode.reset();
    await visualTearDown();
  }

  Future<void> settleReal(WidgetTester t, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> openSection(WidgetTester t, {double w = 390, double s = 1.0}) async {
    await pumpVisual(
      t,
      VisualDevice('', Size(w, 1500), 1),
      home: (_) => RenewRequestsScreen.mergedPage(),
      wrap: (child) => Builder(
        builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(s)), child: child),
      ),
    );
    await settleReal(t);
  }

  Future<void> openRequest(WidgetTester t, String name) async {
    await t.tap(find.text(name).first);
    await settleReal(t);
  }

  /// لقطةٌ للنظر (حين يُطلب: MERGED_SHOTS=<مجلّد>) — لا أثر لها على الاختبار.
  Future<void> snap(WidgetTester t, String name) async {
    final out = Platform.environment['MERGED_SHOTS'];
    if (out == null || out.isEmpty) return;
    final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
    final png = await t.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    File('$out/$name.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(png!, flush: true);
  }

  /// لا نصٌّ مقصوصٌ داخل [scope].
  void noClipIn(Finder scope, String where) {
    for (final e in find.descendant(of: scope, matching: find.byType(RichText)).evaluate()) {
      final ro = e.renderObject;
      if (ro is RenderParagraph && ro.didExceedMaxLines) fail('«${ro.text.toPlainText()}» مقصوص $where');
    }
  }

  List<String> keyed(String pathPart) => [
        for (final a in srv.asked)
          if (a.contains(pathPart)) a.split(' ').last,
      ];

  /// طلبات «طلبات التفعيل» التي ذهبت للمفتوحة (بلا مفتاح).
  Iterable<String> toOpen() => srv.asked.where((a) => a.contains('/api/v2/portal/renew-') && a.endsWith(' -'));

  for (final (label, flag) in [('المفتاح مطفأ', false), ('خادمٌ أقدم بلا الحقل', null)]) {
    testWidgets('١ ($label) شركةٌ غير المفتوحة للعرض بسببها: لا قبول ولا رفض ولا «تمّ» ولا صفحة مشترك ولا أيّ طلب كتابة', (t) async {
      await up(t);
      srv.routedWrites = flag;
      await openSection(t, w: 320, s: 1.2);
      expect(find.text('مشترك ايرث'), findsOneWidget);
      expect(find.text('مشترك سوبرنت'), findsNothing, reason: 'قائمة الشركة المختارة لا المفتوحة');
      expect(find.textContaining('للعرض هنا — التعديل من صفحتها'), findsOneWidget, reason: 'سطر القسم يقولها بسببها');
      expect(find.textContaining('تُدار من هنا'), findsNothing);
      await openRequest(t, 'مشترك ايرث');
      for (final k in ['renew-accept', 'renew-done', 'renew-reject', 'renew-open-subscriber', 'renew-company']) {
        expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
      }
      expect(find.textContaining('للعرض هنا — القبول والرفض و«تمّ التفعيل» من صفحتها'), findsOneWidget);
      if (flag == false) await snap(t, 'renew_locked_320');
      expect(srv.writes, isEmpty, reason: 'لا كتابة: ${srv.writes}');
      expect(keyed('$_base/41/image'), [_kEl], reason: 'صورة التحويل بمفتاح شركتها');
      expect(toOpen(), isEmpty, reason: 'لا شيء للمفتوحة: ${srv.asked}');
      expect(RenewRequestsState.gate.value, isNull, reason: 'جرس المفتوحة لم يُكتب');
      expect(t.takeException(), isNull);
      await down(t);
    });
  }

  for (final (w, s) in [(320.0, 1.2), (390.0, 1.0)]) {
    testWidgets('٢ @$w ×$s الخادم يقبلها: «قبول» ثمّ «تمّ» بمفتاح شركتها وحدها، واسمها فوق الأزرار، ولا جرس ولا قائمة تُسقَط', (t) async {
      await up(t);
      final dropped = <String>[];
      CompanyRoute.onWrite = dropped.add;
      await openSection(t, w: w, s: s);
      expect(find.textContaining('للعرض هنا'), findsNothing, reason: 'لا قفل والخادم يقبل قراراتها');
      expect(find.textContaining('تُدار من هنا'), findsOneWidget);
      await openRequest(t, 'مشترك ايرث');
      final tag = find.byKey(const ValueKey('renew-company'));
      expect(tag, findsOneWidget);
      expect(t.widget<RowCompanyTag>(tag).companyKey, _kEl);
      expect(find.descendant(of: tag, matching: find.textContaining('ايرث لنك الرئيسيّة لمدينة البصرة')), findsOneWidget, reason: 'اسم شركة الطلب فوق أزراره');
      noClipIn(tag, 'اسم الشركة @$w ×$s');
      expect(find.textContaining('للعرض هنا — القبول والرفض'), findsNothing);
      expect(keyed('$_base/41/image'), [_kEl], reason: 'صورة التحويل بمفتاح شركتها');
      await t.ensureVisible(find.byKey(const ValueKey('renew-accept')));
      await t.pump(const Duration(milliseconds: 300));
      await snap(t, 'renew_open_${w.toInt()}');

      // قبول: يبقى مفتوحاً بحاله المقبولة
      await t.ensureVisible(find.byKey(const ValueKey('renew-accept')));
      await t.tap(find.byKey(const ValueKey('renew-accept')));
      await settleReal(t);
      expect(srv.writes.length, 1, reason: '${srv.asked}');
      expect((srv.writes.single.$1, srv.writes.single.$2), ('$_base/41/accept', _kEl));
      expect(srv.writes.single.$3, equals(<String, dynamic>{}), reason: 'القبول بلا جسم');
      expect(srv.el['status'], 'accepted');
      expect(find.byKey(const ValueKey('renew-accept')), findsNothing, reason: 'قُبل');
      expect(find.byKey(const ValueKey('renew-done')), findsOneWidget);
      expect(find.byKey(const ValueKey('renew-company')), findsOneWidget, reason: 'الاسم باقٍ بعد القبول');

      // «تمّ التفعيل» بتأكيده: يُغلق
      await t.ensureVisible(find.byKey(const ValueKey('renew-done')));
      await t.tap(find.byKey(const ValueKey('renew-done')));
      await settleReal(t, 4);
      await t.tap(find.byKey(const ValueKey('renew-done-confirm')));
      await settleReal(t);
      expect(srv.writes.length, 2);
      expect((srv.writes.last.$1, srv.writes.last.$2), ('$_base/41/done', _kEl));
      expect(srv.writes.last.$3, equals(<String, dynamic>{}));
      expect(find.byKey(const ValueKey('renew-done')), findsNothing, reason: 'أُغلقت النافذة');
      expect(find.text('لا طلبات مفتوحة الآن'), findsOneWidget, reason: 'القائمة قُرئت من جديد لشركتها');

      expect(toOpen(), isEmpty, reason: 'لا شيء للمفتوحة: ${srv.asked}');
      expect(RenewRequestsState.gate.value, isNull, reason: 'قرارٌ على طلب شركةٍ أخرى لا يكتب جرس المفتوحة');
      expect(dropped, isEmpty, reason: 'القرار لا يُسقط قائمة مشتركي الشركة');
      expect(t.takeException(), isNull);
      await down(t);
    });
  }

  testWidgets('٣ «رفض» بسببه لشركة القائمة: الجسم {reason} وحده بمفتاحها، ثمّ يخرج من المفتوحة', (t) async {
    await up(t);
    await openSection(t);
    await openRequest(t, 'مشترك ايرث');
    await t.ensureVisible(find.byKey(const ValueKey('renew-reject')));
    await t.tap(find.byKey(const ValueKey('renew-reject')));
    await settleReal(t, 4);
    await t.tap(find.text(renewRejectReasons.first));
    await settleReal(t, 2);
    await t.tap(find.text('رفض الطلب'));
    await settleReal(t);
    expect(srv.writes.length, 1, reason: '${srv.asked}');
    final (path, key, body) = srv.writes.single;
    expect((path, key), ('$_base/41/reject', _kEl));
    expect(body, equals({'reason': renewRejectReasons.first}));
    expect(srv.el['status'], 'rejected');
    expect(find.text('لا طلبات مفتوحة الآن'), findsOneWidget);
    expect(toOpen(), isEmpty, reason: '${srv.asked}');
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٤ المفتاح أُطفئ بعد فتح القائمة: رفض الخادم برسالته، والطلب بانتظاره كما كان والنافذة مفتوحة', (t) async {
    await up(t);
    await openSection(t);
    await openRequest(t, 'مشترك ايرث');
    srv.refuse = true;
    await t.ensureVisible(find.byKey(const ValueKey('renew-accept')));
    await t.tap(find.byKey(const ValueKey('renew-accept')));
    await settleReal(t);
    expect(srv.writes.single.$2, _kEl);
    expect(find.text(_renewOff), findsOneWidget, reason: 'نصّ الخادم كما هو');
    expect(srv.el['status'], 'pending');
    expect(find.byKey(const ValueKey('renew-accept')), findsOneWidget, reason: 'لم يتغيّر حاله ولم تُغلق');
    expect(find.textContaining('قُبل الطلب'), findsNothing);
    expect(toOpen(), isEmpty);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٥ «صفحة المشترك» من طلب شركة القائمة: صفّه من قائمة شركته بمفتاحها (لا مشترك المفتوحة بالرقم نفسه)، وحوالته المسبقة بمفتاحها وحده', (t) async {
    await up(t);
    srv.el = _req(41, 'accepted', name: 'مشترك ايرث', user: 'el.user');
    await openSection(t);
    await openRequest(t, 'مشترك ايرث');
    srv.asked.clear();
    await t.ensureVisible(find.byKey(const ValueKey('renew-open-subscriber')));
    await t.tap(find.byKey(const ValueKey('renew-open-subscriber')));
    await settleReal(t, 12);
    final page = find.byType(SubscriberDetailScreen);
    expect(page, findsOneWidget, reason: '${srv.asked}');
    final sub = t.widget<SubscriberDetailScreen>(page).sub;
    expect((sub.companyKey, sub.idx, sub.username), (_kEl, '900', 'el.user'), reason: 'صفّ شركة الطلب بمفتاحها');
    expect(srv.asked.where((a) => a.startsWith('GET /api/v2/subscribers ')).map((a) => a.split(' ').last).toSet(), {_kEl},
        reason: 'قائمة شركته وحدها: ${srv.asked}');
    // طلبٌ حوّل بزين كاش: اختياره المسبق لمشترك **شركته** (يظهر حين يعلن خادمها «استلمته» من هنا) — لا لمشترك المفتوحة بالرقم نفسه
    expect(TransferPay.initialFor('900').isCash, isTrue, reason: 'الرقم يتكرّر بين الشركات — مشترك المفتوحة «900» لا يرثه');
    expect(TransferPay.initialFor('900', companyKey: _kEl), PaidVia.zaincash, reason: 'بمفتاح شركته ما دامت صفحته مفتوحة');
    expect(srv.writes, isEmpty);
    // أُغلقت صفحته ⇒ لا اختيار يبقى لفتحٍ لاحق
    Navigator.of(t.element(page)).pop();
    await settleReal(t, 6);
    expect(TransferPay.initialFor('900', companyKey: _kEl).isCash, isTrue, reason: 'يُمسح مع إغلاق صفحته');
    await down(t);
    expect(t.takeException(), isNull);
  });

  testWidgets('٦ موظّفٌ بصفحاته («كل الصفحات»): صفحةٌ ليست صفحته الحاليّة للعرض ولو أعلن الخادم قبول قراراتها', (t) async {
    await up(t);
    final origEmp = MergedMode.fetchEmployeeRaw;
    addTearDown(() {
      MergedMode.fetchEmployeeRaw = origEmp;
      PermissionsService.debugReset();
    });
    PermissionsService.debugSet(isEmployee: true, permissions: {'renew_requests.use': true, 'subscribers.view': true});
    MergedMode.reset();
    MergedMode.fetchEmployeeRaw = () async => {
          'success': true,
          'routing': true,
          'writes': true,
          'companies': [
            {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0,
              'employee_id': 11, 'current': true, 'primary': true, 'writes': true},
            {'key': _kEl, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'u1', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'currency': 'IQD',
              'color_index': 3, 'employee_id': 13, 'current': false, 'primary': false, 'writes': false},
          ],
        };
    expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    expect(MergedMode.employeeSession, isTrue);
    expect(MergedMode.writeLockFor(_kEl), MergedMode.writeLockedText, reason: 'صفحةٌ ليست صفحته الحاليّة');
    MergedMode.focus.value = _kEl;
    await openSection(t);
    expect(find.text('مشترك ايرث'), findsOneWidget);
    expect(find.textContaining('للعرض هنا — انتقل إليها من «صفحاتي»'), findsOneWidget);
    await openRequest(t, 'مشترك ايرث');
    for (final k in ['renew-accept', 'renew-done', 'renew-reject', 'renew-open-subscriber', 'renew-company']) {
      expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
    }
    expect(srv.writes, isEmpty);
    expect(keyed(_base).toSet(), {_kEl}, reason: 'القراءة بمفتاح صفحتها');
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٧ الشركة المفتوحة في الوضع: كما كانت — القرار بلا مفتاح ولا اسم شركةٍ فوق الأزرار، وجرسها يُقرأ', (t) async {
    await up(t, focus: _kOpen);
    await openSection(t);
    expect(find.text('مشترك سوبرنت'), findsOneWidget);
    expect(find.text('مشترك ايرث'), findsNothing);
    await openRequest(t, 'مشترك سوبرنت');
    expect(find.byKey(const ValueKey('renew-company')), findsNothing);
    expect(find.byKey(const ValueKey('renew-open-subscriber')), findsOneWidget);
    final bellReads = srv.asked.where((a) => a == 'GET /api/v2/portal/renew-settings -').length;
    await t.ensureVisible(find.byKey(const ValueKey('renew-accept')));
    await t.tap(find.byKey(const ValueKey('renew-accept')));
    await settleReal(t);
    expect(srv.asked.where((a) => a == 'GET /api/v2/portal/renew-settings -').length, bellReads + 1,
        reason: 'قرار المفتوحة يحدّث جرسها (والنافذة ما تزال مفتوحة): ${srv.asked}');
    expect(srv.writes.length, 1, reason: '${srv.asked}');
    expect((srv.writes.single.$1, srv.writes.single.$2), ('$_base/5/accept', null));
    expect(keyed('/api/v2/portal/renew-').toSet(), {'-'}, reason: 'لا شيء موجَّه: ${srv.asked}');
    expect(RenewRequestsState.gate.value, isNotNull, reason: 'جرس المفتوحة يُحدَّث بعد قرارها كما كان');
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٧ب نافذة الطلب تحمل شركتها: الصورة والقرار بمفتاحها ولو فُتحت خارج قسم الشركة (لا قسم يوجّه قراءتها)', (t) async {
    await up(t, focus: null);
    final r = RenewRequest.fromJson(srv.el)!;
    await pumpVisual(
      t,
      const VisualDevice('', Size(390, 1500), 1),
      home: (_) => Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: TextButton(
              key: const ValueKey('open'),
              onPressed: () => showRenewRequestSheet(ctx, r, companyKey: _kEl),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await settleReal(t, 4);
    await t.tap(find.byKey(const ValueKey('open')));
    await settleReal(t);
    expect(keyed('$_base/41/image'), [_kEl], reason: 'الصورة بمفتاح شركة الطلب: ${srv.asked}');
    expect(find.byKey(const ValueKey('renew-company')), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('renew-accept')));
    await t.tap(find.byKey(const ValueKey('renew-accept')));
    await settleReal(t);
    expect((srv.writes.single.$1, srv.writes.single.$2), ('$_base/41/accept', _kEl));
    expect(toOpen(), isEmpty, reason: '${srv.asked}');
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٨ النموذج والمسارات: القائمة تقرأ routed_writes، والقرارات الثلاثة لا تُسقط قائمة الشركة، وما سواها يُسقطها', (t) async {
    await up(t);
    for (final (flag, want) in [(true, true), (false, false), (null, null)]) {
      srv.routedWrites = flag;
      final l = await t.runAsync(() => CompanyRoute.run(_kEl, () => RenewRequestsApi.list()));
      expect(l!.routedWrites, want, reason: 'routed_writes=$flag');
      expect(l.items.single.id, 41);
    }
    final o = await t.runAsync(() => RenewRequestsApi.list());
    expect(o!.routedWrites, isNull, reason: 'الوضع العاديّ بلا الحقل');
    expect(o.items.single.id, 5);
    for (final a in ['accept', 'reject', 'done']) {
      expect(CompanyRoute.keeps('$_base/41/$a'), isTrue, reason: a);
      expect(CompanyRoute.keeps('/api/v2/portal/store/orders/7/$a'), isTrue, reason: 'store $a');
    }
    // معروضات المتجر وصورها (٢٦ ديسمبر — صارت موجَّهة): جدول المتجر لا يغيّر قائمة الشركة
    for (final p in ['/api/v2/portal/store/items/7', '/api/v2/portal/store/items/7/images', '/api/v2/portal/store/images/3']) {
      expect(CompanyRoute.keeps(p), isTrue, reason: p);
    }
    for (final p in [
      '$_base/41/accept/x',
      '$_base/x41/accept',
      '$_base/41/undo',
      '$_base/41',
      // «تفعيل الآن» (٢٦ ديسمبر — صار موجَّهاً): يفعّل المشترك ⇒ قائمة شركته تُجلب من جديد
      '$_base/41/execute',
      '/api/v2/portal/renew-settings',
      '/api/v2/portal/store/orders/7/delete',
      '/api/v2/portal/store/items/x7',
      '/api/v2/portal/store/items/7/x',
      '/api/v2/portal/store/items/7/images/x',
      '/api/v2/portal/store/images/3/x',
      '/api/v2/portal/store/images',
      '/api/v2/portal/store/orders/7/accept/x',
      '/api/v2/subscribers/900/pay-debt',
      // شراء الكارتات ونقلها: الرصيد تغيّر ⇒ تُسقَط (لوحتها تُقرأ من جديد)
      '/api/v2/cards/purchase',
      '/api/v2/cards/series/2026-2/transfer',
    ]) {
      expect(CompanyRoute.keeps(p), isFalse, reason: p);
    }
    await down(t);
  });
}

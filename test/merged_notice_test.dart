import 'dart:async';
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
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/subscriber_notice_sheet.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/widgets/delivery_channels.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «إرسال تبليغ» من «كل الشركات» (١١ ديسمبر — الدفعة ج؛ المالك: «بلش بيهن كلهن بالتسلسل، وكل ما تبلش بشغلة تأكد ودقق»):
///   • صفّ شركةٍ بمفتاحها: الورقة تسمّي شركته برأسها، وتقرأ قنواته بطلبٍ موجَّه **بمفتاحها**، و«إرسال» مفتوحٌ حين يعلن الخادم قبول
///     تبليغها الموجَّه (routed_writes ⇐ notice_routed) وحده.
///   • الإرسال: مرجع نافذة المشترك أوّلاً (GET المشترك بمفتاحها) ثمّ التبليغ بمفتاحها ومرجعه — لا شيء للمفتوحة، ولا تُسقَط قائمتها.
///   • الخادم لا يقبله (أو خادمٌ أقدم بلا الإعلان): مقفلٌ بسببه ولا طلب كتابة؛ تعذّرت القراءة: «أعد المحاولة» بلا ضياع النصّ.
///   • صفٌّ بلا مفتاح في الوضع (المفتوحة) وصفّ الوضع العاديّ: كما كانا حرفاً.
const _kOpen = 'c0000000000a1';
const _kEl = 'c0000000000e1';
const _notice = '/api/whatsapp/subscriber-notice';
const _noticeOff = 'تبليغ مشترك هذه الشركة من صفحتها الآن — افتحها وحدها من «شركاتي» (لم يُرسل شيء)';
const _ref = 'r_AAAAAAAAAAAAAAAAAAAAAA';

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

/// خادمٌ يحفظ كلّ طلبٍ بمفتاحه ومرجعه: نافذة المشترك تسكّ المرجع، والقنوات تعلن ما ضُبط، والتبليغ يُقبل بمفتاح شركته ومرجعه وحده.
class _Srv implements HttpClientAdapter {
  /// كلّ طلب: «الطريقة المسار المفتاح».
  final asked = <String>[];

  /// كلّ تبليغٍ وصل: (المفتاح، المرجع، الجسم).
  final sent = <(String?, String?, Map<String, dynamic>)>[];

  /// ما تعلنه قراءة قنوات الشركة الموجَّهة: true/false، أو null = بلا الحقل (خادمٌ أقدم).
  bool? routedWrites = true;

  /// قراءة القنوات تتعذّر بهذا الرمز (0 = تنجح).
  int reachFails = 0;
  int reachReads = 0;

  /// لا قناة تصل لهذا المشترك (بلا رقم ولا ربط ولا تطبيق).
  bool noChannel = false;

  /// قراءة القنوات تنتظر هذا قبل أن تردّ (للحال «جارٍ التحقّق»).
  Future<void>? reachGate;

  /// المفتاح أُطفئ بعد فتح الورقة: التبليغ يُرفض بنصّ الخادم.
  bool refuse = false;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    final path = o.uri.path;
    asked.add('${o.method} $path ${key ?? '-'}');
    final h = key == null ? const <String, List<String>>{} : {'x-company-key': [key]};
    if (o.method == 'GET' && RegExp(r'^/api/v2/subscribers/\d+$').hasMatch(path)) {
      return _json(200, {'success': true, 'data': {'idx': path.split('/').last, 'username': 'el.user'}}, headers: {...h, if (key != null) 'x-company-ref': [_ref]});
    }
    if (o.method == 'GET' && path == '$_notice/channels') {
      reachReads++;
      if (reachGate != null) await reachGate;
      if (reachFails != 0) return _json(reachFails, {'success': false}, headers: h);
      return _json(200, {
        'success': true,
        'data': {
          'whatsapp': noChannel ? {'ok': false, 'reason': 'no_phone', 'connected': true} : {'ok': true, 'reason': null, 'connected': true},
          'telegram': {'ok': false, 'reason': 'not_linked'},
          'app': {'ok': false, 'reason': 'no_app'},
          'auto': noChannel ? null : 'whatsapp',
          'excluded': false,
          if (key != null && routedWrites != null) 'routed_writes': routedWrites,
        },
      }, headers: h);
    }
    if (o.method == 'POST' && path == _notice) {
      final body = o.data is Map ? Map<String, dynamic>.from(o.data as Map) : <String, dynamic>{};
      sent.add((key, o.headers['x-company-ref'] as String?, body));
      if (key != null && (refuse || routedWrites != true)) {
        return _json(409, {'success': false, 'code': 'NOTICE_ROUTED_OFF', 'message': _noticeOff}, headers: h);
      }
      if (key != null && o.headers['x-company-ref'] != _ref) {
        return _json(409, {'success': false, 'code': 'COMPANY_REF_REQUIRED', 'message': 'افتح المشترك من جديد (لم يُنفَّذ شيء)'}, headers: h);
      }
      return _json(200, {'success': true, 'via': ['whatsapp'], 'message': 'أُرسل التبليغ عبر واتساب'}, headers: h);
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

Subscriber _sub({String? key}) {
  final s = Subscriber.fromJson({
    'idx': '900004',
    'username': 'el.user',
    'firstname': 'محمد عبد الرحمن الكاظمي',
    'phone': '07700000004',
    'profile_name': 'FTTH 35',
    'expiration': '2026-12-20 18:00:00',
    'remaining_days': 9,
    'notes': '0',
  });
  return key == null ? s : s.withCompany(key);
}

void main() {
  setUpAll(visualSetUpAll);
  late _Srv srv;
  final origToken = AccountApi.tokenSource;
  final origOnWrite = CompanyRoute.onWrite;

  Future<void> up(WidgetTester t, {bool merged = true}) async {
    await visualSetUp(s1bSasOwner);
    srv = _Srv();
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    MergedMode.reset();
    if (merged) {
      MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
      expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    }
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    AccountApi.tokenSource = origToken;
    CompanyRoute.onWrite = origOnWrite;
    MergedMode.reset();
    await visualTearDown();
  }

  Future<void> settleReal(WidgetTester t, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  /// يفتح الورقة كما تفتحها صفحة المشترك (showSubscriberNoticeSheet) ويحفظ ما أعادته.
  Future<List<String?>> open(WidgetTester t, Subscriber sub, {double w = 390, double s = 1.0}) async {
    final popped = <String?>[];
    await pumpVisual(
      t,
      VisualDevice('', Size(w, 1400), 1),
      home: (_) => Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: TextButton(
              key: const ValueKey('open'),
              onPressed: () async => popped.add(await showSubscriberNoticeSheet(ctx, sub)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
      wrap: (child) => Builder(
        builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(s)), child: child),
      ),
    );
    await settleReal(t, 4); // الترجمة تُحمَّل ثمّ تُبنى الصفحة
    await t.tap(find.byKey(const ValueKey('open')));
    await settleReal(t);
    return popped;
  }

  /// لقطةٌ للنظر (حين يُطلب: NOTICE_SHOTS=<مجلّد>) — لا أثر لها على الاختبار.
  Future<void> snap(WidgetTester t, String name) async {
    final out = Platform.environment['NOTICE_SHOTS'];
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

  bool sendEnabled(WidgetTester t) => t.widget<SheetFooterBar>(find.byKey(const ValueKey('notice-send'))).enabled;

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

  for (final (w, s) in [(320.0, 1.2), (390.0, 1.0)]) {
    testWidgets('١ @$w ×$s الخادم يقبله: اسم الشركة بالرأس، والقنوات بمفتاحها، والتبليغ بمفتاحها ومرجع نافذة المشترك — ولا شيء للمفتوحة ولا تُسقَط قائمتها', (t) async {
      await up(t);
      final dropped = <String>[];
      CompanyRoute.onWrite = dropped.add;
      final popped = await open(t, _sub(key: _kEl), w: w, s: s);
      final sheet = find.byType(DesignSheet);
      expect(find.descendant(of: sheet, matching: find.textContaining('يُرسل من قنوات «ايرث لنك الرئيسيّة لمدينة البصرة»')), findsOneWidget, reason: 'اسم شركة الصفّ بالرأس');
      noClipIn(sheet, 'الورقة @$w ×$s');
      expect(find.byKey(const ValueKey('notice-routed-lock')), findsNothing);
      expect(keyed('$_notice/channels'), [_kEl], reason: 'قنوات المشترك بشركته');
      expect(sendEnabled(t), isFalse, reason: 'بلا نصّ');
      await t.enterText(find.byKey(const ValueKey('notice-text')), 'صيانة غداً من ٩ إلى ١١');
      await t.pump();
      expect(sendEnabled(t), isTrue);
      expect(srv.sent, isEmpty);
      await snap(t, 'open_${w.toInt()}');
      await t.tap(find.byKey(const ValueKey('notice-send')));
      await settleReal(t);
      expect(srv.sent.length, 1, reason: '${srv.asked}');
      final (key, ref, body) = srv.sent.single;
      expect(key, _kEl, reason: 'التبليغ بمفتاح شركة الصفّ');
      expect(ref, _ref, reason: 'ومرجع نافذة المشترك');
      expect(body, equals({'idx': '900004', 'username': 'el.user', 'phone': '07700000004', 'text': 'صيانة غداً من ٩ إلى ١١', 'channels': 'auto'}));
      expect(keyed('/api/v2/subscribers/900004'), [_kEl], reason: 'نافذة المشترك سُكّت بشركته قبل التبليغ');
      expect(srv.asked.indexWhere((a) => a.startsWith('GET /api/v2/subscribers/900004')) < srv.asked.indexWhere((a) => a.startsWith('POST $_notice')), isTrue);
      expect(srv.asked.where((a) => a.contains(_notice) && a.endsWith(' -')), isEmpty, reason: 'لا شيء للمفتوحة: ${srv.asked}');
      expect(dropped, isEmpty, reason: 'التبليغ لا يُسقط قائمة مشتركي الشركة');
      expect(popped, ['أُرسل التبليغ عبر واتساب'], reason: 'تُغلق بنصّ الخادم');
      expect(t.takeException(), isNull);
      await down(t);
    });
  }

  for (final (label, flag) in [('المفتاح مطفأ', false), ('خادمٌ أقدم بلا الإعلان', null)]) {
    testWidgets('٢ ($label) الخادم لا يقبل تبليغها الموجَّه: مقفلٌ بسببه و«إرسال» معطّلٌ ولو كُتب النصّ — لا نافذة مشترك ولا طلب كتابة', (t) async {
      await up(t);
      srv.routedWrites = flag;
      await open(t, _sub(key: _kEl), w: 320, s: 1.2);
      final lock = find.byKey(const ValueKey('notice-routed-lock'));
      expect(find.descendant(of: lock, matching: find.text('تبليغ مشترك هذه الشركة من صفحتها الآن — افتح الشركة وحدها')), findsOneWidget);
      expect(find.byKey(const ValueKey('notice-retry')), findsNothing, reason: 'رفضٌ لا تعذّر — لا إعادة');
      expect(find.byKey(const ValueKey('notice-blocked')), findsNothing, reason: 'تنبيهٌ واحد');
      expect(find.textContaining('يصله عبر'), findsNothing, reason: 'لا وعد بوصولٍ والإرسال مقفل');
      noClipIn(find.byType(DesignSheet), 'القفل @320 ×1.2');
      await t.enterText(find.byKey(const ValueKey('notice-text')), 'نصٌّ لن يُرسل');
      await t.pump();
      expect(sendEnabled(t), isFalse);
      if (flag == false) await snap(t, 'locked_320');
      await t.tap(find.byKey(const ValueKey('notice-send')), warnIfMissed: false);
      await settleReal(t, 4);
      expect(srv.sent, isEmpty);
      expect(srv.asked.where((a) => a.startsWith('GET /api/v2/subscribers/')), isEmpty, reason: 'لا نافذة لتبليغٍ مقفل');
      expect(t.takeException(), isNull);
      await down(t);
    });
  }

  testWidgets('٣ تعذّرت قراءة قنوات شركته: مقفلٌ بـ«أعد المحاولة» والنصّ باقٍ — والإعادة الناجحة تفتح «إرسال»', (t) async {
    await up(t);
    srv.reachFails = 409;
    await open(t, _sub(key: _kEl));
    final lock = find.byKey(const ValueKey('notice-routed-lock'));
    expect(find.descendant(of: lock, matching: find.text('تعذّر التحقّق من قنوات شركة المشترك الآن')), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('notice-text')), 'نصٌّ باقٍ');
    await t.pump();
    expect(sendEnabled(t), isFalse, reason: 'لا إرسال بلا إعلان');
    await snap(t, 'retry_390');
    final reads = srv.reachReads;
    // الإعادة وهي ما تزال متعذّرة: يبقى القفل
    await t.tap(find.byKey(const ValueKey('notice-retry')));
    await settleReal(t);
    expect(srv.reachReads, reads + 1);
    expect(lock, findsOneWidget);
    expect(sendEnabled(t), isFalse);
    // ثمّ تنجح
    srv.reachFails = 0;
    await t.tap(find.byKey(const ValueKey('notice-retry')));
    await settleReal(t);
    expect(srv.reachReads, reads + 2);
    expect(lock, findsNothing);
    expect(t.widget<TextField>(find.byKey(const ValueKey('notice-text'))).controller!.text, 'نصٌّ باقٍ');
    expect(sendEnabled(t), isTrue);
    expect(keyed('$_notice/channels').toSet(), {_kEl});
    expect(srv.sent, isEmpty);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٤ المفتاح أُطفئ بعد فتح الورقة: رفض الخادم برسالته داخلها، والنصّ باقٍ والورقة مفتوحة', (t) async {
    await up(t);
    final popped = await open(t, _sub(key: _kEl));
    await t.enterText(find.byKey(const ValueKey('notice-text')), 'تبليغٌ لن يخرج');
    await t.pump();
    srv.refuse = true;
    await t.tap(find.byKey(const ValueKey('notice-send')));
    await settleReal(t);
    expect(srv.sent.single.$1, _kEl);
    expect(find.descendant(of: find.byKey(const ValueKey('notice-error')), matching: find.text(_noticeOff)), findsOneWidget);
    expect(t.widget<TextField>(find.byKey(const ValueKey('notice-text'))).controller!.text, 'تبليغٌ لن يخرج');
    expect(popped, isEmpty, reason: 'لم تُغلق');
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٤ب قفل الشركة يسبق أسباب القنوات (تنبيهٌ واحد)، وحين يقبل الخادم يبقى تنبيه «لا قناة تصله» كما كان', (t) async {
    await up(t);
    srv.noChannel = true;
    srv.routedWrites = false;
    await open(t, _sub(key: _kEl));
    expect(find.byKey(const ValueKey('notice-routed-lock')), findsOneWidget);
    expect(find.byKey(const ValueKey('notice-blocked')), findsNothing, reason: 'تنبيهٌ واحد: قفل الشركة');
    await down(t);
    await up(t);
    srv.noChannel = true;
    await open(t, _sub(key: _kEl));
    expect(find.byKey(const ValueKey('notice-routed-lock')), findsNothing);
    expect(find.byKey(const ValueKey('notice-blocked')), findsOneWidget, reason: 'لا قناة تصله — كما في الوضع العاديّ');
    await t.enterText(find.byKey(const ValueKey('notice-text')), 'نصّ');
    await t.pump();
    expect(sendEnabled(t), isFalse);
    expect(srv.sent, isEmpty);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٤ج القراءة جارية لصفّ شركةٍ بمفتاحها: «يتحقّق…» بلا قفلٍ بعد، و«إرسال» معطّلٌ ولو كُتب النصّ — ثمّ يُفتح حين يعلن الخادم', (t) async {
    await up(t);
    final gate = Completer<void>();
    srv.reachGate = gate.future;
    await pumpVisual(
      t,
      const VisualDevice('', Size(390, 1400), 1),
      home: (_) => Scaffold(body: SingleChildScrollView(child: SubscriberNoticeSheet(sub: _sub(key: _kEl)))),
    );
    await settleReal(t, 4);
    expect(find.text('يتحقّق من قنوات هذا المشترك…'), findsOneWidget);
    expect(find.byKey(const ValueKey('notice-routed-lock')), findsNothing, reason: 'لا قفل قبل الجواب');
    await t.enterText(find.byKey(const ValueKey('notice-text')), 'كُتب قبل الجواب');
    await t.pump();
    expect(sendEnabled(t), isFalse, reason: 'لا إرسال قبل إعلان الخادم');
    gate.complete();
    await settleReal(t);
    expect(find.text('يتحقّق من قنوات هذا المشترك…'), findsNothing);
    expect(sendEnabled(t), isTrue);
    expect(srv.sent, isEmpty);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٥ صفٌّ بلا مفتاح في الوضع (المفتوحة) وصفّ الوضع العاديّ: بلا قفلٍ ولا اسم شركةٍ ولا مفتاح — كما كانا', (t) async {
    // في الوضع: صفٌّ بلا مفتاح ⇒ المفتوحة صراحةً
    await up(t);
    var popped = await open(t, _sub());
    expect(find.textContaining('يُرسل من قنوات'), findsNothing);
    expect(find.textContaining('اكتب الرسالة واختر القناة'), findsOneWidget);
    expect(find.byKey(const ValueKey('notice-routed-lock')), findsNothing);
    await t.enterText(find.byKey(const ValueKey('notice-text')), 'للمفتوحة');
    await t.pump();
    expect(sendEnabled(t), isTrue, reason: 'لا إعلان مطلوبٌ لصفّ المفتوحة');
    await t.tap(find.byKey(const ValueKey('notice-send')));
    await settleReal(t);
    expect((srv.sent.single.$1, srv.sent.single.$2), (null, null), reason: 'بلا مفتاح ولا مرجع');
    expect(keyed(_notice).toSet(), {'-'});
    expect(popped, ['أُرسل التبليغ عبر واتساب']);
    await down(t);
    // الوضع العاديّ: القراءة متعذّرة ⇒ بلا مؤشّرات والإرسال يحكم كما كان (لا قفل)
    await up(t, merged: false);
    srv.reachFails = 409;
    popped = await open(t, _sub());
    expect(find.byKey(const ValueKey('notice-routed-lock')), findsNothing);
    expect(find.byKey(const ValueKey('notice-retry')), findsNothing);
    await t.enterText(find.byKey(const ValueKey('notice-text')), 'عاديّ');
    await t.pump();
    expect(sendEnabled(t), isTrue);
    await t.tap(find.byKey(const ValueKey('notice-send')));
    await settleReal(t);
    expect(srv.sent.single.$1, isNull);
    expect(popped, ['أُرسل التبليغ عبر واتساب']);
    expect(t.takeException(), isNull);
    await down(t);
  });

  testWidgets('٦ موظّفٌ بصفحاته («كل الصفحات»): نصّ القفل بكلمة «الصفحة»، وزرّ صفحة المشترك مقفلٌ بسبب صفحته الحاليّة', (t) async {
    await up(t);
    final origEmp = MergedMode.fetchEmployeeRaw;
    addTearDown(() {
      MergedMode.fetchEmployeeRaw = origEmp;
      PermissionsService.debugReset();
    });
    PermissionsService.debugSet(isEmployee: true, permissions: {'subscribers.view': true, 'subscribers.send_whatsapp': true});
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
    srv.routedWrites = false;
    await open(t, _sub(key: _kEl));
    expect(find.descendant(of: find.byKey(const ValueKey('notice-routed-lock')), matching: find.text('تبليغ مشترك هذه الصفحة منها الآن — انتقل إليها من «صفحاتي»')),
        findsOneWidget);
    // زرّ صفحة المشترك: بقفل الصفحة ([_pageLock] = MergedOps.writeLock) لا بقفل «شركةٍ أخرى» القديم
    expect(MergedOps.writeLock(_sub(key: _kEl)), MergedMode.writeLockedText);
    expect(MergedOps.writeLock(_sub(key: _kOpen)), isNull, reason: 'صفحته الحاليّة تُكتب');
    await down(t);
  });

  test('٧ النموذج والمسارات: routed_writes يُقرأ منطقيّاً وحده، والتبليغ يطلب مرجع idx الجسم ولا يُسقط القائمة، وزرّ الصفحة بلا قفل «شركةٍ أخرى»', () {
    Map<String, dynamic> data([Object? rw = _absent]) => {
          'whatsapp': {'ok': true, 'reason': null, 'connected': true},
          'telegram': {'ok': false, 'reason': 'not_linked'},
          'app': {'ok': false, 'reason': 'no_app'},
          'auto': 'whatsapp',
          'excluded': false,
          if (!identical(rw, _absent)) 'routed_writes': rw,
        };
    expect(SubscriberReach.fromJson(data(true))!.routedWrites, true);
    expect(SubscriberReach.fromJson(data(false))!.routedWrites, false);
    expect(SubscriberReach.fromJson(data())!.routedWrites, isNull);
    expect(SubscriberReach.fromJson(data('true'))!.routedWrites, isNull, reason: 'نصٌّ ليس إعلاناً');
    expect(SubscriberReach.fromJson(data(1))!.routedWrites, isNull);
    // مرجع نافذة idx الجسم (كما يقرؤه الخادم: نصّاً أو رقماً بعد القصّ، أرقامٌ ١–١٢)
    ({String idx, CompanyRefKind kind})? need(Object? body, {String method = 'POST', String path = _notice}) => CompanyRefs.requireOf(method, path, body);
    expect(need({'idx': '900004', 'username': 'u'}), (idx: '900004', kind: CompanyRefKind.subject));
    expect(need({'idx': 900004}), (idx: '900004', kind: CompanyRefKind.subject));
    expect(need({'idx': ' 900004 '}), (idx: '900004', kind: CompanyRefKind.subject));
    for (final bad in <Object?>[
      {'username': 'u'},
      {'idx': null},
      {'idx': ''},
      {'idx': 'abc'},
      {'idx': '1234567890123'},
      {'idx': '-5'},
      {'idx': 5.5},
      {'sas4Idx': '900004'},
      {'subscriber': {'idx': '900004'}},
      'x',
      null,
    ]) {
      expect(need(bad), isNull, reason: '$bad');
    }
    expect(need({'idx': '900004'}, method: 'GET'), isNull);
    expect(need({'idx': '900004'}, path: '$_notice/channels'), isNull);
    expect(need({'idx': '900004'}, path: '/api/whatsapp/broadcast'), isNull);
    expect(CompanyRoute.keeps(_notice), isTrue);
    for (final p in ['$_notice/x', '/api/whatsapp/broadcast', '/api/whatsapp/subscriber-notices']) {
      expect(CompanyRoute.keeps(p), isFalse, reason: p);
    }
    // زرّ صفحة المشترك: بصلاحيّة «إرسال رسالة واتساب» وقفل الصفحة وحدهما — لا قفل لصفّ «كل الشركات»
    final src = File('lib/screens/subscribers/subscriber_detail_screen.dart').readAsStringSync();
    final i = src.indexOf("key: const ValueKey('sub-send-notice')");
    final block = src.substring(i, src.indexOf('_openNotice,', i) + 12);
    expect(block, contains("locked: _locked('subscribers.send_whatsapp'),"));
    expect(block, contains('unavailable: _pageLock,'));
    expect(block, contains("onTap: _locked('subscribers.send_whatsapp') ? null : _openNotice,"));
    expect(block.contains('companyKey'), isFalse, reason: 'لا قفل لصفّ شركةٍ بمفتاحها');
    expect(src.contains('افتح الشركة وحدها لإرسال تبليغ'), isFalse);
  });
}

const _absent = Object();

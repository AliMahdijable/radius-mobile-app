import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/movements_sheet.dart';
import 'package:rad_mysvcs/widgets/payment_void_bits.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «سجل الحركات» — عمليّات الحال (١٢ ديسمبر — المالك: «سجل الحركات هنا لا يظهر حركات فصل وتشغيل»).
///   • الخادم يسجّل التشغيل والتعطيل والفصل أصلاً (SUBSCRIBER_ENABLE / SUBSCRIBER_DISABLE / SUBSCRIBER_DISCONNECT) والكشف كان يطلب
///     الحركات الماليّة وحدها ⇒ النافذة تطلبها الآن مع الماليّة (action_types) وتعرضها بأسمائها.
///   • لا مال فيها: بلا مبلغٍ (خادمٌ أقدم يقرأ «مبلغاً» من أرقام اليوزر في الوصف) ولا «الدين بعدها» ولا أزرار إلغاء.
///   • فلتران جديدان: «تعطيل وتشغيل» و«فصل»؛ والماليّة وفلاترها كما كانت.
class _StmtServer implements HttpClientAdapter {
  _StmtServer(this.inner, this.rows);
  final HttpClientAdapter inner;
  final List<Map<String, dynamic>> rows;

  /// استعلام كلّ قراءةٍ للكشف، وأرقام السطور التي سُئل عن حالها في مسارات الإلغاء/التصحيح.
  final List<Map<String, dynamic>> statementQueries = [];
  final List<String> statusIds = [];

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final p = o.path;
    if (o.method == 'GET' && p == '/api/reports/account-statement') {
      statementQueries.add(Map<String, dynamic>.from(o.queryParameters));
      return _json(200, {'success': true, 'data': {'subscriber': {'username': 'yahya99@popq'}, 'transactions': rows}});
    }
    if (o.method == 'GET' && p == '/api/v2/payment-voids/status') {
      statusIds.add('pay:${o.queryParameters['ids']}');
      return _json(200, {'success': true, 'enabled': true, 'can_void': true, 'can_link': false, 'own_only': false, 'items': []});
    }
    if (o.method == 'GET' && p == '/api/v2/op-voids/status') {
      statusIds.add('op:${o.queryParameters['ids']}');
      return _json(200, {'success': true, 'enabled': false, 'items': []});
    }
    if (o.method == 'GET' && p == '/api/v2/pay-fixes/status') {
      statusIds.add('fix:${o.queryParameters['ids']}');
      return _json(200, {'success': true, 'enabled': false, 'items': []});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

final _sub = Subscriber(idx: '132076', username: 'yahya99@popq', firstname: 'يحي', lastname: 'منذر');

/// سطورٌ بشكل ردّ الخادم: الأحدث أوّلاً. سطرا ٩١٠١/٩١٠٠ كما يردّهما خادمٌ قبل ١٢ ديسمبر (مبلغٌ مقروء من «99» في اليوزر)، و٩٠٩٩ كما
/// يردّه الخادم بعده (مبلغ صفر + op_state)، و٩٠٩٧ تشغيلٌ قديم بوصف «تفعيل حساب…» ومعه رصيدٌ لا معنى له (لا يُعرض).
List<Map<String, dynamic>> _rows() => [
      {
        'id': 9101, 'created_at': '2026-12-12 06:10:00', 'action_type': 'SUBSCRIBER_ENABLE',
        'description': 'تشغيل حساب المشترك yahya99@popq', 'amount': 99, 'balance_after': null, 'admin_name': 'admin@popq',
      },
      {
        'id': 9100, 'created_at': '2026-12-12 06:00:00', 'action_type': 'SUBSCRIBER_DISABLE',
        'description': 'تعطيل حساب المشترك yahya99@popq', 'amount': 99, 'balance_after': null, 'admin_name': 'emp.ali',
      },
      {
        'id': 9099, 'created_at': '2026-12-11 17:00:00', 'action_type': 'SUBSCRIBER_DISCONNECT',
        'description': 'فصل المشترك yahya99@popq', 'amount': 0, 'balance_after': null, 'op_state': 'disconnect', 'admin_name': 'admin@popq',
      },
      {
        'id': 9098, 'created_at': '2026-12-10 09:00:00', 'action_type': 'SUBSCRIBER_ACTIVATE',
        'description': 'تفعيل نقدي - المستخدم: yahya99@popq | السعر: 30000 د.ع', 'amount': 30000, 'balance_after': 0, 'admin_name': 'admin@popq',
      },
      {
        'id': 9097, 'created_at': '2026-11-30 09:00:00', 'action_type': 'SUBSCRIBER_ENABLE',
        'description': 'تفعيل حساب المشترك yahya99@popq', 'amount': 0, 'balance_after': -5000, 'admin_name': 'admin@popq',
      },
      {
        'id': 9096, 'created_at': '2026-11-29 09:00:00', 'action_type': 'BALANCE_DEDUCT', 'description': 'تسديد دين 10000 د.ع',
        'amount': 10000, 'balance_after': -5000, 'payment_activity_id': 9096, 'admin_name': 'admin@popq',
      },
    ];

Finder _row(int id) => find.byKey(ValueKey('movement-$id'));

/// كلّ نصوص السطر (Text وRichText) كما تُعرض.
List<String> _texts(WidgetTester t, int id) => [
      for (final e in find.descendant(of: _row(id), matching: find.byType(RichText)).evaluate()) (e.widget as RichText).text.toPlainText(),
    ];

List<int> _shown(WidgetTester t) => [
      for (final id in const [9101, 9100, 9099, 9098, 9097, 9096])
        if (_row(id).evaluate().isNotEmpty) id,
    ];

Finder get _chips => find.byWidgetPredicate((w) => w is ListView && w.scrollDirection == Axis.horizontal);
Finder get _chipsScroll => find.descendant(of: _chips, matching: find.byType(Scrollable)).first;
Finder _chip(String label) => find.descendant(of: _chips, matching: find.text(label));

/// أسماء الفلاتر الظاهرة كاملةً بارتفاعها — كان الشريط بارتفاعٍ ثابت فيُقصّ أسفل الاسم وأعلاه بخطٍّ مكبَّر («الكل» تُقرأ «الكا»).
void _chipsWhole(WidgetTester t, String where) {
  final found = find.descendant(of: _chips, matching: find.byType(RichText)).evaluate().toList();
  expect(found, isNotEmpty, reason: where);
  for (final e in found) {
    final p = e.renderObject! as RenderParagraph;
    expect(p.textSize.height <= p.size.height + 0.5, isTrue, reason: '$where: «${p.text.toPlainText()}» ${p.textSize} في ${p.size}');
  }
}

Future<void> _pick(WidgetTester t, String label, {double step = 90}) async {
  await t.scrollUntilVisible(_chip(label), step, scrollable: _chipsScroll);
  await t.pump(const Duration(milliseconds: 200));
  await t.tap(_chip(label));
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(visualSetUpAll);

  test('الأنواع المطلوبة: الماليّة الخمسة كما كان الكشف يطلبها افتراضاً، ثمّ عمليّات الحال الثلاث', () {
    expect(SubscribersApi.movementMoneyTypes, ['SUBSCRIBER_ACTIVATE', 'SUBSCRIBER_EXTEND', 'DEBT_PAY', 'BALANCE_ADD', 'BALANCE_DEDUCT']);
    expect(SubscribersApi.movementStateTypes, ['SUBSCRIBER_ENABLE', 'SUBSCRIBER_DISABLE', 'SUBSCRIBER_DISCONNECT']);
  });

  group('سجل حركات المشترك — عمليّات الحال', () {
    tearDown(visualTearDown);

    Future<_StmtServer> open(WidgetTester t, VisualDevice d, {double? font, List<Map<String, dynamic>>? rows}) async {
      final server = _StmtServer(await visualSetUp(s1bSasOwner), rows ?? _rows());
      ApiClient.dio.httpClientAdapter = server;
      await pumpVisual(t, d,
          wrap: font == null
              ? null
              : (child) => Builder(
                  builder: (c) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(font)), child: child)),
          home: (_) => Builder(
              builder: (c) => Scaffold(
                  body: Center(child: TextButton(onPressed: () => showMovementsSheet(c, _sub), child: const Text('افتح'))))));
      await settle(t, seconds: 1);
      await t.tap(find.text('افتح'));
      await settle(t, seconds: 2);
      return server;
    }

    testWidgets('الطلب يحمل الأنواع الثمانية؛ والسطور بأسمائها بلا مبلغٍ ولا «الدين بعدها» ولا زرّ إلغاء، والماليّة كما كانت', (t) async {
      final server = await open(t, phoneTall);
      expect(t.takeException(), isNull);
      // الطلب
      expect(server.statementQueries, hasLength(1));
      final q = server.statementQueries.single;
      expect(q['username'], 'yahya99@popq');
      expect(q['user_id'], '132076');
      expect(q['action_types'],
          'SUBSCRIBER_ACTIVATE,SUBSCRIBER_EXTEND,DEBT_PAY,BALANCE_ADD,BALANCE_DEDUCT,SUBSCRIBER_ENABLE,SUBSCRIBER_DISABLE,SUBSCRIBER_DISCONNECT');
      // «الكل»: الستّة بترتيب الخادم
      expect(_shown(t), [9101, 9100, 9099, 9098, 9097, 9096]);
      // عمليّات الحال: الاسم والوصف والمنفّذ — ولا شيء عن المال
      expect(_texts(t, 9101), containsAll(['تشغيل', 'تشغيل حساب المشترك yahya99@popq', 'admin@popq']));
      expect(_texts(t, 9100), containsAll(['تعطيل', 'تعطيل حساب المشترك yahya99@popq', 'emp.ali']));
      expect(_texts(t, 9099), containsAll(['فصل', 'فصل المشترك yahya99@popq']));
      expect(_texts(t, 9097), containsAll(['تشغيل', 'تشغيل حساب المشترك yahya99@popq']), reason: 'الوصف القديم «تفعيل حساب…» يُعرض «تشغيل حساب…»');
      for (final id in const [9101, 9100, 9099, 9097]) {
        final all = _texts(t, id).join(' | ');
        expect(all, isNot(contains('IQD')), reason: '$id: لا مبلغ لعمليّة حال ($all)');
        expect(all, isNot(contains('بعدها')), reason: '$id: لا «الدين بعدها»');
        expect(all, isNot(contains('رصيد دائن')), reason: '$id');
        expect(all, isNot(contains('تفعيل')), reason: '$id: التشغيل ليس «تفعيل»');
        expect(find.descendant(of: _row(id), matching: find.byType(PaymentVoidRowButton)), findsNothing, reason: '$id: لا زرّ إلغاء');
      }
      // الماليّة كما كانت: المبلغ والرصيد بعده وزرّ إلغاء التسديد
      expect(_texts(t, 9098), containsAll(['تفعيل', 'IQD 30,000', 'لا دين بعدها']));
      expect(_texts(t, 9096), containsAll(['تسديد دين', 'IQD 10,000', 'الدين بعدها: IQD 5,000']));
      expect(find.descendant(of: _row(9096), matching: find.byType(PaymentVoidRowButton)), findsOneWidget, reason: 'الإلغاء يعمل (ضابط)');
      // لا يُسأل عن حال سطر حالٍ في مسارات الإلغاء والتصحيح
      expect(server.statusIds, isNotEmpty);
      for (final s in server.statusIds) {
        for (final id in const ['9101', '9100', '9099', '9097']) {
          expect(s.split(':').last.split(','), isNot(contains(id)), reason: s);
        }
      }
      expect(server.statusIds, contains('pay:9096'));
      await shoot(t, s1bSasOwner, 'movements_state_ops', phoneTall, server.inner as VisualServer);
    });

    testWidgets('الفلاتر: «تعطيل وتشغيل» للتشغيل والتعطيل وحدهما، «فصل» للفصل وحده، و«تفعيل» لا يضمّ التشغيل؛ ونوعٌ بلا سطور يقول ذلك', (t) async {
      final server = await open(t, phoneTall);
      await _pick(t, 'تعطيل وتشغيل');
      expect(_shown(t), [9101, 9100, 9097]);
      await _pick(t, 'فصل');
      expect(_shown(t), [9099]);
      await _pick(t, 'تفعيل', step: -90);
      expect(_shown(t), [9098], reason: 'تشغيل الحساب ليس تفعيل اشتراك');
      await _pick(t, 'تسديد', step: 90);
      expect(_shown(t), [9096]);
      await _pick(t, 'الكل', step: -90);
      expect(_shown(t), [9101, 9100, 9099, 9098, 9097, 9096]);
      expect(server.statementQueries, hasLength(1), reason: 'الفلترة محلّيّة بلا طلبٍ جديد');
      expect(t.takeException(), isNull);
    });

    testWidgets('كشفٌ بلا عمليّات حال (خادمٌ لا يردّها): النافذة كما كانت، والفلتران الجديدان يقولان «لا توجد حركات بهذا النوع»', (t) async {
      final money = _rows().where((r) => !SubscribersApi.movementStateTypes.contains(r['action_type'])).toList();
      await open(t, phoneTall, rows: money);
      expect(_shown(t), [9098, 9096]);
      await _pick(t, 'تعطيل وتشغيل');
      expect(_shown(t), isEmpty);
      expect(find.text('لا توجد حركات بهذا النوع'), findsOneWidget);
      await _pick(t, 'فصل');
      expect(find.text('لا توجد حركات بهذا النوع'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    for (final font in [1.0, 1.2]) {
      testWidgets('أضيق هاتفٍ (320) بخطّ $font وغامق: السطور داخل الكرت بلا فيضٍ ولا «…» في الاسم، والفلتران يُبلغان بالتمرير', (t) async {
        const d = VisualDevice('_320_dark', Size(320, 1700), 2, dark: true);
        final server = await open(t, d, font: font);
        expect(t.takeException(), isNull);
        for (final id in const [9101, 9100, 9099, 9097]) {
          final box = t.getRect(_row(id));
          expect(box.left >= 0 && box.right <= 320, isTrue, reason: '$id: $box');
          // اسم النوع (أوّل نصٍّ في السطر) كاملاً
          final label = find.descendant(of: _row(id), matching: find.byType(RichText)).evaluate().first.renderObject! as RenderParagraph;
          expect(label.didExceedMaxLines, isFalse, reason: '$id');
        }
        _chipsWhole(t, 'أوّل الشريط');
        await shoot(t, s1bSasOwner, 'movements_state_ops${font == 1.0 ? '' : '_font12'}', d, server.inner as VisualServer);
        await _pick(t, 'تعطيل وتشغيل');
        expect(_shown(t), [9101, 9100, 9097]);
        await _pick(t, 'فصل');
        expect(_shown(t), [9099]);
        _chipsWhole(t, 'آخر الشريط');
        expect(find.byType(DesignSheet), findsOneWidget);
        expect(t.takeException(), isNull);
        await shoot(t, s1bSasOwner, 'movements_state_ops_chip${font == 1.0 ? '' : '_font12'}', d, server.inner as VisualServer);
      });
    }
  });
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/op_date_api.dart';
import 'package:rad_mysvcs/api/sales_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/services/op_date.dart';
import 'package:rad_mysvcs/widgets/op_date_picker.dart';

/// «تاريخ العمليّة» (٥ ديسمبر ٢٠٢٦): القدرة، op_at (بصيغةٍ يقبلها الخادم وبتوقيت بغداد)، المنع قبل الخادم، الأسماء بالأرقام،
/// والطلب يحمل op_at حين يُختار وحده — والحقل: مطفأ ⇒ لا شيء، الموظّف بلا صلاحيّة ⇒ مقفل، وتنبيه الدين القديم.

/// = ISO_RE في server/opDate.js حرفاً — ما لا يطابقه يُرفض 422.
final _serverIso = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d{1,3})?)?(?:Z|[+-]\d{2}:\d{2})$');

void main() {
  // ٤ م بغداد، بكسورٍ دقيقة (ميكروثوانٍ كما يعطيها الهاتف) — يجب أن تسقط من op_at
  final now = DateTime.utc(2026, 12, 5, 13, 0, 0, 0, 987);

  group('القدرة', () {
    test('غير enabled:true ⇒ مطفأ؛ can بلا أيّام ⇒ لا يقدر؛ الأيّام ≤ 31', () {
      expect(OpDateCap.fromJson(null), OpDateCap.off);
      expect(OpDateCap.fromJson({'success': true, 'enabled': 'true', 'can': true, 'maxDays': 31}), OpDateCap.off);
      expect(OpDateCap.fromJson({'enabled': true, 'can': false, 'maxDays': 0}),
          const OpDateCap(enabled: true, can: false, maxDays: 0));
      expect(OpDateCap.fromJson({'enabled': true, 'can': true, 'maxDays': 0}),
          const OpDateCap(enabled: true, can: false, maxDays: 0));
      expect(OpDateCap.fromJson({'enabled': true, 'can': true, 'maxDays': 7}),
          const OpDateCap(enabled: true, can: true, maxDays: 7));
      expect(OpDateCap.fromJson({'enabled': true, 'can': true, 'maxDays': 400}).maxDays, 31);
    });

    test('الأجزاء المقفلة: ISO ⇒ لحظات UTC مرتّبة، والتالف/المقلوب يُترك، وبلا قدرةٍ لا شيء', () {
      final c = OpDateCap.fromJson({
        'enabled': true, 'can': true, 'maxDays': 31,
        'closed': [
          {'from': '2026-12-01T09:00:00.000Z', 'to': '2026-12-03T13:10:00.000Z'},
          {'from': '2026-11-10T09:00:00.000Z', 'to': '2026-11-20T09:00:00.000Z'},
          {'from': 'x', 'to': '2026-11-20T09:00:00.000Z'},
          {'from': '2026-11-25T09:00:00.000Z', 'to': '2026-11-25T09:00:00.000Z'},
          5,
        ],
      });
      expect(c.closed, [
        OpClosedRange(DateTime.utc(2026, 11, 10, 9), DateTime.utc(2026, 11, 20, 9)),
        OpClosedRange(DateTime.utc(2026, 12, 1, 9), DateTime.utc(2026, 12, 3, 13, 10)),
      ]);
      expect(OpDateCap.fromJson({'enabled': true, 'can': false, 'maxDays': 0, 'closed': [{'from': '2026-12-01T09:00:00Z', 'to': '2026-12-02T09:00:00Z'}]}).closed,
          isEmpty);
    });
  });

  group('op_at', () {
    test('«الآن» لا شيء؛ «أمس» قبل ٢٤ ساعة بالثواني؛ الصيغة يقبلها الخادم', () {
      expect(OpDate.opAtOf(OpDateChoice.now, now: now), isNull);
      final y = OpDate.opAtOf(OpDateChoice.yesterday, now: now)!;
      expect(y, '2026-12-04T13:00:00.000Z');
      expect(_serverIso.hasMatch(y), isTrue, reason: y);
      // بلا تقريبٍ للثواني كانت الميكروثواني تُكتب ستّ خانات ⇒ 422 OP_DATE_INVALID
      expect(now.toIso8601String(), isNot(matches(_serverIso)));
    });

    test('«يومٌ آخر» يومٌ وساعةٌ ببغداد أيّاً كانت منطقة الهاتف', () {
      final at = OpDate.fromBaghdadWall(2026, 12, 3, 9, 15);
      expect(at.toIso8601String(), '2026-12-03T06:15:00.000Z');
      expect(OpDate.opAtOf(OpDateChoice.pick(at), now: now), '2026-12-03T06:15:00.000Z');
      // ١:٣٠ ص بغداد = ١٠:٣٠ م UTC من اليوم السابق
      expect(OpDate.fromBaghdadWall(2026, 12, 4, 1, 30).toIso8601String(), '2026-12-03T22:30:00.000Z');
      expect(OpDate.baghdadWall(DateTime.utc(2026, 12, 3, 22, 30)).day, 4);
    });
  });

  group('المنع قبل الخادم', () {
    test('مستقبل، أقدم من الحدّ (بهامش ١٠ دقائق)، والمقبول', () {
      expect(OpDate.problemOf(OpDateChoice.now, 7, now: now), isNull);
      expect(OpDate.problemOf(OpDateChoice.yesterday, 7, now: now), isNull);
      expect(OpDate.problemOf(OpDateChoice.pick(OpDate.fromBaghdadWall(2026, 12, 5, 17, 30)), 31, now: now), OpDateProblem.future);
      expect(OpDate.problemOf(OpDateChoice.pick(OpDate.fromBaghdadWall(2026, 12, 5, 16, 0)), 31, now: now), isNull);
      expect(OpDate.problemOf(OpDateChoice.pick(OpDate.fromBaghdadWall(2026, 11, 27, 16, 0)), 7, now: now), OpDateProblem.tooOld);
      expect(OpDate.problemOf(OpDateChoice.pick(OpDate.fromBaghdadWall(2026, 11, 28, 16, 5)), 7, now: now), OpDateProblem.tooOld,
          reason: 'على الحدّ تماماً ⇒ الهامش يمنع');
      expect(OpDate.problemOf(OpDateChoice.pick(OpDate.fromBaghdadWall(2026, 11, 28, 16, 20)), 7, now: now), isNull);
      expect(OpDate.problemOf(OpDateChoice.pick(OpDate.earliest(7, now: now)), 7, now: now), isNull, reason: 'أقدم ما يُعرض مقبول');
      expect(OpDate.problemOf(OpDateChoice.pick(OpDate.fromBaghdadWall(2026, 11, 10, 12, 0)), 31, now: now), isNull, reason: 'المدير ٣١');
    });
  });

  group('فترة الرصيد المغلقة (المالك «سوي ١»)', () {
    // مقفل [قبل ٦ أيّام، قبل يومين) — بقاعدة الخادم: ما بعد الإغلاق مسموح (ربحٌ بعد الإغلاق كالتسجيل الآن)
    final closed = [OpClosedRange(now.subtract(const Duration(days: 6)), now.subtract(const Duration(days: 2)))];
    OpDateChoice at(Duration ago) => OpDateChoice.pick(now.subtract(ago));

    test('داخلها مرفوض قبل التأكيد، ولحظة الإغلاق وما بعدها مسموحة، وبدايتها مقفلة', () {
      expect(OpDate.problemOf(at(const Duration(days: 3)), 31, now: now, closed: closed), OpDateProblem.closed);
      expect(OpDate.problemOf(at(const Duration(days: 6)), 31, now: now, closed: closed), OpDateProblem.closed);
      expect(OpDate.problemOf(OpDateChoice.pick(closed.first.to), 31, now: now, closed: closed), isNull);
      expect(OpDate.problemOf(OpDateChoice.yesterday, 31, now: now, closed: closed), isNull);
      expect(OpDate.problemOf(OpDateChoice.yesterday, 31, now: now,
          closed: [OpClosedRange(now.subtract(const Duration(days: 3)), now.subtract(const Duration(hours: 12)))]), OpDateProblem.closed);
    });

    test('الجاهزيّة: «الآن» دائماً، وبلا قدرةٍ لا op_at أصلاً', () {
      final cap = OpDateCap(enabled: true, can: true, maxDays: 31, closed: closed);
      expect(OpDate.ready(cap, at(const Duration(days: 3)), now: now), isFalse);
      expect(OpDate.ready(cap, OpDateChoice.now, now: now), isTrue);
      expect(OpDate.ready(OpDateCap(enabled: true, can: false, maxDays: 0, closed: closed), at(const Duration(days: 3)), now: now), isTrue);
    });

    test('التقويم: يومٌ مقفلٌ كلّه لا يُختار، والمقفل جزئيّاً يُختار', () {
      final c = [OpClosedRange(OpDate.fromBaghdadWall(2026, 12, 1, 9, 0), OpDate.fromBaghdadWall(2026, 12, 3, 16, 10))];
      expect(OpDate.dayFullyClosed(c, DateTime(2026, 12, 2)), isTrue);
      expect(OpDate.dayFullyClosed(c, DateTime(2026, 12, 1)), isFalse, reason: 'بدأت ٩ص — صباحه مفتوح');
      expect(OpDate.dayFullyClosed(c, DateTime(2026, 12, 3)), isFalse, reason: 'أُغلقت ٤:١٠م — مساؤه مفتوح');
      expect(OpDate.momentLabel(OpDate.fromBaghdadWall(2026, 12, 3, 16, 10)), '2026/12/03، 4:10 مساءً');
    });
  });

  group('العرض: أرقامٌ لا اسم شهر', () {
    test('اليوم، لاحقة النجاح، وسطر الحركات المؤرَّخ', () {
      expect(OpDate.dayLabel(DateTime.utc(2026, 12, 3, 22, 30)), '2026/12/04');
      expect(OpDate.doneSuffix('2026-12-03T06:15:00.000Z'), ' · بتاريخ 2026/12/03');
      expect(OpDate.doneSuffix(null), '');
      expect(OpDate.label(DateTime.utc(2026, 12, 4, 14, 8)), 'الجمعة 2026/12/04، 5:08 مساءً');
      expect(OpDate.backdatedNote(const {}), isNull);
      expect(OpDate.backdatedNote(const {'op_backdated': 'true'}), isNull);
      expect(OpDate.backdatedNote(null), isNull);
      expect(OpDate.backdatedNote(const {'op_backdated': true, 'entered_at': '2026-12-05T13:20:00.000Z', 'entered_by': 'ali'}),
          'مؤرَّخة · سُجّلت 2026/12/05، 4:20 مساءً بيد ali');
      expect(OpDate.backdatedNote(const {'op_backdated': true}), 'مؤرَّخة');
    });
  });

  group('الطلب: op_at حين يُختار وحده', () {
    late _FakeAdapter adapter;

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      FlutterSecureStorage.setMockInitialValues({});
      adapter = _FakeAdapter();
      ApiClient.dio.httpClientAdapter = adapter;
    });

    const at = '2026-12-04T13:00:00.000Z';

    test('تسديد / دين / رصيد', () async {
      await SubscribersApi.payDebt(idx: '11', amount: 5000);
      expect(adapter.lastBody.containsKey('op_at'), isFalse, reason: '«الآن» = الطلب كما كان حرفاً');
      await SubscribersApi.payDebt(idx: '11', amount: 5000, opAt: at);
      expect(adapter.lastPath, '/api/v2/subscribers/11/pay-debt');
      expect(adapter.lastBody['op_at'], at);
      await SubscribersApi.addDebt(idx: '11', amount: 5000);
      expect(adapter.lastBody.containsKey('op_at'), isFalse);
      await SubscribersApi.addDebt(idx: '11', amount: 5000, opAt: at);
      expect(adapter.lastPath, '/api/v2/subscribers/11/add-debt');
      expect(adapter.lastBody['op_at'], at);
      await SubscribersApi.addCredit(idx: '11', amount: 5000, creditKind: 'comp', opAt: at);
      expect(adapter.lastPath, '/api/v2/subscribers/11/add-credit');
      expect(adapter.lastBody['op_at'], at);
    });

    test('البيع', () async {
      adapter.reply = (200, {'success': true, 'data': <String, dynamic>{}});
      await SalesApi.sell(clientRef: 'r1', payment: 'cash', lines: const [], customer: const {'kind': 'walkin'}, companyKey: null);
      expect(adapter.lastPath, '/api/v2/sales');
      expect(adapter.lastBody.containsKey('op_at'), isFalse);
      await SalesApi.sell(
          clientRef: 'r2', payment: 'cash', lines: const [], customer: const {'kind': 'walkin'}, companyKey: null, opAt: at);
      expect(adapter.lastBody['op_at'], at);
    });

    test('رفض الخادم يصل نصّه كما هو (لم يُنفَّذ شيء)', () async {
      adapter.reply = (422, {'success': false, 'code': 'OP_DATE_TOO_OLD', 'message': 'أقدم تاريخٍ مسموح 7 يوماً للخلف — لم يُنفَّذ شيء'});
      final r = await SubscribersApi.payDebt(idx: '11', amount: 5000, opAt: at);
      expect(r.ok, isFalse);
      expect(r.message, contains('لم يُنفَّذ شيء'));
    });

    test('القدرة: ردٌّ ⇒ قيمته؛ 404 (خادمٌ أقدم) ⇒ مطفأ', () async {
      adapter.reply = (200, {'success': true, 'enabled': true, 'can': true, 'maxDays': 31});
      expect(await OpDateApi.capability(), const OpDateCap(enabled: true, can: true, maxDays: 31));
      expect(adapter.lastPath, '/api/v2/op-date');
      adapter.reply = (404, {'success': false});
      expect(await OpDateApi.capability(), OpDateCap.off);
    });
  });

  group('الحقل', () {
    Widget host(OpDateCap cap, OpDateChoice v, OpDateKind kind, ValueChanged<OpDateChoice> on) => MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: OpDatePicker(cap: cap, value: v, kind: kind, onChanged: on)),
          ),
        );

    testWidgets('مطفأ ⇒ لا شيء', (t) async {
      await t.pumpWidget(host(OpDateCap.off, OpDateChoice.now, OpDateKind.pay, (_) {}));
      expect(find.text('تاريخ العمليّة'), findsNothing);
    });

    testWidgets('موظّفٌ بلا صلاحيّة ⇒ «الآن» مقفلة وسببها (مقفلٌ لا مخفيّ)', (t) async {
      await t.pumpWidget(host(const OpDateCap(enabled: true, can: false, maxDays: 0), OpDateChoice.now, OpDateKind.pay, (_) {}));
      expect(find.text('تاريخ العمليّة'), findsOneWidget);
      expect(find.byKey(const ValueKey('op-date-locked')), findsOneWidget);
      expect(find.text('أمس'), findsNothing);
      expect(find.textContaining('يحتاج صلاحيةً من مديرك'), findsOneWidget);
    });

    testWidgets('يقدر ⇒ الشرائح، «أمس» يُختار، والسطر يقول اليوم', (t) async {
      OpDateChoice? got;
      const cap = OpDateCap(enabled: true, can: true, maxDays: 31);
      await t.pumpWidget(host(cap, OpDateChoice.now, OpDateKind.pay, (v) => got = v));
      expect(find.text('تُسجَّل الآن.'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('op-date-yesterday')));
      expect(got, OpDateChoice.yesterday);
      await t.pumpWidget(host(cap, OpDateChoice.yesterday, OpDateKind.pay, (_) {}));
      expect(find.textContaining('تُسجَّل بتاريخ'), findsOneWidget);
      expect(find.textContaining('رسالة التأكيد للمشترك تذكر التاريخ'), findsOneWidget);
      expect(find.byKey(const ValueKey('op-date-debt-warn')), findsNothing, reason: 'ليس ديناً');
    });

    testWidgets('تنبيه الدين القديم: يومان فأكثر وحده', (t) async {
      const cap = OpDateCap(enabled: true, can: true, maxDays: 31);
      await t.pumpWidget(host(cap, OpDateChoice.yesterday, OpDateKind.debt, (_) {}));
      expect(find.byKey(const ValueKey('op-date-debt-warn')), findsNothing, reason: '«أمس» لا يقرب الحدود');
      final old = OpDateChoice.pick(DateTime.now().toUtc().subtract(const Duration(days: 3)));
      await t.pumpWidget(host(cap, old, OpDateKind.debt, (_) {}));
      expect(find.byKey(const ValueKey('op-date-debt-warn')), findsOneWidget);
      expect(find.byKey(const ValueKey('op-date-moment')), findsOneWidget, reason: 'اليوم المختار ظاهرٌ ويُغيَّر');
    });

    testWidgets('فترةٌ مغلقة ⇒ سطرها وما يفعله (التسديد يذكر الربح بعد الإغلاق)، والتلميح حين يُختار يومٌ خارجها', (t) async {
      final n = DateTime.now().toUtc();
      final cap = OpDateCap(enabled: true, can: true, maxDays: 31,
          closed: [OpClosedRange(n.subtract(const Duration(days: 8)), n.subtract(const Duration(hours: 10)))]);
      await t.pumpWidget(host(cap, OpDateChoice.yesterday, OpDateKind.pay, (_) {}));
      expect(find.textContaining('فترة الرصيد مغلقة حتى'), findsOneWidget);
      expect(find.textContaining('تسديد دينها يُحسب ربحاً بعد الإغلاق'), findsOneWidget);
      await t.pumpWidget(host(cap, OpDateChoice.yesterday, OpDateKind.debt, (_) {}));
      expect(find.textContaining('فترة الرصيد مغلقة حتى'), findsOneWidget);
      expect(find.textContaining('ربحاً بعد الإغلاق'), findsNothing, reason: 'الدين الجديد ليس ربحاً');
      expect(find.byKey(const ValueKey('op-date-debt-warn')), findsNothing);
      final open = OpDateChoice.pick(n.subtract(const Duration(hours: 2)));
      await t.pumpWidget(host(cap, open, OpDateKind.pay, (_) {}));
      expect(find.byKey(const ValueKey('op-date-closed-hint')), findsOneWidget);
      expect(find.textContaining('تُسجَّل بتاريخ'), findsOneWidget);
    });

    testWidgets('أقدم من الحدّ ⇒ سطرٌ أحمر بالحدّ', (t) async {
      const cap = OpDateCap(enabled: true, can: true, maxDays: 7);
      final old = OpDateChoice.pick(DateTime.now().toUtc().subtract(const Duration(days: 9)));
      await t.pumpWidget(host(cap, old, OpDateKind.credit, (_) {}));
      expect(find.text('أقدم تاريخٍ مسموح 7 يوماً للخلف.'), findsOneWidget);
    });
  });
}

/// خادمٌ وهميّ لـ`ApiClient.dio` — يردّ بما في [reply] ويحفظ آخر طلب.
class _FakeAdapter implements HttpClientAdapter {
  (int, Map<String, dynamic>) reply = (200, {'success': true});
  RequestOptions? _last;

  String get lastPath => _last!.path;
  Map<String, dynamic> get lastBody => Map<String, dynamic>.from(_last!.data as Map);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    _last = options;
    final (status, body) = reply;
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

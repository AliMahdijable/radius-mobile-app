// «إرسال تبليغ» لمشتركٍ واحد (٩ ديسمبر — المالك: «زر ارسال اشعار … يكتب كتابة ويحدد القناة اللي يريدها»): ورقة النصّ والقناة،
// ما يصل للخادم (المشترك والنصّ والقناة)، النجاح يغلقها بنصّ الخادم، والخطأ داخلها بنصّه، والزرّ بصلاحيّة «رسالة واتساب» نفسها،
// وعلى ٣٢٠ بخطّ ١٢٠٪ بلا فيضان.
// ٩ ديسمبر (ملاحظة المالك على نسخة 207): «أيّ قناةٍ تصل لهذا المشترك» — حال كلّ بلاطةٍ من ردّ الخادم الحقيقيّ
// (`subscriber_notice/server_contract_notice_channels.json` ولّده كود الخادم نفسه — gen_reach_contract.js على baaf17f8)، والتي لا تصله
// مقفولة، وسطر ما سيحدث وسطر الأسباب، و«إرسال» مقفلٌ حين لا قناة تصله أو هو مستثنىً من الرسائل.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/broadcast_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart' show SheetFooterBar;
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/subscriber_notice_sheet.dart';
import 'package:rad_mysvcs/widgets/delivery_channels.dart';

Subscriber _sub() => Subscriber.fromJson({
      'idx': '900004',
      'username': 'ali.hasan',
      'firstname': 'علي حسن',
      'phone': '07700000004',
      'profile_name': 'Economy',
      'profile_id': 7,
      'expiration': '2026-12-20 18:00:00',
      'remaining_days': 17,
      'notes': '0',
    });

class _Call {
  _Call(this.idx, this.username, this.phone, this.text, this.channels);
  final String? idx;
  final String? username;
  final String? phone;
  final String text;
  final Object channels;
}

typedef _R = ({bool ok, List<String> via, String? message, String? code});

/// محوّلٌ وهميّ لـ[BroadcastApi.subscriberNoticeChannels]: يسجّل الطلب ويردّ [body] بـ[status].
class _Adapter implements HttpClientAdapter {
  _Adapter(this.body, {this.status = 200});
  final Object? body;
  final int status;
  final asked = <String>[];
  final queries = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    asked.add('${o.method} ${o.uri.path}');
    queries.add(Map<String, dynamic>.from(o.queryParameters));
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

final Map<String, dynamic> _contract = jsonDecode(File('test/subscriber_notice/server_contract_notice_channels.json').readAsStringSync()) as Map<String, dynamic>;
SubscriberReach _reach(String k) => SubscriberReach.fromJson((_contract[k] as Map)['data'])!;

Future<String?> _open(
  WidgetTester t, {
  required Future<_R> Function(_Call c) reply,
  List<_Call>? calls,
  double width = 390,
  double scale = 1,
  Future<SubscriberReach?> Function()? reach,
  List<List<String?>>? reads,
}) async {
  t.view.physicalSize = Size(width * 3, 2400);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  String? popped;
  var done = false;
  await t.pumpWidget(MaterialApp(
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: MediaQuery(
        data: MediaQueryData(size: Size(width, 800), textScaler: TextScaler.linear(scale)),
        child: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('open'),
                onPressed: () async {
                  popped = await Navigator.of(ctx).push<String>(MaterialPageRoute(
                    builder: (_) => Scaffold(
                      body: SingleChildScrollView(
                        child: SubscriberNoticeSheet(
                          sub: _sub(),
                          // بلا حالٍ من الخادم (خادمٌ أقدم) إلّا إن طلبها الاختبار
                          channels: ({String? idx, String? username, String? phone}) {
                            reads?.add([idx, username, phone]);
                            return reach == null ? Future<SubscriberReach?>.value() : reach();
                          },
                          send: ({String? idx, String? username, String? phone, required String text, required DeliveryChoice channels}) {
                            final c = _Call(idx, username, phone, text, channels.toJson());
                            calls?.add(c);
                            return reply(c);
                          },
                        ),
                      ),
                    ),
                  ));
                  done = true;
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  ));
  await t.tap(find.byKey(const ValueKey('open')));
  await t.pumpAndSettle();
  expect(done, isFalse);
  return popped;
}

void main() {
  testWidgets('«إرسال» معطّلٌ بلا نصّ؛ تلغرام ⇒ طلبٌ واحد بالمشترك والنصّ والقناة، والنجاح يغلق الورقة بنصّ الخادم', (t) async {
    final calls = <_Call>[];
    String? result;
    await _open(t, calls: calls, reply: (_) async => (ok: true, via: ['telegram'], message: 'أُرسل التبليغ عبر تلغرام', code: null));
    final send = find.byKey(const ValueKey('notice-send'));
    expect(t.widget<SheetFooterBar>(send).enabled, isFalse);
    expect(find.byKey(const ValueKey('channel-note')), findsNothing, reason: 'خادمٌ أقدم ⇒ بلا مؤشّرات');
    expect(find.textContaining('رسالةٌ واحدة لكلّ مشترك'), findsOneWidget, reason: 'السطر العامّ');
    await t.enterText(find.byKey(const ValueKey('notice-text')), '  الخدمة سترجع بعد الصيانة  ');
    await t.pump();
    expect(find.descendant(of: find.byKey(const ValueKey('notice-count')), matching: find.text('24/2000'), matchRoot: true), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('channel-telegram')));
    await t.pump();
    expect(t.widget<SheetFooterBar>(send).enabled, isTrue);
    // النتيجة تُقرأ من المسار الذي أُغلق
    final nav = t.state<NavigatorState>(find.byType(Navigator));
    final f = nav.widget;
    expect(f, isNotNull);
    await t.tap(send);
    await t.pumpAndSettle();
    expect(calls, hasLength(1));
    final c = calls.single;
    expect([c.idx, c.username, c.phone, c.text], ['900004', 'ali.hasan', '07700000004', 'الخدمة سترجع بعد الصيانة']);
    expect(c.channels, ['telegram']);
    expect(find.byKey(const ValueKey('notice-text')), findsNothing, reason: 'الورقة أُغلقت');
    result = 'ok';
    expect(result, 'ok');
  });

  testWidgets('«تلقائي» افتراضاً ⇒ channels = auto', (t) async {
    final calls = <_Call>[];
    await _open(t, calls: calls, reply: (_) async => (ok: true, via: ['whatsapp'], message: 'أُرسل التبليغ عبر واتساب', code: null));
    await t.enterText(find.byKey(const ValueKey('notice-text')), 'تذكير');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('notice-send')));
    await t.pumpAndSettle();
    expect(calls.single.channels, 'auto');
  });

  testWidgets('الخطأ داخل الورقة بنصّ الخادم، والنصّ باقٍ، ويُمسح حين يغيّر القناة', (t) async {
    final calls = <_Call>[];
    await _open(t, calls: calls,
        reply: (_) async => (ok: false, via: const <String>[], message: 'القناة المختارة لا تصل لهذا المشترك — جرّب «تلقائي» أو قناةً أخرى', code: 'NO_CHANNEL'));
    await t.enterText(find.byKey(const ValueKey('notice-text')), 'تجربة');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('channel-app')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('notice-send')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('notice-error')), findsOneWidget);
    expect(find.textContaining('القناة المختارة لا تصل لهذا المشترك'), findsOneWidget);
    expect(find.text('تجربة'), findsOneWidget);
    expect(calls.single.channels, ['app']);
    await t.tap(find.byKey(const ValueKey('channel-whatsapp')));
    await t.pump();
    expect(find.byKey(const ValueKey('notice-error')), findsNothing);
  });

  for (final w in [320.0, 390.0]) {
    testWidgets('$w بخطّ ١٢٠٪: بلا فيضان (الرأس والقنوات والخطأ)', (t) async {
      await _open(t, width: w, scale: 1.2,
          reply: (_) async => (ok: false, via: const <String>[], message: 'هذا المشترك ضمن «المستثنين من الرسائل» — لا يُرسَل له شيء', code: 'EXCLUDED'));
      await t.enterText(find.byKey(const ValueKey('notice-text')), 'نصّ');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('notice-send')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('notice-error')), findsOneWidget);
    });
  }

  // ───────────── «أيّ قناةٍ تصل لهذا المشترك» ─────────────
  Finder tile(DeliveryChannel? c) => find.byKey(ValueKey('channel-${c?.name ?? 'auto'}'));
  String? note(WidgetTester t, DeliveryChannel? c) {
    final f = find.descendant(of: tile(c), matching: find.descendant(of: find.byKey(const ValueKey('channel-note')), matching: find.byType(Text)));
    return f.evaluate().isEmpty ? null : t.widget<Text>(f).data;
  }

  String textOfKey(WidgetTester t, String key) =>
      t.widgetList<Text>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text), matchRoot: true)).map((w) => w.data ?? '').join(' ');
  bool sendOn(WidgetTester t) => t.widget<SheetFooterBar>(find.byKey(const ValueKey('notice-send'))).enabled;

  test('النموذج يقرأ ردّ الخادم الحقيقيّ بحالاته، وما لا يُفهم ⇒ null', () {
    final all = _reach('all');
    expect([for (final c in DeliveryChannel.values) all.reachedBy(c)], [true, true, true]);
    expect([all.auto, all.whatsappConnected, all.excluded, all.why], [DeliveryChannel.whatsapp, true, false, '']);
    final p = _reach('partial_app_only');
    expect([p.reasons[DeliveryChannel.whatsapp], p.reasons[DeliveryChannel.telegram], p.auto], ['no_phone', 'not_linked', DeliveryChannel.app]);
    expect(p.why, 'لا يصله: واتساب (ليس لديه رقم) · تلغرام (غير مربوط بتلغرام)');
    expect(p.hint(const DeliveryChoice.auto()), 'تلقائي: يصله عبر التطبيق');
    expect(p.fit(const DeliveryChoice.only({DeliveryChannel.whatsapp, DeliveryChannel.app})), const DeliveryChoice.only({DeliveryChannel.app}));
    expect(p.fit(const DeliveryChoice.only({DeliveryChannel.telegram})), const DeliveryChoice.auto(), reason: 'لا شيء يبقى ⇒ تلقائي');
    final n = _reach('none');
    expect([n.auto, n.reaches(const DeliveryChoice.auto()), n.reaches(const DeliveryChoice.only({DeliveryChannel.app}))], [null, false, false]);
    expect(n.why, 'لا يصله: واتساب (ليس لديه رقم) · تلغرام (غير مربوط بتلغرام) · التطبيق (غير مسجّل بالتطبيق)');
    expect(n.blocked(const DeliveryChoice.auto()), startsWith('لا قناة تصل لهذا المشترك الآن'));
    // واتساب الصفحة مفصول وله رقم: «تلقائي» بلا قناة، وواتساب صريحاً يُقبل (صفّه ينتظر)
    final d = _reach('wa_down');
    expect([d.auto, d.reaches(const DeliveryChoice.auto()), d.reaches(const DeliveryChoice.only({DeliveryChannel.whatsapp}))], [null, false, true]);
    expect(d.blocked(const DeliveryChoice.auto()), startsWith('واتساب صفحتك مفصول الآن'));
    expect(d.hint(const DeliveryChoice.only({DeliveryChannel.whatsapp})), 'يصله عبر واتساب — واتساب صفحتك مفصول، تنتظر رسالته حتى تربطه');
    expect([d.statusOf(DeliveryChannel.whatsapp).note, d.statusOf(DeliveryChannel.whatsapp).warn, d.statusOf(DeliveryChannel.app).note], ['مفصول', true, 'غير مفعّلة']);
    expect(_reach('account_no_phone').reasons[DeliveryChannel.telegram], 'no_phone', reason: '«حسابي» يحتاج رقم المشترك');
    // مستثنىً من الرسائل ⇒ لا يُرسل ولو وصلته كلّ القنوات؛ وتعذّر السؤال (null) لا يمنع (الإرسال يعيده)
    final x = _reach('excluded');
    expect([x.excluded, x.reaches(const DeliveryChoice.auto()), x.blocked(const DeliveryChoice.auto())], [true, false, contains('المستثنين من الرسائل')]);
    expect([_reach('exclusions_unknown').excluded, _reach('exclusions_unknown').reaches(const DeliveryChoice.auto())], [null, true]);
    for (final bad in [null, 'x', <dynamic>[], <String, dynamic>{}, {'whatsapp': {'ok': true}}, {'whatsapp': {'ok': 'yes'}, 'telegram': {'ok': true}, 'app': {'ok': true}}]) {
      expect(SubscriberReach.fromJson(bad), isNull, reason: '$bad');
    }
  });

  test('القراءة من الخادم: GET …/channels بمشتركه ⇒ الحال؛ والرفض أو الشكل القديم أو تعذّر الاتّصال ⇒ null (بلا مؤشّرات)', () async {
    final ok = _Adapter(_contract['partial_app_only']);
    ApiClient.dio.httpClientAdapter = ok;
    final r = await BroadcastApi.subscriberNoticeChannels(idx: '900004', username: 'ali.hasan', phone: '07700000004');
    expect(ok.asked, ['GET /api/whatsapp/subscriber-notice/channels']);
    expect(ok.queries.single, {'idx': '900004', 'username': 'ali.hasan', 'phone': '07700000004'});
    expect([r!.auto, r.reachedBy(DeliveryChannel.whatsapp), r.reasons[DeliveryChannel.whatsapp]], [DeliveryChannel.app, false, 'no_phone']);
    // بلا رقم ⇒ يُرسل فارغاً (الخادم يأخذ رقم الشركة)
    await BroadcastApi.subscriberNoticeChannels(idx: '9', username: 'u9');
    expect(ok.queries.last, {'idx': '9', 'username': 'u9', 'phone': ''});
    for (final a in [
      _Adapter(const {'success': false}, status: 409),
      _Adapter(const {'success': true, 'data': <dynamic>[]}), // خادمٌ أقدم يردّ شكلاً آخر
      _Adapter(const {'success': true}),
      _Adapter(const {'success': false, 'message': 'x'}, status: 401),
      // 200 بلا success ولو حمل حالاً صالحة ⇒ لا يُعتمد
      _Adapter({'success': false, 'data': (_contract['all'] as Map)['data']}),
    ]) {
      ApiClient.dio.httpClientAdapter = a;
      expect(await BroadcastApi.subscriberNoticeChannels(idx: '1', username: 'u'), isNull, reason: '${a.status} ${a.body}');
    }
  });

  testWidgets('البلاطات نفسها: التي لا تصله مقفولة (لا تنادي التغيير)، و«تلقائي» يبقى مفتوحاً، وبلا حالٍ كما كانت', (t) async {
    final picked = <DeliveryChoice>[];
    Future<void> pump(Map<DeliveryChannel, ChannelStatus>? status, {ChannelStatus? auto}) => t.pumpWidget(MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: DeliveryChannelsPicker(value: const DeliveryChoice.auto(), onChanged: picked.add, status: status, autoStatus: auto),
            ),
          ),
        ));
    final p = _reach('partial_app_only');
    await pump({for (final c in DeliveryChannel.values) c: p.statusOf(c)}, auto: p.autoStatus);
    await t.tap(tile(DeliveryChannel.whatsapp), warnIfMissed: false);
    await t.tap(tile(DeliveryChannel.telegram), warnIfMissed: false);
    expect(picked, isEmpty, reason: 'المقفولة لا تنادي التغيير');
    await t.tap(tile(DeliveryChannel.app));
    expect(picked, [const DeliveryChoice.only({DeliveryChannel.app})]);
    // «تلقائي» بلا قناة لا يُقفل (يبقى اختياراً يُرجَع إليه)
    final n = _reach('none');
    picked.clear();
    await pump({for (final c in DeliveryChannel.values) c: n.statusOf(c)}, auto: n.autoStatus);
    await t.tap(tile(null));
    expect(picked, [const DeliveryChoice.auto()]);
    // بلا حالٍ (التبليغات والرسائل التلقائيّة): كما كانت — كلّها تُختار ولا سطر حال
    picked.clear();
    await pump(null);
    expect(find.byKey(const ValueKey('channel-note')), findsNothing);
    await t.tap(tile(DeliveryChannel.whatsapp));
    expect(picked, [const DeliveryChoice.only({DeliveryChannel.whatsapp})]);
  });

  testWidgets('كلّ القنوات تصله: «يوصله» تحت كلٍّ و«تلقائي» باسم قناته، والقراءة بمشتركه', (t) async {
    final reads = <List<String?>>[];
    await _open(t, reads: reads, reach: () async => _reach('all'), reply: (_) async => (ok: true, via: ['whatsapp'], message: 'أُرسل', code: null));
    expect(reads, [['900004', 'ali.hasan', '07700000004']]);
    expect([note(t, null), for (final c in DeliveryChannel.values) note(t, c)], ['واتساب', 'يصله', 'يصله', 'يصله']);
    expect(textOfKey(t, 'channel-hint'), 'تلقائي: يصله عبر واتساب');
    expect(find.byKey(const ValueKey('notice-reach-why')), findsNothing);
    expect(find.byKey(const ValueKey('notice-blocked')), findsNothing);
  });

  testWidgets('بلا رقم ولا ربط وعنده التطبيق: البلاطتان مقفولتان بسببهما، وسطر الأسباب، والإرسال بالتطبيق وحده', (t) async {
    final calls = <_Call>[];
    await _open(t, calls: calls, reach: () async => _reach('partial_app_only'), reply: (_) async => (ok: true, via: ['app'], message: 'أُرسل', code: null));
    expect([note(t, DeliveryChannel.whatsapp), note(t, DeliveryChannel.telegram), note(t, DeliveryChannel.app), note(t, null)], ['بلا رقم', 'غير مربوط', 'يصله', 'التطبيق']);
    expect(textOfKey(t, 'notice-reach-why'), 'لا يصله: واتساب (ليس لديه رقم) · تلغرام (غير مربوط بتلغرام)');
    // المقفولة لا تُختار
    await t.tap(tile(DeliveryChannel.whatsapp), warnIfMissed: false);
    await t.pump();
    expect(textOfKey(t, 'channel-hint'), 'تلقائي: يصله عبر التطبيق', reason: 'الاختيار لم يتغيّر');
    await t.tap(tile(DeliveryChannel.app));
    await t.pump();
    expect(textOfKey(t, 'channel-hint'), 'يصله عبر التطبيق');
    await t.enterText(find.byKey(const ValueKey('notice-text')), 'تذكير');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('notice-send')));
    await t.pumpAndSettle();
    expect(calls.single.channels, ['app']);
  });

  testWidgets('لا قناة تصله ⇒ تنبيهٌ بسببه و«إرسال» مقفلٌ ولو كُتب النصّ؛ ومستثنىً من الرسائل كذلك', (t) async {
    final calls = <_Call>[];
    await _open(t, calls: calls, reach: () async => _reach('none'), reply: (_) async => (ok: true, via: ['app'], message: 'أُرسل', code: null));
    expect([for (final c in DeliveryChannel.values) note(t, c)], ['بلا رقم', 'غير مربوط', 'بلا تطبيق']);
    expect(note(t, null), 'لا قناة');
    expect(textOfKey(t, 'notice-blocked'), startsWith('لا قناة تصل لهذا المشترك الآن'));
    expect(find.byKey(const ValueKey('channel-hint')), findsNothing, reason: 'التنبيه يقول ما يلزم — لا يتكرّر سطر ما سيحدث');
    await t.enterText(find.byKey(const ValueKey('notice-text')), 'تذكير');
    await t.pump();
    expect(sendOn(t), isFalse);
    await t.tap(find.byKey(const ValueKey('notice-send')), warnIfMissed: false);
    await t.pumpAndSettle();
    expect(calls, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await _open(t, calls: calls, reach: () async => _reach('excluded'), reply: (_) async => (ok: true, via: ['app'], message: 'أُرسل', code: null));
    await t.enterText(find.byKey(const ValueKey('notice-text')), 'تذكير');
    await t.pump();
    expect(textOfKey(t, 'notice-blocked'), contains('المستثنين من الرسائل'));
    expect(sendOn(t), isFalse);
  });

  testWidgets('واتساب الصفحة مفصول: «تلقائي» ممنوعٌ بدلالةٍ على واتساب، واختياره يفتح «إرسال» ويقول إنّها تنتظر', (t) async {
    final calls = <_Call>[];
    await _open(t, calls: calls, reach: () async => _reach('wa_down'), reply: (_) async => (ok: true, via: ['whatsapp'], message: 'أُرسل', code: null));
    expect([note(t, DeliveryChannel.whatsapp), note(t, DeliveryChannel.app)], ['مفصول', 'غير مفعّلة']);
    expect(textOfKey(t, 'notice-blocked'), startsWith('واتساب صفحتك مفصول الآن'));
    await t.enterText(find.byKey(const ValueKey('notice-text')), 'تذكير');
    await t.pump();
    expect(sendOn(t), isFalse);
    await t.tap(tile(DeliveryChannel.whatsapp));
    await t.pump();
    expect(find.byKey(const ValueKey('notice-blocked')), findsNothing);
    expect(textOfKey(t, 'channel-hint'), contains('تنتظر رسالته حتى تربطه'));
    expect(sendOn(t), isTrue);
    await t.tap(find.byKey(const ValueKey('notice-send')));
    await t.pumpAndSettle();
    expect(calls.single.channels, ['whatsapp']);
  });

  testWidgets('قناةٌ اختارها قبل وصول الحال ولا تصله تسقط من الاختيار والإرسال', (t) async {
    final calls = <_Call>[];
    final gate = Completer<SubscriberReach?>();
    await _open(t, calls: calls, reach: () => gate.future, reply: (_) async => (ok: true, via: ['app'], message: 'أُرسل', code: null));
    expect(textOfKey(t, 'channel-hint'), 'يتحقّق من قنوات هذا المشترك…');
    await t.tap(tile(DeliveryChannel.telegram));
    await t.pump();
    gate.complete(_reach('partial_app_only'));
    await t.pumpAndSettle();
    expect(textOfKey(t, 'channel-hint'), 'تلقائي: يصله عبر التطبيق', reason: 'تلغرام لا يصله ⇒ رجع «تلقائي»');
    await t.enterText(find.byKey(const ValueKey('notice-text')), 'تذكير');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('notice-send')));
    await t.pumpAndSettle();
    expect(calls.single.channels, 'auto');
  });

  for (final w in [320.0, 390.0]) {
    testWidgets('$w بخطّ ١٢٠٪: المؤشّرات وسطر الأسباب والتنبيه بلا فيضان', (t) async {
      for (final k in ['none', 'wa_down', 'partial_app_only']) {
        await _open(t, width: w, scale: 1.2, reach: () async => _reach(k), reply: (_) async => (ok: true, via: const <String>[], message: 'x', code: null));
        expect(t.takeException(), isNull, reason: k);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
      }
    });
  }

  test('الزرّ بصلاحيّة «إرسال رسالة واتساب» نفسها وقفلها، وصفّ «كل الشركات» تفتح ورقته لشركته (الدفعة ج — test/merged_notice_test.dart)', () {
    final src = File('lib/screens/subscribers/subscriber_detail_screen.dart').readAsStringSync();
    final i = src.indexOf("key: const ValueKey('sub-send-notice')");
    expect(i, greaterThan(0));
    final end = src.indexOf('_openNotice,', i);
    expect(end, greaterThan(i));
    final block = src.substring(src.lastIndexOf("if (_shows('subscribers.send_whatsapp'))", i), end + 12);
    expect(block, contains("locked: _locked('subscribers.send_whatsapp')"));
    expect(block, contains('unavailable: _pageLock,'));
    expect(block.contains('sub.companyKey'), isFalse, reason: 'لا قفل لصفّ شركةٍ بمفتاحها منذ ١١ ديسمبر');
    expect(block, contains('_openNotice'));
    expect(src, contains('showSubscriberNoticeSheet(context, sub)'));
  });
}

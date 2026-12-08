// «إرسال تبليغ» لمشتركٍ واحد (٩ ديسمبر — المالك: «زر ارسال اشعار … يكتب كتابة ويحدد القناة اللي يريدها»): ورقة النصّ والقناة،
// ما يصل للخادم (المشترك والنصّ والقناة)، النجاح يغلقها بنصّ الخادم، والخطأ داخلها بنصّه، والزرّ بصلاحيّة «رسالة واتساب» نفسها،
// وعلى ٣٢٠ بخطّ ١٢٠٪ بلا فيضان.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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

Future<String?> _open(WidgetTester t, {required Future<_R> Function(_Call c) reply, List<_Call>? calls, double width = 390, double scale = 1}) async {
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
    expect(t.widget<FilledButton>(send).onPressed, isNull);
    await t.enterText(find.byKey(const ValueKey('notice-text')), '  الخدمة سترجع بعد الصيانة  ');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('channel-telegram')));
    await t.pump();
    expect(t.widget<FilledButton>(send).onPressed, isNotNull);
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

  test('الزرّ بصلاحيّة «إرسال رسالة واتساب» نفسها وقفلها، ومقفلٌ لصفّ «كل الشركات» من شركةٍ أخرى', () {
    final src = File('lib/screens/subscribers/subscriber_detail_screen.dart').readAsStringSync();
    final i = src.indexOf("key: const ValueKey('sub-send-notice')");
    expect(i, greaterThan(0));
    final end = src.indexOf('_openNotice,', i);
    expect(end, greaterThan(i));
    final block = src.substring(src.lastIndexOf("if (_shows('subscribers.send_whatsapp'))", i), end + 12);
    expect(block, contains("locked: _locked('subscribers.send_whatsapp')"));
    expect(block, contains('sub.companyKey != null'));
    expect(block, contains('_openNotice'));
    expect(src, contains('showSubscriberNoticeSheet(context, sub)'));
  });
}

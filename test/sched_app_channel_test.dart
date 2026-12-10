import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/screens/whatsapp/whatsapp_schedules_screen.dart';
import 'package:rad_mysvcs/widgets/delivery_channels.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «جدولات الإرسال» بقناة «التطبيق» (المالك ٩ ديسمبر: «اضافة قناه الارسال المجدول بواسطه التطبيق» — الخادم 2e2a2721):
///   • الخادم يعرض كلّ جدولة بما تفعله فعلاً (channels) والقناة مفعّلة ⇒ البلاطات الأربع لكلّ جدولة؛
///   • اختيارٌ بلا واتساب ⇒ سطر «بلا واتساب: تعمل الجدولة حتى لو كان واتساب الصفحة مفصولاً»؛
///   • «واتساب + تلغرام» بالجدولة = تلغرام لمن ربطه وإلّا واتساب (رسالةٌ واحدة) ⇒ نصّه لا نصّ التبليغ «يستلمه من كل وحدة»؛
///   • حفظٌ بلا لمس القناة يرسل الاختيار المعروض نفسه (السلوك لا يتغيّر)؛ خادمٌ أقدم ⇒ كما كان حرفاً.
class _Srv implements HttpClientAdapter {
  _Srv(this.inner);
  final HttpClientAdapter inner;

  /// خادمٌ يعرف القناة (appChannel + channels لكلّ صفّ)؟
  bool appOn = true;
  Object? expiryChannels = const ['app'];
  Object? debtChannels = const ['whatsapp', 'telegram', 'app'];
  final saves = <Map<String, dynamic>>[];

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final m = o.method.toUpperCase();
    final p = o.path;
    if (m == 'GET' && p.startsWith('/api/whatsapp/schedules/')) {
      return _json(200, {
        'success': true,
        'schedules': [
          {
            'id': 11, 'admin_id': 'supernet:12', 'schedule_type': 'expiry_warning', 'is_enabled': 1, 'scheduled_time': '13:00:00',
            'active_days': [0, 1, 2, 3, 4, 5, 6], 'schedule_mode': 'weekly', 'month_days': null, 'days_before': 3,
            'channel_preference': 'whatsapp', if (appOn && expiryChannels != null) 'channels': expiryChannels,
          },
          {
            'id': 12, 'admin_id': 'supernet:12', 'schedule_type': 'debt_reminder', 'is_enabled': 1, 'scheduled_time': '11:00:00',
            'active_days': [0, 1, 2, 3, 4, 5, 6], 'schedule_mode': 'weekly', 'month_days': null, 'days_before': null,
            'channel_preference': 'auto', if (appOn && debtChannels != null) 'channels': debtChannels,
          },
        ],
        if (appOn) 'appChannel': {'enabled': true, 'follows': 'choice', 'types': ['expiry_warning', 'service_end', 'debt_reminder']},
      });
    }
    if (m == 'POST' && p == '/api/whatsapp/save-schedule') {
      saves.add(Map<String, dynamic>.from(o.data as Map));
      return _json(200, {'success': true, 'message': 'تم حفظ الجدولة بنجاح', 'cancelledPending': 0});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

Map<String, dynamic> _dataOf(Map<String, dynamic> b) => Map<String, dynamic>.from(b['scheduleData'] as Map);

void main() {
  group('نصّ الجدولة لاختيار القنوات', () {
    test('واتساب + تلغرام = تلغرام لمن ربطه وإلّا واتساب (± التطبيق)؛ وغيره ⇒ نصّ اللوحة نفسه', () {
      const wa = DeliveryChannel.whatsapp, tg = DeliveryChannel.telegram, app = DeliveryChannel.app;
      expect(scheduleChoiceHint(const DeliveryChoice.only({wa, tg, app})), 'تلغرام للي رابطه وإلّا واتساب، والتطبيق للي عنده');
      expect(scheduleChoiceHint(const DeliveryChoice.only({wa, tg})), 'تلغرام للي رابطه وإلّا واتساب');
      expect(scheduleChoiceHint(const DeliveryChoice.only({wa, app})), isNull);
      expect(scheduleChoiceHint(const DeliveryChoice.only({tg, app})), isNull);
      expect(scheduleChoiceHint(const DeliveryChoice.only({app})), isNull);
      expect(scheduleChoiceHint(const DeliveryChoice.auto()), isNull);
    });
  });

  group('الشاشة', () {
    setUpAll(visualSetUpAll);
    tearDown(visualTearDown);

    Future<_Srv> open(WidgetTester t, {void Function(_Srv)? prep}) async {
      final s = _Srv(await visualSetUp(s1bSasOwner));
      prep?.call(s);
      ApiClient.dio.httpClientAdapter = s;
      await pumpVisual(t, phoneTall, home: (_) => const WhatsAppSchedulesScreen());
      await settle(t, seconds: 2);
      return s;
    }

    Future<void> save(WidgetTester t, {required bool first}) async {
      final f = first ? find.text('حفظ الجدولة').first : find.text('حفظ الجدولة').last;
      await t.ensureVisible(f);
      await t.pump();
      await t.tap(f);
      await settle(t, seconds: 6);
    }

    testWidgets('القناة مفعّلة: «التطبيق» بالجدولتين، «بلا واتساب» لقرب الانتهاء، ونصّ «واتساب + تلغرام» للديون', (t) async {
      await open(t);
      expect(find.byKey(const ValueKey('channel-app')), findsNWidgets(2));
      expect(find.byKey(const ValueKey('sched-no-wa')), findsOneWidget);
      expect(find.text('بلا واتساب: تعمل الجدولة حتى لو كان واتساب الصفحة مفصولاً'), findsOneWidget);
      expect(find.text('تلغرام للي رابطه وإلّا واتساب، والتطبيق للي عنده'), findsOneWidget);
      expect(find.textContaining('يستلمه من كل وحدة'), findsNothing, reason: 'نصّ التبليغ لا يصف الجدولة');
    });

    testWidgets('حفظٌ بلا لمس القناة يرسل الاختيار المعروض نفسه — والعمود القديم بقيمةٍ يفهمها خادمٌ أقدم', (t) async {
      final s = await open(t);
      await save(t, first: true);
      expect(s.saves.last['scheduleType'], 'expiry_warning');
      expect(_dataOf(s.saves.last)['channels'], ['app']);
      expect(_dataOf(s.saves.last)['channelPreference'], 'whatsapp');
      await save(t, first: false);
      expect(s.saves.last['scheduleType'], 'debt_reminder');
      expect(_dataOf(s.saves.last)['channels'], ['whatsapp', 'telegram', 'app']);
      expect(_dataOf(s.saves.last)['channelPreference'], 'auto');
    });

    testWidgets('واتساب وحده (أو معه التطبيق): لا سطر «بلا واتساب»', (t) async {
      await open(t, prep: (s) {
        s.expiryChannels = const ['whatsapp', 'app'];
        s.debtChannels = const ['whatsapp'];
      });
      expect(find.byKey(const ValueKey('sched-no-wa')), findsNothing);
      expect(find.byKey(const ValueKey('channel-app')), findsNWidgets(2));
    });

    testWidgets('خادمٌ أقدم (بلا appChannel): واتساب وتلغرام وحدهما، ولا سطرٌ جديد، والحفظ بلا «channels»', (t) async {
      final s = await open(t, prep: (s) => s.appOn = false);
      expect(find.byKey(const ValueKey('channel-app')), findsNothing);
      expect(find.byKey(const ValueKey('sched-no-wa')), findsNothing);
      expect(find.text('تلغرام للي رابطه وإلّا واتساب'), findsNothing);
      await save(t, first: true);
      expect(_dataOf(s.saves.last).containsKey('channels'), isFalse);
    });
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/device_caps.dart';
import 'package:rad_mysvcs/api/device_changes_api.dart';
import 'package:rad_mysvcs/models/radio_edit.dart';

/// «قدرات» تعديل الأجهزة (٢٦ ديسمبر — «لا كلها ب ٢٢٢»): ما جُرّب حيّاً مفتوح، وغيره مغلقٌ بالخادم ومخفيٌّ بالتطبيق حتى يُفتح هناك.
/// هنا: القائمة كما تُفهم وتُخبَّأ وتُمسح، وما يرسله التطبيق عند فتح سطر السجلّ (المحرّك، وبلا كلمات السرّ).
class _Server implements HttpClientAdapter {
  _Server(this.inner);
  final HttpClientAdapter inner;
  int status = 200;
  Object body = const {'success': true, 'data': {'enabled': true, 'caps': ['radio:airos6', 'radio:routeros']}};
  final paths = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    paths.add('${o.method} ${o.path}');
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

void main() {
  var now = DateTime(2026, 12, 26, 3, 0);
  late int fetched;
  ({bool enabled, List<String> caps})? reply;
  Object? fails;

  setUp(() {
    DeviceCaps.resetForTest();
    now = DateTime(2026, 12, 26, 3, 0);
    fetched = 0;
    reply = (enabled: true, caps: ['radio:airos6', 'radio:routeros']);
    fails = null;
    DeviceCaps.clock = () => now;
    DeviceCaps.fetch = () async {
      fetched++;
      if (fails != null) throw fails!;
      return reply;
    };
  });

  tearDown(() {
    DeviceCaps.resetForTest();
    DeviceChangesApi.resetForTest();
  });

  group('القائمة', () {
    test('قبل أن تُعرف: المنشور وحده (الراديو المجرَّب) — والجديد مخفيّ', () {
      expect(DeviceCaps.known, isFalse);
      expect(DeviceCaps.has(DeviceCaps.radioRouterOs), isTrue);
      expect(DeviceCaps.has(DeviceCaps.radioAirOs6), isTrue);
      expect(DeviceCaps.has(DeviceCaps.backupRouterOs), isFalse);
      expect(DeviceCaps.has('link:airos6'), isFalse);
      expect(DeviceCaps.shipped, {'radio:routeros', 'radio:airos6'});
    });

    test('قائمة الخادم تحكم: ما فتحه يظهر، وما لم يذكره مغلق — ولو كان من المنشور', () async {
      reply = (enabled: true, caps: ['backup:routeros', 'radio:routeros']);
      final v = DeviceCaps.version.value;
      await DeviceCaps.ensure();
      expect(DeviceCaps.known, isTrue);
      expect(DeviceCaps.version.value, greaterThan(v));
      expect(DeviceCaps.has('backup:routeros'), isTrue);
      expect(DeviceCaps.has('radio:routeros'), isTrue);
      expect(DeviceCaps.has('radio:airos6'), isFalse, reason: 'أُغلقت بالخادم (closed)');
      expect(DeviceCaps.has('wifi_key:routeros'), isFalse);
    });

    test('الميزة موقوفة كلّها ⇒ لا قدرة', () async {
      reply = (enabled: false, caps: const []);
      await DeviceCaps.ensure();
      expect(DeviceCaps.has('radio:routeros'), isFalse);
      expect(DeviceCaps.has('backup:routeros'), isFalse);
    });

    test('خادمٌ قبل القدرات (404) ⇒ المنشور وحده، ولا يُسأل ثانيةً قبل خمس دقائق', () async {
      reply = null;
      await DeviceCaps.ensure();
      expect(DeviceCaps.known, isFalse);
      expect(DeviceCaps.has('radio:airos6'), isTrue);
      expect(DeviceCaps.has('backup:routeros'), isFalse);
      await DeviceCaps.ensure();
      expect(fetched, 1);
    });

    test('تعذّر الجلب يُبقي آخر ما عُرف ويُعاد عند الطلب التالي', () async {
      reply = (enabled: true, caps: ['backup:routeros', 'radio:routeros', 'radio:airos6']);
      await DeviceCaps.ensure();
      expect(DeviceCaps.has('backup:routeros'), isTrue);
      now = now.add(const Duration(minutes: 6));
      fails = const SocketException('no route');
      await DeviceCaps.ensure();
      expect(DeviceCaps.has('backup:routeros'), isTrue, reason: 'آخر ما عُرف');
      expect(fetched, 2);
      fails = null;
      reply = (enabled: true, caps: ['radio:routeros', 'radio:airos6']);
      await DeviceCaps.ensure();
      expect(fetched, 3, reason: 'الفشل لا يُحسب جلباً طازجاً');
      expect(DeviceCaps.has('backup:routeros'), isFalse);
    });

    test('تعذّر أوّل جلب: يبقى المنشور وحده', () async {
      fails = const SocketException('no route');
      await DeviceCaps.ensure();
      expect(DeviceCaps.known, isFalse);
      expect(DeviceCaps.has('radio:routeros'), isTrue);
      expect(DeviceCaps.has('backup:routeros'), isFalse);
    });

    test('الطازج لا يُجلب ثانيةً، وبعد خمس دقائق يُجلب، و«force» يجلب فوراً', () async {
      await DeviceCaps.ensure();
      await DeviceCaps.ensure();
      expect(fetched, 1);
      now = now.add(const Duration(minutes: 4, seconds: 59));
      await DeviceCaps.ensure();
      expect(fetched, 1);
      now = now.add(const Duration(seconds: 2));
      await DeviceCaps.ensure();
      expect(fetched, 2);
      await DeviceCaps.ensure(force: true);
      expect(fetched, 3);
    });

    test('طلبان معاً = جلبٌ واحد', () async {
      final gate = Completer<void>();
      DeviceCaps.fetch = () async {
        fetched++;
        await gate.future;
        return reply;
      };
      final a = DeviceCaps.ensure();
      final b = DeviceCaps.ensure();
      gate.complete();
      await Future.wait([a, b]);
      expect(fetched, 1);
    });

    test('تبديل الحساب أثناء الجلب: قائمة الحساب السابق لا تُكتب للجديد', () async {
      final gate = Completer<void>();
      DeviceCaps.fetch = () async {
        fetched++;
        await gate.future;
        return (enabled: true, caps: ['backup:routeros', 'radio:routeros']);
      };
      final old = DeviceCaps.ensure();
      DeviceCaps.reset(); // SessionManager عند الخروج أو تبديل الشركة
      gate.complete();
      await old;
      expect(DeviceCaps.known, isFalse);
      expect(DeviceCaps.has('backup:routeros'), isFalse);
      // والحساب الجديد يجلب قائمته هو
      DeviceCaps.fetch = () async {
        fetched++;
        return (enabled: true, caps: ['radio:routeros']);
      };
      await DeviceCaps.ensure();
      expect(fetched, 2);
      expect(DeviceCaps.has('radio:airos6'), isFalse);
    });

    test('مسح الجلسة يمسحها (حارس نصّ على SessionManager)', () async {
      reply = (enabled: true, caps: ['backup:routeros']);
      await DeviceCaps.ensure();
      DeviceCaps.reset();
      expect(DeviceCaps.known, isFalse);
      expect(DeviceCaps.has('backup:routeros'), isFalse);
      expect(File('lib/services/session_manager.dart').readAsStringSync().contains("_guardSync('DeviceCaps.reset', () => DeviceCaps.reset());"), isTrue);
    });
  });

  group('الجلب من الخادم', () {
    late HttpClientAdapter original;
    late _Server srv;

    setUp(() {
      DeviceCaps.resetForTest();
      original = ApiClient.dio.httpClientAdapter;
      srv = _Server(original);
      ApiClient.dio.httpClientAdapter = srv;
    });

    tearDown(() => ApiClient.dio.httpClientAdapter = original);

    test('المسار وشكل الردّ', () async {
      srv.body = {
        'success': true,
        'data': {'enabled': true, 'caps': ['backup:routeros', 'radio:airos6', 'radio:routeros', 7, null]},
      };
      await DeviceCaps.ensure();
      expect(srv.paths, ['GET /api/v2/admin/devices/config-changes/caps']);
      expect(DeviceCaps.known, isTrue);
      expect(DeviceCaps.has('backup:routeros'), isTrue);
      expect(DeviceCaps.has('7'), isFalse);
    });

    test('404 = خادمٌ قبل القدرات ⇒ المنشور وحده', () async {
      srv
        ..status = 404
        ..body = {'success': false, 'message': 'غير موجود'};
      await DeviceCaps.ensure();
      expect(DeviceCaps.known, isFalse);
      expect(DeviceCaps.has('radio:routeros'), isTrue);
      expect(DeviceCaps.has('backup:routeros'), isFalse);
    });

    test('موقوف: enabled=false ⇒ لا قدرة', () async {
      srv.body = {
        'success': true,
        'data': {'enabled': false, 'caps': <String>[]},
      };
      await DeviceCaps.ensure();
      expect(DeviceCaps.has('radio:routeros'), isFalse);
    });

    test('403 أو ردٌّ غير مفهوم: لا يُعدّ جواباً — يبقى المنشور ويُعاد لاحقاً', () async {
      srv
        ..status = 403
        ..body = {'success': false, 'code': 'PERMISSION_DENIED'};
      await DeviceCaps.ensure();
      expect(DeviceCaps.known, isFalse);
      srv
        ..status = 200
        ..body = {'success': true, 'data': {'caps': 'all'}};
      await DeviceCaps.ensure();
      expect(DeviceCaps.known, isFalse);
      expect(srv.paths.length, 2, reason: 'الفشل لا يُخبَّأ');
    });
  });

  group('ما يُرسل عند فتح سطر السجلّ', () {
    late List<Map<String, dynamic>> sent;

    setUp(() {
      sent = [];
      DeviceChangesApi.startCall = (id, body) async {
        sent.add({'device': id, ...body});
        return 77;
      };
    });

    RadioPlan plan(RadioEditKind kind, {Map<String, String> set = const {'frequency': '5440'}, Map<String, String> undo = const {'frequency': '5420'}}) =>
        RadioPlan(kind: kind, iface: kind == RadioEditKind.routerOs ? 'wlan1' : 'ath0', set: set, undo: undo, lines: const [RadioPlanLine(RadioField.freq, '5420', '5440')]);

    test('الراديو يحمل محرّكه: routeros لميكروتك وairos6 ليوبيكويتي M', () async {
      expect(await DeviceChangesApi.start(17013, plan: plan(RadioEditKind.routerOs), undoSeconds: 90), 77);
      await DeviceChangesApi.start(1515, plan: plan(RadioEditKind.airOs, set: {'radio.1.freq': '5440'}, undo: {'radio.1.freq': '5420'}), undoSeconds: 180);
      expect(sent[0], {
        'device': 17013,
        'kind': 'radio',
        'engine': 'routeros',
        'iface': 'wlan1',
        'before': {'frequency': '5420'},
        'after': {'frequency': '5440'},
        'lines': [
          {'what': 'freq', 'from': '5420', 'to': '5440'},
        ],
        'undo_seconds': 90,
      });
      expect([sent[1]['engine'], sent[1]['iface'], sent[1]['undo_seconds']], ['airos6', 'ath0', 180]);
      expect(DeviceChangesApi.engineOf(RadioEditKind.routerOs), 'routeros');
      expect(DeviceChangesApi.engineOf(RadioEditKind.airOs), 'airos6');
    });

    test('كلمات السرّ لا تخرج من الهاتف: مفاتيحها تُحذف من «قبل» و«بعد»', () async {
      await DeviceChangesApi.start(
        17013,
        plan: plan(
          RadioEditKind.routerOs,
          set: {'ssid': 'new', 'wpa2-pre-shared-key': 'NewSecret123', 'wpa-pre-shared-key': 'NewSecret123'},
          undo: {'ssid': 'old', 'wpa2-pre-shared-key': 'OldSecret123', 'wpa-pre-shared-key': 'OldSecret123'},
        ),
        undoSeconds: 90,
      );
      expect(sent.single['before'], {'ssid': 'old'});
      expect(sent.single['after'], {'ssid': 'new'});
      expect(jsonEncode(sent.single).contains('Secret123'), isFalse);
      expect(
        DeviceChangesApi.withoutSecrets({'aaa.1.wpa.psk': 'x', 'wpasupplicant.profile.1.network.1.psk': 'y', 'wireless.1.ssid': 'z', 'radio.1.freq': '5180', 'PASSWORD': 'p'}),
        {'wireless.1.ssid': 'z', 'radio.1.freq': '5180'},
      );
    });

    test('عمليّةٌ غير الراديو: نوعها ومحرّكها وبنودها، وما لا يرجع وحده مهلته صفر', () async {
      final id = await DeviceChangesApi.startOp(
        1514,
        kind: 'backup',
        engine: 'routeros',
        lines: const [(what: 'backup', from: '', to: 'ms-20261226-0300')],
      );
      expect(id, 77);
      expect(sent.single, {
        'device': 1514,
        'kind': 'backup',
        'engine': 'routeros',
        'iface': '',
        'before': <String, String>{},
        'after': <String, String>{},
        'lines': [
          {'what': 'backup', 'from': '', 'to': 'ms-20261226-0300'},
        ],
        'undo_seconds': 0,
      });
      sent.clear();
      await DeviceChangesApi.startOp(9, kind: 'port', engine: 'routeros', iface: 'ether5', lines: const [(what: 'port_state', from: 'enabled', to: 'disabled')],
          before: const {'disabled': 'false', 'password': 'x'}, after: const {'disabled': 'true'}, undoSeconds: 90);
      expect([sent.single['iface'], sent.single['before'], sent.single['after'], sent.single['undo_seconds']], ['ether5', {'disabled': 'false'}, {'disabled': 'true'}, 90]);
    });

    test('رفض الخادم (قدرةٌ لم تُفتح) يخرج برسالته ورمزه — ولا يُلمس الجهاز', () async {
      DeviceChangesApi.startCall = (id, body) async => throw DeviceChangeRefused('هذه العمليّة لم تُفتح لحسابك بعد — نفّذها من صفحة الجهاز', code: 'DEVICE_CONFIG_CLOSED');
      await expectLater(
        DeviceChangesApi.startOp(1, kind: 'backup', engine: 'routeros', lines: const [(what: 'backup', from: '', to: 'x')]),
        throwsA(isA<DeviceChangeRefused>().having((e) => e.code, 'code', 'DEVICE_CONFIG_CLOSED').having((e) => e.message, 'message', contains('لم تُفتح'))),
      );
    });

    test('صفّ السجلّ يحمل نوعه، والغائب راديو (خادمٌ أقدم)', () {
      expect(DeviceChange.fromJson(const {'id': 1, 'device_id': 2, 'kind': 'backup', 'lines': <dynamic>[]}).kind, 'backup');
      expect(DeviceChange.fromJson(const {'id': 1, 'device_id': 2, 'lines': <dynamic>[]}).kind, 'radio');
      expect(DeviceChangesApi.done, 'done');
    });
  });
}

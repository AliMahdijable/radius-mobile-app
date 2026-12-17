// «IP السكتر» — airOS 6: ‏status.cgi بلا lastip ⇒ sta.cgi يكمل السكتر، بخادمٍ حقيقيّ على الحلقة (ملفٌّ بلا testWidgets: ربط
// flutter_test يجعل كلّ HttpClient يُجاب ٤٠٠). الشرح في sector_ip_test.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/net/ubiquiti_service.dart';
import 'package:rad_mysvcs/models/device_health.dart';

Map<String, dynamic> _status({String mode = 'sta-ptmp', List<Map<String, dynamic>>? sta}) => {
      'host': {'hostname': 'Ali-Home (UBNT)', 'fwversion': 'v8.7.11', 'uptime': 86400},
      'wireless': {
        'mode': mode,
        'essid': 'North-5G',
        'signal': -55,
        'noisef': -96,
        'ccq': 950,
        'count': 1,
        'sta': sta ??
            [
              {
                'mac': '24:A4:3C:1F:7E:20',
                'lastip': '10.10.20.2',
                'remote': {'hostname': 'Rocket-North', 'platform': 'Rocket 5AC'},
              },
            ],
      },
      'interfaces': [
        {
          'ifname': 'eth0',
          'enabled': true,
          'status': {'plugged': 1, 'speed': 100, 'duplex': 1, 'rx_bytes': 10, 'tx_bytes': 20}
        },
        {
          'ifname': 'ath0',
          'enabled': true,
          'status': {'plugged': 0, 'speed': 0, 'rx_bytes': 30, 'tx_bytes': 40}
        },
      ],
    };

/// خادم airOS 6 على الحلقة: status.cgi بلا lastip في sta، وsta.cgi بما يُعطى (أو يتأخّر).
Future<HttpServer> _airos6({Object? staCgi, Duration? staDelay, int staCode = 200, String mode = 'sta'}) async {
  final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  s.listen((req) async {
    if (req.uri.path == '/status.cgi') {
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(_status(mode: mode, sta: [
        {'mac': '24:A4:3C:1F:7E:20'},
      ])));
    } else if (req.uri.path == '/sta.cgi') {
      if (staDelay != null) await Future<void>.delayed(staDelay);
      req.response.statusCode = staCode;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(staCgi ?? const []));
    } else {
      req.response.statusCode = 404;
    }
    await req.response.close();
  });
  return s;
}

void main() {
  test('airOS 6: status.cgi بلا lastip ⇒ sta.cgi يكمل السكتر', () async {
    final srv = await _airos6(staCgi: [
      {
        'mac': '24:A4:3C:1F:7E:20',
        'lastip': '10.10.20.2',
        'remote': {'hostname': 'Rocket-North'}
      },
    ]);
    addTearDown(() => srv.close(force: true));
    final u = await UbiquitiService.fetchStatus(
        UbiquitiLoginResult(baseUrl: 'http://127.0.0.1:${srv.port}', sessionCookie: 'AIROS_SESSIONID=1', airosVariant: 'v6'));
    expect(u, isNotNull);
    expect((u!.apIp, u.apName), ('10.10.20.2', 'Rocket-North'));
    expect(u.signalDbm, -55, reason: 'باقي القراءة كما هي');
  });

  test('airOS 6: sta.cgi يتعذّر أو يتأخّر ⇒ القراءة كاملةٌ بلا سكتر (تحسينٌ لا شرط)', () async {
    final slow = await _airos6(staDelay: const Duration(seconds: 4), staCgi: [
      {'lastip': '10.10.20.2'},
    ]);
    final gone = await _airos6(staCode: 404);
    addTearDown(() => slow.close(force: true));
    addTearDown(() => gone.close(force: true));
    final sw = Stopwatch()..start();
    final a = await UbiquitiService.fetchStatus(
        UbiquitiLoginResult(baseUrl: 'http://127.0.0.1:${slow.port}', sessionCookie: 'AIROS_SESSIONID=1', airosVariant: 'v6'));
    expect(sw.elapsed, lessThan(const Duration(seconds: 3)), reason: 'مهلة sta.cgi القصيرة');
    expect(a?.signalDbm, -55);
    expect((a!.apIp, a.apName), (null, null));
    final b = await UbiquitiService.fetchStatus(
        UbiquitiLoginResult(baseUrl: 'http://127.0.0.1:${gone.port}', sessionCookie: 'AIROS_SESSIONID=1', airosVariant: 'v6'));
    expect(b?.signalDbm, -55);
    expect((b!.apIp, b.apName), (null, null));
  });

  test('airOS 6 بوضع AP: لا sta.cgi ولا «سكتر»', () async {
    var asked = false;
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => s.close(force: true));
    s.listen((req) async {
      if (req.uri.path == '/sta.cgi') asked = true;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(req.uri.path == '/status.cgi' ? _status(mode: 'ap', sta: const []) : const []));
      await req.response.close();
    });
    final u = await UbiquitiService.fetchStatus(
        UbiquitiLoginResult(baseUrl: 'http://127.0.0.1:${s.port}', sessionCookie: 'AIROS_SESSIONID=1', airosVariant: 'v6'));
    expect(u, isNotNull);
    expect((u!.apIp, u.apName), (null, null));
    expect(asked, isFalse, reason: 'طلبٌ زائد على كلّ AP');
  });
}

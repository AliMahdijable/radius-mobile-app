import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/huawei_cli.dart';
import 'package:rad_mysvcs/api/huawei_olt.dart';
import 'package:rad_mysvcs/api/huawei_ont_rename.dart';
import 'package:rad_mysvcs/api/snmp_client.dart';

import 'support/snmp_wire.dart';

/// سطر أوامرٍ وهميّ بما تحتاجه التسمية: الدخول، `display snmp-agent community write`، الإعداد وواجهة المنفذ و`ont modify`.
/// ⚠️ كالجهاز الحيّ (١٨ ديسمبر): الحروف فوق ASCII تُردّ بصفّارة وتسقط من السطر.
class _Cli implements HuaweiCliLink {
  _Cli({this.writeCommunity}) {
    scheduleMicrotask(() => _emit('\r\nMA5608T>'));
  }

  final String? writeCommunity;
  final _out = StreamController<List<int>>();
  final written = <String>[];
  final done = <String>[];
  String _mode = '>';
  bool _logout = false;

  void _emit(String s) {
    if (!_out.isClosed) _out.add(utf8.encode(s));
  }

  String get _prompt => switch (_mode) {
        '>' => 'MA5608T>',
        '#' => 'MA5608T#',
        'config' => 'MA5608T(config)#',
        final m => 'MA5608T(config-if-gpon-$m)#',
      };

  @override
  Stream<List<int>> get output => _out.stream;

  @override
  void write(String text) {
    final line = text.replaceAll('\r', '');
    written.add(line);
    scheduleMicrotask(() => _handle(line));
  }

  void _handle(String raw) {
    if (_logout) {
      _logout = false;
      if (raw == 'y') {
        _out.close();
      } else {
        _emit('\r\n$_prompt');
      }
      return;
    }
    final line = raw.replaceAll(RegExp(r'[^\x20-\x7e]'), '');
    final echo = '$line\r\n';
    if (line == 'enable') {
      _mode = '#';
      _emit('$echo$_prompt');
    } else if (line == 'undo smart' || line == 'scroll') {
      _emit('$echo$_prompt');
    } else if (line == 'display snmp-agent community write') {
      _emit(writeCommunity == null
          ? '$echo  Total communities is 0\r\n$_prompt'
          : '$echo  Community name : $writeCommunity\r\n  Access type: write\r\n  Total communities is 1\r\n$_prompt');
    } else if (line == 'config') {
      _mode = 'config';
      _emit('$echo$_prompt');
    } else if (line == 'return') {
      _mode = '#';
      _emit('$echo$_prompt');
    } else if (line.startsWith('interface gpon 0/')) {
      _mode = '0/${line.split('/').last}';
      _emit('$echo$_prompt');
    } else if (line.startsWith('ont modify ') && _mode.contains('/')) {
      done.add('$_mode $line');
      _emit('$echo$_prompt');
    } else if (line == 'quit') {
      if (_mode.contains('/')) {
        _mode = 'config';
        _emit('$echo$_prompt');
      } else if (_mode == 'config') {
        _mode = '#';
        _emit('$echo$_prompt');
      } else {
        _logout = true;
        _emit('$echo  Are you sure to log out? (y/n)[n]:');
      }
    } else {
      _emit('$echo  % Unknown command\r\n$_prompt');
    }
  }

  @override
  Future<void> close() async {
    if (!_out.isClosed) await _out.close();
  }
}

/// وكيل SNMP على UDP حقيقيّ: القراءة بـcommunity القراءة أو الكتابة، والكتابة (SET) بـcommunity الكتابة وحدها —
/// وcommunity خاطئةٌ تُسقط الطلب بلا ردّ كجهازٍ حقيقيّ. [keep] يقصّ ما يُحفظ (جهازٌ لا يحفظ القيمة كما هي).
class _Agent {
  _Agent({required this.read, required this.write, this.keep});
  final String read, write;
  final int? keep;
  final data = <String, Uint8List>{};
  final seen = <SnmpWireRequest>[];
  late RawDatagramSocket _sock;
  int get port => _sock.port;

  Future<void> start() async {
    _sock = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    _sock.listen((e) {
      if (e != RawSocketEvent.read) return;
      final dg = _sock.receive();
      if (dg == null) return;
      final q = SnmpWireRequest.parse(dg.data);
      seen.add(q);
      final c = utf8.decode(q.community);
      if (q.set) {
        if (c != write) return;
        for (var i = 0; i < q.oids.length; i++) {
          final v = q.values[i].$2;
          data[q.oids[i]] = keep == null ? v : Uint8List.fromList(v.take(keep!).toList());
        }
        _sock.send(q.reply([for (final o in q.oids) Varbind(oid: o, rawTag: 0x04, rawBytes: data[o]!)]), dg.address, dg.port);
        return;
      }
      if (c != read && c != write) return;
      _sock.send(
          q.reply([
            for (final o in q.oids)
              data[o] == null
                  ? Varbind(oid: o, rawTag: 0x81, rawBytes: Uint8List(0))
                  : Varbind(oid: o, rawTag: 0x04, rawBytes: data[o]!),
          ]),
          dg.address,
          dg.port);
    });
  }

  void close() => _sock.close();
}

void main() {
  const t = HuaweiCliTarget(host: '127.0.0.1', user: 'u', pass: 'p');
  final key = HuaweiOlt.ontKey(HuaweiOlt.gponIfIndex(0, 1), 3);
  final oid = HuaweiOlt.colOid(HuaweiOlt.descOid, key);
  late _Cli cli;
  late _Agent agent;

  Future<void> boot({String? writeCommunity = 'w-fixture', int? keep}) async {
    cli = _Cli(writeCommunity: writeCommunity);
    HuaweiCli.debugConnect = ({required host, required port, required user, required pass, required timeout}) async => cli;
    agent = _Agent(read: 'r-fixture', write: 'w-fixture', keep: keep);
    await agent.start();
    agent.data[oid] = Uint8List.fromList(utf8.encode(' قديم B2-1'));
  }

  tearDown(() {
    HuaweiCli.debugConnect = null;
    try {
      agent.close();
    } catch (_) {/* فحصٌ بلا وكيل */}
  });

  Future<HuaweiRenameVia> rename(String name) => HuaweiOntRename.rename(t,
      snmpPort: agent.port, readCommunity: 'r-fixture', slot: 0, port: 1, ontId: 3, ontKey: key, name: name);

  test('اسمٌ عربيّ: community الكتابة من الجهاز ⇒ SET بالبايتات كما هي ⇒ قراءةٌ تتحقّق — ولا «ont modify»', () async {
    await boot();
    final via = await rename('علي حسن B2-1');
    expect(via, HuaweiRenameVia.snmp);
    expect(utf8.decode(agent.data[oid]!), 'علي حسن B2-1');
    final sets = agent.seen.where((q) => q.set).toList();
    expect(sets, hasLength(1));
    expect(utf8.decode(sets.single.community), 'w-fixture', reason: 'الكتابة بcommunity الكتابة المقروءة من الجهاز');
    expect(sets.single.oids, [oid]);
    expect(sets.single.values.single.$1, 0x04, reason: 'OctetString');
    expect(agent.seen.where((q) => !q.set).map((q) => utf8.decode(q.community)), ['r-fixture'],
        reason: 'التحقّق بcommunity القراءة');
    expect(cli.written, contains('display snmp-agent community write'));
    expect(cli.done, isEmpty);
  });

  test('اسمٌ إنجليزيّ بلا community كتابة: سطر الأوامر في واجهة المنفذ', () async {
    await boot(writeCommunity: null);
    final via = await rename('Ali Hassan  B2-1 ');
    expect(via, HuaweiRenameVia.cli);
    expect(cli.done, ['0/0 ont modify 1 3 desc "Ali Hassan B2-1"'], reason: 'مسافاتٌ مفردة بلا أطراف');
    expect(agent.seen, isEmpty);
  });

  test('عربيٌّ بلا community كتابة: رسالةٌ واضحة ولا كتابة بأيّ طريق', () async {
    await boot(writeCommunity: null);
    await expectLater(
        rename('علي B2-1'), throwsA(isA<HuaweiCliException>().having((e) => e.message, 'm', contains('بحروفٍ إنجليزيّة'))));
    expect(cli.done, isEmpty);
    expect(agent.seen, isEmpty);
    expect(utf8.decode(agent.data[oid]!), ' قديم B2-1');
  });

  test('جهازٌ لم يحفظ الاسم كما أُرسل ⇒ خطأٌ لا «سُمّي»', () async {
    await boot(keep: 6);
    await expectLater(rename('علي حسن B2-1'),
        throwsA(isA<HuaweiCliException>().having((e) => e.message, 'm', contains('لم تحفظه كما هو'))));
  });

  test('ما يمنع الاسم، والتطبيع', () {
    expect(HuaweiOntRename.problem('   '), isNotNull);
    expect(HuaweiOntRename.problem('a"b'), isNotNull);
    expect(HuaweiOntRename.problem('ع' * 33), isNotNull, reason: '٦٦ بايتاً > ٦٤');
    expect(HuaweiOntRename.problem('ع' * 32), isNull);
    expect(HuaweiOntRename.problem('علي حسن B2-1'), isNull);
    expect(HuaweiOntRename.normalize('  علي\t\tحسن \n B2-1 '), 'علي حسن B2-1');
    expect(HuaweiOntRename.isAscii('Ali B2-1'), isTrue);
    expect(HuaweiOntRename.isAscii('علي'), isFalse);
  });
}

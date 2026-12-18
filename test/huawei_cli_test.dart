import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/huawei_cli.dart';

/// سطر أوامر MA5608T وهميّ بقواعده المقيسة حيّاً (١٨ ديسمبر): المؤشّر `MA5608T>`، ‏`enable` ⇒ `#`، ‏`config` ⇒ `(config)#`،
/// ‏`interface gpon 0/S` ⇒ `(config-if-gpon-0/S)#`، و`ont reset` يسأل «(y/n)[n]:»، والخروج `quit` يسأل كذلك. يسجّل كلّ ما كُتب.
class _FakeOlt implements HuaweiCliLink {
  _FakeOlt() {
    scheduleMicrotask(() => _emit('\r\n  Huawei Integrated Access Software (MA5608T).\r\nMA5608T>'));
    // كما الجهاز حيّاً: تحذير «default user password» **ومؤشّرٌ ثانٍ متأخّر** بعد الدخول — كان يزحزح الأوامر خطوة.
    if (lateWarning) {
      Future<void>.delayed(const Duration(milliseconds: 60), () {
        _emit('\r\n  Warning: Using the default user password is not recommended.\r\nMA5608T>');
      });
    }
  }

  final bool lateWarning = true;

  /// ما يطبعه `display snmp-agent community write`.
  final String writeCommunity = 'fixture-w';

  /// كالجهاز حيّاً: `save` يُرجع المؤشّر فوراً ثمّ رسائلُ متأخّرة — `ok` · `busy` (رفضٌ) · `slowData` (البيانات لا تكتمل).
  String saveMode = 'ok';

  final Set<int> boards = const {0, 1};
  final Set<String> onts = const {'0/1/5', '1/3/7'};
  final bool askOnReset = true;
  final _out = StreamController<List<int>>();
  final written = <String>[];
  String _mode = '>';
  String? _pending; // أمرٌ ينتظر جواب (y/n)
  bool closed = false;
  final done = <String>[];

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

  /// كالجهاز حيّاً: صدى الأمر يُلفّ عند العمود ٨٠ مع المؤشّر («ont-linepr ofile-id»).
  String _wrapEcho(String line) {
    final first = 80 - _prompt.length;
    if (line.length <= first) return '$line\r\n';
    final b = StringBuffer(line.substring(0, first));
    for (var i = first; i < line.length; i += 80) {
      b.write('\r\n${line.substring(i, i + 80 > line.length ? line.length : i + 80)}');
    }
    return '$b\r\n';
  }

  @override
  void write(String text) {
    final line = text.replaceAll('\r', '').replaceAll('\n', '');
    written.add(line);
    scheduleMicrotask(() => _handle(line));
  }

  void _handle(String line) {
    if (_pending != null) {
      final p = _pending!;
      _pending = null;
      if (p == 'logout') {
        if (line == 'y') {
          closed = true;
          _out.close();
        } else {
          _emit('\r\n$_prompt');
        }
        return;
      }
      if (line == 'y') {
        final m = RegExp(r'^ont reset (\d+) (\d+)$').firstMatch(p)!;
        // ONT معرّفةٌ بـ«لوحة/منفذ/رقم».
        final ok = onts.contains('${_mode.split('/').last}/${m.group(1)}/${m.group(2)}');
        _emit(ok ? '\r\n$_prompt' : '\r\n  Failure: The ONT does not exist\r\n$_prompt');
        if (ok) done.add('reset $_mode ${m.group(1)} ${m.group(2)}');
      } else {
        _emit('\r\n$_prompt');
      }
      return;
    }
    final echo = _wrapEcho(line);
    switch (line) {
      case 'enable':
        _mode = '#';
        _emit('$echo$_prompt');
      case 'undo smart':
        _emit('$echo  Interactive function is disabled\r\n$_prompt');
      case 'scroll':
        _emit('$echo$_prompt');
      case 'config':
        _mode = 'config';
        _emit('$echo$_prompt');
      case 'return':
        _mode = '#';
        _emit('$echo$_prompt');
      case 'quit':
        if (_mode.contains('/')) {
          _mode = 'config';
          _emit('$echo$_prompt');
        } else if (_mode == 'config') {
          _mode = '#';
          _emit('$echo$_prompt');
        } else {
          _pending = 'logout';
          _emit('$echo  Are you sure to log out? (y/n)[n]:');
        }
      default:
        final itf = RegExp(r'^interface gpon 0/(\d+)$').firstMatch(line);
        final reset = RegExp(r'^ont reset (\d+) (\d+)$').firstMatch(line);
        final act = RegExp(r'^ont (activate|deactivate|re-register) (\d+) (\d+)$').firstMatch(line);
        // كما ثبت حيّاً ١٨ ديسمبر: هذه تُنفَّذ بلا سؤال.
        final inItf = RegExp(r'^ont (port attribute|modify) ').hasMatch(line);
        final undoMac = RegExp(r'^undo mac-address mac \S+ vlan \d+$').hasMatch(line);
        if (line == 'save' && (_mode == '#' || _mode == 'config')) {
          done.add('save');
          _emit('$echo$_prompt');
          final steps = switch (saveMode) {
            'busy' => ['  Failure: System is busy, please save later'],
            'slowData' => [
                '  It will take several minutes to save configuration file, please wait...',
                '  Configuration file had been saved successfully',
                '  The data is being saved, please wait a moment...',
              ],
            _ => [
                '  It will take several minutes to save configuration file, please wait...',
                '  Configuration file had been saved successfully',
                '  The data is being saved, please wait a moment...',
                '  The data of control board is saved completely',
              ],
          };
          for (var i = 0; i < steps.length; i++) {
            Future<void>.delayed(Duration(milliseconds: 30 * (i + 1)), () => _emit('\r\n${steps[i]}\r\n$_prompt'));
          }
          return;
        }
        if (line == 'display snmp-agent community write' && _mode == '#') {
          _emit('$echo  ------------------------------------------\r\n  Community name : $writeCommunity\r\n'
              '  Access type: write\r\n  View name: iso-view\r\n  ------------------------------------------\r\n'
              '  Total communities is 1\r\n$_prompt');
          return;
        }
        if (inItf && _mode.contains('/')) {
          done.add('$_mode $line');
          _emit('$echo$_prompt');
          return;
        }
        if (undoMac && _mode == 'config') {
          done.add('config $line');
          _emit('$echo$_prompt');
          return;
        }
        if (itf != null && _mode == 'config') {
          if (boards.contains(int.parse(itf.group(1)!))) {
            _mode = '0/${itf.group(1)}';
            _emit('$echo$_prompt');
          } else {
            _emit('$echo  Failure: The board does not exist\r\n$_prompt');
          }
        } else if (reset != null && _mode.contains('/')) {
          if (askOnReset) {
            _pending = line;
            _emit('$echo  Are you sure to reset the ONT(s)? (y/n)[n]:');
          } else {
            done.add('reset $_mode ${reset.group(1)} ${reset.group(2)}');
            _emit('$echo$_prompt');
          }
        } else if (act != null && _mode.contains('/')) {
          done.add('${act.group(1)} $_mode ${act.group(2)} ${act.group(3)}');
          _emit('$echo$_prompt');
        } else {
          _emit('$echo                    ^\r\n  % Unknown command, the error locates at \'^\'\r\n$_prompt');
        }
    }
  }

  @override
  Future<void> close() async {
    closed = true;
    if (!_out.isClosed) await _out.close();
  }
}

void main() {
  late _FakeOlt dev;
  const t = HuaweiCliTarget(host: '10.0.0.1', user: 'u', pass: 'p');

  setUp(() {
    dev = _FakeOlt();
    HuaweiCli.debugConnect = ({required host, required port, required user, required pass, required timeout}) async => dev;
  });
  tearDown(() => HuaweiCli.debugConnect = null);

  test('إعادة تشغيل ONT: الأوامر بترتيبها، والسؤال يُجاب y، والجلسة تُغلق بـquit + y', () async {
    await HuaweiOntCommand.reboot(t, slot: 0, port: 1, ontId: 5);
    expect(dev.written, [
      'enable',
      'undo smart',
      'scroll',
      'config',
      'interface gpon 0/0',
      'ont reset 1 5',
      'y',
      'quit',
      'return',
      'quit',
      'y',
    ]);
    expect(dev.done, ['reset 0/0 1 5']);
    expect(dev.closed, isTrue);
  });

  test('تعطيل وتشغيل: الأمر نفسه بلا سؤال', () async {
    await HuaweiOntCommand.deactivate(t, slot: 1, port: 3, ontId: 7);
    expect(dev.done, ['deactivate 0/1 3 7']);
    expect(dev.written, contains('ont deactivate 3 7'));
    dev = _FakeOlt();
    await HuaweiOntCommand.activate(t, slot: 1, port: 3, ontId: 7);
    expect(dev.done, ['activate 0/1 3 7']);
  });

  test('خطأ الجهاز («Failure: …») يصل للمستدعي، والجلسة تُغلق رغم ذلك', () async {
    await expectLater(HuaweiOntCommand.reboot(t, slot: 5, port: 1, ontId: 5),
        throwsA(isA<HuaweiCliException>().having((e) => e.message, 'm', contains('board does not exist'))));
    expect(dev.closed, isTrue);
    expect(dev.written, isNot(contains('ont reset 1 5')), reason: 'لا أمر بعد فشل دخول واجهة المنفذ');
  });

  test('سؤالٌ لا يطابق الأمر يُجاب n ويُرمى خطأ', () async {
    final cli = await HuaweiCli.open(host: 'x', user: 'u', pass: 'p');
    await cli.run('config');
    await cli.run('interface gpon 0/0');
    await expectLater(cli.run('ont reset 1 5', confirm: RegExp('deactivate')), throwsA(isA<HuaweiCliException>()));
    expect(dev.written.last, 'n');
    expect(dev.done, isEmpty);
    await cli.close();
  });

  test('منفذ الراوتر: إطفاء ثمّ تشغيل في واجهة المنفذ نفسها', () async {
    await HuaweiOntCommand.lanPort(t, slot: 0, port: 1, ontId: 3, eth: 2, on: false);
    expect(dev.done, ['0/0 ont port attribute 1 3 eth 2 operational-state off']);
    expect(dev.closed, isTrue);
    dev = _FakeOlt();
    await HuaweiOntCommand.lanPort(t, slot: 1, port: 7, ontId: 12, eth: 4, on: true);
    expect(dev.done, ['0/1 ont port attribute 7 12 eth 4 operational-state on']);
    await expectLater(
        HuaweiOntCommand.lanPort(t, slot: 0, port: 1, ontId: 3, eth: 0, on: true), throwsA(isA<HuaweiCliException>()));
  });

  test('مسح الماك: في الإعداد (لا واجهة منفذ) بصيغة الجهاز وVLAN', () async {
    await HuaweiOntCommand.clearMac(t, mac: 'E4:FA:C4:00:00:01', vlan: 1);
    expect(dev.done, ['config undo mac-address mac e4fa-c400-0001 vlan 1']);
    expect(dev.written, isNot(contains(startsWith('interface'))));
    expect(HuaweiOntCommand.normalizeMac('e4fa-c400-0001'), 'e4fa-c400-0001');
    expect(HuaweiOntCommand.normalizeMac('nope'), isNull);
    await expectLater(HuaweiOntCommand.clearMac(t, mac: 'x', vlan: 1), throwsA(isA<HuaweiCliException>()));
    await expectLater(
        HuaweiOntCommand.clearMac(t, mac: 'e4fa-c400-0001', vlan: 4095), throwsA(isA<HuaweiCliException>()));
  });

  test('أمرٌ طويلٌ يلفّ صداه عند العمود ٨٠: يُنجَز بلا «لم يردّ» (الإضافة الحيّة تمّت وقيل فشلت)', () async {
    await HuaweiOntCommand.renameCli(t, slot: 0, port: 1, ontId: 3, desc: 'Ali Hassan Mohammed Abdullah Kadhim B2-1');
    expect(dev.done, ['0/0 ont modify 1 3 desc "Ali Hassan Mohammed Abdullah Kadhim B2-1"']);
    const cmd = 'ont add 0 0 sn-auth 48575443FFFFFF02 omci ont-lineprofile-id 100 ont-srvprofile-id 100';
    for (final echo in [
      'ont add 0 0 sn-auth 48575443FFFFFF02 omci ont-linepr ofile-id 100 ont-srvprofile-id 100\n  Number',
      'ont add 0 0 sn-auth 48575443FFFFFF02 omci ont-linepr\nofile-id 100 ont-srvprofile-id 100\n  Number',
      'ont add 0 0 sn-auth 48575443FFFFFF02 omci ont-linepr \x08ofile-id 100 ont-srvprofile-id 100\n  Number',
    ]) {
      final end = HuaweiCli.echoEnd(echo, cmd);
      expect(end, greaterThan(0), reason: echo);
      expect(echo.substring(end).trim(), 'Number');
    }
    expect(HuaweiCli.echoEnd('something else', cmd), -1);
  });

  test('الحفظ: الأمر يرجع فوراً ثمّ ننتظر «saved successfully» للإعداد و«saved completely» للبيانات', () async {
    expect(await HuaweiOltSave.save(t), HuaweiSaveResult.saved);
    expect(dev.done, ['save']);
    expect(dev.closed, isTrue);
  });

  test('الحفظ: «مشغول» خطأٌ واضح، والبيانات البطيئة ⇒ الإعداد محفوظ وهي تكمل في البدالة', () async {
    dev.saveMode = 'busy';
    await expectLater(
        HuaweiOltSave.save(t), throwsA(isA<HuaweiCliException>().having((e) => e.message, 'm', contains('busy'))));
    dev = _FakeOlt()..saveMode = 'slowData';
    expect(await HuaweiOltSave.save(t, dataTimeout: const Duration(milliseconds: 400)), HuaweiSaveResult.configSaved);
  });

  test('إعادة التسجيل: الأمر الكامل في واجهة المنفذ', () async {
    await HuaweiOntCommand.reRegister(t, slot: 0, port: 1, ontId: 3);
    expect(dev.done, ['re-register 0/0 1 3']);
    expect(dev.written, contains('ont re-register 1 3'));
  });

  test('الاسم من سطر الأوامر: إنجليزيٌّ بين علامتي تنصيص، والعربيّ والتنصيص يُرفضان قبل الاتّصال', () async {
    await HuaweiOntCommand.renameCli(t, slot: 0, port: 1, ontId: 3, desc: 'Ali Hassan B2-1');
    expect(dev.done, ['0/0 ont modify 1 3 desc "Ali Hassan B2-1"']);
    for (final bad in ['علي', 'a"b', '']) {
      await expectLater(
          HuaweiOntCommand.renameCli(t, slot: 0, port: 1, ontId: 3, desc: bad), throwsA(isA<HuaweiCliException>()));
    }
  });

  test('القائمة البيضاء: لا save ولا delete ولا undo ولا نصٌّ حرّ', () async {
    for (final bad in [
      'save configuration',
      'save data',
      // الحذف برقمٍ واحد مسموحٌ منذ إدارة الـONT (بكلمة المالك ١٨ ديسمبر) — والجماعيّ لا أبداً.
      'ont delete 1 all',
      'undo service-port all',
      'ont add 1 sn-auth 48575443A18D189A',
      'reboot',
      'ont reset 1 5; save',
      'interface gpon 0/0 ; display',
      'ont modify 1 5 desc x',
      'ont modify 1 5 desc "علي"',
      'ont modify 1 5 desc "a"b"',
      'ont modify 1 5 sn HWTC-A18D189A',
      'ont port attribute 1 3 eth 2 operational-state maybe',
      'ont port attribute 1 3 eth 2 speed 100',
      'undo mac-address mac e4fa-c400-0001',
      'undo mac-address mac E4FA-C400-0001 vlan 1',
      'undo mac-address static',
      'ont re-register 1 all',
    ]) {
      expect(HuaweiCli.allowed(bad), isFalse, reason: bad);
    }
    for (final ok in [
      'enable',
      'config',
      'interface gpon 0/1',
      'ont reset 7 127',
      'ont deactivate 0 0',
      'display board 0',
      'ont re-register 1 3',
      'ont port attribute 1 3 eth 2 operational-state off',
      'undo mac-address mac e4fa-c400-0001 vlan 1',
      'ont modify 1 3 desc "Ali B2-1"',
      'ont delete 1 5',
      'undo service-port 3',
      'ont modify 1 5 sn 48575443A18D189A',
      'save',
    ]) {
      expect(HuaweiCli.allowed(ok), isTrue, reason: ok);
    }
    final cli = await HuaweiCli.open(host: 'x', user: 'u', pass: 'p');
    await expectLater(cli.run('save configuration'), throwsA(isA<HuaweiCliException>()));
    expect(dev.written, isNot(contains('save configuration')));
    await cli.close();
  });

  test('أرقامٌ خارج المدى تُرفض قبل أيّ اتّصال', () async {
    var connected = false;
    HuaweiCli.debugConnect = ({required host, required port, required user, required pass, required timeout}) async {
      connected = true;
      return dev;
    };
    await expectLater(HuaweiOntCommand.reboot(t, slot: 0, port: 1, ontId: 999), throwsA(isA<HuaweiCliException>()));
    expect(connected, isFalse);
  });

  test('بيانات الدخول من سجلّ الجهاز: cli_user/cli_pass/cli_port، وغيابها ⇒ null', () {
    expect(HuaweiCliTarget.fromCredentials('h', {'community': 'c'}), isNull);
    final x = HuaweiCliTarget.fromCredentials('h', {'cli_user': 'root', 'cli_pass': 'p', 'cli_port': '2222'})!;
    expect((x.user, x.port), ('root', 2222));
    expect(HuaweiCliTarget.fromCredentials('h', {'cli_user': 'root', 'cli_pass': 'p'})!.port, 22);
  });

  test('errorOf: سطر الخطأ وحده', () {
    expect(HuaweiCli.errorOf('  % Parameter error, the error locates at \'^\''), startsWith('% Parameter error'));
    expect(HuaweiCli.errorOf('  Failure: The ONT does not exist'), 'Failure: The ONT does not exist');
    expect(HuaweiCli.errorOf('  Interactive function is disabled'), isNull);
    // سطرٌ ملتفّ من شرح إنذار (مزاحٌ ١٦) يبدأ بـ«Error» ليس خطأً — وإلّا فشلت قراءة الإنذارات كلّها.
    expect(HuaweiCli.errorOf('  CAUSE       : (1) The line has\n                Error frames on the PON port'), isNull);
  });
}

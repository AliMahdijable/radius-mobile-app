import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_caps.dart';
import 'package:rad_mysvcs/api/device_changes_api.dart';
import 'package:rad_mysvcs/api/mikrotik_backup.dart';
import 'package:rad_mysvcs/api/mikrotik_radio_edit.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/radio_edit.dart';
import 'package:rad_mysvcs/screens/network_devices/router_backup/router_backup_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'sim_el/sim_harness.dart';
import 'support/fake_routeros.dart';

/// «نسخة احتياطيّة على الراوتر» (٢٦ ديسمبر — السطر ٨ من جدول تعديل الأجهزة): المحرّك الحقيقيّ أمام راوترٍ وهميّ **بحالٍ تتغيّر**
/// (ملفّاتٌ تُنشأ وتُحذف) عبر الـAPI الثنائيّ وعبر طرفيّة SSH، ثمّ الشاشة بسجلّها. ما يُثبَت: الكتابة أمران وحدهما، النسخة تُتحقَّق
/// بقراءتها، نسخ المالك لا تُمسّ، والسجلّ يُفتح قبل لمس الجهاز.
class RosFiles {
  RosFiles(this.ros) {
    ros.onCommand = _on;
  }

  final FakeRouterOs ros;
  final files = <Map<String, String>>[
    {'.id': '*A1', 'name': 'owner-before-upgrade.backup', 'type': 'backup', 'size': '204800', 'creation-time': 'nov/02/2026 11:20:05'},
    {'.id': '*A2', 'name': 'ms-20261224-2210.backup', 'type': 'backup', 'size': '198400', 'creation-time': 'dec/24/2026 22:10:31'},
    {'.id': '*A3', 'name': 'hotspot/login.html', 'type': '.html file', 'size': '3120', 'creation-time': 'jan/02/1970 03:00:11'},
    {'.id': '*A4', 'name': 'ms-20261225-0105.backup', 'type': 'backup', 'size': '199100', 'creation-time': 'dec/25/2026 01:05:02'},
  ];
  int free = 91 * 1024 * 1024;
  bool flash = false;
  bool canWrite = true;
  String? refuse;

  /// الراوتر يقول «تمّ» ولا يظهر ملفّ · ينقطع بعد أن ينشئ · يتجاهل فلتر النوع · الحذف يقول «تمّ» والملفّ باقٍ.
  bool saveMakesNothing = false;
  bool dropOnSave = false;
  bool ignoresFilter = false;
  bool removeKeeps = false;
  int _next = 0xB0;
  final writes = <List<String>>[];

  List<List<String>> _rows(Iterable<Map<String, String>> rows) => [
        for (final r in rows) ['!re', for (final e in r.entries) '=${e.key}=${e.value}'],
        ['!done'],
      ];

  List<List<String>> _trap(String msg) => [
        ['!trap', '=message=$msg'],
        ['!done'],
      ];

  FutureOr<List<List<String>>?> _on(String cmd, Map<String, String> p, List<String> sentence) {
    switch (cmd) {
      case '/system/resource/print':
        return _rows([
          {'free-hdd-space': '$free', 'version': '6.49.19 (long-term)'},
        ]);
      case '/file/print':
        final type = sentence.where((w) => w.startsWith('?type=')).map((w) => w.substring(6)).firstOrNull;
        final name = sentence.where((w) => w.startsWith('?name=')).map((w) => w.substring(6)).firstOrNull;
        if (name != null) {
          return _rows([
            if (flash && name == 'flash') {'.id': '*1', 'name': 'flash', 'type': 'disk'},
          ]);
        }
        return _rows(ignoresFilter || type == null ? files : files.where((f) => f['type'] == type));
      case MikrotikBackup.cmdSave:
        writes.add(sentence);
        if (!canWrite) return _trap('not enough permissions (9)');
        if (refuse != null) return _trap(refuse!);
        if (!saveMakesNothing) {
          files.add({'.id': '*${(_next++).toRadixString(16).toUpperCase()}', 'name': '${p['name']}.backup', 'type': 'backup', 'size': '201700', 'creation-time': 'dec/26/2026 03:00:12'});
        }
        if (dropOnSave) {
          ros.closeAfter = true;
          return const [];
        }
        return [
          ['!done'],
        ];
      case MikrotikBackup.cmdRemove:
        writes.add(sentence);
        if (!canWrite) return _trap('not enough permissions (9)');
        final at = files.indexWhere((f) => f['.id'] == p['.id']);
        if (at < 0) return _trap('no such item');
        if (!removeKeeps) files.removeAt(at);
        return [
          ['!done'],
        ];
    }
    return null;
  }
}

/// طرفيّة SSH وهميّة: السكربتات **بحروفها** وحدها، ومخرجها بصيغة الطرفيّة (`\r\n`).
class ConsoleFiles {
  final files = <Map<String, String>>[
    {'.id': '*A2', 'name': 'ms-20261224-2210.backup', 'size': '198400', 'creation-time': 'dec/24/2026 22:10:31'},
    {'.id': '*A1', 'name': 'owner.backup', 'size': '204800', 'creation-time': 'nov/02/2026 11:20:05'},
  ];
  int free = 40 * 1024 * 1024;
  bool flash = true;
  bool cut = false;
  bool mute = false;
  String? refuse;
  final sent = <String>[];

  Future<String> run(String script) async {
    sent.add(script);
    if (script == MikrotikBackup.sshReadScript) {
      final b = StringBuffer('START|kind=res|free=$free|version=7.16.2 (stable)\r\n');
      for (final f in files) {
        b.write('START|kind=file|.id=${f['.id']}|size=${f['size']}|creation-time=${f['creation-time']}|name=${f['name']}\r\n');
      }
      b.write('START|kind=flash|n=${flash ? 1 : 0}\r\n');
      if (!cut) b.write('END|backup\r\n');
      return b.toString();
    }
    final save = RegExp(r'^/system backup save name="((?:flash/)?ms-\d{8}-\d{4}(?:-\d{2})?)"; :put "START\|ok=1"$').firstMatch(script);
    if (save != null) {
      if (refuse != null) return '$refuse\r\n';
      files.add({'.id': '*B1', 'name': '${save.group(1)}.backup', 'size': '201700', 'creation-time': 'dec/26/2026 03:00:12'});
      return mute ? '' : 'Saving system configuration\r\nConfiguration backup saved\r\nSTART|ok=1\r\n';
    }
    final rm = RegExp(r'^/file remove \[find where name="((?:flash/)?ms-\d{8}-\d{4}(?:-\d{2})?\.backup)"\]; :put "START\|ok=1"$').firstMatch(script);
    if (rm != null) {
      if (refuse != null) return '$refuse\r\n';
      files.removeWhere((f) => f['name'] == rm.group(1));
      return 'START|ok=1\r\n';
    }
    throw StateError('سكربتٌ لم يُتَّفق عليه: $script');
  }
}

/// جلسة الشاشة الوهميّة: حالٌ تتغيّر وأعطالٌ تُحقن.
class _Session implements RouterBackupSession {
  var files = <RosBackupFile>[
    const RosBackupFile(id: '*A4', name: 'ms-20261225-0105.backup', sizeBytes: 199100, created: 'dec/25/2026 01:05:02'),
    const RosBackupFile(id: '*A2', name: 'ms-20261224-2210.backup', sizeBytes: 198400, created: 'dec/24/2026 22:10:31'),
    const RosBackupFile(id: '*A1', name: 'owner-before-upgrade.backup', sizeBytes: 204800, created: 'nov/02/2026 11:20:05'),
  ];
  int? free = 91 * 1024 * 1024;
  Object? readFails;
  Object? nameFails;
  Object? createFails;
  Object? removeFails;
  final log = <String>[];
  int closed = 0;

  @override
  Future<RosBackupState> read() async {
    log.add('read');
    if (readFails != null) throw readFails!;
    return RosBackupState(files: List.of(files), freeBytes: free, version: '6.49.19');
  }

  @override
  Future<String> nextName() async {
    log.add('name');
    if (nameFails != null) throw nameFails!;
    return 'ms-20261226-0300.backup';
  }

  @override
  Future<RosBackupFile> create(String name) async {
    log.add('create $name');
    if (createFails != null) throw createFails!;
    final f = RosBackupFile(id: '*B0', name: name, sizeBytes: 201700, created: 'dec/26/2026 03:00:12');
    files = [f, ...files];
    return f;
  }

  @override
  Future<void> remove(RosBackupFile f) async {
    log.add('remove ${f.name}');
    if (removeFails != null) throw removeFails!;
    files = files.where((x) => x.name != f.name).toList();
  }

  @override
  Future<void> close() async => closed++;
}

String _plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069\u2060]'), '');

NetworkDevice _dev({String brand = 'mikrotik', String protocol = 'api', bool creds = true, String type = 'router'}) => NetworkDevice(
      id: 1514,
      adminId: '2',
      name: 'الراوتر الرئيسيّ',
      type: type,
      brand: brand,
      ip: '10.200.187.1',
      port: 8728,
      protocol: protocol,
      lastStatus: 'online',
      hasCredentials: creds,
      createdAt: DateTime.utc(2026, 9, 1),
    );

void main() {
  Matcher fails(String part, {String? code}) => throwsA(isA<RadioEditException>()
      .having((e) => e.message, 'message', contains(part))
      .having((e) => e.code, 'code', code ?? anything));

  group('المحرّك عبر الـAPI', () {
    late FakeRouterOs ros;
    late RosFiles dev;
    final t0 = DateTime(2026, 12, 26, 3, 0, 12);

    setUp(() async {
      ros = FakeRouterOs();
      await ros.start();
      dev = RosFiles(ros);
      MikrotikBackup.clock = () => t0;
      MikrotikRadioEdit.sshConnect = ({required ip, required port, required user, required pass, required timeout, required onFail}) async {
        onFail(false, false);
        return null;
      };
    });
    tearDown(() async {
      MikrotikBackup.resetForTest();
      MikrotikRadioEdit.resetForTest();
      await ros.stop();
    });

    Future<MikrotikBackup> open({Duration timeout = const Duration(seconds: 8)}) =>
        MikrotikBackup.open(ip: '127.0.0.1', protocol: 'api', apiPort: ros.port, creds: {'user': 'admin', 'pass': 'mt-pass'}, timeout: timeout);
    List<String> cmds() => [for (final s in ros.sentences) s.first];

    test('القراءة: النسخ وحدها (نسخ التطبيق الأحدث أوّلاً ثمّ غيرها)، والمساحة والإصدار — ولا كتابة', () async {
      final b = await open();
      final st = await b.read();
      expect(b.via, 'API');
      expect([for (final f in st.files) f.name], ['ms-20261225-0105.backup', 'ms-20261224-2210.backup', 'owner-before-upgrade.backup']);
      expect([for (final f in st.files) f.ours], [true, true, false]);
      expect([st.files.first.id, st.files.first.sizeBytes, st.files.first.created], ['*A4', 199100, 'dec/25/2026 01:05:02']);
      expect([st.freeBytes, st.flashDir, st.version], [91 * 1024 * 1024, false, '6.49.19 (long-term)']);
      expect(dev.writes, isEmpty);
      expect(cmds().where(MikrotikBackup.writeCommands.contains), isEmpty);
      await b.close();
    });

    test('راوترٌ يتجاهل فلتر النوع: ملفّاته الأخرى لا تُعرض نسخاً', () async {
      dev.ignoresFilter = true;
      final b = await open();
      expect([for (final f in (await b.read()).files) f.name], ['ms-20261225-0105.backup', 'ms-20261224-2210.backup', 'owner-before-upgrade.backup']);
      await b.close();
    });

    test('الاسم من ساعة الهاتف؛ الدقيقة مأخوذة ⇒ بثوانيه؛ ومع مجلّد flash داخله', () async {
      final b = await open();
      expect(await b.nextName(), 'ms-20261226-0300.backup');
      dev.files.add({'.id': '*C1', 'name': 'ms-20261226-0300.backup', 'type': 'backup', 'size': '1'});
      expect(await b.nextName(), 'ms-20261226-0300-12.backup');
      dev.files.add({'.id': '*C2', 'name': 'ms-20261226-0300-12.backup', 'type': 'backup', 'size': '1'});
      await expectLater(b.nextName(), fails('للتوّ', code: 'refused'));
      dev.flash = true;
      MikrotikBackup.clock = () => DateTime(2026, 12, 26, 3, 1, 0);
      expect(await b.nextName(), 'flash/ms-20261226-0301.backup');
      expect(dev.writes, isEmpty, reason: 'تسمية النسخة قراءةٌ وحدها');
      await b.close();
    });

    test('مساحةٌ لا تكفي ⇒ يُرفض قبل أيّ أمر؛ ومساحةٌ لم تُقرأ لا تمنع', () async {
      dev.free = MikrotikBackup.minFreeBytes - 1;
      final b = await open();
      await expectLater(b.nextName(), fails('المساحة', code: 'refused'));
      expect(dev.writes, isEmpty);
      await b.close();
    });

    test('🚨 الإنشاء: أمرٌ واحد بالاسم بلا لاحقته، ثمّ تُقرأ الملفّات — والنسخة كما ظهرت على الراوتر', () async {
      final b = await open();
      final name = await b.nextName();
      final f = await b.create(name);
      expect(dev.writes, [
        ['/system/backup/save', '=name=ms-20261226-0300'],
      ]);
      expect([f.name, f.sizeBytes, f.ours, f.created], ['ms-20261226-0300.backup', 201700, true, 'dec/26/2026 03:00:12']);
      // بعد الأمر: قراءةٌ تتحقّق
      final after = cmds().sublist(cmds().lastIndexOf('/system/backup/save') + 1);
      expect(after, contains('/file/print'));
      expect((await b.read()).files.first.name, 'ms-20261226-0300.backup');
      await b.close();
    });

    test('الراوتر قال «تمّ» ولم يُظهر النسخة ⇒ لا تُعدّ منشأة', () async {
      dev.saveMakesNothing = true;
      final b = await open();
      await expectLater(b.create('ms-20261226-0300.backup'), fails('لم يُظهر', code: 'unsupported'));
      await b.close();
    });

    test('حساب قراءةٍ فقط ⇒ يُقال؛ ورفضٌ آخر بنصّ الراوتر', () async {
      dev.canWrite = false;
      final b = await open();
      await expectLater(b.create('ms-20261226-0300.backup'), fails('للقراءة فقط', code: 'perm'));
      dev
        ..canWrite = true
        ..refuse = 'failure: not enough disk space';
      await expectLater(b.create('ms-20261226-0300.backup'), fails('not enough disk space', code: 'refused'));
      expect(dev.files.any((f) => f['name'] == 'ms-20261226-0300.backup'), isFalse);
      await b.close();
    });

    test('انقطع الاتّصال أثناء الإنشاء ⇒ مآلٌ مجهول لا «فشل» (والنسخة قد تكون أُنشئت)', () async {
      dev.dropOnSave = true;
      final b = await open(timeout: const Duration(seconds: 2));
      await expectLater(b.create('ms-20261226-0300.backup'), fails('انقطع', code: 'net'));
      expect(dev.files.any((f) => f['name'] == 'ms-20261226-0300.backup'), isTrue);
      await b.close();
    });

    test('اسمٌ ليس من أسماء التطبيق لا يُرسل', () async {
      final b = await open();
      await expectLater(b.create('router.backup'), fails('غير صالح'));
      await expectLater(b.create('ms-20261226-0300'), fails('غير صالح'));
      expect(dev.writes, isEmpty);
      await b.close();
    });

    test('🚨 الحذف: نسخة التطبيق بمعرّفها ثمّ تحقّق — ونسخة المالك تُرفض بلا أيّ أمر', () async {
      final b = await open();
      final st = await b.read();
      await b.remove(st.files.firstWhere((f) => f.name == 'ms-20261224-2210.backup'));
      expect(dev.writes, [
        ['/file/remove', '=.id=*A2'],
      ]);
      expect(dev.files.any((f) => f['name'] == 'ms-20261224-2210.backup'), isFalse);
      await expectLater(b.remove(st.files.firstWhere((f) => !f.ours)), fails('لم ينشئها التطبيق', code: 'refused'));
      expect(dev.writes.length, 1);
      expect(dev.files.any((f) => f['name'] == 'owner-before-upgrade.backup'), isTrue);
      await b.close();
    });

    test('الحذف قال «تمّ» والملفّ باقٍ ⇒ يُقال؛ ومعرّفٌ لم يُقرأ لا يُرسل', () async {
      dev.removeKeeps = true;
      final b = await open();
      final st = await b.read();
      await expectLater(b.remove(st.files.first), fails('ما زالت', code: 'unsupported'));
      await expectLater(b.remove(const RosBackupFile(id: '', name: 'ms-20261225-0105.backup')), fails('معرّف'));
      await b.close();
    });

    test('⛔ كلّ ما يُكتب أمران وحدهما', () {
      expect(MikrotikBackup.writeCommands, ['/system/backup/save', '/file/remove']);
      final src = File('lib/api/mikrotik_backup.dart').readAsStringSync();
      // لا استرجاع ولا تصدير ولا رفعٌ من هنا
      for (final banned in ['/system/backup/load', '/export', '/system/reset', '/tool/fetch', '/file/set']) {
        expect(src.contains(banned), isFalse, reason: banned);
      }
    });
  });

  group('المحرّك عبر SSH', () {
    late ConsoleFiles con;
    var unreachable = false;

    setUp(() {
      con = ConsoleFiles();
      unreachable = false;
      MikrotikBackup.clock = () => DateTime(2026, 12, 26, 3, 0, 12);
      MikrotikRadioEdit.sshConnect = ({required ip, required port, required user, required pass, required timeout, required onFail}) async {
        if (unreachable) {
          onFail(false, false);
          return null;
        }
        return (run: con.run, close: () async {});
      };
    });
    tearDown(() {
      MikrotikBackup.resetForTest();
      MikrotikRadioEdit.resetForTest();
    });

    Future<MikrotikBackup> open() => MikrotikBackup.open(ip: '127.0.0.1', protocol: 'ssh', apiPort: 22, creds: {'user': 'admin', 'pass': 'x'});

    test('القراءة بسكربتها حرفاً: الملفّات والمساحة والإصدار ومجلّد flash', () async {
      final b = await open();
      final st = await b.read();
      expect(b.via, 'SSH');
      expect(con.sent, [MikrotikBackup.sshReadScript]);
      expect([for (final f in st.files) '${f.name}|${f.id}|${f.sizeBytes}|${f.ours}'], ['ms-20261224-2210.backup|*A2|198400|true', 'owner.backup|*A1|204800|false']);
      expect([st.freeBytes, st.flashDir, st.version], [40 * 1024 * 1024, true, '7.16.2 (stable)']);
      await b.close();
    });

    test('الإنشاء داخل flash بسكربته، وسطرا التقدّم ليسا خطأ', () async {
      final b = await open();
      final name = await b.nextName();
      expect(name, 'flash/ms-20261226-0300.backup');
      final f = await b.create(name);
      expect(con.sent.where((s) => s.startsWith('/system backup save')).single, '/system backup save name="flash/ms-20261226-0300"; :put "START|ok=1"');
      expect(f.name, 'flash/ms-20261226-0300.backup');
      await b.close();
    });

    test('نصّ خطأ الطرفيّة = رفضٌ بنصّه؛ ولا مخرج = مآلٌ مجهول', () async {
      con.refuse = 'failure: not enough permissions (9)';
      final b = await open();
      await expectLater(b.create('flash/ms-20261226-0300.backup'), fails('للقراءة فقط', code: 'perm'));
      con.refuse = 'failure: disk full';
      await expectLater(b.create('flash/ms-20261226-0300.backup'), fails('disk full', code: 'refused'));
      con
        ..refuse = null
        ..mute = true;
      await expectLater(b.create('flash/ms-20261226-0300.backup'), fails('انقطع', code: 'net'));
      await b.close();
    });

    test('الحذف بالاسم (نسخ التطبيق وحدها)، وقراءةٌ بلا سطر النهاية تُرفض', () async {
      final b = await open();
      final st = await b.read();
      await b.remove(st.files.first);
      expect(con.sent.where((s) => s.startsWith('/file remove')).single, '/file remove [find where name="ms-20261224-2210.backup"]; :put "START|ok=1"');
      await expectLater(b.remove(st.files.last), fails('لم ينشئها التطبيق'));
      con.cut = true;
      await expectLater(b.read(), fails('لم يكتمل'));
      await b.close();
    });

    test('السكربتات لا تُبنى لاسمٍ ليس من أسماء التطبيق', () {
      expect(MikrotikBackup.sshSaveScript('router'), isNull);
      expect(MikrotikBackup.sshSaveScript('ms-20261226-0300"; /system reset-configuration; :put "'), isNull);
      expect(MikrotikBackup.sshRemoveScript('owner.backup'), isNull);
      expect(MikrotikBackup.sshRemoveScript('ms-20261226-0300.backup"] ; /file remove [find'), isNull);
      expect(MikrotikBackup.sshSaveScript('ms-20261226-0300-59'), isNotNull);
      for (final n in ['ms-20261226-0300.backup', 'flash/ms-20261226-0300-07.backup']) {
        expect(MikrotikBackup.ourName.hasMatch(n), isTrue, reason: n);
      }
      for (final n in ['ms-2026.backup', 'xms-20261226-0300.backup', 'ms-20261226-0300.backup.txt', 'disk1/ms-20261226-0300.backup', 'MS-20261226-0300.backup']) {
        expect(MikrotikBackup.ourName.hasMatch(n), isFalse, reason: n);
      }
      expect(MikrotikBackup.baseName(DateTime(2026, 1, 2, 3, 4, 5)), 'ms-20260102-0304');
      // التاريخ من الاسم لنسخ التطبيق وحدها
      expect(const RosBackupFile(id: '*1', name: 'ms-20261226-0312.backup', created: 'nov/21/2009 15:26:29').takenAt, DateTime(2026, 12, 26, 3, 12));
      expect(const RosBackupFile(id: '*1', name: 'flash/ms-20261226-0312-21.backup').takenAt, DateTime(2026, 12, 26, 3, 12, 21));
      expect(const RosBackupFile(id: '*1', name: 'owner.backup').takenAt, isNull);
      expect(const RosBackupFile(id: '*1', name: 'ms-20261340-9999.backup').takenAt, isNull, reason: 'اسمٌ بتاريخٍ لا يصحّ');
      expect(MikrotikBackup.baseName(DateTime(2026, 1, 2, 3, 4, 5), flash: true, seconds: true), 'flash/ms-20260102-0304-05');
    });
  });

  group('الشاشة', () {
    late _Session dev;
    late List<String> journal;
    Object? startFails;

    setUpAll(simSetUpAll);

    setUp(() async {
      await simSetUp();
      PermissionsService.debugSet(isEmployee: false);
      dev = _Session();
      journal = [];
      startFails = null;
      RouterBackupScreen.opener = (d) async {
        dev.log.add('open');
        return dev;
      };
      DeviceChangesApi.startCall = (id, body) async {
        if (startFails != null) throw startFails!;
        final l = (body['lines'] as List).single as Map;
        journal.add('start $id ${body['kind']}:${body['engine']} ${l['what']} «${l['from']}»→«${l['to']}» undo=${body['undo_seconds']}');
        dev.log.add('journal');
        return 900 + journal.length;
      };
      DeviceChangesApi.finishCall = (id, body) async => journal.add('finish $id ${body['outcome']}${body['note'] == null ? '' : ' (${body['note']})'}');
    });

    tearDown(() {
      RouterBackupScreen.resetForTest();
      DeviceChangesApi.resetForTest();
      DeviceCaps.resetForTest();
      PermissionsService.debugReset();
    });

    Future<void> open(WidgetTester t, {double width = 390, bool dark = true, double scale = 1}) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpSim(t, SimVariant(width, dark: dark), settle: false, home: (_) => RouterBackupScreen(device: _dev()));
      t.view.physicalSize = Size(width, 2400);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
    }

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 120));
      }
    }

    bool has(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;
    String textOf(WidgetTester t, String key) {
      final w = t.widget(find.byKey(ValueKey(key)));
      if (w is Text) return _plain(w.data!);
      return _plain(t.widget<Text>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text)).first).data!);
    }

    testWidgets('تفتح: المساحة والنسخ — نسخ التطبيق بزرّ حذف، ونسخة المالك بلا زرّ', (t) async {
      await open(t);
      expect(dev.log, ['open', 'read']);
      expect(textOf(t, 'backup-free'), contains('91.0 MB'));
      for (final f in dev.files) {
        expect(has('backup-file-${f.name}'), isTrue, reason: f.name);
      }
      expect(has('backup-del-ms-20261225-0105.backup'), isTrue);
      expect(has('backup-del-ms-20261224-2210.backup'), isTrue);
      expect(has('backup-del-owner-before-upgrade.backup'), isFalse);
      expect(find.textContaining('ليست من التطبيق'), findsOneWidget);
      expect(has('backup-keep-hint'), isFalse);
      // نسخة التطبيق تُؤرَّخ من اسمها (ساعة الهاتف) — ساعة الراوتر قد تكون خاطئةً بسنوات (التجربة الحيّة: 2009)
      String metaOf(String name) => [
            for (final w in t.widgetList<Text>(find.descendant(of: find.byKey(ValueKey('backup-file-$name')), matching: find.byType(Text)))) _plain(w.data ?? ''),
          ].join(' | ');
      expect(metaOf('ms-20261225-0105.backup'), contains('2026-12-25 01:05'));
      expect(metaOf('ms-20261225-0105.backup'), isNot(contains('dec/25/2026')));
      expect(metaOf('owner-before-upgrade.backup'), contains('nov/02/2026 11:20:05'));
      expect(journal, isEmpty);
      expect(t.takeException(), isNull);
    });

    testWidgets('🚨 «أنشئ نسخةً»: الاسم يُقرأ، ثمّ السجلّ، ثمّ الجهاز — والمآل «done» والقائمة تتحدّث', (t) async {
      await open(t);
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('backup-create')));
      await settle(t);
      expect(dev.log, ['name', 'journal', 'create ms-20261226-0300.backup', 'read']);
      expect(journal, ['start 1514 backup:routeros backup «»→«ms-20261226-0300.backup» undo=0', 'finish 901 done']);
      expect(textOf(t, 'backup-done'), 'أُنشئت النسخة ms-20261226-0300.backup على الراوتر.');
      expect(has('backup-file-ms-20261226-0300.backup'), isTrue);
      expect(has('backup-error'), isFalse);
    });

    testWidgets('الخادم رفض (القدرة لم تُفتح / صلاحيّة): لا يُلمس الجهاز والسبب يُعرض', (t) async {
      await open(t);
      dev.log.clear();
      startFails = DeviceChangeRefused('هذه العمليّة لم تُفتح لحسابك بعد — نفّذها من صفحة الجهاز', code: 'DEVICE_CONFIG_CLOSED');
      await t.tap(find.byKey(const ValueKey('backup-create')));
      await settle(t);
      expect(dev.log.where((l) => l.startsWith('create')), isEmpty);
      expect(textOf(t, 'backup-error'), contains('لم تُفتح'));
      expect(journal, isEmpty);
    });

    testWidgets('الراوتر رفض ⇒ السجلّ «failed» بسببه؛ وانقطاع الاتّصال ⇒ «lost» وطريقٌ جديد', (t) async {
      await open(t);
      dev.createFails = RadioEditException('رفض الراوتر إنشاء النسخة: not enough disk space', code: 'refused');
      await t.tap(find.byKey(const ValueKey('backup-create')));
      await settle(t);
      expect(journal.last, 'finish 901 failed (رفض الراوتر إنشاء النسخة: not enough disk space)');
      expect(textOf(t, 'backup-error'), contains('not enough disk space'));
      expect(dev.closed, 0);

      dev.createFails = RadioEditException('انقطع الاتّصال بالراوتر أثناء إنشاء النسخة — حدّث القائمة لترى ما تمّ', code: 'net');
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('backup-create')));
      await settle(t);
      expect(journal.last, matches(RegExp(r'^finish \d+ lost \(انقطع الاتّصال')));
      expect(journal.where((l) => l.startsWith('start')).length, 2);
      expect(dev.closed, 1, reason: 'الطريق المنكسر يُغلق');
      expect(dev.log.sublist(dev.log.indexOf('create ms-20261226-0300.backup') + 1), ['open', 'read'], reason: 'ويُفتح من جديد لقراءة ما تمّ');
    });

    testWidgets('مساحةٌ لا تكفي: تُقال قبل السجلّ وقبل الجهاز', (t) async {
      await open(t);
      dev.nameFails = RadioEditException('المساحة الحرّة على الراوتر لا تكفي لنسخةٍ احتياطيّة — احذف ملفّاتٍ قديمة منه أوّلاً', code: 'refused');
      await t.tap(find.byKey(const ValueKey('backup-create')));
      await settle(t);
      expect(textOf(t, 'backup-error'), contains('المساحة'));
      expect(journal, isEmpty);
      expect(dev.log.where((l) => l.startsWith('create')), isEmpty);
    });

    testWidgets('🚨 الحذف: تأكيدٌ باسم النسخة، ثمّ السجلّ، ثمّ الجهاز — و«إلغاء» لا يفعل شيئاً', (t) async {
      await open(t);
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('backup-del-ms-20261224-2210.backup')));
      await settle(t);
      expect(find.textContaining('ms-20261224-2210.backup'), findsWidgets);
      await t.tap(find.text('إلغاء'));
      await settle(t);
      expect(dev.log, isEmpty);
      expect(journal, isEmpty);

      await t.tap(find.byKey(const ValueKey('backup-del-ms-20261224-2210.backup')));
      await settle(t);
      await t.tap(find.text('احذف'));
      await settle(t);
      expect(dev.log, ['journal', 'remove ms-20261224-2210.backup', 'read']);
      expect(journal, ['start 1514 backup:routeros backup_delete «ms-20261224-2210.backup»→«» undo=0', 'finish 901 done']);
      expect(has('backup-file-ms-20261224-2210.backup'), isFalse);
      expect(textOf(t, 'backup-done'), 'حُذفت النسخة ms-20261224-2210.backup.');
    });

    testWidgets('موظّفٌ بلا «تعديل الأجهزة»: الزرّ مقفلٌ بسببه لا مخفيّ — ولا سجلّ ولا جهاز', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: {'devices.view': true});
      await open(t);
      dev.log.clear();
      expect(has('backup-create'), isTrue);
      await t.tap(find.byKey(const ValueKey('backup-create')));
      await settle(t);
      expect(find.textContaining('تعديل الأجهزة'), findsWidgets);
      await t.tap(find.byKey(const ValueKey('backup-del-ms-20261225-0105.backup')));
      await settle(t);
      expect(dev.log, isEmpty);
      expect(journal, isEmpty);
    });

    testWidgets('تعذّرت القراءة: السبب وزرّ إعادةٍ بطريقٍ جديد', (t) async {
      dev.readFails = RadioEditException('تعذّر الوصول إلى الجهاز عبر الـAPI (8728) وSSH — تأكّد أنّك على شبكته', code: 'net');
      await open(t);
      expect(find.textContaining('تعذّر الوصول'), findsOneWidget);
      expect(dev.closed, 1);
      dev.readFails = null;
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('backup-retry')));
      await settle(t);
      expect(dev.log, ['open', 'read']);
      expect(has('backup-create'), isTrue);
    });

    testWidgets('أكثر من ثلاث نسخٍ للتطبيق: تلميحٌ بحذف القديم؛ ولا نسخ: يُقال', (t) async {
      dev.files = [
        for (var i = 1; i <= 5; i++) RosBackupFile(id: '*$i', name: 'ms-2026122$i-0100.backup', sizeBytes: 200000 + i),
      ];
      await open(t);
      expect(textOf(t, 'backup-keep-hint'), contains('5 نسخ'));
      dev.files = [];
      await t.tap(find.byKey(const ValueKey('backup-refresh')));
      await settle(t);
      expect(has('backup-empty'), isTrue);
      expect(has('backup-keep-hint'), isFalse);
    });

    for (final v in <({double width, bool dark, double scale})>[(width: 320, dark: false, scale: 1.2), (width: 480, dark: true, scale: 1)]) {
      testWidgets('لا فيضان ولا قصّ: ${v.width.toInt()} × خطّ ${v.scale} ${v.dark ? 'داكن' : 'فاتح'}', (t) async {
        dev.files = [
          const RosBackupFile(id: '*1', name: 'flash/ms-20261226-0300-59.backup', sizeBytes: 12345678, created: 'dec/26/2026 03:00:59'),
          const RosBackupFile(id: '*2', name: 'a-very-long-owner-backup-name-before-the-big-upgrade-2026.backup', sizeBytes: 999, created: '2026-12-01 10:00:00'),
          ...dev.files,
        ];
        await open(t, width: v.width, dark: v.dark, scale: v.scale);
        expect(t.takeException(), isNull);
        dev.createFails = RadioEditException('رفض الراوتر إنشاء النسخة: failure: not enough disk space on the device to save the backup file', code: 'refused');
        await t.tap(find.byKey(const ValueKey('backup-create')));
        await settle(t);
        expect(t.takeException(), isNull);
      });
    }
  });

  group('المدخل بصفحة الجهاز', () {
    setUp(DeviceCaps.resetForTest);
    tearDown(DeviceCaps.resetForTest);

    test('يظهر لميكروتك ببيانات دخولٍ وطريق كتابة — حين فتح الخادم القدرة وحدها', () async {
      expect(RouterBackupScreen.supports(_dev()), isTrue);
      expect(RouterBackupScreen.supports(_dev(protocol: 'ssh')), isTrue);
      expect(RouterBackupScreen.supports(_dev(protocol: 'snmp')), isFalse);
      expect(RouterBackupScreen.supports(_dev(creds: false)), isFalse);
      expect(RouterBackupScreen.supports(_dev(brand: 'ubnt')), isFalse);
      // القدرة مغلقةٌ ما لم يفتحها الخادم (لم تُجرَّب على جهازٍ حقيقيّ بعد)
      expect(RouterBackupScreen.available(_dev()), isFalse);
      DeviceCaps.fetch = () async => (enabled: true, caps: ['backup:routeros', 'radio:routeros']);
      await DeviceCaps.ensure();
      expect(RouterBackupScreen.available(_dev()), isTrue);
      expect(RouterBackupScreen.available(_dev(brand: 'ubnt')), isFalse);
      expect(RouterBackupScreen.cap, 'backup:routeros');
      final src = File('lib/screens/network_devices/network_device_details_screen.dart').readAsStringSync();
      expect(src.contains('RouterBackupScreen.available(_d)'), isTrue);
      expect(src.contains('unawaited(DeviceCaps.ensure());'), isTrue);
    });
  });
}

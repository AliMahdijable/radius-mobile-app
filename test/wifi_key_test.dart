import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_caps.dart';
import 'package:rad_mysvcs/api/device_changes_api.dart';
import 'package:rad_mysvcs/api/mikrotik_radio_edit.dart';
import 'package:rad_mysvcs/api/mikrotik_wifi_key.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/radio_edit.dart';
import 'package:rad_mysvcs/screens/network_devices/wifi_key/wifi_key_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'sim_el/sim_harness.dart';
import 'support/fake_routeros.dart';

/// «كلمة سرّ الشبكة» (٢٦ ديسمبر): المحرّك الحقيقيّ (الـAPI الثنائيّ على loopback) أمام راوترٍ وهميّ بملفّات أمانٍ وكلماتٍ **تتغيّر**
/// ومهمّة رجوعٍ تُنفَّذ بسكربتها كما يقرؤه راوترٌ مستقلّ عن كود التطبيق — ثمّ الشاشة بسجلّها. ما يُثبَت: الرجوع يُسلَّح ويُقرأ قبل
/// التغيير، والكلمة (القديمة والجديدة) لا تخرج في نصّ خطأ ولا في السجلّ.
class RosWifi {
  RosWifi(this.ros) {
    ros.onCommand = _on;
  }

  final FakeRouterOs ros;
  final ifaces = <Map<String, String>>[
    {'.id': '*2', 'name': 'wlan1', 'security-profile': 'sec-main', 'disabled': 'false'},
    {'.id': '*5', 'name': 'wlan2', 'security-profile': 'sec-main', 'disabled': 'false'},
    {'.id': '*6', 'name': 'wlan3', 'security-profile': 'default', 'disabled': 'true'},
    {'.id': '*7', 'name': 'wlan4', 'security-profile': 'sec-eap', 'disabled': 'false'},
  ];
  final profiles = <Map<String, String>>[
    {'.id': '*0', 'name': 'default', 'mode': 'none', 'authentication-types': '', 'wpa-pre-shared-key': '', 'wpa2-pre-shared-key': ''},
    {'.id': '*1', 'name': 'sec-main', 'mode': 'dynamic-keys', 'authentication-types': 'wpa2-psk', 'wpa-pre-shared-key': '', 'wpa2-pre-shared-key': 'OldKey-123'},
    {'.id': '*3', 'name': 'sec-mixed', 'mode': 'dynamic-keys', 'authentication-types': 'wpa-psk,wpa2-psk', 'wpa-pre-shared-key': 'Mix-Old-1', 'wpa2-pre-shared-key': 'Mix-Old-2'},
    {'.id': '*4', 'name': 'sec-eap', 'mode': 'dynamic-keys', 'authentication-types': 'wpa2-eap', 'wpa-pre-shared-key': '', 'wpa2-pre-shared-key': ''},
  ];
  final reg = <String>['wlan1', 'wlan1', 'wlan2'];
  Map<String, String>? sched;
  final others = <Map<String, String>>[
    {'.id': '*9', 'name': 'owner-nightly', 'interval': '1d', 'on-event': '/system backup save', 'disabled': 'false', 'run-count': '40'},
  ];
  int clock = 6 * 3600 + 5 * 60;
  bool canWrite = true;

  /// حسابٌ بلا صلاحيّة sensitive: الراوتر لا يعيد له حقلَي الكلمة.
  bool sensitive = true;
  String? refuseSet;
  bool ignoresQueries = false;
  String nextRun = 'ok';
  String? tamperScript;
  String? dropOn;
  bool dropApplies = false;
  final writes = <List<String>>[];

  /// كم مرّةً طُلب حقلا الكلمة.
  int keyReads = 0;

  static String _hms(int s) {
    String two(int n) => n.toString().padLeft(2, '0');
    final x = s % 86400;
    return '${two(x ~/ 3600)}:${two((x % 3600) ~/ 60)}:${two(x % 60)}';
  }

  static int _secs(String hms) {
    final p = hms.split(':').map(int.parse).toList();
    return p[0] * 3600 + p[1] * 60 + p[2];
  }

  Map<String, String> profile(String name) => profiles.firstWhere((p) => p['name'] == name);
  String keyOf(String name) => profile(name)['wpa2-pre-shared-key']!;

  /// المهمّة تعمل: سكربتها يُنفَّذ كما يقرؤه الراوتر — صيغته تُفسَّر هنا باستقلالٍ عن كود التطبيق.
  void fire() {
    final s = sched;
    if (s == null) return;
    final m = RegExp(r'^/interface wireless security-profiles set \[find where name="((?:[^"\\]|\\.)*)"\] (.+); /system scheduler remove \[find where name="([^"]+)"\]$').firstMatch(s['on-event']!);
    if (m == null) throw StateError('سكربتٌ لا يفهمه الراوتر: ${s['on-event']}');
    String un(String x) => x.replaceAllMapped(RegExp(r'\\(.)'), (y) => y.group(1)!);
    final p = profile(un(m.group(1)!));
    for (final kv in RegExp(r'([a-z0-9-]+)="((?:[^"\\]|\\.)*)"').allMatches(m.group(2)!)) {
      p[kv.group(1)!] = un(kv.group(2)!);
    }
    if (m.group(3) == s['name']) sched = null;
  }

  List<List<String>> _rows(Iterable<Map<String, String>> rows) => [
        for (final r in rows) ['!re', for (final e in r.entries) '=${e.key}=${e.value}'],
        ['!done'],
      ];

  List<List<String>> _trap(String msg) => [
        ['!trap', '=message=$msg'],
        ['!done'],
      ];

  FutureOr<List<List<String>>?> _on(String cmd, Map<String, String> p, List<String> sentence) {
    if (dropOn == cmd) {
      dropOn = null;
      if (dropApplies) _apply(cmd, p, sentence);
      ros.closeAfter = true;
      return const [];
    }
    return _apply(cmd, p, sentence);
  }

  List<List<String>>? _apply(String cmd, Map<String, String> p, List<String> sentence) {
    switch (cmd) {
      case '/interface/wireless/print':
        return _rows(ifaces);
      case '/interface/wireless/security-profiles/print':
        final want = (p['.proplist'] ?? '').split(',').toSet();
        final keys = want.where((f) => f.contains('pre-shared-key')).toSet();
        if (keys.isNotEmpty) keyReads++;
        return _rows([
          for (final r in profiles)
            {
              for (final e in r.entries)
                if (want.contains(e.key) && (!e.key.contains('pre-shared-key') || sensitive)) e.key: e.value,
            },
        ]);
      case '/interface/wireless/registration-table/print':
        return _rows([
          for (final i in reg) {'interface': i},
        ]);
      case '/system/clock/print':
        return _rows([
          {'time': _hms(clock)},
        ]);
      case '/system/scheduler/print':
        final want = sentence.where((w) => w.startsWith('?name=')).map((w) => w.substring(6)).firstOrNull;
        final all = [...others, if (sched != null) sched!];
        return _rows(ignoresQueries || want == null ? all : all.where((s) => s['name'] == want));
      case '/system/scheduler/add':
        writes.add(sentence);
        if (!canWrite) return _trap('not enough permissions (9)');
        if (sched != null) return _trap('failure: item with such name already exists');
        final next = nextRun == 'empty' ? '' : _hms(clock + (nextRun == 'soon' ? 5 : _secs(p['interval']!)));
        sched = {
          '.id': '*1F',
          'name': p['name']!,
          'interval': '3m',
          'on-event': tamperScript ?? p['on-event']!,
          'policy': p['policy'] ?? '',
          'disabled': 'false',
          'run-count': '0',
          if (next.isNotEmpty) 'next-run': next,
        };
        return [
          ['!done', '=ret=*1F'],
        ];
      case '/system/scheduler/remove':
        writes.add(sentence);
        if (sched != null && sched!['.id'] == p['.id']) {
          sched = null;
          return [
            ['!done'],
          ];
        }
        final other = others.indexWhere((o) => o['.id'] == p['.id']);
        if (other < 0) return _trap('no such item');
        others.removeAt(other);
        return [
          ['!done'],
        ];
      case '/interface/wireless/security-profiles/set':
        writes.add(sentence);
        if (!canWrite) return _trap('not enough permissions (9)');
        if (refuseSet != null) return _trap(refuseSet!);
        final r = profiles.where((x) => x['.id'] == p['.id']).firstOrNull;
        if (r == null) return _trap('no such item');
        for (final e in p.entries) {
          if (e.key != '.id') r[e.key] = e.value;
        }
        return [
          ['!done'],
        ];
    }
    return null;
  }
}

/// جلسة الشاشة الوهميّة.
class _Wifi implements RouterWifiKeySession {
  var profiles = <RosSecurityProfile>[
    const RosSecurityProfile(id: '*0', name: 'default', mode: 'none', ifaces: ['wlan3'], clients: 0),
    const RosSecurityProfile(id: '*1', name: 'sec-main', mode: 'dynamic-keys', auth: {'wpa2-psk'}, ifaces: ['wlan1', 'wlan2'], clients: 3),
    const RosSecurityProfile(id: '*4', name: 'sec-eap', mode: 'dynamic-keys', auth: {'wpa2-eap'}, ifaces: ['wlan4'], clients: 1),
    const RosSecurityProfile(id: '*8', name: 'unused', mode: 'dynamic-keys', auth: {'wpa2-psk'}),
  ];
  RosWifiKeyPending? pending;
  DateTime Function() now = DateTime.now;
  Object? readFails;
  Object? changeFails;
  Object? confirmFails;
  bool confirmReplyLost = false;
  final log = <String>[];
  final keys = <String>[];
  int closed = 0;

  void fire() => pending = null;

  @override
  Future<RosWifiKeyState> read() async {
    log.add('read');
    if (readFails != null) throw readFails!;
    return RosWifiKeyState(profiles: List.of(profiles), pending: pending);
  }

  @override
  Future<RosWifiKeyPending> change(RosSecurityProfile p, String key) async {
    log.add('change ${p.name}');
    keys.add(key);
    final armed = RosWifiKeyPending(token: '*1F', profile: p.name, deadline: now().add(const Duration(minutes: 3)), undo: const {'wpa2-pre-shared-key': 'OldKey-123'}, newKey: key);
    if (changeFails is WifiKeyLinkLost) {
      pending = armed;
      throw WifiKeyLinkLost(armed);
    }
    if (changeFails != null) throw changeFails!;
    // المتّصلون ينقطعون بالكلمة القديمة
    profiles = [for (final x in profiles) if (x.name == p.name) RosSecurityProfile(id: x.id, name: x.name, mode: x.mode, auth: x.auth, ifaces: x.ifaces, clients: 0) else x];
    return pending = armed;
  }

  @override
  Future<void> confirm(RosWifiKeyPending p) async {
    log.add('confirm');
    if (confirmReplyLost) {
      confirmReplyLost = false;
      pending = null;
      throw RadioEditException('انقطع الاتّصال بالجهاز أثناء التثبيت — يُقرأ ما تمّ عند عودته', code: 'net');
    }
    if (confirmFails != null) throw confirmFails!;
    pending = null;
  }

  @override
  Future<void> revert(RosWifiKeyPending p) async {
    log.add('revert');
    pending = null;
  }

  @override
  Future<void> close() async => closed++;
}

String _plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069\u2060]'), '');

NetworkDevice _dev({String brand = 'mikrotik', String protocol = 'api', bool creds = true}) => NetworkDevice(
      id: 1012,
      adminId: '2',
      name: 'سكتر الشمال',
      type: 'sector',
      brand: brand,
      ip: '10.200.187.5',
      port: 8728,
      protocol: protocol,
      lastStatus: 'online',
      hasCredentials: creds,
      createdAt: DateTime.utc(2026, 9, 1),
    );

void main() {
  const newKey = 'New-Secret-456';
  Matcher fails(String part, {String? code}) => throwsA(isA<RadioEditException>()
      .having((e) => e.message, 'message', contains(part))
      .having((e) => e.code, 'code', code ?? anything)
      // 🚨 لا نصّ خطأ يحمل كلمة سرّ
      .having((e) => e.message.contains(newKey) || e.message.contains('OldKey-123') || e.message.contains('Mix-Old'), 'leaks a key', isFalse));

  group('المحرّك', () {
    late FakeRouterOs ros;
    late RosWifi dev;
    late int sshTries;
    final t0 = DateTime(2026, 12, 26, 6, 0);

    setUp(() async {
      ros = FakeRouterOs();
      await ros.start();
      dev = RosWifi(ros);
      sshTries = 0;
      MikrotikWifiKey.clock = () => t0;
      MikrotikRadioEdit.sshConnect = ({required ip, required port, required user, required pass, required timeout, required onFail}) async {
        sshTries++;
        onFail(false, false);
        return null;
      };
    });
    tearDown(() async {
      MikrotikWifiKey.resetForTest();
      MikrotikRadioEdit.resetForTest();
      await ros.stop();
    });

    Future<MikrotikWifiKey> open({Duration timeout = const Duration(seconds: 8), String protocol = 'api'}) =>
        MikrotikWifiKey.open(ip: '127.0.0.1', protocol: protocol, apiPort: ros.port, creds: {'user': 'admin', 'pass': 'mt-pass'}, timeout: timeout);
    List<String> cmds() => [for (final s in ros.sentences) s.first];

    test('🚨 القراءة: الملفّات بنوعها وواجهاتها ومتّصليها — **بلا أن يُطلب حقل الكلمة أصلاً**، ولا كتابة', () async {
      final s = await open();
      final st = await s.read();
      expect([for (final p in st.profiles) p.name], ['default', 'sec-main', 'sec-mixed', 'sec-eap']);
      final m = st.byName('sec-main')!;
      expect([m.id, m.mode, m.auth, m.ifaces, m.clients, m.usesPsk, m.open], ['*1', 'dynamic-keys', {'wpa2-psk'}, ['wlan1', 'wlan2'], 3, true, false]);
      expect([st.byName('default')!.ifaces, st.byName('default')!.open, st.byName('default')!.usesPsk], [isEmpty, true, false], reason: 'الواجهة المعطَّلة لا تُعدّ');
      expect([st.byName('sec-eap')!.usesPsk, st.byName('sec-eap')!.open, st.byName('sec-mixed')!.ifaces], [false, false, isEmpty]);
      expect(st.pending, isNull);
      expect(dev.keyReads, 0);
      expect(ros.sentences.where((x) => x.join(' ').contains('pre-shared-key')), isEmpty);
      expect(dev.writes, isEmpty);
      await s.close();
    });

    test('🚨 التغيير: الكلمة الحاليّة تُقرأ، الرجوع يُسلَّح ويُقرأ من الراوتر، ثمّ تُكتب الجديدة — والموعد بفرق ساعة الراوتر', () async {
      final s = await open();
      final st = await s.read();
      final before = cmds().length;
      final p = await s.change(st.byName('sec-main')!, newKey);
      final after = cmds().sublist(before);
      final add = after.indexOf('/system/scheduler/add'), set = after.indexOf('/interface/wireless/security-profiles/set');
      expect(add >= 0 && set > add, isTrue, reason: 'التسليح قبل التغيير');
      expect(after.sublist(add + 1, set), contains('/system/scheduler/print'), reason: 'المهمّة تُقرأ من الراوتر بين التسليح والتغيير');
      expect(after.sublist(0, add), containsAll(['/system/scheduler/print', '/interface/wireless/security-profiles/print']));
      expect(dev.keyReads, 1, reason: 'الكلمة تُقرأ مرّةً — قبل التغيير وحده');
      expect(dev.writes, [
        ['/system/scheduler/add', '=name=ms-wifi-undo', '=interval=00:03:00',
          '=on-event=/interface wireless security-profiles set [find where name="sec-main"] wpa2-pre-shared-key="OldKey-123"; /system scheduler remove [find where name="ms-wifi-undo"]',
          '=policy=read,write,sensitive', '=comment=MyServices: wireless key auto-undo'],
        ['/interface/wireless/security-profiles/set', '=.id=*1', '=wpa2-pre-shared-key=$newKey'],
      ]);
      expect(dev.writes.first, MikrotikWifiKey.armWords(MikrotikWifiKey.undoScript('sec-main', {'wpa2-pre-shared-key': 'OldKey-123'})!));
      expect([p.token, p.profile, p.deadline, p.undo, p.newKey], ['*1F', 'sec-main', t0.add(const Duration(minutes: 3)), {'wpa2-pre-shared-key': 'OldKey-123'}, newKey]);
      expect(dev.keyOf('sec-main'), newKey);
      // والحال تُقرأ بالتغيير المعلّق — وما تعيده المهمّة يُعرف من سكربتها
      final now = await s.read();
      expect([now.pending!.token, now.pending!.profile, now.pending!.undo], ['*1F', 'sec-main', {'wpa2-pre-shared-key': 'OldKey-123'}]);
      await s.close();
    });

    test('المهمّة تعمل عند موعدها: الكلمة السابقة تعود والمهمّة تحذف نفسها — بسكربتٍ يفهمه راوترٌ مستقلّ عن كودنا', () async {
      final s = await open();
      await s.change((await s.read()).byName('sec-main')!, newKey);
      dev.fire();
      expect([dev.keyOf('sec-main'), dev.sched], ['OldKey-123', null]);
      expect((await s.read()).pending, isNull);
      expect(dev.others.single['name'], 'owner-nightly');
      await s.close();
    });

    test('WPA + WPA2 معاً: الحقلان يُكتبان، والرجوع يعيد كلّاً بقيمته', () async {
      dev.ifaces.first['security-profile'] = 'sec-mixed';
      final s = await open();
      final p = await s.change((await s.read()).byName('sec-mixed')!, newKey);
      expect(dev.writes.last, ['/interface/wireless/security-profiles/set', '=.id=*3', '=wpa2-pre-shared-key=$newKey', '=wpa-pre-shared-key=$newKey']);
      expect(p.undo, {'wpa2-pre-shared-key': 'Mix-Old-2', 'wpa-pre-shared-key': 'Mix-Old-1'});
      dev.fire();
      expect([dev.profile('sec-mixed')['wpa-pre-shared-key'], dev.profile('sec-mixed')['wpa2-pre-shared-key']], ['Mix-Old-1', 'Mix-Old-2']);
      await s.close();
    });

    test('🚨 حسابٌ لا يقرأ الكلمة الحاليّة (بلا sensitive) ⇒ لا رجوع يُبنى ⇒ لا تغيير ولا أيّ كتابة', () async {
      dev.sensitive = false;
      final s = await open();
      await expectLater(s.change((await s.read()).byName('sec-main')!, newKey), fails('sensitive', code: 'perm'));
      expect(dev.writes, isEmpty);
      expect(dev.keyOf('sec-main'), 'OldKey-123');
      await s.close();
    });

    test('⛔ ما لا يُغيَّر من هنا: شبكةٌ بلا كلمة سرّ أو بتوثيقٍ آخر، كلمةٌ قصيرة أو طويلة أو بحروفٍ أخرى، والكلمة نفسها — بلا أيّ كتابة', () async {
      final s = await open();
      final st = await s.read();
      await expectLater(s.change(st.byName('default')!, newKey), fails('ليست بكلمة سرٍّ مشتركة', code: 'refused'));
      await expectLater(s.change(st.byName('sec-eap')!, newKey), fails('ليست بكلمة سرٍّ مشتركة', code: 'refused'));
      final before = ros.sentences.length;
      await expectLater(s.change(st.byName('sec-main')!, 'short'), fails('ثمانية', code: 'refused'));
      await expectLater(s.change(st.byName('sec-main')!, 'x' * 64), fails('63', code: 'refused'));
      await expectLater(s.change(st.byName('sec-main')!, 'كلمة-سرّ-عربيّة'), fails('لاتينيّة', code: 'refused'));
      expect(ros.sentences.length, before, reason: 'كلمةٌ لا تُقبل لا يُسأل الراوتر عنها');
      await expectLater(s.change(st.byName('sec-main')!, 'OldKey-123'), fails('هي الحاليّة', code: 'refused'));
      expect(dev.writes, isEmpty);
      expect([MikrotikWifiKey.keyError('12345678'), MikrotikWifiKey.keyError('a b c d e f'), MikrotikWifiKey.keyError('x' * 63)], [null, null, null]);
      expect([MikrotikWifiKey.keyError('1234567'), MikrotikWifiKey.keyError('x' * 64)], [isNotNull, isNotNull], reason: 'الحدّان: 8 و63');
      // وضعٌ بلا تشفير ولو بقي فيه نوع توثيقٍ قديم: ليس شبكةً بكلمة
      expect(const RosSecurityProfile(id: '*1', name: 'a', mode: 'none', auth: {'wpa2-psk'}).usesPsk, isFalse);
      await s.close();
    });

    test('🚨 قائمةٌ قديمة: ملفٌّ تغيّر اسمه أو حُذف أو صار بلا تشفير منذ قُرئ ⇒ يُرفض بلا كتابة', () async {
      final s = await open();
      final st = await s.read();
      dev.profile('sec-main')['name'] = 'renamed';
      await expectLater(s.change(st.byName('sec-main')!, newKey), fails('تغيّر ملفّ الأمان', code: 'refused'));
      dev.profile('renamed')['name'] = 'sec-main';
      dev.profile('sec-main')['mode'] = 'none';
      await expectLater(s.change(st.byName('sec-main')!, newKey), fails('ليست بكلمة سرٍّ مشتركة', code: 'refused'));
      dev.profiles.removeWhere((p) => p['.id'] == '*1');
      await expectLater(s.change(st.byName('sec-main')!, newKey), fails('تغيّر ملفّ الأمان', code: 'refused'));
      await expectLater(s.change(const RosSecurityProfile(id: '', name: 'sec-main', mode: 'dynamic-keys', auth: {'wpa2-psk'}), newKey), fails('معرّف'));
      expect(dev.writes, isEmpty);
      await s.close();
    });

    test('🚨 نوع التوثيق يُؤخذ من الجهاز الآن لا من القائمة: صار WPA + WPA2 منذ قُرئت ⇒ الحقلان يُكتبان ويُستعادان', () async {
      final s = await open();
      final st = await s.read();
      dev.profile('sec-main')
        ..['authentication-types'] = 'wpa-psk,wpa2-psk'
        ..['wpa-pre-shared-key'] = 'Old-W1-key';
      final p = await s.change(st.byName('sec-main')!, newKey);
      expect(dev.writes.last, ['/interface/wireless/security-profiles/set', '=.id=*1', '=wpa2-pre-shared-key=$newKey', '=wpa-pre-shared-key=$newKey']);
      expect(p.undo, {'wpa2-pre-shared-key': 'OldKey-123', 'wpa-pre-shared-key': 'Old-W1-key'});
      await s.close();
    });

    test('كلمةٌ حاليّة بحروفٍ لا تدخل سكربت الرجوع بأمان ⇒ لا تغيير', () async {
      dev.profile('sec-main')['wpa2-pre-shared-key'] = 'كلمة قديمة';
      final s = await open();
      await expectLater(s.change((await s.read()).byName('sec-main')!, newKey), fails('لا تدخل سكربت الرجوع', code: 'unsupported'));
      expect(dev.writes, isEmpty);
      await s.close();
    });

    test('الراوتر رفض التسليح أو لم يسلّح كما طُلب ⇒ لا تغيير؛ ورفض الكلمة يُلغي التسليح — ونصّ الراوتر لا يُعرض (قد يحمل الكلمة)', () async {
      dev.canWrite = false;
      final s = await open();
      final st = await s.read();
      await expectLater(s.change(st.byName('sec-main')!, newKey), fails('للقراءة فقط', code: 'perm'));
      dev
        ..canWrite = true
        ..tamperScript = '/system reboot';
      await expectLater(s.change(st.byName('sec-main')!, newKey), fails('لم يسلّح', code: 'unsupported'));
      expect([dev.keyOf('sec-main'), dev.sched], ['OldKey-123', null]);
      dev
        ..tamperScript = null
        ..nextRun = 'soon';
      await expectLater(s.change(st.byName('sec-main')!, newKey), fails('لم يسلّح', code: 'unsupported'));
      dev
        ..nextRun = 'empty'
        ..writes.clear();
      await expectLater(s.change(st.byName('sec-main')!, newKey), fails('لم يسلّح', code: 'unsupported'));
      expect(dev.writes.where((w) => w.first.endsWith('security-profiles/set')), isEmpty);
      dev
        ..nextRun = 'ok'
        ..refuseSet = 'invalid value for argument wpa2-pre-shared-key: $newKey';
      await expectLater(s.change(st.byName('sec-main')!, newKey), fails('رفض الجهاز كلمة السرّ الجديدة', code: 'refused'));
      expect([dev.keyOf('sec-main'), dev.sched], ['OldKey-123', null]);
      await s.close();
    });

    test('تغييرٌ معلّق يمنع تغييراً ثانياً — بلا أمر', () async {
      final s = await open();
      final st = await s.read();
      await s.change(st.byName('sec-main')!, newKey);
      dev.writes.clear();
      await expectLater(s.change(st.byName('sec-main')!, 'Another-Key-789'), fails('لم تُحسم', code: 'refused'));
      expect(dev.writes, isEmpty);
      await s.close();
    });

    test('🚨 كنّا نصله عبر شبكته: انقطع الاتّصال بعد الكتابة ⇒ WifiKeyLinkLost بموعده، والراوتر يعيد السابقة وحده', () async {
      dev
        ..dropOn = '/interface/wireless/security-profiles/set'
        ..dropApplies = true;
      final s = await open(timeout: const Duration(seconds: 2));
      final st = await s.read();
      await expectLater(
          s.change(st.byName('sec-main')!, newKey),
          throwsA(isA<WifiKeyLinkLost>().having((e) => e.pending.profile, 'profile', 'sec-main').having((e) => e.pending.deadline, 'deadline', t0.add(const Duration(minutes: 3)))));
      expect([dev.keyOf('sec-main'), dev.sched != null], [newKey, true]);
      dev.fire();
      expect([dev.keyOf('sec-main'), dev.sched], ['OldKey-123', null]);
      await s.close();
    });

    test('انقطاعٌ قبل التغيير (عند التسليح) ⇒ «الكلمة لم تُغيَّر» — لا WifiKeyLinkLost', () async {
      final s = await open(timeout: const Duration(seconds: 2));
      final st = await s.read();
      dev.dropOn = '/system/scheduler/add';
      await expectLater(s.change(st.byName('sec-main')!, newKey), fails('الكلمة لم تُغيَّر', code: 'net'));
      expect(dev.keyOf('sec-main'), 'OldKey-123');
      await s.close();
    });

    test('«ثبّت»: المهمّة تُحذف وتبقى الجديدة؛ بعد فوات المهلة «انتهت — عادت السابقة»؛ ومهمّةٌ حذفها غيرنا والكلمة هي الجديدة = مثبَّتة', () async {
      final s = await open();
      final p = await s.change((await s.read()).byName('sec-main')!, newKey);
      await s.confirm(p);
      expect([dev.sched, dev.keyOf('sec-main')], [null, newKey]);
      expect(dev.writes.last, ['/system/scheduler/remove', '=.id=*1F']);
      // مهلةٌ سبقت التثبيت
      final p2 = await s.change((await s.read()).byName('sec-main')!, 'Third-Key-000');
      dev.fire();
      await expectLater(s.confirm(p2), fails('عادت كلمة السرّ السابقة', code: 'expired'));
      // حذفها هاتفٌ آخر (ثبّت) والكلمة هي الجديدة
      final p3 = await s.change((await s.read()).byName('sec-main')!, 'Fourth-Key-111');
      dev.sched = null;
      await s.confirm(p3);
      expect(dev.keyOf('sec-main'), 'Fourth-Key-111');
      await s.close();
    });

    test('«ثبّت» أُرسل وانقطع الاتّصال قبل ردّه ⇒ مآلٌ مجهول (net)', () async {
      final s = await open(timeout: const Duration(seconds: 2));
      final p = await s.change((await s.read()).byName('sec-main')!, newKey);
      dev
        ..dropOn = '/system/scheduler/remove'
        ..dropApplies = true;
      await expectLater(s.confirm(p), fails('أثناء التثبيت', code: 'net'));
      expect(dev.sched, isNull);
      await s.close();
    });

    test('«أرجِع السابقة الآن»: تُكتب القديمة ثمّ تُحذف المهمّة — ولتغييرٍ وُجد معلّقاً تُعرف القديمة من سكربت مهمّته', () async {
      final s = await open();
      final p = await s.change((await s.read()).byName('sec-main')!, newKey);
      dev.writes.clear();
      await s.revert(p);
      expect(dev.writes, [
        ['/interface/wireless/security-profiles/set', '=.id=*1', '=wpa2-pre-shared-key=OldKey-123'],
        ['/system/scheduler/remove', '=.id=*1F'],
      ]);
      expect([dev.keyOf('sec-main'), dev.sched], ['OldKey-123', null]);
      // جلسةٌ جديدة تجد تغييراً معلّقاً
      await s.change((await s.read()).byName('sec-main')!, newKey);
      await s.close();
      final s2 = await open();
      final found = (await s2.read()).pending!;
      expect([found.profile, found.newKey, found.undo], ['sec-main', '', {'wpa2-pre-shared-key': 'OldKey-123'}]);
      await s2.revert(found);
      expect([dev.keyOf('sec-main'), dev.sched], ['OldKey-123', null]);
      // تغييرٌ وُجد معلّقاً (لا تُعرف كلمته الجديدة) ثمّ عملت مهمّته: «ثبّت» لا يُقال «ثُبّت» بلا علم — «انتهت»
      await s2.change((await s2.read()).byName('sec-main')!, newKey);
      await s2.close();
      final s3 = await open();
      final late = (await s3.read()).pending!;
      dev.fire();
      await expectLater(s3.confirm(late), fails('عادت كلمة السرّ السابقة', code: 'expired'));
      await s3.close();
    });

    test('مهمّةٌ عملت وبقيت (لم تحذف نفسها) تُحذف عند القراءة ولا تُعدّ معلّقة؛ ومهمّةٌ باسمنا بسكربتٍ ليس لنا لا يُرجَع بها', () async {
      final s = await open();
      await s.change((await s.read()).byName('sec-main')!, newKey);
      // عملت (أعادت الكلمة) ولم تحذف نفسها
      dev.profile('sec-main')['wpa2-pre-shared-key'] = 'OldKey-123';
      dev.sched!['run-count'] = '1';
      expect((await s.read()).pending, isNull);
      expect(dev.sched, isNull);
      // مهمّةٌ باسم مهمّتنا لكنّ سكربتها ليس بصيغتنا: تُعرض معلّقةً بلا ملفٍّ ولا قيمة — «ارجع الآن» لا يعرف ما يكتب
      dev.sched = {'.id': '*2A', 'name': 'ms-wifi-undo', 'interval': '3m', 'on-event': '/log info "x"', 'disabled': 'false', 'run-count': '0', 'next-run': RosWifi._hms(dev.clock + 100)};
      final p = (await s.read()).pending!;
      expect([p.profile, p.undo], ['', isEmpty]);
      dev.writes.clear();
      await expectLater(s.revert(p), fails('لا تُعرف الكلمة السابقة'));
      expect(dev.writes, isEmpty);
      await s.close();
    });

    test('تسليحٌ لم يتأكّد على طريقٍ يتجاهل الاستعلام: يُلغى تسليحنا وحده — مهامّ المالك لا تُمسّ', () async {
      dev
        ..ignoresQueries = true
        ..tamperScript = '/system reboot';
      final s = await open();
      await expectLater(s.change((await s.read()).byName('sec-main')!, newKey), fails('لم يسلّح', code: 'unsupported'));
      expect([dev.sched, dev.others.single['name'], dev.keyOf('sec-main')], [null, 'owner-nightly', 'OldKey-123']);
      await s.close();
    });

    test('طريقٌ يتجاهل الاستعلام: مهمّتنا تُقرأ بين مهامّ المالك ولا تُحذف، ومهامّه لا تُمسّ', () async {
      dev.ignoresQueries = true;
      final s = await open();
      await s.change((await s.read()).byName('sec-main')!, newKey);
      final st = await s.read();
      expect([st.pending?.token, dev.sched != null, dev.others.single['run-count']], ['*1F', true, '40']);
      await s.close();
    });

    test('سكربت الرجوع: الاسم والكلمة بحروفٍ خاصّة يُنصَّصان ويُقرآن كما كُتبا؛ وما لا يُكتب بأمان يُرفض', () {
      const nasty = r'p@ss "w" $x\y;[1]';
      final script = MikrotikWifiKey.undoScript('sec - "1"', {'wpa2-pre-shared-key': nasty, 'wpa-pre-shared-key': 'plain-old'})!;
      expect(script,
          r'/interface wireless security-profiles set [find where name="sec - \"1\""] wpa2-pre-shared-key="p@ss \"w\" \$x\\y;[1]" wpa-pre-shared-key="plain-old"; /system scheduler remove [find where name="ms-wifi-undo"]');
      final back = MikrotikWifiKey.parseUndo(script)!;
      expect([back.profile, back.undo], ['sec - "1"', {'wpa2-pre-shared-key': nasty, 'wpa-pre-shared-key': 'plain-old'}]);
      expect(MikrotikWifiKey.parseUndo('/system reboot'), isNull);
      expect(MikrotikWifiKey.parseUndo('$script; /system reboot'), isNull);
      expect(MikrotikWifiKey.parseUndo(script.replaceFirst('wpa2-pre-shared-key=', 'mode=')), isNull);
      expect(MikrotikWifiKey.undoScript('ملفّ', {'wpa2-pre-shared-key': 'x'}), isNull);
      expect(MikrotikWifiKey.undoScript('p', {'wpa2-pre-shared-key': 'سرّ'}), isNull);
      expect(MikrotikWifiKey.undoScript('p', const {}), isNull);
      expect(MikrotikWifiKey.undoScript('p', {'mode': 'none'}), isNull, reason: 'لا حقل غير حقلَي الكلمة');
    });

    test('⛔ الكتابة ثلاثة أوامر وحدها، ولا أمر يفعّل تشفيراً أو يغيّر نوعه أو يضيف ملفّاً أو يحذفه', () {
      expect(MikrotikWifiKey.writeCommands, ['/system/scheduler/add', '/system/scheduler/remove', '/interface/wireless/security-profiles/set']);
      expect([MikrotikWifiKey.undoName, MikrotikWifiKey.undoPolicy], ['ms-wifi-undo', 'read,write,sensitive']);
      expect(MikrotikWifiKey.profilesQuery.join(' ').contains('pre-shared-key'), isFalse);
      final src = File('lib/api/mikrotik_wifi_key.dart').readAsStringSync();
      for (final banned in ['security-profiles/add', 'security-profiles/remove', '=mode=', '=authentication-types=', '/system/reboot', '/export', '/user', '/ip/', 'print(', 'debugPrint']) {
        expect(src.contains(banned), isFalse, reason: banned);
      }
    });

    test('الـAPI وحده: منفذه المقفل يُقال بسببه، ولا يُجرَّب SSH أصلاً', () async {
      final port = ros.port;
      await ros.stop();
      await expectLater(MikrotikWifiKey.open(ip: '127.0.0.1', protocol: 'ssh', apiPort: port, creds: {'user': 'a', 'pass': 'b'}), fails('الـAPI'));
      expect(sshTries, 0);
      await ros.start();
    });
  });

  group('الشاشة', () {
    late _Wifi dev;
    late List<String> journal;
    late List<Map<String, dynamic>> bodies;
    Object? startFails;
    var now = DateTime(2026, 12, 26, 6, 0);

    setUpAll(simSetUpAll);

    setUp(() async {
      await simSetUp();
      PermissionsService.debugSet(isEmployee: false);
      DeviceCaps.resetForTest();
      DeviceCaps.fetch = () async => (enabled: true, caps: ['wifi_key:routeros']);
      await DeviceCaps.ensure();
      now = DateTime(2026, 12, 26, 6, 0);
      dev = _Wifi()..now = () => now;
      journal = [];
      bodies = [];
      startFails = null;
      WifiKeyScreen.clock = () => now;
      WifiKeyScreen.opener = (d) async {
        dev.log.add('open');
        return dev;
      };
      DeviceChangesApi.startCall = (id, body) async {
        if (startFails != null) throw startFails!;
        bodies.add(body);
        final l = (body['lines'] as List).single as Map;
        journal.add('start $id ${body['kind']}:${body['engine']} ${body['iface']} ${l['what']} [${l['from']}→${l['to']}] undo=${body['undo_seconds']}');
        dev.log.add('journal');
        return 800 + journal.where((j) => j.startsWith('start')).length;
      };
      DeviceChangesApi.finishCall = (id, body) async {
        bodies.add(body);
        journal.add('finish $id ${body['outcome']}');
      };
    });

    tearDown(() {
      WifiKeyScreen.resetForTest();
      DeviceChangesApi.resetForTest();
      DeviceCaps.resetForTest();
      PermissionsService.debugReset();
    });

    Future<void> open(WidgetTester t, {double width = 390, bool dark = true, double scale = 1}) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpSim(t, SimVariant(width, dark: dark), settle: false, home: (_) => WifiKeyScreen(device: _dev()));
      t.view.physicalSize = Size(width, 2600);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
    }

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 120));
      }
    }

    Future<void> pass(WidgetTester t, Duration d) async {
      now = now.add(d);
      await t.pump(d);
      await settle(t);
    }

    Future<void> leave(WidgetTester t) async {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(milliseconds: 50));
    }

    bool has(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;
    String textOf(WidgetTester t, String key) => _plain(t.widget<Text>(find.byKey(ValueKey(key))).data!);
    String noteOf(WidgetTester t, String key) =>
        _plain(t.widget<Text>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text)).first).data!);
    List<String> allTexts() => [for (final e in find.byType(Text).evaluate()) _plain((e.widget as Text).data ?? '')];

    /// يفتح نموذج الكلمة لملفّ sec-main ويكتبها.
    Future<void> type(WidgetTester t, String key) async {
      await t.tap(find.byKey(const ValueKey('wifi-edit-sec-main')));
      await settle(t);
      await t.enterText(find.byKey(const ValueKey('wifi-key')), key);
      await settle(t);
    }

    Future<void> applyAndConfirm(WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey('wifi-apply')));
      await settle(t);
      await t.tap(find.text('غيّر'));
      await settle(t);
    }

    testWidgets('تفتح: شبكات الجهاز المستعمَلة بنوعها ومتّصليها — «غيّر كلمة السرّ» للمشفَّرة بكلمة وحدها، والبقيّة بسببها', (t) async {
      await open(t);
      expect(dev.log, ['open', 'read']);
      expect([has('wifi-default'), has('wifi-sec-main'), has('wifi-sec-eap'), has('wifi-unused')], [true, true, true, false], reason: 'ملفٌّ لا تستعمله واجهة لا يُعرض');
      expect([has('wifi-edit-sec-main'), has('wifi-edit-default'), has('wifi-edit-sec-eap')], [true, false, false]);
      expect(find.text('WPA2'), findsOneWidget);
      expect(find.text('بلا كلمة سرّ'), findsOneWidget);
      expect(find.text('توثيقٌ آخر'), findsOneWidget);
      expect(find.textContaining('تفعيل التشفير يلزمه إعداد كلّ جهازٍ متّصل'), findsOneWidget);
      expect(find.textContaining('3 متّصلين'), findsOneWidget);
      expect([has('wifi-armed'), has('wifi-key')], [false, false]);
      expect(journal, isEmpty);
      expect(t.takeException(), isNull);
      await leave(t);
    });

    testWidgets('نموذج الكلمة: لا يُطبَّق ما لا يُقبل؛ الكلمة مخفيّةٌ حتى يُطلب إظهارها؛ و«إلغاء» يمسحها', (t) async {
      await open(t);
      await type(t, 'short');
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('wifi-apply'))).onPressed, isNull);
      expect(t.widget<TextField>(find.byKey(const ValueKey('wifi-key'))).obscureText, isTrue);
      await t.tap(find.byKey(const ValueKey('wifi-key-show')));
      await settle(t);
      expect(t.widget<TextField>(find.byKey(const ValueKey('wifi-key'))).obscureText, isFalse);
      await t.enterText(find.byKey(const ValueKey('wifi-key')), newKey);
      await settle(t);
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('wifi-apply'))).onPressed, isNotNull);
      await t.tap(find.byKey(const ValueKey('wifi-cancel')));
      await settle(t);
      expect(has('wifi-key'), isFalse);
      await t.tap(find.byKey(const ValueKey('wifi-edit-sec-main')));
      await settle(t);
      expect(t.widget<TextField>(find.byKey(const ValueKey('wifi-key'))).controller!.text, isEmpty);
      expect(dev.log, ['open', 'read']);
      await leave(t);
    });

    testWidgets('🚨 «طبّق»: التأكيد يقول مَن ينقطع والمهلة؛ السجلّ قبل الجهاز **بلا الكلمة**؛ ثمّ العدّ والمتّصلون — و«ثبّت» يُنهيها', (t) async {
      await open(t);
      await type(t, newKey);
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('wifi-apply')));
      await settle(t);
      final sheet = allTexts().firstWhere((x) => x.contains('تُكتب الكلمة الجديدة'));
      expect(sheet, contains('لشبكة wlan1 · wlan2 تجربةً: إن لم تثبّتها خلال 3 دقائق تعود السابقة وحدها'));
      expect(sheet, contains('كلّ جهازٍ متّصل بهذه الشبكة ينقطع'));
      expect(sheet, contains('3 متّصلين'));
      expect(sheet.contains(newKey), isFalse);
      expect(dev.log, isEmpty, reason: 'قبل التأكيد لا شيء');
      await t.tap(find.text('غيّر'));
      await settle(t);
      expect(dev.log.take(2), ['journal', 'change sec-main']);
      expect(dev.keys, [newKey]);
      expect(journal, ['start 1012 wifi_key:routeros wlan1,wlan2 wifi_key [→] undo=180']);
      // 🚨 لا شيء ممّا يُرسل للخادم يحمل الكلمة (الجديدة أو السابقة)
      expect(jsonEncode(bodies).contains(newKey) || jsonEncode(bodies).contains('OldKey'), isFalse);
      expect(textOf(t, 'wifi-armed-line'), contains('تعود السابقة وحدها بعد 3:00'));
      expect(textOf(t, 'wifi-armed-clients'), contains('بلا متّصلين'));
      expect(has('wifi-key'), isFalse, reason: 'حقل الكلمة أُغلق ومُسح');
      expect(allTexts().any((x) => x.contains(newKey)), isFalse, reason: 'الكلمة لا تُعرض بعد كتابتها');
      await pass(t, const Duration(seconds: 20));
      expect(textOf(t, 'wifi-armed-line'), contains('2:4'));
      await t.tap(find.byKey(const ValueKey('wifi-confirm')));
      await settle(t);
      expect(dev.log.contains('confirm'), isTrue);
      expect(journal.last, 'finish 801 confirmed');
      expect(noteOf(t, 'wifi-result'), 'ثُبّتت كلمة السرّ الجديدة.');
      expect(has('wifi-armed'), isFalse);
      expect(jsonEncode(bodies).contains(newKey), isFalse);
      // والنموذج إن فُتح من جديد فارغ: الكلمة لا تبقى في الحقل
      await t.tap(find.byKey(const ValueKey('wifi-edit-sec-main')));
      await settle(t);
      expect(t.widget<TextField>(find.byKey(const ValueKey('wifi-key'))).controller!.text, isEmpty);
      await leave(t);
      expect(journal.where((j) => j.contains('left')), isEmpty);
    });

    testWidgets('«إلغاء» في التأكيد لا يسجّل ولا يلمس الجهاز', (t) async {
      await open(t);
      await type(t, newKey);
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('wifi-apply')));
      await settle(t);
      await t.tap(find.text('إلغاء').last);
      await settle(t);
      expect(dev.log, isEmpty);
      expect(journal, isEmpty);
      await leave(t);
    });

    testWidgets('«أرجِع السابقة الآن»: السجلّ «reverted»', (t) async {
      await open(t);
      await type(t, newKey);
      await applyAndConfirm(t);
      await t.tap(find.byKey(const ValueKey('wifi-revert')));
      await settle(t);
      expect(journal.last, 'finish 801 reverted');
      expect(noteOf(t, 'wifi-result'), 'أُعيدت كلمة السرّ السابقة.');
      await leave(t);
    });

    testWidgets('لم تُثبَّت: الجهاز أعاد السابقة وحده ⇒ النتيجة تقول ذلك والسجلّ «auto_reverted»', (t) async {
      await open(t);
      await type(t, newKey);
      await applyAndConfirm(t);
      await pass(t, const Duration(seconds: 178));
      dev.fire();
      await pass(t, const Duration(seconds: 4));
      expect(journal.last, 'finish 801 auto_reverted');
      expect(noteOf(t, 'wifi-result'), contains('عادت كلمة السرّ السابقة وحدها'));
      await leave(t);
    });

    testWidgets('🚨 كنّا نصله عبر شبكته: انقطع الاتّصال ⇒ العدّ ظاهرٌ والأزرار معطَّلة؛ ثمّ تعود السابقة فيعود الاتّصال ويُقرأ المآل', (t) async {
      await open(t);
      await type(t, newKey);
      dev.changeFails = WifiKeyLinkLost(const RosWifiKeyPending(token: 'x', profile: 'sec-main'));
      await applyAndConfirm(t);
      expect(has('wifi-link-down'), isTrue);
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('wifi-confirm'))).onPressed, isNull);
      expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('wifi-revert'))).onPressed, isNull);
      dev.readFails = RadioEditException('تعذّر الوصول', code: 'net');
      await pass(t, const Duration(seconds: 60));
      expect(journal.where((j) => j.startsWith('finish')), isEmpty);
      await pass(t, const Duration(seconds: 122));
      dev
        ..fire()
        ..readFails = null;
      await pass(t, const Duration(seconds: 4));
      expect(journal.last, 'finish 801 auto_reverted');
      await leave(t);
    });

    testWidgets('لم يعد الاتّصال بعد المهلة وهامشها ⇒ المآل «لم يُعرف»', (t) async {
      await open(t);
      await type(t, newKey);
      dev.changeFails = WifiKeyLinkLost(const RosWifiKeyPending(token: 'x', profile: 'sec-main'));
      await applyAndConfirm(t);
      dev.readFails = RadioEditException('تعذّر الوصول', code: 'net');
      await pass(t, const Duration(seconds: 200));
      expect(journal.where((j) => j.startsWith('finish')), isEmpty, reason: 'داخل الهامش');
      await pass(t, const Duration(seconds: 50));
      expect(journal.last, 'finish 801 lost');
      expect(noteOf(t, 'wifi-result'), contains('لم يُعرف'));
      await leave(t);
    });

    testWidgets('🚨 «ثبّت» ضاع ردّه: النبضة تقرأ الجهاز — المهمّة حُذفت ⇒ «confirmed»', (t) async {
      await open(t);
      await type(t, newKey);
      await applyAndConfirm(t);
      dev.confirmReplyLost = true;
      await t.tap(find.byKey(const ValueKey('wifi-confirm')));
      await settle(t);
      expect(noteOf(t, 'wifi-error'), contains('أثناء التثبيت'));
      expect(journal.where((j) => j.startsWith('finish')), isEmpty);
      await pass(t, const Duration(seconds: 4));
      expect(journal.last, 'finish 801 confirmed');
      await leave(t);
    });

    testWidgets('الخادم رفض التسجيل (القدرة لم تُفتح): لا يُلمس الجهاز والسبب يُعرض', (t) async {
      await open(t);
      await type(t, newKey);
      dev.log.clear();
      startFails = DeviceChangeRefused('هذه العمليّة لم تُفتح لحسابك بعد — نفّذها من صفحة الجهاز', code: 'DEVICE_CONFIG_CLOSED');
      await applyAndConfirm(t);
      expect(dev.log, isEmpty);
      expect(noteOf(t, 'wifi-error'), contains('لم تُفتح'));
      expect(has('wifi-armed'), isFalse);
      await leave(t);
    });

    testWidgets('الجهاز رفض: سببه يُعرض، والسجلّ «failed» بملاحظةٍ هي رمز السبب لا نصّه', (t) async {
      await open(t);
      await type(t, newKey);
      dev.changeFails = RadioEditException('حساب الجهاز المحفوظ لا يقرأ كلمة السرّ الحاليّة (تنقصه صلاحيّة sensitive) — لا تغيير بلا رجوع', code: 'perm');
      await applyAndConfirm(t);
      expect(journal.last, 'finish 801 failed');
      expect(bodies.last['note'], 'perm');
      expect(noteOf(t, 'wifi-error'), contains('sensitive'));
      expect(has('wifi-armed'), isFalse);
      await leave(t);
    });

    testWidgets('موظّفٌ بلا «تعديل الأجهزة»: يرى الشبكات، وزرّ التغيير مقفلٌ بسببه لا مخفيّ — ولا نموذج يُفتح', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: {'devices.view': true});
      await open(t);
      expect(has('wifi-edit-sec-main'), isTrue);
      await t.tap(find.byKey(const ValueKey('wifi-edit-sec-main')));
      await settle(t);
      expect(find.textContaining('تعديل الأجهزة'), findsWidgets);
      expect(has('wifi-key'), isFalse);
      expect(journal, isEmpty);
      await leave(t);
    });

    testWidgets('تغييرٌ معلّق وُجد عند الفتح: يُعرض ليُحسم — والخروج به لا يكتب سطراً ليس لهذه الشاشة', (t) async {
      dev.pending = RosWifiKeyPending(token: '*1F', profile: 'sec-main', deadline: now.add(const Duration(seconds: 70)), undo: const {'wpa2-pre-shared-key': 'OldKey-123'});
      await open(t);
      expect(has('wifi-armed'), isTrue);
      expect(textOf(t, 'wifi-armed-line'), contains('1:10'));
      expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('wifi-edit-sec-main'))).onPressed, isNull, reason: 'تغييرٌ واحد في المرّة');
      await t.tap(find.byKey(const ValueKey('wifi-revert')));
      await settle(t);
      expect(dev.log.contains('revert'), isTrue);
      expect(journal, isEmpty);
      await leave(t);
    });

    testWidgets('الخروج والكلمة لم تُحسم: السجلّ «left» — والسابقة تعود وحدها', (t) async {
      await open(t);
      await type(t, newKey);
      await applyAndConfirm(t);
      await leave(t);
      expect(journal.last, 'finish 801 left');
      expect(dev.closed, 1);
    });

    testWidgets('تعذّرت القراءة: السبب وزرّ إعادةٍ بطريقٍ جديد؛ وتحديثٌ تعذّر والقائمة معروضة يُقال', (t) async {
      dev.readFails = RadioEditException('هذه العمليّة تحتاج منفذ الـAPI (8728) مفتوحاً على الجهاز (IP ← Services ← api)', code: 'unsupported');
      await open(t);
      expect(find.textContaining('منفذ الـAPI'), findsOneWidget);
      dev
        ..readFails = null
        ..log.clear();
      await t.tap(find.byKey(const ValueKey('wifi-retry')));
      await settle(t);
      expect(dev.log, ['open', 'read']);
      dev.readFails = RadioEditException('انقطع الاتّصال بالجهاز — أعد المحاولة', code: 'net');
      await t.tap(find.byKey(const ValueKey('wifi-refresh')));
      await settle(t);
      expect(noteOf(t, 'wifi-stale'), contains('المعروض آخر ما قُرئ'));
      expect(has('wifi-sec-main'), isTrue);
      await leave(t);
    });

    for (final v in <({double width, bool dark, double scale})>[(width: 320, dark: false, scale: 1.2), (width: 480, dark: true, scale: 1)]) {
      testWidgets('لا فيضان ولا قصّ: ${v.width.toInt()} × خطّ ${v.scale} ${v.dark ? 'داكن' : 'فاتح'} — بأسماء واجهاتٍ كثيرة، النموذج، والتجربة', (t) async {
        dev.profiles = [
          const RosSecurityProfile(id: '*1', name: 'sec-main', mode: 'dynamic-keys', auth: {'wpa-psk', 'wpa2-psk'}, ifaces: ['wlan1-sector-north', 'wlan2-sector-south', 'wlan3-backhaul-east'], clients: 112),
          ...dev.profiles.where((p) => p.name != 'sec-main'),
        ];
        await open(t, width: v.width, dark: v.dark, scale: v.scale);
        expect(t.takeException(), isNull);
        await type(t, 'a-very-long-new-wireless-passphrase-of-63-characters-0123456789');
        expect(t.takeException(), isNull);
        await applyAndConfirm(t);
        expect(has('wifi-armed'), isTrue);
        expect(t.takeException(), isNull);
        await leave(t);
      });
    }
  });

  group('المدخل بصفحة الجهاز', () {
    setUp(DeviceCaps.resetForTest);
    tearDown(DeviceCaps.resetForTest);

    test('يظهر لميكروتك ببيانات دخول — حين فتح الخادم القدرة وحدها', () async {
      expect(WifiKeyScreen.supports(_dev()), isTrue);
      expect(WifiKeyScreen.supports(_dev(protocol: 'snmp')), isFalse);
      expect(WifiKeyScreen.supports(_dev(creds: false)), isFalse);
      expect(WifiKeyScreen.supports(_dev(brand: 'ubnt')), isFalse, reason: 'يوبيكويتي لم تُقرأ بنيته المشفَّرة بعد');
      expect(WifiKeyScreen.available(_dev()), isFalse, reason: 'مغلقةٌ حتى تُجرَّب');
      DeviceCaps.fetch = () async => (enabled: true, caps: ['radio:routeros', 'port:routeros']);
      await DeviceCaps.ensure();
      expect(WifiKeyScreen.available(_dev()), isFalse);
      DeviceCaps.fetch = () async => (enabled: true, caps: ['wifi_key:routeros']);
      await DeviceCaps.ensure(force: true);
      expect(WifiKeyScreen.available(_dev()), isTrue);
      expect(WifiKeyScreen.cap, 'wifi_key:routeros');
      expect(File('lib/screens/network_devices/network_device_details_screen.dart').readAsStringSync().contains('WifiKeyScreen.available(_d)'), isTrue);
      expect([
        WifiKeyScreen.authLabel(const RosSecurityProfile(id: '*1', name: 'a', auth: {'wpa2-psk'})),
        WifiKeyScreen.authLabel(const RosSecurityProfile(id: '*1', name: 'a', auth: {'wpa-psk'})),
        WifiKeyScreen.authLabel(const RosSecurityProfile(id: '*1', name: 'a', auth: {'wpa-psk', 'wpa2-psk'})),
      ], ['WPA2', 'WPA', 'WPA + WPA2']);
    });
  });
}

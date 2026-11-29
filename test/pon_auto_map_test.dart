import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/olt_fiber_reads.dart';
import 'package:rad_mysvcs/api/olt_profile.dart';
import 'package:rad_mysvcs/api/snmp_client.dart';
import 'package:rad_mysvcs/api/vsol_gpon_details.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/models/fiber_network.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/services/agent_net_presence.dart';
import 'package:rad_mysvcs/services/device_sweep_coordinator.dart';
import 'package:rad_mysvcs/services/fiber/fiber_monitor.dart';
import 'package:rad_mysvcs/services/fiber/fiber_store.dart';
import 'package:rad_mysvcs/services/fiber/pon_auto_map.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/services/subscriber_uplink.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_snmp_agent.dart';

/// «السكتر / PON» التلقائيّ (٢٩ نوفمبر — المالك: «تمام ابني» على «الـPON لمن لم يربط أجهزته بقراءةٍ هادئة للأولت»).
///
/// أولت VSOL EPON وهميّ بقواعد قرّاء «شبكة الألياف» نفسها: الأكيد وحده يُعرض (ماكٌ خلف الـONU = ماك الجلسة، اسم الـONU =
/// اليوزر، ماك الـONU = ماك الجلسة)، والمحتمل لا؛ لا مراقب ألياف ولا تبليغ ولا رفع؛ يتوقّف حين لا يُطلب ويتنحّى للفحص الشامل.
const _vsol = OltProfile(vendor: OltVendor.vsol, oltLikely: true, identified: true, model: 'V1600D');

class _Api implements HttpClientAdapter {
  final List<String> calls = [];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add('${o.method} ${o.uri.path}');
    return ResponseBody.fromString(jsonEncode({'success': true}), 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

class _Backend extends FiberBackend {
  _Backend(this.agent);
  final FakeSnmpAgent agent;
  int structures = 0;
  bool fail = false;
  bool deaf = false;
  Completer<void>? gate;
  String? community_ = 'fixture';

  @override
  Future<String?> community(NetworkDevice d) async => community_;

  @override
  SnmpV2c snmp(NetworkDevice d, String community) => deaf ? FakeSnmpAgent(const {}, failGets: true) : agent;

  @override
  Future<VsolOltStats> structure(NetworkDevice d, String community, OltProfile p, {Map<int, String>? knownNames}) async {
    structures++;
    if (gate != null) await gate!.future;
    if (fail) throw SnmpException('timeout');
    return const VsolOltStats(
      sysDescr: 'V1600D',
      profile: _vsol,
      ponPorts: [
        VsolPonPort(index: 1, slot: 0, port: 1, up: true, rxBytes: 0, txBytes: 0, onuTotal: 3, onuOnline: 3),
        VsolPonPort(index: 2, slot: 0, port: 2, up: true, rxBytes: 0, txBytes: 0, onuTotal: 2, onuOnline: 2),
      ],
      onus: [
        VsolOnu(ifIndex: 27, slot: 0, ponPort: 1, onuId: 1, online: true, technology: VsolPonTechnology.epon),
        VsolOnu(ifIndex: 28, slot: 0, ponPort: 1, onuId: 2, online: true, technology: VsolPonTechnology.epon),
        VsolOnu(ifIndex: 29, slot: 0, ponPort: 1, onuId: 3, online: true, technology: VsolPonTechnology.epon),
        VsolOnu(ifIndex: 30, slot: 0, ponPort: 2, onuId: 1, online: true, technology: VsolPonTechnology.epon),
        VsolOnu(ifIndex: 31, slot: 0, ponPort: 2, onuId: 2, online: true, technology: VsolPonTechnology.epon),
      ],
    );
  }
}

NetworkDevice _olt(int id, String name) => NetworkDevice(
      id: id,
      adminId: '5',
      name: name,
      type: 'olt',
      brand: 'vsol',
      model: 'V1600D',
      ip: '10.0.0.$id',
      port: 161,
      apiPort: 161,
      protocol: 'snmp',
      hasCredentials: true,
      lastStatus: 'online',
      createdAt: DateTime.utc(2026),
    );

NetworkDevice _sector() => NetworkDevice.fromJson(
    {'id': 77, 'admin_id': '5', 'name': 'سكتر 1', 'type': 'sector', 'brand': 'mikrotik', 'ip': '10.0.0.77'});

Subscriber _sub(String u) => Subscriber.fromJson({'username': u});

void main() {
  late FakeSnmpAgent agent;
  late _Backend backend;
  late _Api api;
  late DateTime now;
  var deviceCalls = 0;
  late List<NetworkDevice> Function() list;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'auth.token': 't', 'auth.admin_id': '5'});
    SharedPreferences.setMockInitialValues({});
    api = _Api();
    ApiClient.dio.httpClientAdapter = api;
    final interceptors = List<Interceptor>.of(ApiClient.dio.interceptors);
    ApiClient.dio.interceptors.clear();
    addTearDown(() => ApiClient.dio.interceptors
      ..clear(keepImplyContentTypeInterceptor: false)
      ..addAll(interceptors));
    OltFiberReads.debugReset();
    agent = FakeSnmpAgent({
      for (final i in [27, 28, 29, 30, 31]) '${OltFiberReads.ifOperStatusOid}.$i': snmpInt('', 1),
      // اسم الـONU كما كتبه الوكيل: ٢٨ بيوزر مشترك، والباقي «NULL» (V1600D)
      '${OltFiberReads.ifAliasOid}.27': snmpText('', 'NULL'),
      '${OltFiberReads.ifAliasOid}.28': snmpText('', 'Zainab.K'),
      '${OltFiberReads.ifAliasOid}.29': snmpText('', 'NULL'),
      '${OltFiberReads.ifAliasOid}.30': snmpText('', 'NULL'),
      '${OltFiberReads.ifAliasOid}.31': snmpText('', 'NULL'),
      // ماك الـONU نفسها
      '${OltFiberReads.ifPhysOid}.27': snmpBytes('', [0x7c, 0x6a, 0x60, 0x0e, 0x08, 0x07]),
      '${OltFiberReads.ifPhysOid}.28': snmpBytes('', [0x7c, 0x6a, 0x60, 0x0e, 0x08, 0x40]),
      '${OltFiberReads.ifPhysOid}.29': snmpBytes('', [0x7c, 0x6a, 0x60, 0x0e, 0x09, 0x20]),
      '${OltFiberReads.ifPhysOid}.30': snmpBytes('', [0x7c, 0x6a, 0x60, 0x0e, 0x0a, 0x00]),
      '${OltFiberReads.ifPhysOid}.31': snmpBytes('', [0x7c, 0x6a, 0x60, 0x0e, 0x0b, 0x00]),
      OltFiberReads.sysUpTimeOid: snmpTicks('', 50000000),
      // جدول الماك الخاصّ بـVSOL: راوتر «ali» خلف EPON01ONU1
      '${VsolGponDetails.macOid}.1.10': snmpBytes('', [0x50, 0x3e, 0xaa, 0x01, 0x02, 0x03]),
      '${VsolGponDetails.portOid}.1.10': snmpText('', 'EPON01ONU1'),
    });
    FiberMonitor.debugReset();
    backend = _Backend(agent);
    FiberMonitor.backend = backend;
    FiberStore.debugSet(FiberLayout(onus: {
      FiberLayout.recordKey(5, 'EPON0/2:2'): const FiberOnuRecord(oltId: 5, key: 'EPON0/2:2', username: 'linked-user'),
    }));
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet('sas4');
    DeviceSweep.holders.value = 0;
    DeviceSweep.resetBusyForTest();
    AgentNetPresence.debugSet(NetPresence.unknown);
    PonAutoMap.debugReset();
    SubscriberUplinks.debugReset();
    now = DateTime(2026, 11, 29, 12);
    PonAutoMap.clock = () => now;
    deviceCalls = 0;
    list = () => [_olt(5, 'أولت المعامل'), _sector()];
    PonAutoMap.devices = () async {
      deviceCalls++;
      return list();
    };
    PonAutoMap.sessionMacs = () async => {
          'ali': '50:3E:AA:01:02:03', // خلف ONU 1:1
          'hgu-user': '7C-6A-60-0E-09-20', // الـONU نفسها تتّصل (1:3)
          'near-user': '7c:6a:60:0e:0a:02', // بفرق ٢ عن ماك 2:1 ⇒ محتمل لا يُعرض
          'linked-user': '7c:6a:60:0e:0b:00', // مربوطٌ أصلاً على 2:2
        };
    PonAutoMap.usernames = () async => {
          for (final u in ['ali', 'zainab.k', 'hgu-user', 'near-user', 'linked-user']) u: u == 'zainab.k' ? 'Zainab.K' : u,
        };
  });

  tearDown(() {
    PonAutoMap.debugReset();
    SubscriberUplinks.debugReset();
    FiberMonitor.debugReset();
    FiberStore.reset();
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    DeviceSweep.holders.value = 0;
  });

  test('الأكيد وحده: ماكٌ خلف الـONU، اسمها = اليوزر، ماكها = ماك الجلسة — والمحتمل والمربوط لا', () async {
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(PonAutoMap.placeOf('ali')?.key, 'EPON0/1:1');
    expect(PonAutoMap.placeOf('ali')?.why, 'نفس الماك بجلسته الحاليّة');
    expect(PonAutoMap.placeOf('ZAINAB.K')?.key, 'EPON0/1:2');
    expect(PonAutoMap.placeOf('zainab.k')?.why, 'اسم الجهاز على الأولت = يوزره');
    expect(PonAutoMap.placeOf('hgu-user')?.key, 'EPON0/1:3');
    expect(PonAutoMap.placeOf('hgu-user')?.why, 'الجهاز نفسه يتّصل بيوزره');
    expect(PonAutoMap.placeOf('near-user'), isNull, reason: 'محتملٌ (فرق ماك ٢) ⇒ «—» لا منفذٌ قد يكون خطأ');
    expect(PonAutoMap.placeOf('linked-user'), isNull, reason: 'المربوط من «شبكة الألياف» لا يُقترح');
    expect(PonAutoMap.oltName(5), 'أولت المعامل');
  });

  test('قراءةٌ وحدها: لا مراقب ألياف يُنشأ، ولا طلبٌ للخادم (لا تبليغ أعطال ولا رفع ضوء ولا ربط)', () async {
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(FiberMonitor.all, isEmpty);
    expect(api.calls, isEmpty, reason: '${api.calls}');
    expect(agent.walks.where((w) => w.startsWith('1.3.6.1.2.1.17.')), isEmpty, reason: 'لا BRIDGE-MIB على VSOL');
  });

  test('العمود: المربوط من «شبكة الألياف» بمصدره، والتلقائيّ بسببه — والمحتمل «—»', () async {
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    SubscriberUplinks.devices = () async => [_olt(5, 'أولت المعامل')];
    await SubscriberUplinks.ensureLoaded();
    await SubscriberUplinks.debugSettle();
    final a = SubscriberUplinks.of(_sub('ali'))!;
    expect((a.title, a.detail), ('PON 1', 'ONU 1'));
    expect(a.tip, contains('عُرف تلقائيّاً من الأولت: نفس الماك بجلسته الحاليّة'));
    expect(a.tip, contains('«أولت المعامل»'));
    final l = SubscriberUplinks.of(_sub('linked-user'))!;
    expect((l.title, l.detail), ('PON 2', 'ONU 2'));
    expect(l.tip, contains('«شبكة الألياف»'));
    expect(SubscriberUplinks.of(_sub('near-user')), isNull);
  });

  test('محفوظةٌ لكلّ حساب: بعد إعادة التشغيل تظهر فوراً قبل أيّ قراءة، والخروج يمسحها', () async {
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    PonAutoMap.halt();
    expect(PonAutoMap.placeOf('ali'), isNull);
    backend.fail = true; // الأولت لا يجيب الآن
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(PonAutoMap.placeOf('ali')?.key, 'EPON0/1:1', reason: 'من المحفوظ — والأولت الذي تعذّر يبقى على آخر ما عُرف');
    // وبعد دورةٍ تالية تعيد بناء الفهرس (إعادة سؤال الأجهزة بعد ٦ ساعات) والأولت ما زال لا يجيب — يبقى كما هو
    now = now.add(const Duration(hours: 6, minutes: 1));
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(PonAutoMap.placeOf('ali')?.key, 'EPON0/1:1');
    await PonAutoMap.clear();
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(PonAutoMap.placeOf('ali'), isNull, reason: 'الخروج مسح المحفوظ');
  });

  test('لا تعمل: بلا صلاحيّة الأجهزة، للوطنيّ وفايبر اكس، حين لم يُرسم الجدول ٢٠ دقيقة، وأثناء الفحص الشامل', () async {
    PermissionsService.debugSet(isEmployee: true, permissions: {'subscribers.view': true});
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(backend.structures, 0);
    PermissionsService.debugSet(isEmployee: false);

    for (final p in ['watani', 'ftth', 'fiberx']) {
      ProviderService.debugSet(p);
      await PonAutoMap.runOnce();
      expect(backend.structures, 0, reason: p);
    }
    ProviderService.debugSet('sas4');

    now = now.add(const Duration(minutes: 21)); // آخر رسمٍ للجدول قبل ٢١ دقيقة
    await PonAutoMap.runOnce();
    expect(backend.structures, 0);
    expect(deviceCalls, 0);

    AgentNetPresence.debugSet(NetPresence.off); // خارج شبكة الوكيل (ومنه «وضع VPN»)
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(backend.structures, 0);
    expect(deviceCalls, 0);
    AgentNetPresence.debugSet(NetPresence.unknown);

    PonAutoMap.debugStart(); // رُسم الآن
    DeviceSweep.holders.value = 1;
    await PonAutoMap.runOnce();
    expect(backend.structures, 0, reason: 'الفحص الشامل يقرأ الأولت نفسه');
    DeviceSweep.holders.value = 0;
    await PonAutoMap.runOnce();
    expect(backend.structures, 1);
  });

  test('حسابٌ بلا أولت: قائمة الأجهزة مرّةً كلّ ٦ ساعات، ولا قراءة', () async {
    list = () => [_sector()];
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    await PonAutoMap.runOnce();
    expect(deviceCalls, 1);
    expect(backend.structures, 0);
    now = now.add(const Duration(hours: 6, minutes: 1));
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(deviceCalls, 2);
  });

  test('أولتٌ حُذف من الأجهزة ⇒ أماكنه تُنسى؛ وبلا community لا يُقرأ ويبقى ما عُرف', () async {
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(PonAutoMap.placeOf('ali'), isNotNull);
    backend.community_ = null;
    now = now.add(const Duration(minutes: 15));
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(PonAutoMap.placeOf('ali'), isNotNull, reason: 'بلا community ⇒ لا قراءة ولا مسح');
    list = () => [_sector()];
    now = now.add(const Duration(hours: 7));
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(PonAutoMap.placeOf('ali'), isNull);
  });

  // testWidgets: الإطار يُسقط الاختبار على أيّ مؤقّتٍ بقي معلّقاً في آخره — كما يحدث لاختبارات شاشة المشتركين نفسها.
  testWidgets('بعمر الشاشة: أوّل مالكٍ يبدأ المؤقّت وآخر من يُحرَّر يوقفه — لا مؤقّتٌ يتيم بعد إغلاقها', (t) async {
    final a = Object(), b = Object();
    expect(PonAutoMap.debugTimerPending, isFalse);
    PonAutoMap.hold(a);
    PonAutoMap.hold(a); // مع كلّ رسم — لا يتكرّر
    expect(PonAutoMap.debugTimerPending, isTrue);
    PonAutoMap.hold(b);
    PonAutoMap.release(a);
    expect(PonAutoMap.debugTimerPending, isTrue, reason: 'شاشةٌ أخرى ما زالت قائمة');
    PonAutoMap.release(b);
    expect(PonAutoMap.debugTimerPending, isFalse);
    PonAutoMap.release(b); // مالكٌ غير مسجَّل لا يمسّ شيئاً
    PonAutoMap.hold(a);
    PonAutoMap.halt(); // تبديل الحساب
    expect(PonAutoMap.debugTimerPending, isFalse);
  });

  test('أولتٌ لا يجيب سؤالاً واحداً قصيراً ⇒ لا يُسأل جدوله، ويبقى ما عُرف عنه', () async {
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(backend.structures, 1);
    backend.deaf = true;
    now = now.add(const Duration(minutes: 15));
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(backend.structures, 1, reason: 'لا قراءة جدولٍ لأولتٍ لا يصل');
    expect(PonAutoMap.placeOf('ali')?.key, 'EPON0/1:1');
  });

  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 200 && !ok(); i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(ok(), isTrue);
  }

  Future<Set<String>> savedKeys() async =>
      (await SharedPreferences.getInstance()).getKeys().where((k) => k.startsWith('fiber.ponauto')).toSet();

  test('تبديل الحساب أثناء قراءة أولت: نتيجته لا تدخل الحساب الجديد ولا تُحفظ تحت أيّ مفتاح (مراجعة d9)', () async {
    backend.gate = Completer<void>();
    PonAutoMap.debugStart();
    final run = PonAutoMap.runOnce();
    await until(() => backend.structures == 1);
    // تبديل الصفحة/الشركة: SessionManager ⇒ SubscriberUplinks.reset ⇒ halt، ثمّ الحساب الجديد
    PonAutoMap.halt();
    FlutterSecureStorage.setMockInitialValues({'auth.token': 't2', 'auth.admin_id': '9'});
    backend.gate!.complete();
    await run;
    expect(PonAutoMap.placeOf('ali'), isNull, reason: 'يوزرات مشتركي الحساب السابق لا تظهر للجديد ولو لحظة');
    expect(PonAutoMap.olts, isEmpty);
    expect(await savedKeys(), isEmpty, reason: 'ولا تُحفظ — لا تحت مفتاح السابق ولا الجديد');
  });

  test('قائمة أجهزة الحساب السابق تصل بعد التبديل ⇒ لا تُحفظ، ودورة الجديد لا تنتظرها', () async {
    final slow = Completer<List<NetworkDevice>>();
    var first = true;
    PonAutoMap.devices = () {
      deviceCalls++;
      if (first) {
        first = false;
        return slow.future;
      }
      return Future.value(list());
    };
    PonAutoMap.debugStart();
    final old = PonAutoMap.runOnce();
    await until(() => deviceCalls == 1);
    PonAutoMap.halt();
    FlutterSecureStorage.setMockInitialValues({'auth.token': 't2', 'auth.admin_id': '9'});
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce(); // الحساب الجديد لا يُمنع بدورة السابق المعلّقة
    expect(deviceCalls, 2);
    expect(PonAutoMap.placeOf('ali')?.key, 'EPON0/1:1');
    slow.complete([_olt(6, 'أولت الحساب السابق')]);
    await old;
    expect(PonAutoMap.oltName(6), isNull, reason: 'قائمة السابق لا تحلّ محلّ قائمة الجديد');
    expect(PonAutoMap.oltName(5), 'أولت المعامل');
    expect(await savedKeys(), {'fiber.ponauto.v1.9'});
  });

  test('المحفوظ لكلّ حساب: حسابٌ آخر لا يرى محفوظ غيره', () async {
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(await savedKeys(), {'fiber.ponauto.v1.5'});
    PonAutoMap.halt();
    FlutterSecureStorage.setMockInitialValues({'auth.token': 't2', 'auth.admin_id': '9'});
    backend.fail = true;
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(PonAutoMap.placeOf('ali'), isNull);
  });

  test('تتنحّى لقراءةٍ تفاعليّة على الأولت نفسه («الفحص الشامل» يقرؤه الآن)', () async {
    DeviceSweep.readStarted(5);
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(backend.structures, 0);
    DeviceSweep.readEnded(5);
    await PonAutoMap.runOnce();
    expect(backend.structures, 1);
  });

  testWidgets('شاشة ألياف مفتوحة على الأولت تُعدّ قراءةً تفاعليّة، ومراقبة الخلفيّة لا', (t) async {
    expect(PonAutoMap.debugInteractive(5), isFalse);
    final m = FiberMonitor.of(_olt(5, 'أولت المعامل'))..acquire(background: true);
    expect(PonAutoMap.debugInteractive(5), isFalse, reason: 'FiberWatch بالخلفيّة ليس شاشةً مفتوحة');
    m.acquire();
    expect(PonAutoMap.debugInteractive(5), isTrue);
    m.release();
    m.release(background: true);
    expect(PonAutoMap.debugInteractive(5), isFalse);
  });

  test('يوزرٌ طابق أكيداً على أولتين ⇒ لا يُعرض (لا نختار)', () async {
    list = () => [_olt(5, 'أولت المعامل'), _olt(6, 'أولت الشارع')];
    PonAutoMap.debugStart();
    await PonAutoMap.runOnce();
    expect(PonAutoMap.placeOf('ali'), isNull, reason: 'الماك نفسه خلف جهازين على أولتين');
    expect(PonAutoMap.placeOf('linked-user'), isNull, reason: 'مربوطٌ على أولت 5 ⇒ لا يُقترح على 6 ولو طابق هناك');
    expect(PonAutoMap.olts, isEmpty);
  });
}

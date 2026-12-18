import 'bdcom_epon.dart';
import 'cdata_olt.dart';
import 'hsgq_olt.dart';
import 'huawei_olt.dart';
import 'nscrtv_olt.dart';
import 'olt_profile.dart';
import 'snmp_client.dart';
import 'vsol_olt_api.dart';

/// طلب GET واحد — `SnmpV2c.get` في الإنتاج.
typedef OltGet = Future<List<Varbind>> Function(List<String> oids);

/// مسح عمودٍ بـGETBULK — `SnmpV2c.walk` في الإنتاج. لا يُعطى لقارئٍ يُعلّق المسحُ وكيلَه (HSGQ · C-Data · NSCRTV)؛ هواوي
/// تقرأ بنيتها به ([HuaweiOlt]).
typedef OltWalk = Future<List<Varbind>> Function(String baseOid);

/// قارئ أولتٍ تُقرأ الـONU فيه من جدول المصنّع **بالـGET وحده** على فهارس محسوبة — HSGQ ‏([HsgqOlt]) وC-Data
/// ‏([CdataOlt]) وجداول NSCRTV ‏([NscrtvOlt]). اللوحة والنظرة وشبكة الألياف ووضع الفنّي تسأل [OltProfile.readsGetTables] ثمّ تأخذ قارئه من [of]،
/// فلا يتكرّر فرعٌ لكلّ مصنّع في كلّ موضع.
abstract class OltGetTables {
  const OltGetTables();

  static OltGetTables? of(OltProfile p) => switch (p.vendor) {
        OltVendor.hsgq => const _Hsgq(),
        OltVendor.cdata => const _Cdata(),
        OltVendor.nscrtv => const _Nscrtv(),
        OltVendor.huawei => const _Huawei(),
        _ => null,
      };

  Future<VsolOltStats> fetchStats(
    OltGet get, {
    required OltProfile profile,
    String? sysDescr,
    String? sysName,
    Duration? uptime,
    bool withCounters = false,
    void Function(VsolOltStats partial)? onPartialReady,
    String? host,
    OltWalk? walk,
  });

  Future<({VsolOltStats stats, int unknown})?> refreshStatus(OltGet get, VsolOltStats previous, {OltWalk? walk});

  Future<Map<int, bool>?> statusOf(OltGet get, Iterable<int> idx, {bool Function()? isCancelled});

  Future<Map<int, String>?> names(OltGet get, Iterable<int> idx, {bool Function()? isCancelled});

  Future<Map<int, BdcomOnuReading>> identities(OltGet get, Iterable<int> idx, {bool Function()? isCancelled});

  Future<Map<int, BdcomOnuReading>> readings(OltGet get, Iterable<int> online, {bool Function()? isCancelled});

  Future<Map<int, double>?> rxOnly(OltGet get, Iterable<int> online, {bool Function()? isCancelled});

  Future<BdcomChassis> chassis(OltGet get);
}

class _Hsgq extends OltGetTables {
  const _Hsgq();

  @override
  Future<VsolOltStats> fetchStats(OltGet get,
          {required OltProfile profile,
          String? sysDescr,
          String? sysName,
          Duration? uptime,
          bool withCounters = false,
          void Function(VsolOltStats partial)? onPartialReady,
          String? host,
          OltWalk? walk}) =>
      HsgqOlt.fetchStats(get,
          profile: profile,
          sysDescr: sysDescr,
          sysName: sysName,
          uptime: uptime,
          withCounters: withCounters,
          onPartialReady: onPartialReady,
          host: host);

  @override
  Future<({VsolOltStats stats, int unknown})?> refreshStatus(OltGet get, VsolOltStats previous, {OltWalk? walk}) =>
      HsgqOlt.refreshStatus(get, previous);

  @override
  Future<Map<int, bool>?> statusOf(OltGet get, Iterable<int> idx, {bool Function()? isCancelled}) =>
      HsgqOlt.statusOf(get, idx, isCancelled: isCancelled);

  @override
  Future<Map<int, String>?> names(OltGet get, Iterable<int> idx, {bool Function()? isCancelled}) =>
      HsgqOlt.names(get, idx, isCancelled: isCancelled);

  @override
  Future<Map<int, BdcomOnuReading>> identities(OltGet get, Iterable<int> idx, {bool Function()? isCancelled}) =>
      HsgqOlt.identities(get, idx, isCancelled: isCancelled);

  @override
  Future<Map<int, BdcomOnuReading>> readings(OltGet get, Iterable<int> online, {bool Function()? isCancelled}) =>
      HsgqOlt.readings(get, online, isCancelled: isCancelled);

  @override
  Future<Map<int, double>?> rxOnly(OltGet get, Iterable<int> online, {bool Function()? isCancelled}) =>
      HsgqOlt.rxOnly(get, online, isCancelled: isCancelled);

  @override
  Future<BdcomChassis> chassis(OltGet get) => HsgqOlt.chassis(get);
}

class _Cdata extends OltGetTables {
  const _Cdata();

  @override
  Future<VsolOltStats> fetchStats(OltGet get,
          {required OltProfile profile,
          String? sysDescr,
          String? sysName,
          Duration? uptime,
          bool withCounters = false,
          void Function(VsolOltStats partial)? onPartialReady,
          String? host,
          OltWalk? walk}) =>
      CdataOlt.fetchStats(get,
          profile: profile,
          sysDescr: sysDescr,
          sysName: sysName,
          uptime: uptime,
          withCounters: withCounters,
          onPartialReady: onPartialReady);

  @override
  Future<({VsolOltStats stats, int unknown})?> refreshStatus(OltGet get, VsolOltStats previous, {OltWalk? walk}) =>
      CdataOlt.refreshStatus(get, previous);

  @override
  Future<Map<int, bool>?> statusOf(OltGet get, Iterable<int> idx, {bool Function()? isCancelled}) =>
      CdataOlt.statusOf(get, idx, isCancelled: isCancelled);

  @override
  Future<Map<int, String>?> names(OltGet get, Iterable<int> idx, {bool Function()? isCancelled}) =>
      CdataOlt.names(get, idx, isCancelled: isCancelled);

  @override
  Future<Map<int, BdcomOnuReading>> identities(OltGet get, Iterable<int> idx, {bool Function()? isCancelled}) =>
      CdataOlt.identities(get, idx, isCancelled: isCancelled);

  @override
  Future<Map<int, BdcomOnuReading>> readings(OltGet get, Iterable<int> online, {bool Function()? isCancelled}) =>
      CdataOlt.readings(get, online, isCancelled: isCancelled);

  @override
  Future<Map<int, double>?> rxOnly(OltGet get, Iterable<int> online, {bool Function()? isCancelled}) =>
      CdataOlt.rxOnly(get, online, isCancelled: isCancelled);

  @override
  Future<BdcomChassis> chassis(OltGet get) => CdataOlt.chassis(get);
}

class _Nscrtv extends OltGetTables {
  const _Nscrtv();

  @override
  Future<VsolOltStats> fetchStats(OltGet get,
          {required OltProfile profile,
          String? sysDescr,
          String? sysName,
          Duration? uptime,
          bool withCounters = false,
          void Function(VsolOltStats partial)? onPartialReady,
          String? host,
          OltWalk? walk}) =>
      NscrtvOlt.fetchStats(get,
          profile: profile,
          sysDescr: sysDescr,
          sysName: sysName,
          uptime: uptime,
          withCounters: withCounters,
          onPartialReady: onPartialReady);

  @override
  Future<({VsolOltStats stats, int unknown})?> refreshStatus(OltGet get, VsolOltStats previous, {OltWalk? walk}) =>
      NscrtvOlt.refreshStatus(get, previous);

  @override
  Future<Map<int, bool>?> statusOf(OltGet get, Iterable<int> idx, {bool Function()? isCancelled}) =>
      NscrtvOlt.statusOf(get, idx, isCancelled: isCancelled);

  @override
  Future<Map<int, String>?> names(OltGet get, Iterable<int> idx, {bool Function()? isCancelled}) =>
      NscrtvOlt.names(get, idx, isCancelled: isCancelled);

  @override
  Future<Map<int, BdcomOnuReading>> identities(OltGet get, Iterable<int> idx, {bool Function()? isCancelled}) =>
      NscrtvOlt.identities(get, idx, isCancelled: isCancelled);

  @override
  Future<Map<int, BdcomOnuReading>> readings(OltGet get, Iterable<int> online, {bool Function()? isCancelled}) =>
      NscrtvOlt.readings(get, online, isCancelled: isCancelled);

  @override
  Future<Map<int, double>?> rxOnly(OltGet get, Iterable<int> online, {bool Function()? isCancelled}) =>
      NscrtvOlt.rxOnly(get, online, isCancelled: isCancelled);

  @override
  Future<BdcomChassis> chassis(OltGet get) => NscrtvOlt.chassis(get);
}

class _Huawei extends OltGetTables {
  const _Huawei();

  @override
  Future<VsolOltStats> fetchStats(OltGet get,
          {required OltProfile profile,
          String? sysDescr,
          String? sysName,
          Duration? uptime,
          bool withCounters = false,
          void Function(VsolOltStats partial)? onPartialReady,
          String? host,
          OltWalk? walk}) =>
      HuaweiOlt.fetchStats(get,
          walk: walk,
          profile: profile,
          sysDescr: sysDescr,
          sysName: sysName,
          uptime: uptime,
          withCounters: withCounters,
          onPartialReady: onPartialReady);

  @override
  Future<({VsolOltStats stats, int unknown})?> refreshStatus(OltGet get, VsolOltStats previous, {OltWalk? walk}) =>
      HuaweiOlt.refreshStatus(get, previous, walk: walk);

  @override
  Future<Map<int, bool>?> statusOf(OltGet get, Iterable<int> idx, {bool Function()? isCancelled}) =>
      HuaweiOlt.statusOf(get, idx, isCancelled: isCancelled);

  @override
  Future<Map<int, String>?> names(OltGet get, Iterable<int> idx, {bool Function()? isCancelled}) =>
      HuaweiOlt.names(get, idx, isCancelled: isCancelled);

  @override
  Future<Map<int, BdcomOnuReading>> identities(OltGet get, Iterable<int> idx, {bool Function()? isCancelled}) =>
      HuaweiOlt.identities(get, idx, isCancelled: isCancelled);

  @override
  Future<Map<int, BdcomOnuReading>> readings(OltGet get, Iterable<int> online, {bool Function()? isCancelled}) =>
      HuaweiOlt.readings(get, online, isCancelled: isCancelled);

  @override
  Future<Map<int, double>?> rxOnly(OltGet get, Iterable<int> online, {bool Function()? isCancelled}) =>
      HuaweiOlt.rxOnly(get, online, isCancelled: isCancelled);

  @override
  Future<BdcomChassis> chassis(OltGet get) => HuaweiOlt.chassis(get);
}

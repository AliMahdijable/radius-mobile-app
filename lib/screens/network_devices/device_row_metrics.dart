import 'device_vitals.dart';

/// قراءاتٌ موجزة لصفّ جهازٍ في قائمة الأجهزة — من آخر فحصٍ مخزَّن.
///
/// المالك (٢٠ ديسمبر، على صورةٍ صنعها لقائمة الأجهزة: «زمن الرد خلي بيه عدد
/// المشتركين… ومعدّل CCQ ومعدّل الإشارة والباور، وتگدر ترتّب»): البطاقة
/// الكبيرة وجدول الحاسبة يعرضان هذه القراءات أصلاً (معدّل CCQ ١٥ ديسمبر،
/// إشارة السكتر عند مشتركيه [DeviceVitals.apSignalVital]). هذه تستخرجها
/// **رقماً واحداً لكلّ قياس** لصفّ القائمة وللفرز.
///
/// ⚠️ دالّةٌ نقيّة بلا كاش عمداً — تُختبَر وحدها، والكاش يُقرأ عند
/// المستدعي ([DeviceStatsCache.listDetailOf])، فلا رقمٌ قديمٌ يُعرض:
/// غياب القياس null لا صفرٌ مخترع (قاعدة المالك: «الصفر رقمٌ يكذب»).
class DeviceRowMetrics {
  const DeviceRowMetrics({this.connected, this.signal, this.ccq});

  /// عدد المتّصلين: عملاء السكتر المقروؤون (القائمة، أو عدّ القراءة الخفيفة
  /// [DeviceGlance.sectorClients])، أو مشتركو الأولت أونلاين.
  final int? connected;

  /// متوسّط الإشارة dBm (سالبة): للسكتر كيف يستقبله مشتركوه (tx أوّلاً،
  /// [PeerLink.agentSignal])، وللوصلة إشارتها هي. null بلا قراءةٍ صالحة.
  final int? signal;

  /// «معدّل CCQ» ٪: للسكتر ([DeviceGlance.sectorCcq])، أو جودة الوصلة.
  final int? ccq;

  static const empty = DeviceRowMetrics();

  bool get hasAny => connected != null || signal != null || ccq != null;

  /// يستخرجها من تفصيل آخر فحصٍ ([DeviceDetail]) — أو [empty] إن غاب.
  factory DeviceRowMetrics.of(DeviceDetail? detail) {
    if (detail == null) return empty;
    final g = detail.glance;

    // عدد المتّصلين — السكتر (عملاؤه قُرئوا فعلاً) أو الأولت (onus أونلاين).
    // ⚠️ peersKnown=false ⇒ القراءة الخفيفة لم تقرأ العملاء: لا «0 متّصل»
    // كاذب، بل غياب.
    int? connected;
    if (g.peersKnown) {
      connected = detail.peers.length;
    } else if (g.sectorClients != null) {
      // القراءة الخفيفة عدّتهم على الجهاز بلا قائمتهم (ميكروتك).
      connected = g.sectorClients;
    } else if (g.onusOnline != null) {
      connected = g.onusOnline;
    }

    // الإشارة — نقطة الوصول (سكتر) لا إشارة لها هي؛ إشارتها عند مشتركيها:
    // متوسّط [PeerLink.agentSignal] السالبة. والوصلة إشارتها هي.
    int? signal;
    if (g.isAp == true) {
      final sig = <int>[
        for (final p in detail.peers)
          if (p.agentSignal case final s? when s < 0) s,
      ];
      if (sig.isNotEmpty) {
        signal = (sig.reduce((a, b) => a + b) / sig.length).round();
      }
    } else if ((g.signal ?? 0) < 0) {
      signal = g.signal;
    }

    // CCQ — معدّل السكتر أوّلاً، وإلّا جودة الوصلة (>0 فقط — الصفر «غير
    // متوفّر» عند بعض الطُرُز).
    final ccq = g.sectorCcq ?? ((g.ccq ?? 0) > 0 ? g.ccq : null);

    return DeviceRowMetrics(connected: connected, signal: signal, ccq: ccq);
  }
}

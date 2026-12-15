import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/olt_profile.dart';
import '../../../core/util/bidi.dart';
import '../../../core/widgets/fit_line.dart';
import '../../../core/widgets/width_switch.dart';
import '../../../models/network_device.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../device_check_text.dart';
import '../device_vitals.dart';
import '_grade.dart';
import 'brand_badge.dart';
import 'desk_device_kit.dart' show deskUptimeAr;
import 'device_image.dart';
import '../device_web_logins.dart';
import 'device_ip_link.dart';
import '../../../widgets/company_tag.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «البطاقات الكبيرة» بقسم الأجهزة — بدل «النظرة العامّة» (المالك ٣١ أكتوبر: «نظرة عامه ع الاجهز نلغيها ونستبدل بدالها تغير
/// نوع العرض مثل الي بالحاسوب، نخلي عرض كارتات كبار بيها المعلومات المهمّة وملوّنة: للسكتر المعلومات الحسّاسة وعدد المتصلين
/// وتفاصيلهن بشكل مختصر، السويجات، اللنكات، الأولتي… بدقّة»).
///
/// ── ما تحمله البطاقة ───────────────────────────────────────────────
/// لونُ **دورها** (سكتر · لنك · سويتش · أولت · راوتر) في رأسها ومربّع أيقونتها — ومعه اسمه دائماً، فلا يحمل اللون المعنى وحده.
/// ثلاث خاناتٍ كبيرة بأهمّ أرقام الدور ملوّنةً بسلّم [Grade] نفسه، ثمّ قسمٌ مختصر بتفاصيل الدور (أضعف المتّصلين، أرقام الوصلة،
/// المنافذ، منافذ PON)، ثمّ سطر المرور ومدّة التشغيل وعمر القراءة.
///
/// ⚠️ كلّ رقمٍ من حمولة الجلسة نفسها ([DeviceGlance] · [DeviceDetail]) — لا جلسة إضافيّة هنا. وما لا يقرؤه الجهاز «—» لا صفر،
/// وقائمةٌ لم تُقرأ بعد («…») غير قائمةٍ فارغة («لا متّصلين الآن»).

/// دور الجهاز: لونه وأيقونته واسمه. الأولت بـ[OltProfile] (سجلّاتٌ قديمة `vsol`/`other` وطرازها يقول BDCOM…)، وغيره بنوعه.
enum DeviceRole {
  sector('sector', 'سكتر'),
  link('link', 'لنك'),
  switchRole('switch', 'سويتش'),
  olt('olt', 'أولت'),
  router('router', 'راوتر'),
  other('other', 'جهاز');

  const DeviceRole(this.key, this.label);
  final String key;
  final String label;

  IconData get icon => switch (this) {
        DeviceRole.olt => LucideIcons.cable300,
        DeviceRole.other => LucideIcons.circuitBoard300,
        _ => TypeIcon.iconFor(key),
      };

  /// الدور الذي تُعرض به البطاقة: المسجّل، إلّا جهاز بثٍّ يعمل AP وعليه أكثر من لاسلكيٍّ متّصل فهو سكتر أيّاً كان نوعه المسجّل
  /// (المالك ٣١ أكتوبر: «اجهزه البث الي تكون ap اكثر من وايرلس متصل بجهاز واحد مثلا مايكروتيك يوبنتي» — «سكتر 1» عنده مسجّلٌ
  /// «راوتر» فلم تظهر متّصلوه). والأولت يبقى أولتاً.
  static DeviceRole live(NetworkDevice d, DeviceDetail? detail) {
    final base = of(d);
    if (base == DeviceRole.olt || base == DeviceRole.sector) return base;
    if (detail != null && detail.glance.isAp == true && detail.peers.length >= 2) return DeviceRole.sector;
    return base;
  }

  static DeviceRole of(NetworkDevice d) {
    if (OltProfile.fromDevice(d).opensOltPanel) return DeviceRole.olt;
    return switch (d.type) {
      'sector' || 'ap' => DeviceRole.sector,
      'link' => DeviceRole.link,
      'switch' => DeviceRole.switchRole,
      'router' => DeviceRole.router,
      // سجلٌّ بلا نوعٍ مختار: سسكو سويتشٌ في كلّ ما نراه منه.
      _ => d.brand == 'cisco' ? DeviceRole.switchRole : DeviceRole.other,
    };
  }
}

/// حالة الجهاز من جولة الفحص (TCP/SNMP/ping) — شارة البطاقة. نُقلت من «النظرة العامّة» كما هي.
class DeviceLiveStatus {
  DeviceLiveStatus._();

  /// أرضيّة مطلقة: تحت هذه لا يُوصف جهاز بالبطء مهما بلغ وسيط جولته.
  /// شبكةٌ كلّها تحت ٨٠ms شبكةٌ سليمة، ولو تفاوتت أضعافاً.
  static const slowFloorMs = 80;

  /// كم ضِعفاً من الوسيط يُعدّ شذوذاً.
  static const slowFactor = 2;

  /// هل هذا الجهاز بطيءٌ **قياساً بأقرانه في الجولة نفسها**؟
  ///
  /// ⚠️ لا عتبة مطلقة. الجولة تفحص العشرات معاً، فيحمل كلّ رقم إزاحةَ ازدحامٍ مشتركة — وعتبةٌ ثابتة تُسمّي الجميع بطيئاً أو
  /// لا أحد. المقارنة بالوسيط تُسقط الإزاحة وتُبقي التمايز.
  static bool isSlow(int? ms, int? medianMs) {
    if (ms == null || ms < slowFloorMs) return false;
    if (medianMs == null || medianMs <= 0) return false;
    return ms >= medianMs * slowFactor;
  }

  /// النغمة من الحالة وزمن الاستجابة معاً.
  static AppTone toneFor(String status, int? ms, int? medianMs) {
    if (status == 'offline') return AppTone.danger;
    if (status == 'unknown') return AppTone.neutral;
    if (isSlow(ms, medianMs)) return AppTone.warning;
    return AppTone.success;
  }

  static String labelFor(String status, int? ms, int? medianMs) => switch (status) {
        'offline' => tl('غير متّصل'),
        'unknown' => tl('لم يُفحص'),
        _ => ms == null ? tl('حيّ') : (isSlow(ms, medianMs) ? tl('بطيء · {0}ms', [ms]) : '${ms}ms'),
      };

  /// «منذ ٤ دقائق» — من `status_since` الذي يتحرّك عند التحوّل فقط.
  static String? sinceText(DateTime? since, {DateTime? now}) => NetworkDeviceLabels.since(since, now: now);
}

/// البطاقة الكبيرة — عرضٌ خالص: الحالة تأتي من [state] (البطاقة الحيّة تملؤها، والاختبارات تبذرها).
class DeviceBigCard extends StatelessWidget {
  const DeviceBigCard({
    super.key,
    required this.device,
    required this.state,
    this.medianMs,
    this.onOpen,
    this.rows = 4,
    this.now,
    this.companyKey,
  });

  final NetworkDevice device;
  final VitalsState state;
  final int? medianMs;
  final VoidCallback? onOpen;

  /// «كل الشركات»: شركة الجهاز — شارتها تحت عنوانه.
  final String? companyKey;

  /// كم سطراً في قسم التفاصيل (متّصلون/منافذ/PON) قبل «و N آخرين».
  final int rows;

  /// «الآن» لعمر القراءة — للاختبار.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final role = DeviceRole.live(device, state.detail);
    final down = device.lastStatus == 'offline';
    final tone = DeviceLiveStatus.toneFor(device.lastStatus, device.lastResponseMs, medianMs);
    final radius = BorderRadius.circular(R.lg);
    return Container(
      decoration: Look.decor(BoxDecoration(
        color: down ? AppTone.danger.softBg : AppColors.surface,
        borderRadius: radius,
        border: Border.all(color: down ? AppTone.danger.softBorder : AppColors.border),
        // ارتفاعٌ هادئ (ظلّ بطاقات الحاسبة) — المالك يريد البطاقة «بحدّ وظلّ» لا أرقاماً على الخلفيّة.
        boxShadow: AppColors.isDark ? Sh.deskRestDark : Sh.deskRest,
      )),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onOpen,
          borderRadius: radius,
          child: ClipRRect(
            borderRadius: radius,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Header(
                  device: device,
                  role: role,
                  tone: tone,
                  medianMs: medianMs,
                  down: down,
                  companyKey: companyKey,
                  voltage: down ? null : state.detail?.glance.voltage,
                ),
                if (down)
                  _DownLine(device: device, now: now)
                else ...[
                  _Body(device: device, role: role, state: state, rows: rows),
                  _Footer(state: state, now: now),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════ الرأس ═══════════════════════════════

class _Header extends StatelessWidget {
  const _Header({
    required this.device,
    required this.role,
    required this.tone,
    required this.medianMs,
    required this.down,
    this.companyKey,
    this.voltage,
  });
  final NetworkDevice device;
  final DeviceRole role;
  final AppTone tone;
  final int? medianMs;
  final bool down;
  final String? companyKey;

  /// فولتيّة الجهاز كما قرأها (مايكروتك وما يقرؤه الخادم) — بجانب عنوانه في الرأس لكلّ دور (٨ نوفمبر — المالك: «بعرض الاجهزه
  /// بشكل كارات كبيره… لازم الفولتيه»)، لا خانةً رابعة ولا سطراً يكبّر البطاقة. ما لا يقرؤه الجهاز لا يظهر (لا صفر).
  final double? voltage;

  @override
  Widget build(BuildContext context) {
    // بلا ألوان أدوار (المالك ٣١ أكتوبر: «الالوان الكارتات الغيها لان صايره نشاز») — الدور اسمٌ وأيقونة، واللون للحالة وحدها.
    return Container(
      color: down ? null : AppColors.surfaceSunken,
      padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, Sp.md),
      child: Row(
        children: [
          // صورة الجهاز (بلاغ ٢٠٢٦-٠٩-٠٢: «صورة الجهاز مو معروضة») وشارة دوره بلونه في زاويتها.
          SizedBox(
            width: 48,
            height: 48,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: Container(
                    decoration: Look.decor(BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(R.md),
                      border: Border.all(color: AppColors.border),
                    )),
                    padding: const EdgeInsets.all(3),
                    child: DeviceImage(brand: device.brand, model: device.model, size: 40),
                  ),
                ),
                PositionedDirectional(
                  bottom: -4,
                  end: -4,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: AppColors.brand,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.surface, width: 2),
                    ),
                    child: Icon(role.icon, size: 11, color: AppColors.onBrand),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // الاسم بسطرين، والفولتيّة تنزل لسطرٍ ثانٍ (بلا فاصل) حين لا يتّسع الصفّ فلا يُقصّ العنوان (V4 — أضيق شاشة ×١٫٢:
                // «10.7…»)؛ بالعرض المعتاد سطرٌ واحد كما كان حرفاً.
                Text(device.name, style: AppType.cardTitleBold(), maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 3),
                _subtitle(context),
                if (companyKey != null) ...[
                  const SizedBox(height: 4),
                  CompanyTag(companyKey: companyKey!),
                ],
              ],
            ),
          ),
          const SizedBox(width: Sp.sm),
          _StatusPill(tone: tone, text: DeviceLiveStatus.labelFor(device.lastStatus, device.lastResponseMs, medianMs)),
        ],
      ),
    );
  }

  /// «الدور · العنوان · ⚡الفولتيّة»: سطرٌ واحد حين يتّسع (كما كان)، وإلّا الفولتيّة بسطرٍ تحته.
  Widget _subtitle(BuildContext context) {
    final volt = voltage != null && voltage! > 0 ? iso('${voltage!.toStringAsFixed(1)}V') : null;
    final roleText = Text(role.label, style: AppType.pillBold(color: AppColors.textMid));
    final dot = Text(' · ', style: AppType.muted());
    // العنوان رابطٌ يفتح صفحة الجهاز داخل التطبيق (المالك ٣٠ أكتوبر، ٧ ديسمبر)، والمطوّل ينسخه.
    final ip = Flexible(child: DeviceIpLink(device.ip, title: device.name, logins: DeviceWebSavedLogins.ofDevice(device), style: AppType.muted()));
    final voltParts = volt == null
        ? const <Widget>[]
        : <Widget>[
            Icon(LucideIcons.zap300, size: 12, color: Grade.voltage(voltage).fill),
            const SizedBox(width: 2),
            Text(volt, key: const ValueKey('big-card-voltage'), style: AppType.pillBold(color: Grade.voltage(voltage).fill)),
          ];
    final wide = Row(children: [roleText, dot, ip, if (volt != null) dot, ...voltParts]);
    if (volt == null) return wide;
    final base = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    double w(String text, TextStyle st) {
      final tp = TextPainter(text: TextSpan(text: text, style: base.merge(st)), textDirection: dir, textScaler: scaler, maxLines: 1)
        ..layout();
      final x = tp.width;
      tp.dispose();
      return x;
    }

    final need = w(role.label, AppType.pillBold()) + 2 * w(' · ', AppType.muted()) + w(device.ip, AppType.muted()) + 12 + 2 +
        w(volt, AppType.pillBold()) + 1;
    return WidthSwitch(
      fits: (width) => need <= width,
      wide: wide,
      narrow: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [roleText, dot, ip]),
          const SizedBox(height: 2),
          Row(mainAxisSize: MainAxisSize.min, children: voltParts),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.tone, required this.text});
  final AppTone tone;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xxs + 1),
      decoration: Look.decor(BoxDecoration(
        color: tone == AppTone.neutral ? AppColors.surface : tone.softBg,
        borderRadius: BorderRadius.circular(R.pill),
        border: Border.all(color: tone.softBorder),
      )),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 7, height: 7, decoration: BoxDecoration(color: tone.fill, shape: BoxShape.circle)),
          const SizedBox(width: Sp.x6),
          Text(iso(text), style: AppType.pillBold(color: tone.fill)),
        ],
      ),
    );
  }
}

/// المعطّل: سطرٌ واحد بلا خانات — لا معنى لقراءة معالجٍ لجهازٍ لا يردّ، و«آخر ظهور» أنفع. سطرٌ لا صندوق: حين تسقط منطقةٌ
/// كاملة تصير الشاشة صناديق فارغة.
class _DownLine extends StatelessWidget {
  const _DownLine({required this.device, this.now});
  final NetworkDevice device;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final since = DeviceLiveStatus.sinceText(device.statusSince, now: now);
    final fill = AppTone.danger.fill;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.md, 0, Sp.md, Sp.md),
      child: Row(
        children: [
          Icon(LucideIcons.clock300, size: 13, color: fill),
          const SizedBox(width: Sp.xs),
          Expanded(
            child: Text(
              since == null ? tl('لا يردّ على الفحص') : tl('آخر ظهور {0}', [since]),
              style: AppType.labelBold(color: fill),
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════ الجسم ═══════════════════════════════

class _Body extends StatelessWidget {
  const _Body({required this.device, required this.role, required this.state, required this.rows});
  final NetworkDevice device;
  final DeviceRole role;
  final VitalsState state;
  final int rows;

  @override
  Widget build(BuildContext context) {
    final detail = state.detail;
    final vitals = state.vitals;

    // لا قراءة بعد: السبب الصريح (بلا بيانات دخول، اختر SNMP…) أو «يقرأ…».
    if (vitals == null && detail == null) {
      final err = state.error;
      // يردّ على الفحص وقراءته تفشل ⇒ إعداداته لا الجهاز (المالك ١ نوفمبر) — سطرٌ تحذيريّ يقول ما يُراجَع.
      final settings = tlIs(err, 'تعذّر الاتّصال') && device.lastStatus == 'online';
      return Padding(
        padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, Sp.xs),
        child: err != null
            ? (settings
                ? _Notice(icon: LucideIcons.triangleAlert300, text: DeviceCheckText.settingsLine(device), tone: AppTone.warning)
                : _Notice(icon: tlIs(err, 'بلا بيانات دخول') ? LucideIcons.keyRound300 : LucideIcons.info300, text: _noticeText(err)))
            : _Tiles(tiles: [for (final t in _pendingTiles(role)) t]),
      );
    }

    final g = detail?.glance ?? const DeviceGlance();
    final tiles = _tilesFor(role, g, detail, vitals ?? const []);
    final section = _sectionFor(role, g, detail);
    return Opacity(
      // القيم القديمة تبهت أثناء التحديث بدل أن تختفي.
      opacity: state.loading && state.at == null ? 0.55 : 1,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _Tiles(tiles: tiles),
            if (section != null) ...[const SizedBox(height: Sp.md), section],
          ],
        ),
      ),
    );
  }

  static String _noticeText(String err) => switch (tlAr(err)) {
        'بلا بيانات دخول' => tl('أضف بيانات الدخول من تعديل الجهاز لتظهر قراءته الحيّة'),
        'لا مقاييس لهذه العلامة' => tl('لا قراءة حيّة لهذا النوع — الحالة وزمن الاستجابة فقط'),
        'تعذّر الاتّصال' => tl('تعذّر الاتّصال بالجهاز — يعيد المحاولة تلقائيّاً'),
        // ٥ نوفمبر: خارج شبكة الوكيل / «وضع VPN» — الحال أعلاه من الـVPN، والأرقام الحيّة من موبايلك حين ترجع
        DeviceVitals.offNetworkReason => tl('خارج شبكتك — الحالة من الـVPN، والقراءة الحيّة حين تعود إلى شبكتك'),
        _ => err,
      };

  // ── الخانات الثلاث لكلّ دور ──────────────────────────────────────

  List<_TileData> _pendingTiles(DeviceRole role) => switch (role) {
        DeviceRole.sector => [
            _TileData.pending(tl('المتّصلون'), LucideIcons.users300),
            _TileData.pending(tl('متوسّط الإشارة'), LucideIcons.signal300),
            _TileData.pending(tl('أضعف إشارة'), LucideIcons.signalLow300),
          ],
        DeviceRole.link => [
            _TileData.pending(tl('الإشارة'), LucideIcons.signal300),
            _TileData.pending(tl('الجودة'), LucideIcons.activity300),
            _TileData.pending(tl('سرعة الربط'), LucideIcons.gauge300),
          ],
        DeviceRole.switchRole => [
            _TileData.pending(tl('المنافذ'), LucideIcons.network300),
            _TileData.pending(tl('الأعلى حِملاً'), LucideIcons.arrowDownUp300),
            _TileData.pending(tl('المعالج'), LucideIcons.cpu300),
          ],
        DeviceRole.olt => [
            _TileData.pending(tl('المشتركون'), LucideIcons.users300),
            _TileData.pending(tl('منافذ PON'), LucideIcons.splitSquareVertical300),
            _TileData.pending(tl('المعالج'), LucideIcons.cpu300),
          ],
        _ => [
            _TileData.pending(tl('المعالج'), LucideIcons.cpu300),
            _TileData.pending(tl('الذاكرة'), LucideIcons.memoryStick300),
            _TileData.pending(tl('الحرارة'), LucideIcons.thermometer300),
          ],
      };

  List<_TileData> _tilesFor(DeviceRole role, DeviceGlance g, DeviceDetail? detail, List<Vital> vitals) {
    final peers = detail?.peers ?? const <PeerLink>[];
    switch (role) {
      case DeviceRole.sector:
        // سكتر يعمل محطّةً (أو بلا جدول عملاء): أرقام وصلته هو.
        if (g.isAp == false || (!g.peersKnown && peers.isEmpty && g.signal != null)) return _linkTiles(g, peers);
        final sig = [for (final p in peers) if (p.agentSignal != null) p.agentSignal!];
        final avg = sig.isEmpty ? null : (sig.reduce((a, b) => a + b) / sig.length).round();
        final worst = sig.isEmpty ? null : sig.reduce((a, b) => a < b ? a : b);
        final known = g.peersKnown || peers.isNotEmpty;
        return [
          known
              ? _TileData(tl('المتّصلون'), LucideIcons.users300, '${peers.length}', null,
                  peers.isEmpty ? AppTone.warning : AppTone.brand,
                  // «معدّل CCQ» للسكتر (١٥ ديسمبر) — ما يحسبه الجهاز ([DeviceGlance.sectorCcq])؛ مجهولٌ ⇒ لا سطر
                  foot: g.sectorCcq == null ? null : tl('معدّل CCQ {0}٪', [g.sectorCcq]))
              : _TileData.pending(tl('المتّصلون'), LucideIcons.users300),
          avg == null
              ? _TileData.empty(tl('متوسّط الإشارة'), LucideIcons.signal300, measuring: !known)
              : _TileData(tl('متوسّط الإشارة'), LucideIcons.signal300, '$avg', 'dBm', Grade.signal(avg)),
          worst == null
              ? _TileData.empty(tl('أضعف إشارة'), LucideIcons.signalLow300, measuring: !known)
              : _TileData(tl('أضعف إشارة'), LucideIcons.signalLow300, '$worst', 'dBm', Grade.signal(worst)),
        ];
      case DeviceRole.link:
        return _linkTiles(g, peers);
      case DeviceRole.switchRole:
        final ports = _wired(detail?.ports);
        final up = ports.where((p) => p.up).length;
        final busiest = _busiest(ports);
        return [
          ports.isEmpty
              ? _TileData.empty(tl('المنافذ'), LucideIcons.network300)
              : _TileData(tl('المنافذ'), LucideIcons.network300, '$up', '/${ports.length}', AppTone.brand),
          busiest == null
              ? _TileData.empty(tl('الأعلى حِملاً'), LucideIcons.arrowDownUp300, measuring: ports.any((p) => p.up))
              : _TileData(tl('الأعلى حِملاً'), LucideIcons.arrowDownUp300, _bpsValue(busiest.total), _bpsUnit(busiest.total),
                  AppTone.info, foot: busiest.port.name),
          _thirdTile(g, vitals),
        ];
      case DeviceRole.olt:
        // خانات الأولت هي خانات بطاقته في كلّ القسم (oltProbeResult) — لا حسابٌ ثانٍ يختلف.
        return [for (final v in vitals) _TileData.fromVital(v)];
      case DeviceRole.router:
      case DeviceRole.other:
        return [for (final v in vitals) _TileData.fromVital(v)];
    }
  }

  List<_TileData> _linkTiles(DeviceGlance g, List<PeerLink> peers) {
    // الطرف الآخر وحده في جدول المحطّة — إشارته وجودته هي الوصلة (ميكروتك محطّةً تُعيدها في glance نفسها).
    final peer = peers.length == 1 ? peers.first : null;
    // طرف الوصلة المرسل (نقطة وصولٍ بمحطّةٍ واحدة): إشارتها كيف تستقبلنا محطّتها (tx) أوّلاً والـrx تحتها — كبطاقة السكتر والبرج
    // والفحص الشامل (٢٦ نوفمبر: «اكو اجهزه بث ubntu هم لازم تصلح هلشي»). المحطّة: إشارتها هي.
    final txEnd = g.isAp == true && (peer?.txSignal ?? 0) < 0 ? peer!.txSignal : null;
    final signal = txEnd ?? g.signal ?? peer?.signal;
    final rxFoot = txEnd != null && (peer?.signal ?? 0) < 0 && peer!.signal != txEnd ? 'rx ${peer.signal}' : null;
    final ccq = g.ccq ?? peer?.ccq;
    int? pos(int? v) => v != null && v > 0 ? v : null;
    final rx = pos(g.rxRateMbps ?? peer?.rxRate);
    final tx = pos(g.txRateMbps ?? peer?.txRate);
    // رقمٌ واحد كبير: الاستقبال إن عُرف وإلّا الإرسال، والآخر تحته حين يُعرف الاثنان (لا نسخه).
    final rate = rx ?? tx;
    final _TileData quality;
    if (ccq != null && ccq > 0) {
      quality = _TileData(tl('الجودة CCQ'), LucideIcons.activity300, '$ccq', '%', Grade.percentHigherBetter(ccq));
    } else if (g.snr != null) {
      quality = _TileData('SNR', LucideIcons.activity300, '${g.snr}', 'dB', Grade.snr(g.snr));
    } else if (g.signalPct != null) {
      quality = _TileData(tl('جودة الإشارة'), LucideIcons.activity300, '${g.signalPct}', '%', Grade.percentHigherBetter(g.signalPct));
    } else {
      quality = _TileData.empty(tl('الجودة'), LucideIcons.activity300);
    }
    return [
      signal == null || signal == 0
          ? _TileData.empty(tl('الإشارة'), LucideIcons.signal300)
          : _TileData(tl('الإشارة'), LucideIcons.signal300, '$signal', 'dBm', Grade.signal(signal), foot: rxFoot),
      quality,
      rate == null
          ? _TileData.empty(tl('سرعة الربط'), LucideIcons.gauge300)
          : _TileData(tl('سرعة الربط'), LucideIcons.gauge300, '$rate', 'Mbps', Grade.speedMbps(rate),
              foot: (rx != null && tx != null) ? tl('إرسال {0}', [tx]) : null),
    ];
  }

  /// الخانة الثالثة للسويتش: استهلاك PoE حين يقرؤه (netPower)، وإلّا الحرارة، وإلّا المعالج.
  _TileData _thirdTile(DeviceGlance g, List<Vital> vitals) {
    if (g.poeWatts != null) {
      return _TileData(tl('استهلاك PoE'), LucideIcons.plug300, g.poeWatts!.toStringAsFixed(1), 'W', AppTone.info);
    }
    if (g.temp != null) {
      return _TileData(g.tempIsCpu ? tl('حرارة المعالج') : tl('الحرارة'), LucideIcons.thermometer300, '${g.temp}', '°',
          Grade.temperature(g.temp, cpuSensor: g.tempIsCpu));
    }
    if (g.cpu != null) return _TileData(tl('المعالج'), LucideIcons.cpu300, '${g.cpu}', '%', Grade.percentLowerBetter(g.cpu));
    return vitals.isNotEmpty ? _TileData.fromVital(vitals.first) : _TileData.empty(tl('المعالج'), LucideIcons.cpu300);
  }

  // ── قسم التفاصيل لكلّ دور ────────────────────────────────────────

  Widget? _sectionFor(DeviceRole role, DeviceGlance g, DeviceDetail? detail) {
    final peers = detail?.peers ?? const <PeerLink>[];
    final ports = _wired(detail?.ports);
    switch (role) {
      case DeviceRole.sector:
        if (g.isAp == false) return _LinkFacts(g: g, peers: peers);
        if (!g.peersKnown && peers.isEmpty) return null;
        return _PeersSection(peers: peers, rows: rows, label: detail?.peersLabel ?? tl('المتّصلون'));
      case DeviceRole.link:
        return _LinkFacts(g: g, peers: peers);
      case DeviceRole.switchRole:
        if (ports.isEmpty) return null;
        return _PortsSection(ports: ports, rows: rows, map: true);
      case DeviceRole.olt:
        if (g.pons.isEmpty) return null;
        return _PonSection(g: g, rows: rows);
      case DeviceRole.router:
      case DeviceRole.other:
        final facts = <_Fact>[
          if (g.ppp != null) _Fact(tl('جلسات PPP'), '${g.ppp}', LucideIcons.users300),
          // الفولتيّة في رأس البطاقة لكلّ دور (٨ نوفمبر) — لا تُكرَّر هنا
          if (g.poeWatts != null) _Fact('PoE', '${g.poeWatts!.toStringAsFixed(1)} W', LucideIcons.plug300),
        ];
        final hasPorts = ports.any((p) => p.up);
        if (facts.isEmpty && !hasPorts && peers.isEmpty) return null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (facts.isNotEmpty) _FactsWrap(facts: facts),
            if (facts.isNotEmpty && hasPorts) const SizedBox(height: Sp.sm),
            if (hasPorts) _PortsSection(ports: ports, rows: rows > 3 ? 3 : rows, map: false),
            if (!hasPorts && peers.isNotEmpty) _PeersSection(peers: peers, rows: rows > 3 ? 3 : rows, label: detail!.peersLabel),
          ],
        );
    }
  }
}

/// منافذ الإيثرنت الفعليّة وحدها (لا جلسات PPP ولا أنفاق ولا جسر ولا VLAN ولا لاسلكيّ — «سيرفر التوزيع» عرض ١٤٣ منفذاً
/// أغلبها pppoe-in). جهازٌ لا يُعرف نوع واجهاته (كلّها غير معلَّمة) يبقى بها كلّها.
List<PortTraffic> _wired(List<PortTraffic>? ports) {
  final all = ports ?? const <PortTraffic>[];
  final wired = [for (final p in all) if (p.physical) p];
  return wired.isEmpty ? all : wired;
}

/// أعلى منفذٍ حِملاً بمعدّلٍ معروف (لا مجموع المنافذ: الجسر والإيثر واللاسلكيّ تحمل المرور نفسه فيُعدّ مرّتين).
({PortTraffic port, int total})? _busiest(List<PortTraffic> ports) {
  ({PortTraffic port, int total})? best;
  for (final p in ports) {
    if (p.rxBps == null && p.txBps == null) continue;
    final t = (p.rxBps ?? 0) + (p.txBps ?? 0);
    if (best == null || t > best.total) best = (port: p, total: t);
  }
  return best;
}

String _bpsValue(int bps) {
  if (bps < 1000000) return (bps / 1000).toStringAsFixed(0);
  if (bps < 1000000000) return (bps / 1000000).toStringAsFixed(bps < 100000000 ? 1 : 0);
  return (bps / 1000000000).toStringAsFixed(2);
}

String _bpsUnit(int bps) => bps < 1000000 ? 'Kbps' : (bps < 1000000000 ? 'Mbps' : 'Gbps');

String _bpsShort(int? bps) => bps == null ? '—' : '${_bpsValue(bps)} ${_bpsUnit(bps)}';

// ═══════════════════════════════ الخانات ═══════════════════════════════

@immutable
class _TileData {
  const _TileData(this.label, this.icon, this.value, this.unit, this.tone, {this.foot});
  const _TileData.pending(this.label, this.icon)
      : value = '…',
        unit = null,
        tone = AppTone.neutral,
        foot = null;
  const _TileData.empty(this.label, this.icon, {bool measuring = false})
      : value = measuring ? '…' : '—',
        unit = null,
        tone = AppTone.neutral,
        foot = null;

  factory _TileData.fromVital(Vital v) => _TileData(v.label, v.icon, v.value, tlIs(v.unit, '٪') ? '%' : v.unit, v.tone);

  final String label;
  final IconData icon;
  final String value;
  final String? unit;
  final AppTone tone;
  final String? foot;
}

class _Tiles extends StatelessWidget {
  const _Tiles({required this.tiles});
  final List<_TileData> tiles;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < tiles.length; i++) ...[
            if (i > 0) const SizedBox(width: Sp.sm),
            Expanded(child: _Tile(tiles[i])),
          ],
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.t);
  final _TileData t;

  @override
  Widget build(BuildContext context) {
    final neutral = t.tone == AppTone.neutral;
    final fg = neutral ? AppColors.textHi : t.tone.fill;
    return Container(
      padding: const EdgeInsets.fromLTRB(Sp.sm, Sp.sm, Sp.sm, Sp.sm),
      decoration: BoxDecoration(
        color: neutral ? AppColors.surfaceSunken : t.tone.softBg,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: neutral ? AppColors.border : t.tone.softBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            Icon(t.icon, size: 13, color: neutral ? AppColors.textMid : t.tone.fill),
            const SizedBox(width: Sp.xs),
            // التسمية تصغر لتتّسع بالخانة الضيّقة («سرعة ال…» بأضيق شاشة) — بالعرض المعتاد كما هي
            // سطران حين لا يتّسع (أضيق شاشة بخطٍّ عريض: «متوسّط الإشارة») — بالعرض المعتاد سطرٌ واحد كما كان
            Expanded(
              child: Text(t.label, style: AppType.micro(color: AppColors.textMid), maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
          ]),
          const SizedBox(height: Sp.x6),
          // ⚠️ اتّجاهٌ صريح: الرقم ووحدته وحدةٌ لاتينيّة داخل صفحةٍ عربيّة — بلا هذا يظهر «٪ ٣٤» بدل «٣٤٪».
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: t.value, style: AppType.daysNumber(color: fg)),
                    if (t.unit != null) TextSpan(text: ' ${t.unit}', style: AppType.microBold(color: fg)),
                  ]),
                  maxLines: 1,
                ),
              ),
            ),
          ),
          if (t.foot != null) ...[
            const SizedBox(height: 2),
            FitLine(child: Text(iso(t.foot!), style: AppType.daysWord(color: AppColors.textLow), maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        ],
      ),
    );
  }
}

// ═══════════════════════════════ الأقسام ═══════════════════════════════

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.trailing});
  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.x6),
      child: Row(children: [
        Expanded(
          child: Text(text, style: AppType.labelBold(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        if (trailing != null) Text(iso(trailing!), style: AppType.micro(color: AppColors.textLow)),
      ]),
    );
  }
}

/// المتّصلون — **الأضعف أوّلاً**، باختصار: الاسم وإشارته، وتحتهما CCQ والسرعتان، خليّتان بالسطر (المالك ٣١ أكتوبر: «جالب بي
/// المتصلين اسمائهم واشارته وبشكل مختصر»؛ ثمّ ٤ نوفمبر: «جاي يعرض فقط اشاره المفترض ccq وريت هم»). من يراقب سكتراً يريد من يوشك
/// أن ينقطع، لا من إشارته ممتازة.
class _PeersSection extends StatelessWidget {
  const _PeersSection({required this.peers, required this.rows, required this.label});
  final List<PeerLink> peers;

  /// أسطر الخلايا (خليّتان بالسطر).
  final int rows;
  final String label;

  @override
  Widget build(BuildContext context) {
    if (peers.isEmpty) {
      return _Notice(icon: LucideIcons.userX300, text: tl('لا متّصلين الآن'));
    }
    final sorted = [...peers]..sort((a, b) => (a.agentSignal ?? 0).compareTo(b.agentSignal ?? 0));
    final shown = sorted.take(rows * 2).toList();
    final more = peers.length - shown.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _SectionTitle(tl('{0} · الأضعف أوّلاً', [label]), trailing: '${peers.length}'),
        for (var i = 0; i < shown.length; i += 2)
          Padding(
            padding: const EdgeInsets.only(bottom: Sp.x6),
            child: Row(
              children: [
                Expanded(child: _PeerCell(shown[i])),
                const SizedBox(width: Sp.x6),
                Expanded(child: i + 1 < shown.length ? _PeerCell(shown[i + 1]) : const SizedBox.shrink()),
              ],
            ),
          ),
        if (more > 0) _MoreLine(more == 1 ? tl('وواحدٌ آخر') : tl('و{0} آخرون', [more])),
      ],
    );
  }
}

/// خليّة متّصل: اسمه (الأطول يُقصّ) وإشارته بلون سلّمها، وتحتهما جودة الربط CCQ وسرعتاه ↓↑ كلوحة الجهاز (يوبيكويتي
/// ومايكروتك — المالك ٤ نوفمبر). ما لا يقرؤه الجهاز لا يظهر (لا صفر)، وبلا شيءٍ منهما يبقى سطراً واحداً.
class _PeerCell extends StatelessWidget {
  const _PeerCell(this.p);
  final PeerLink p;

  @override
  Widget build(BuildContext context) {
    // إشارته كما يقرؤها الوكيل في كلّ عرض: كيف يستقبلنا أوّلاً (المالك ٢٦ نوفمبر: «شوف الاختلاف بالفحص… بجميع الاوضاع»)، وما
    // نستقبله منه سطراً ثانياً صغيراً «rx …» — الرقمان نفسهما في لوحة الجهاز «-56/-64» بلا أن يأكلا الاسم في خليّةٍ نصف العرض.
    final sig = p.agentSignal;
    final known = sig != null;
    final tone = Grade.signal(sig);
    final other = (p.txSignal ?? 0) != 0 && (p.signal ?? 0) != 0 ? p.signal : null;
    final rx = (p.rxRate ?? 0) > 0 ? p.rxRate : null;
    final tx = (p.txRate ?? 0) > 0 ? p.txRate : null;
    final ccq = p.hasCcq ? p.ccq : null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.x6),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: FitLine(child: Text(iso(p.name), style: AppType.bodyStrong(), maxLines: 1, overflow: TextOverflow.ellipsis)),
              ),
              const SizedBox(width: Sp.x6),
              Text(iso(known ? '$sig' : '—'), style: AppType.bodyBold(color: known ? tone.fill : AppColors.textMid)),
            ],
          ),
          if (ccq != null || rx != null || tx != null || other != null) ...[
            const SizedBox(height: 3),
            _PeerQuality(ccq: ccq, rx: rx, tx: tx, rxSignal: other),
          ],
        ],
      ),
    );
  }
}

/// السطر الثاني في خليّة المتّصل: CCQ رقاقةٌ بلون سلّمها، ثمّ ↓الاستقبال ↑الإرسال Mbps كما في لوحة الجهاز. يصغر على الضيّق
/// (خليّتان بالسطر على ٣٢٠) ولا يفيض.
class _PeerQuality extends StatelessWidget {
  const _PeerQuality({required this.ccq, required this.rx, required this.tx, this.rxSignal});
  final int? ccq;
  final int? rx;
  final int? tx;

  /// ما نستقبله من المشترك (dBm) حين يكون رقم السطر الأوّل كيف يستقبلنا — «rx -64» صغيراً (٢٦ نوفمبر).
  final int? rxSignal;

  @override
  Widget build(BuildContext context) {
    final q = ccq == null ? null : Grade.percentHigherBetter(ccq);
    return Row(
      children: [
        if (q != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(color: q.fill.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(R.pill)),
            child: Text(iso('$ccq%'), style: AppType.pillBold(color: q.fill)),
          ),
        if (rx != null || tx != null || rxSignal != null) ...[
          if (q != null) const SizedBox(width: Sp.x6),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (rx != null) ...[
                    Icon(LucideIcons.arrowDown300, size: 9, color: AppColors.chartLine),
                    Text(' $rx', style: AppType.daysWordBold(color: AppColors.textHi)),
                  ],
                  if (rx != null && tx != null) const SizedBox(width: 5),
                  if (tx != null) ...[
                    Icon(LucideIcons.arrowUp300, size: 9, color: AppColors.info),
                    Text(' $tx', style: AppType.daysWordBold(color: AppColors.textHi)),
                  ],
                  if (rx != null || tx != null) Text(' Mbps', style: AppType.daysWord(color: AppColors.textLow)),
                  if (rxSignal != null) ...[
                    if (rx != null || tx != null) const SizedBox(width: 6),
                    Text(iso('rx $rxSignal'), style: AppType.daysWord(color: AppColors.textMid)),
                  ],
                ],
              ),
            ),
          ),
        ] else
          const Spacer(),
      ],
    );
  }
}

/// أرقام الوصلة كما يراها الجهاز — كلّ رقمٍ في رقاقةٍ باسمه، وما لا يقرؤه لا يظهر (لا «—» مكدّسة).
class _LinkFacts extends StatelessWidget {
  const _LinkFacts({required this.g, required this.peers});
  final DeviceGlance g;
  final List<PeerLink> peers;

  @override
  Widget build(BuildContext context) {
    final peer = peers.length == 1 ? peers.first : null;
    final facts = <_Fact>[
      if (g.snr != null && !(g.ccq == null && (peer?.ccq ?? 0) <= 0)) _Fact('SNR', '${g.snr} dB', LucideIcons.activity300, Grade.snr(g.snr)),
      if (g.noise != null) _Fact(tl('الضجيج'), '${g.noise} dBm', LucideIcons.audioWaveform300),
      if (g.freqMhz != null) _Fact(tl('التردّد'), '${g.freqMhz} MHz', LucideIcons.radio300),
      if (g.widthMhz != null) _Fact(tl('عرض القناة'), '${g.widthMhz} MHz', LucideIcons.moveHorizontal300),
      if (g.distanceM != null) _Fact(tl('المسافة'), _distance(g.distanceM!), LucideIcons.ruler300),
      if (peer != null) _Fact(tl('الطرف الآخر'), peer.name, LucideIcons.link2300),
      if (g.ssid != null) _Fact(tl('الشبكة'), g.ssid!, LucideIcons.wifi300),
    ];
    if (facts.isEmpty) return const SizedBox.shrink();
    return _FactsWrap(facts: facts);
  }

  static String _distance(int m) => m >= 1000 ? tl('{0} كم', [(m / 1000).toStringAsFixed(1)]) : tl('{0} م', [m]);
}

@immutable
class _Fact {
  const _Fact(this.label, this.value, this.icon, [this.tone]);
  final String label;
  final String value;
  final IconData icon;
  final AppTone? tone;
}

class _FactsWrap extends StatelessWidget {
  const _FactsWrap({required this.facts});
  final List<_Fact> facts;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: Sp.x6,
      runSpacing: Sp.x6,
      children: [
        for (final f in facts)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xs),
            decoration: BoxDecoration(
              color: f.tone?.softBg ?? AppColors.surfaceSunken,
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(color: f.tone?.softBorder ?? AppColors.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(f.icon, size: 12, color: f.tone?.fill ?? AppColors.textMid),
                const SizedBox(width: Sp.xs),
                Text('${f.label} ', style: AppType.micro(color: AppColors.textMid)),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Text(iso(f.value),
                      style: AppType.microBold(color: f.tone?.fill ?? AppColors.textHi), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// المنافذ: خريطةٌ بمربّعٍ لكلّ منفذ (متّصل/مطفأ) ثمّ الأعلى حِملاً بمعدّليه.
class _PortsSection extends StatelessWidget {
  const _PortsSection({required this.ports, required this.rows, required this.map});
  final List<PortTraffic> ports;
  final int rows;
  final bool map;

  @override
  Widget build(BuildContext context) {
    final up = ports.where((p) => p.up).length;
    final busy = [for (final p in ports) if (p.up && (p.rxBps != null || p.txBps != null)) p]
      ..sort((a, b) => ((b.rxBps ?? 0) + (b.txBps ?? 0)).compareTo((a.rxBps ?? 0) + (a.txBps ?? 0)));
    final shown = busy.take(rows).toList();
    final measuring = busy.isEmpty && up > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (map) ...[
          _SectionTitle(tl('المنافذ'), trailing: tl('{0} متّصل من {1}', [up, ports.length])),
          // كلّ منفذٍ باسمه المختصر (المالك ٤ نوفمبر: «اسماء المنافذ متكدر تظهرهن» — كانت مربّعاتٍ بلا أسماء، والاسم بالضغط المطوّل
          // وحده): المتّصل أخضر، والمطفأ رماديّ؛ الاسم الكامل والسرعة بالضغط المطوّل.
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [for (final p in ports) _PortChip(p)],
          ),
          const SizedBox(height: Sp.sm),
        ],
        _SectionTitle(map ? tl('الأعلى حِملاً') : tl('المنافذ الأعلى حِملاً')),
        if (measuring)
          Text(tl('يُحسب المعدّل…'), style: AppType.micro(color: AppColors.textLow))
        else if (shown.isEmpty)
          Text(tl('لا منفذ متّصل'), style: AppType.micro(color: AppColors.textLow))
        else
          for (final p in shown) _PortRow(p),
      ],
    );
  }
}

/// اسم المنفذ مختصراً لخريطة المنافذ: الرقم لاسم الجهاز الافتراضيّ (ether5 ⇒ «5»، sfp1 ⇒ «S1»، sfp-sfpplus2 ⇒ «S+2»، combo1 ⇒
/// «C1»)، والاسم الذي كتبه الوكيل بعده (ether2-towers ⇒ «2 towers»)، وصيغة سسكو/رويجي القصيرة (GigabitEthernet0/1 ⇒ «Gi0/1»)؛
/// وغيرها كما هو حتى ٩ أحرف ثمّ «…».
@visibleForTesting
String portShortLabel(String raw) {
  final n = raw.trim();
  if (n.isEmpty) return '?';
  String cut(String x, int max) => x.length <= max ? x : '${x.substring(0, max - 1)}…';
  final ros = RegExp(r'^(ether|sfp-?sfpplus|sfpplus|sfp28-|sfp|combo|qsfpplus|qsfp28-)(\d+(?:-\d+)?)(?:[-_ .]+(.+))?$', caseSensitive: false)
      .firstMatch(n);
  if (ros != null) {
    final kind = ros[1]!.toLowerCase();
    final num = ros[2]!;
    final short = switch (kind) {
      'ether' => num,
      'sfp-sfpplus' || 'sfpsfpplus' || 'sfpplus' || 'sfp28-' => 'S+$num',
      'sfp' => 'S$num',
      'combo' => 'C$num',
      _ => 'Q$num',
    };
    final custom = ros[3]?.trim();
    return custom == null || custom.isEmpty ? short : '$short ${cut(custom, 8)}';
  }
  const cisco = {
    'gigabitethernet': 'Gi', 'fastethernet': 'Fa', 'tengigabitethernet': 'Te', 'tengige': 'Te', 'twentyfivegige': 'Twe',
    'fortygigabitethernet': 'Fo', 'hundredgige': 'Hu', 'ethernet': 'Eth',
  };
  final c = RegExp(r'^([A-Za-z]+)\s*(\d+(?:/\d+)*)$').firstMatch(n);
  if (c != null) {
    final short = cisco[c[1]!.toLowerCase()];
    if (short != null) return '$short${c[2]}';
  }
  return cut(n, 9);
}

/// منفذٌ في الخريطة: اسمه المختصر داخله، أخضر متّصلاً ورماديّ مطفأً؛ الاسم الكامل والسرعة بالضغط المطوّل.
class _PortChip extends StatelessWidget {
  const _PortChip(this.p);
  final PortTraffic p;

  @override
  Widget build(BuildContext context) {
    final up = p.up;
    return Tooltip(
      message: [p.name, if (p.linkSpeed != null) p.linkSpeed!].join(' · '),
      // بعرض اسمه لا بعرض السطر (Container بـalignment يتمدّد للسطر كلّه — كلّ منفذٍ صار سطراً)
      child: Container(
        height: 22,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: up ? AppTone.success.softBg : AppColors.surfaceSunken,
          borderRadius: BorderRadius.circular(R.check / 2),
          border: Border.all(color: up ? AppTone.success.fill : AppColors.borderStrong),
        ),
        child: Align(
          widthFactor: 1,
          child: Text(iso(portShortLabel(p.name)), maxLines: 1,
              style: AppType.pillBold(color: up ? AppTone.success.onSoft : AppColors.textLow)),
        ),
      ),
    );
  }
}

class _PortRow extends StatelessWidget {
  const _PortRow(this.p);
  final PortTraffic p;

  @override
  Widget build(BuildContext context) {
    final name = Text(iso(p.name), style: AppType.bodyStrong(), maxLines: 1, overflow: TextOverflow.ellipsis);
    final pill = p.linkSpeed == null ? null : _ValuePill(text: p.linkSpeed!, tone: Grade.linkSpeedText(p.linkSpeed!));
    final rx = Text(iso('↓ ${_bpsShort(p.rxBps)}'), style: AppType.micro(color: AppColors.chartLine));
    final tx = Text(iso('↑ ${_bpsShort(p.txBps)}'), style: AppType.micro(color: AppColors.info));
    // اسم المنفذ كاملاً (V4 — أضيق شاشة ×١٫٢ كان «sfp…» و«ethe…»): يتّسع السطر ⇒ كما كان حرفاً؛ وإلّا المعدّلان بسطرٍ ثانٍ تحته
    // بطرفه نفسه، والاسم يأخذ السطر الأوّل.
    final base = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    double w(String text, TextStyle st) {
      final tp = TextPainter(text: TextSpan(text: text, style: base.merge(st)), textDirection: dir, textScaler: scaler, maxLines: 1)
        ..layout();
      final x = tp.width;
      tp.dispose();
      return x;
    }

    final need = w(iso(p.name), AppType.bodyStrong()) +
        (p.linkSpeed == null ? 0 : w(iso(p.linkSpeed!), AppType.microBold()) + 2 * Sp.x6 + 2 + Sp.sm) +
        w(iso('↓ ${_bpsShort(p.rxBps)}'), AppType.micro()) +
        Sp.sm +
        w(iso('↑ ${_bpsShort(p.txBps)}'), AppType.micro()) +
        1;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: WidthSwitch(
        fits: (width) => need <= width,
        wide: Row(
          children: [
            Expanded(child: name),
            if (pill != null) ...[pill, const SizedBox(width: Sp.sm)],
            rx,
            const SizedBox(width: Sp.sm),
            tx,
          ],
        ),
        narrow: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [Expanded(child: name), if (pill != null) pill]),
            const SizedBox(height: 2),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [rx, const SizedBox(width: Sp.sm), tx]),
          ],
        ),
      ),
    );
  }
}

/// منافذ PON: كلّ منفذٍ بشريط نسبة متّصليه من مشتركيه — الأقلّ نسبةً أوّلاً (العطل يظهر قبل السليم)، والمطفأ أحمر.
class _PonSection extends StatelessWidget {
  const _PonSection({required this.g, required this.rows});
  final DeviceGlance g;
  final int rows;

  @override
  Widget build(BuildContext context) {
    double pct(PonGlance p) => p.total == 0 ? 1 : p.online / p.total;
    final sorted = [...g.pons]
      ..sort((a, b) {
        if (a.up != b.up) return a.up ? 1 : -1;
        return pct(a).compareTo(pct(b));
      });
    final used = sorted.where((p) => p.total > 0 || !p.up).toList();
    final list = used.isEmpty ? sorted : used;
    final shown = list.take(rows).toList();
    final more = list.length - shown.length;
    final offline = (g.onusTotal ?? 0) - (g.onusOnline ?? 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _SectionTitle(
          tl('منافذ PON · الأضعف أوّلاً'),
          trailing: [
            if (offline > 0) tl('{0} غير متّصل', [offline]),
            if (g.uplinksTotal != null && g.uplinksTotal! > 0) tl('الربط {0}/{1}', [g.uplinksUp, g.uplinksTotal]),
          ].join(' · '),
        ),
        for (final p in shown) _PonRow(p),
        if (more > 0) _MoreLine(tl('و{0} منافذ أخرى', [more])),
      ],
    );
  }
}

class _PonRow extends StatelessWidget {
  const _PonRow(this.p);
  final PonGlance p;

  @override
  Widget build(BuildContext context) {
    final ratio = p.total == 0 ? 0.0 : p.online / p.total;
    final tone = !p.up ? AppTone.danger : (p.total == 0 ? AppTone.neutral : Grade.percentHigherBetter(ratio * 100));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 72,
            child: Text(iso(p.label), style: AppType.bodyStrong(), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(R.pill),
              child: Container(
                height: 8,
                color: AppColors.surfaceSunken,
                alignment: AlignmentDirectional.centerStart,
                child: FractionallySizedBox(
                  widthFactor: p.up ? ratio.clamp(0.0, 1.0) : 1,
                  child: Container(color: p.up ? tone.fill : AppTone.danger.softBorder),
                ),
              ),
            ),
          ),
          const SizedBox(width: Sp.sm),
          SizedBox(
            width: 64,
            child: Text(
              p.up ? iso('${p.online}/${p.total}') : tl('مطفأ'),
              style: AppType.microBold(color: p.up ? tone.fill : AppTone.danger.fill),
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
  }
}

class _ValuePill extends StatelessWidget {
  const _ValuePill({required this.text, required this.tone});
  final String text;
  final AppTone tone;

  @override
  Widget build(BuildContext context) {
    final neutral = tone == AppTone.neutral;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.x6, vertical: 1),
      decoration: BoxDecoration(
        color: neutral ? AppColors.surfaceSunken : tone.softBg,
        borderRadius: BorderRadius.circular(R.pill),
        border: Border.all(color: neutral ? AppColors.border : tone.softBorder),
      ),
      child: Text(iso(text), style: AppType.microBold(color: neutral ? AppColors.textMid : tone.fill)),
    );
  }
}

class _MoreLine extends StatelessWidget {
  const _MoreLine(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(text, style: AppType.micro(color: AppColors.textLow)),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, this.tone});
  final IconData icon;
  final String text;

  /// `null` = محايد (السبب الصريح)؛ تحذيريّ لـ«يردّ — تأكّد من الإعدادات».
  final AppTone? tone;

  @override
  Widget build(BuildContext context) {
    final t = tone;
    final fg = t?.onSoft ?? AppColors.textMid;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
      decoration: BoxDecoration(
        color: t?.softBg ?? AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: t?.softBorder ?? AppColors.border),
      ),
      child: Row(children: [
        Icon(icon, size: 14, color: fg),
        const SizedBox(width: Sp.sm),
        Expanded(child: Text(text, style: AppType.body(color: fg))),
      ]),
    );
  }
}

// ═══════════════════════════════ التذييل ═══════════════════════════════

/// المرور الآن (أعلى منفذ) · مدّة التشغيل · عمر القراءة — سطرٌ واحد.
class _Footer extends StatelessWidget {
  const _Footer({required this.state, this.now});
  final VitalsState state;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final detail = state.detail;
    if (state.vitals == null && detail == null) {
      // بلا قراءة: لا عمر يُعرض («الآن» فوق سببٍ صريح يكذب)، و«يقرأ…» ما دامت الأولى جارية.
      if (!state.loading) return const SizedBox(height: Sp.md);
      return Padding(
        padding: const EdgeInsets.fromLTRB(Sp.md, Sp.sm, Sp.md, Sp.md),
        child: Row(children: [
          SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.5, color: AppColors.textLow)),
          const SizedBox(width: Sp.x6),
          Text(tl('يقرأ الجهاز…'), style: AppType.micro(color: AppColors.textLow)),
        ]),
      );
    }
    final g = detail?.glance ?? const DeviceGlance();
    final busiest = _busiest(_wired(detail?.ports));
    final up = g.uptimeSec;
    final age = state.at == null ? null : (now ?? DateTime.now()).difference(state.at!);
    final stale = age != null && age > const Duration(seconds: 60);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.md, Sp.sm, Sp.md, Sp.md),
      child: Row(
        children: [
          if (busiest != null) ...[
            Icon(LucideIcons.arrowDown300, size: 12, color: AppColors.chartLine),
            Text(iso(_bpsShort(busiest.port.rxBps)), style: AppType.microBold(color: AppColors.chartLine)),
            const SizedBox(width: Sp.x6),
            Icon(LucideIcons.arrowUp300, size: 12, color: AppColors.info),
            Text(iso(_bpsShort(busiest.port.txBps)), style: AppType.microBold(color: AppColors.info)),
            const SizedBox(width: Sp.sm),
          ],
          if (up != null && up > 0)
            Expanded(
              child: Text(
                '${g.linkUptime ? 'الوصلة منذ' : 'يعمل منذ'} ${deskUptimeAr(Duration(seconds: up))}',
                style: AppType.micro(color: AppColors.textLow),
                // سطران بالضيّق («يعمل منذ أسبوع…») — بالعرض المعتاد سطرٌ واحد كما كان
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            )
          else
            const Spacer(),
          if (state.loading)
            SizedBox(
              width: 10,
              height: 10,
              child: CircularProgressIndicator(strokeWidth: 1.5, color: AppColors.textLow),
            )
          else if (state.error != null && state.vitals != null)
            Text(tl('تعذّر التحديث'), style: AppType.micro(color: AppTone.warning.fill))
          else if (age != null)
            Text(_ageText(age), style: AppType.micro(color: stale ? AppTone.warning.fill : AppColors.textLow)),
        ],
      ),
    );
  }

  static String _ageText(Duration a) {
    if (a.inSeconds < 5) return tl('الآن');
    if (a.inSeconds < 60) return tl('قبل {0} ث', [a.inSeconds]);
    if (a.inMinutes < 60) return tl('قبل {0} د', [a.inMinutes]);
    return tl('قبل {0} س', [a.inHours]);
  }
}

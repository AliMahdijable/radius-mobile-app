import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/cisco_api.dart';
import '../../api/mikrotik_api.dart';
import '../../api/ubnt_api.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../models/device_region.dart';
import '../../models/network_device.dart';
import '../../services/device_read_health.dart';
import '../../services/permissions_service.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import 'device_check_text.dart';
import 'network_device_form_sheet.dart';
import 'widgets/brand_badge.dart';
import 'widgets/device_image.dart';
import 'widgets/airfiber60_live_panel.dart';
import 'widgets/mikrotik_live_panel.dart';
import 'widgets/mimosa_live_panel.dart';
import 'widgets/ruijie_live_panel.dart';
import 'widgets/cisco_live_panel.dart';
import '../../api/edgeswitch_api.dart';
import 'widgets/edgeswitch_live_panel.dart';
import 'widgets/vsol_live_panel.dart';
import 'widgets/ubnt_live_panel.dart';
import '../../api/device_caps.dart';
import '../../api/network_devices_api.dart';
import '../../theme/typography.dart';
import 'sheets/device_image_picker.dart';
import '../../api/olt_profile.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/platform/desktop_layout.dart';
import '../desktop/desk_widgets.dart';
import 'fiber/fiber_home_screen.dart';
import '../../core/widgets/copyable.dart';
import 'device_web_logins.dart';
import 'widgets/device_ip_link.dart';
import '../../services/device_stats_cache.dart';
import '../dashboard/widgets/pill_tabs.dart';
import 'link_edit/link_edit_screen.dart';
import 'radio_edit/device_changes_screen.dart';
import 'radio_edit/radio_edit_screen.dart';
import 'router_backup/router_backup_screen.dart';
import 'router_ports/router_ports_screen.dart';
import 'router_ppp/router_ppp_screen.dart';
import 'sector_flow/sector_flow_view.dart';
import 'wifi_key/wifi_key_screen.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// شاشة تفاصيل جهاز — تصميم متقدّم:
/// - Hero card بـpulse للـonline + brand icon + stats
/// - Ping section مع sparkline لآخر 10 فحوصات
/// - Info grid منظّم
/// - Protocol/credentials info
/// - Placeholder cards لـSlice 2 (interfaces + traffic + reboot)
class NetworkDeviceDetailsScreen extends StatefulWidget {
  final NetworkDevice device;
  const NetworkDeviceDetailsScreen({super.key, required this.device});

  /// أوّل عرضٍ يسع الاسم كاملاً في [maxWidth] × [maxHeight]: (المقياس، الأسطر) — أو null حين لا يسعه أيّها.
  @visibleForTesting
  static ({double scale, int lines})? fitTitle(
    String name, {
    required TextStyle style,
    required double ambient,
    required TextDirection direction,
    required double maxWidth,
    required double maxHeight,
  }) {
    if (maxWidth <= 0) return null;
    // سطرٌ واحد أوّلاً (يصغر حتى ثلاثة أرباعه — يبقى عنواناً واضحاً)، ثمّ سطران.
    const tries = <(double, int)>[(1.0, 1), (0.92, 1), (0.84, 1), (0.76, 1), (0.84, 2), (0.76, 2)];
    for (final (k, lines) in tries) {
      final tp = TextPainter(
        text: TextSpan(text: name, style: style),
        textDirection: direction,
        textScaler: TextScaler.linear(ambient * k),
        maxLines: lines,
      )..layout(maxWidth: maxWidth);
      final ok = !tp.didExceedMaxLines && tp.height <= maxHeight;
      tp.dispose();
      if (ok) return (scale: k, lines: lines);
    }
    return null;
  }


  @override
  State<NetworkDeviceDetailsScreen> createState() =>
      _NetworkDeviceDetailsScreenState();
}

class _NetworkDeviceDetailsScreenState extends State<NetworkDeviceDetailsScreen>
    with SingleTickerProviderStateMixin {
  late NetworkDevice _d;
  bool _probing = false;
  bool _changed = false;
  bool _rebooting = false; // spinner على زرّ reboot
  double? _lastPacketLoss;

  /// آخر «فحص الآن (ping)»: يردّ؟ بأيّ طريق وكم ms؟ وهل ردّت خدمة إدارته المسجّلة — منه ومن قراءة اللوحة سطر [_checkNote].
  DeviceCheck? _check;

  /// متى انتهى [_check] — بساعة [DeviceReadHealth.clock]: حكمه يصلح لخطأ قراءةٍ بدأ قبله وحده ([ReachVerdict.covers]).
  DateTime? _checkAt;

  /// يتقدّم مع كلّ تعديلٍ للجهاز — فحصٌ بدأ قبل التعديل نتيجته لإعداداتٍ قديمة فلا تُعرض.
  int _checkGen = 0;

  /// آخر خطأ قراءةٍ رُسم لهذا الجهاز (الرسالة وبدء الفشل) — النبضة الفاشلة بلا جديد لا تعيد رسم الشاشة.
  (String, DateTime)? _seenFailure;

  /// آخر «الجهاز يُقرأ الآن» رُسم ([DeviceReadHealth.okRecently]) — أوّل قراءةٍ ناجحة تُسقط سطر الخدمة بلا انتظار فحصٍ جديد.
  bool _seenOk = false;
  DeviceRegion? _region; // يُحمَّل asynchronously — لعرض اسم/لون المنطقة

  /// runtime override — لو `EdgeSwitchApi.probe` أكّد أنّ الجهاز سويتش
  /// EdgeSwitch لا راديو airOS. الاثنان يحملان العلامة `ubnt` نفسها
  /// ويفتحان المنفذ ٢٢ نفسه، لكنّ لوحة airOS تقوم على `mca-status`
  /// الذي لا يعرفه EdgeSwitch — فتنتظر مهلةً كاملة ثمّ تعرض فراغاً.
  /// ٢٠٢٦-٠٩-٢٨.
  bool _edgeSwitchDetected = false;

  /// runtime override — لو UbntLivePanel اكتشف الجهاز فعلاً airFiber 60
  /// (رغم أن model حقلها ما فيه AF-60)، نبدّل تلقائياً للـAirFiber60LivePanel.
  /// 2026-08-18.
  bool _af60RuntimeDetected = false;

  /// «وضع التوزيع» (٢٩ نوفمبر): الوضع الثاني لصفحة السكتر — السكتر كنقطة توزيع ومتّصلوه بترافيكهم واستجابتهم، ومنه الفصل.
  /// [_flowSeen]: جهاز بثٍّ عليه أكثر من متّصل ولو سُجِّل «راوتر» (تبلّغه اللوحة بعد قراءتها) — يثبت طوال فتح الصفحة.
  bool _flowMode = false;
  bool _flowSeen = false;

  /// اسم الجهاز لا يسعه شريط العنوان ⇒ يُعرض رأساً لبطاقة الهويّة ([_barTitle] يحدّده من عرض الشريط الفعليّ).
  final ValueNotifier<bool> _nameInHero = ValueNotifier<bool>(false);

  /// آخر 10 قراءات ping — للـsparkline
  final List<_PingSample> _history = [];

  late AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _d = widget.device;
    // اعتمادات الجهاز مخبّأة ١٠ دقائق (١٤ ديسمبر): فتح صفحته يجلبها من الخادم أوّل مرّة — تعديلٌ من الموقع أو هاتفٍ آخر يُرى هنا.
    NetworkDevicesApi.expireCredentials(_d.id);
    // ما فُتح لهذا الحساب من قدرات «تعديل الأجهزة» (٢٦ ديسمبر) — يُظهر مداخلها حين تصل
    unawaited(DeviceCaps.ensure());
    _flowSeen = _seededApClients() >= 2;
    _maybeProbeEdgeSwitch();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    // pulse فقط لو الجهاز online — لأنّه animation مستمرّ (كل frame = rebuild)
    // ولا معنى للـpulse على جهاز offline. سنُعيد تشغيله لو تغيّرت الحالة.
    if (_d.lastStatus == 'online') _pulseCtrl.repeat();
    // نضيف الحالة الحاليّة كأوّل نقطة لو معروفة
    if (_d.lastResponseMs != null) {
      _history.add(_PingSample(
        at: _d.lastProbedAt ?? DateTime.now(),
        ms: _d.lastResponseMs,
        online: _d.lastStatus == 'online',
      ));
    }
    // اجلب معلومات المنطقة لو الجهاز مُسند لواحدة (يعرض الاسم في الهيرو).
    _loadRegionInfo();
    // قراءة اللوحة الحيّة نجحت/فشلت ⇒ سطر الفحص يتبعها («يردّ على الاتصال — تأكّد من الإعدادات»).
    DeviceReadHealth.instance.changes.addListener(_onReadHealth);
    // Auto-ping فور فتح الشاشة — يضمن أن الحالة المعروضة حقيقيّة الآن
    // (وليس آخر ping ناجح قديم لمّا كان المدير داخل الشبكة).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _probe();
    });
  }

  Future<void> _loadRegionInfo() async {
    if (_d.regionId == null) return;
    try {
      final list = await NetworkDevicesApi.listRegions();
      if (!mounted) return;
      DeviceRegion? found;
      for (final x in list) {
        if (x.id == _d.regionId) {
          found = x;
          break;
        }
      }
      if (found != null) setState(() => _region = found);
    } catch (_) {}
  }

  /// متّصلو الجهاز اللاسلكيّون في آخر قراءةٍ مخزّنة له (≤ دقيقتين) — صفر إن لم يُقرأ أو ليس بوضع AP.
  int _seededApClients() {
    final c = DeviceStatsCache.instance;
    final m = c.seedFor<MikrotikStats>(_d.id);
    if (m != null) return m.wirelessClients.length;
    final u = c.seedFor<UbntStats>(_d.id);
    if (u != null) return u.isAp ? u.stations.length : 0;
    return 0;
  }

  void _onApClients(int n) {
    if (!mounted || _flowSeen || n < 2) return;
    setState(() => _flowSeen = true);
  }

  /// يُعرض مفتاح «القراءات | التوزيع»: راديو مايكروتك/يوبيكويتي يقرؤه الوضع، وهو سكتر — بنوعه المسجّل، أو لأنّ عليه أكثر من
  /// متّصل. اللنك (طرفٌ واحد) بلا المفتاح: فصل طرفه يقطع الوصلة كلّها.
  bool _flowAvailable() {
    if (!Perms.has('devices.monitor') || !SectorFlowView.supports(_d)) return false;
    if (_d.brand == 'mikrotik' && !_isMikrotikMonitorable(_d)) return false;
    if (_d.brand == 'ubnt' &&
        (!_isUbntMonitorable(_d) || _isEdgeSwitch(_d) || _edgeSwitchDetected || _isAirFiber60(_d) || _af60RuntimeDetected)) {
      return false;
    }
    return _d.type == 'sector' || _d.type == 'ap' || _flowSeen;
  }

  Widget _flowSwitch() => Align(
        alignment: AlignmentDirectional.centerStart,
        child: PillTabs<bool>(
          key: const ValueKey('flow-mode-switch'),
          options: [(false, tl('القراءات')), (true, tl('التوزيع'))],
          current: _flowMode,
          onSelect: (v) => setState(() => _flowMode = v),
        ),
      );

  /// فحصٌ واحدٌ بلا اعتماد: صفحة جذر EdgeSwitch تحمل عنوانها قبل أيّ
  /// دخول. نُجريه فقط حين يكون الطراز مجهولاً — فمن يعرف طرازه لا
  /// يحتاج شبكةً ليُعرَف.
  Future<void> _maybeProbeEdgeSwitch() async {
    if (_d.brand != 'ubnt' || _isEdgeSwitch(_d)) return;
    if (_d.ip.isEmpty) return;
    final ok = await EdgeSwitchApi.probe(host: _d.ip);
    if (!mounted || !ok) return;
    setState(() => _edgeSwitchDetected = true);
  }


  /// قراءة اللوحة فشلت أو عادت (المراجعة ١ نوفمبر): الفحص لقطةٌ من لحظته والقراءة تفشل بعده — جهازٌ انطفأ والشاشة مفتوحة.
  /// فحكمٌ أقدم من بدء الفشل، أو مضت عليه ~٣٠ث والقراءة ما زالت تفشل، يُعاد ([ReachVerdict.due]) قبل أن يُقال «يردّ —
  /// تأكّد من الإعدادات»؛ وقراءةٌ عادت بعد فحصٍ قال «لا يردّ» تُعيده كذلك.
  void _onReadHealth() {
    if (!mounted) return;
    final f = DeviceReadHealth.instance.failureOf(_d.id);
    final seen = f == null ? null : (f.error, f.since);
    final recovered = f == null && _seenFailure != null;
    final okNow = DeviceReadHealth.instance.okRecently(_d.id);
    final changed = seen != _seenFailure || okNow != _seenOk;
    _seenFailure = seen;
    _seenOk = okNow;
    final c = _check;
    if (!_probing && c != null) {
      final stale = f != null
          ? ReachVerdict.due(checkedAt: _checkAt, since: f.since, now: DeviceReadHealth.clock())
          : recovered && !c.reachable;
      if (stale) {
        _probe(quiet: true); // يعيد الرسم بنفسه
        return;
      }
    }
    if (changed) setState(() {});
  }

  @override
  void dispose() {
    DeviceReadHealth.instance.changes.removeListener(_onReadHealth);
    _pulseCtrl.dispose();
    _nameInHero.dispose();
    super.dispose();
  }

  /// [quiet]: إعادة فحصٍ تلقائيّة (قراءةٌ تفشل بعد الفحص) — بلا اهتزاز.
  Future<void> _probe({bool quiet = false}) async {
    if (_probing) return;
    final gen = _checkGen;
    setState(() => _probing = true);
    try {
      // TCP probe (أدقّ من ICMP على iOS)
      // 🐛 كانت تستدعي `localIcmpPing` مباشرةً بلا `snmpCommunity`،
      // فتسأل بـ`public` دائماً. `probeDevice` هي النقطة الوحيدة التي
      // تقرأ المخزَّنة — والتعليق فوقها يقول حرفيّاً إنّ وجود مسارين
      // يجعل أحدهما يُنسى. وهو ما حدث.
      // ٣٠ أكتوبر (المالك): «فحص الآن (ping)» ping حقيقيّ — جهازٌ يعمل ببياناتٍ/منفذٍ خطأ لا يُعرض «مفصولاً».
      // ١ نوفمبر: «حتى لو ما مضيوف صح… يرد بنك» — ping والخدمة ومنافذ الإدارة الشائعة معاً، مستقلّاً عن السجلّ (iOS بلا ping كذلك).
      // الإعادة التلقائيّة سؤال «هل يردّ؟» وحده: حزمةٌ واحدة (تعود بأجزاء الثانية) — الثلاث للزرّ وفحص الفتح.
      final r = await NetworkDevicesApi.checkDevice(_d, pings: quiet ? 1 : 3);
      if (gen != _checkGen) {
        // عُدِّل الجهاز أثناء الفحص: النتيجة لإعداداته (وربّما عنوانه) القديمة — فحصٌ جديد بالجديدة.
        if (mounted) {
          setState(() => _probing = false);
          _probe(quiet: true);
        }
        return;
      }
      NetworkDevicesApi.saveProbeResult(
        deviceId: _d.id,
        status: r.status,
        responseMs: r.latencyMs,
      );
      if (!mounted) return;
      final at = DeviceReadHealth.clock();
      setState(() {
        _d = _d.copyWith(
          lastProbedAt: DateTime.now(),
          lastStatus: r.status,
          lastResponseMs: r.latencyMs,
        );
        _lastPacketLoss = r.packetLoss;
        _check = r;
        _checkAt = at;
        _history.add(_PingSample(
            at: DateTime.now(),
            ms: r.latencyMs,
            online: r.reachable));
        if (_history.length > 10) _history.removeAt(0);
        _probing = false;
        _changed = true;
      });
      // بدّل pulse حسب الحالة — ما يشتغل عبثاً على offline
      if (r.status == 'online' && !_pulseCtrl.isAnimating) {
        _pulseCtrl.repeat();
      } else if (r.status != 'online' && _pulseCtrl.isAnimating) {
        _pulseCtrl.stop();
      }
      if (!quiet) HapticFeedback.selectionClick();
    } catch (_) {
      if (mounted) {
        setState(() => _probing = false);
        if (gen != _checkGen) _probe(quiet: true);
      }
    }
  }

  Future<void> _edit() async {
    final updated = await showAppSheet<NetworkDevice>(
      barrierColor: AppColors.scrim,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      // الفحص بعد الحفظ هنا لا في الشيت: هذه الشاشة تعرضه كاملاً (الحالة والزمن والسطر).
      builder: (_) => NetworkDeviceFormSheet(existing: _d, checkAfterSave: false),
    );
    if (updated != null) {
      setState(() {
        _d = updated;
        _changed = true;
        _check = null;
        _checkAt = null;
        _checkGen++;
      });
      // إعداداتٌ جديدة ⇒ فحصٌ جديد فوراً — جهازٌ عُدّل خطأً يردّ على ping في الحال.
      _probe();
    }
  }

  Future<void> _delete() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        icon: Icon(LucideIcons.trash2300, color: AppColors.error, size: 32),
        title: Text(tl('حذف الجهاز')),
        content: Text(
            tl('سيُحذف "{0}" نهائياً.\nهذا الإجراء لا يمكن التراجع عنه.', [_d.name])),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: Text(tl('إلغاء')),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogCtx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.errorFill),
            icon: const Icon(LucideIcons.trash2300, size: 16),
            label: Text(tl('حذف نهائي')),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await NetworkDevicesApi.delete(_d.id);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      showSheetSnack(context, tl('فشل الحذف: {0}', [e]), isError: true);
    }
  }

  Color get _statusColor => switch (_d.lastStatus) {
        'online' => AppColors.success,
        'offline' => AppColors.error,
        _ => AppColors.textLow,
      };

  /// هل reboot متاح لهذا الجهاز؟
  /// - يتطلّب صلاحيّة devices.manage (2026-08-18)
  /// - Mikrotik + api → نعم (Binary API 8728)
  /// - UBNT + api → نعم (SSH 22)
  /// - Mimosa → لا (SSH مقفول، SNMP SET غير موثّق)
  /// - أي جهاز بلا credentials → لا
  bool _canReboot() {
    if (!Perms.has('devices.manage')) return false;
    if (!_d.hasCredentials) return false;
    // سسكو يُدار بـTelnet أيضاً — وبعض السويتشات لا تفتح ٢٢ إطلاقاً.
    const viaTelnet = {'cisco'};
    if (_d.protocol != 'api' &&
        _d.protocol != 'ssh' &&
        !(_d.protocol == 'telnet' && viaTelnet.contains(_d.brand))) {
      return false;
    }
    return _d.brand == 'mikrotik' ||
        _d.brand == 'ubnt' ||
        _d.brand == 'cisco';
  }

  /// dialog تأكيد + spinner + snackbar للنجاح/الفشل.
  Future<void> _confirmAndReboot() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(LucideIcons.power300, color: AppColors.warning, size: 32),
        title: Text(tl('إعادة تشغيل الجهاز')),
        content: Text(
          tl('سيُعاد تشغيل "{0}" الآن.\n'
          'الجهاز سيكون غير متاح لمدة 1-2 دقيقة.', [_d.name]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tl('إلغاء')),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.warning),
            icon: const Icon(LucideIcons.power300, size: 16),
            label: Text(tl('إعادة تشغيل')),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    setState(() => _rebooting = true);
    HapticFeedback.mediumImpact();
    try {
      final creds = await NetworkDevicesApi.getCredentials(_d.id);
      final user = (creds['user'] ?? '').toString();
      final pass = (creds['pass'] ?? '').toString();

      switch (_d.brand) {
        case 'mikrotik':
          // بطريق القراءة نفسه: API ثمّ الويب ثمّ SSH.
          await MikrotikApi.rebootFor(ip: _d.ip, protocol: _d.protocol, apiPort: _d.apiPort, creds: creds);
          break;
        case 'ubnt':
          // EdgeSwitch سويتش لا راديو airOS: طرفيّته ليست shell فأمر الراديو (`reboot` عبر SSH) لا يعمل عليه — له أمره هو
          // عبر واجهته (`POST /api/v1.0/system/reboot`)، وكان مكتوباً وغير موصول (٢٩ نوفمبر).
          if (_isEdgeSwitch(_d) || _edgeSwitchDetected) {
            final p = _d.apiPort;
            final ok = await EdgeSwitchApi.reboot(
                host: _d.ip, user: user, pass: pass, port: (p == null || p == 22) ? EdgeSwitchApi.defaultPort : p);
            if (!ok) throw UbntException(tl('لم يقبل السويتش أمر إعادة التشغيل — تأكّد من بيانات الدخول'));
            break;
          }
          await UbntApi.rebootDevice(
            ip: _d.ip,
            port: _d.apiPort ?? 22,
            user: user,
            pass: pass,
          );
          break;
        case 'cisco':
          // `reload` — لا إطفاء على Catalyst، والجهاز يعود وحده.
          await CiscoApi.rebootDevice(
            host: _d.ip,
            user: user,
            pass: pass,
            port: _d.apiPort ?? _d.port,
            protocol: _d.protocol ?? 'ssh',
          );
          break;
        default:
          throw Exception('الشركة المصنّعة ${_d.brand} غير مدعومة لإعادة التشغيل');
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Row(children: [
          const Icon(LucideIcons.check300, color: AppColors.onBrand, size: 18),
          const SizedBox(width: 8),
          Expanded(
              child: Text(
                  tl('تمّ إرسال reboot لـ{0} — الجهاز يعيد التشغيل الآن', [_d.name]))),
        ]),
        backgroundColor: AppColors.success,
        duration: const Duration(seconds: 4),
        behavior: SnackBarBehavior.floating,
      ));
    } catch (e) {
      if (!mounted) return;
      final msg = e is MikrotikException
          ? e.message
          : e is UbntException
              ? e.message
              : e is CiscoException
                  ? e.message
                  : e.toString();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Row(children: [
          const Icon(LucideIcons.circleAlert300,
              color: AppColors.onBrand, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(tl('فشل reboot: {0}', [msg]))),
        ]),
        backgroundColor: AppColors.errorFill,
        duration: const Duration(seconds: 6),
        behavior: SnackBarBehavior.floating,
      ));
    } finally {
      if (mounted) setState(() => _rebooting = false);
    }
  }

  IconData _protocolIcon(String p) => switch (p) {
        'api' => LucideIcons.globe300,
        'ssh' => LucideIcons.terminal300,
        'telnet' => LucideIcons.monitor300,
        'snmp' => LucideIcons.activity300,
        _ => LucideIcons.plug300,
      };

  /// اختيار صورة الجهاز يدويّاً.
  ///
  /// يكتب اسم اللوحة في `model` — فلا حقل جديد ولا منطق عرض إضافي،
  /// والمطابقة العاديّة تتكفّل بالباقي في القائمة والتفاصيل معاً.
  Future<void> _pickImage() async {
    final board = await showDeviceImagePicker(
      context,
      brand: _d.brand,
      currentModel: _d.model,
    );
    if (board == null || !mounted) return;
    try {
      final updated = await NetworkDevicesApi.update(_d.id, {
        'name': _d.name,
        'type': _d.type,
        'brand': _d.brand,
        'ip': _d.ip,
        'port': _d.port,
        'api_port': _d.apiPort,
        'protocol': _d.protocol,
        'mac': _d.mac,
        'location': _d.location,
        'notes': _d.notes,
        'region_id': _d.regionId,
        'model': board,
      });
      if (!mounted) return;
      setState(() => _d = updated);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tl('تعذّر الحفظ: {0}', [e])),
        backgroundColor: AppColors.error,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    // كلّ رجوعٍ يحمل «عُدِّل؟» — زرّ الحاسبة وEsc ورجوع أندرويد كانت تُغلق بلا نتيجة فلا تتحدّث القائمة، ويُفتح الجهاز
    // ثانيةً ببروتوكوله القديم رغم أنّ الخادم حفظ الجديد (المالك ٢٧ أكتوبر).
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: _scaffold(context),
    );
  }

  Widget _scaffold(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        // عنوان الحاسبة صريحاً: رأسها يقرأ نصّ عنوان الموبايل حين يكون Text، وعنوان الموبايل هنا يُقاس بعرضه ([_barTitle]).
        title: _d.name,
        mobile: AppBar(
          title: _barTitle(),
          backgroundColor: AppColors.appBar,
          foregroundColor: AppColors.textHi,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(LucideIcons.arrowRight300),
            onPressed: () => Navigator.pop(context, _changed),
          ),
          actions: [
            // شبكة الألياف لهذا الأولت: صناديقه ومشتركوه وأعطاله.
            if (_isVsolOlt(_d) && Perms.has('devices.monitor'))
              IconButton(
                icon: const Icon(LucideIcons.cable300, size: 18),
                tooltip: tl('شبكة الألياف'),
                onPressed: () => openFiberHome(context, [_d], oltId: _d.id),
              ),
            // Reboot — يظهر فقط للأجهزة الي عندها credentials وبروتوكول مدعوم
            if (_canReboot())
              IconButton(
                icon: _rebooting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(LucideIcons.power300, size: 18, color: AppColors.warning),
                tooltip: tl('إعادة تشغيل الجهاز'),
                onPressed: _rebooting ? null : _confirmAndReboot,
              ),
            if (Perms.has('devices.manage')) ...[
              IconButton(
                  icon: const Icon(LucideIcons.pencil300, size: 18),
                  onPressed: _edit),
              IconButton(
                  icon:
                      Icon(LucideIcons.trash2300, size: 18, color: AppColors.error),
                  onPressed: _delete),
            ],
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(Sp.md),
        children: [
          // الحاسبة: شريط هويّةٍ عريض (صورة كبيرة تُكبَّر بالنقر + الحالة والحقائق + الاستجابة) بدل بطاقة الهاتف
          // وصفّ الأرقام تحتها (المالك ٢٤ أكتوبر: «بشكل حاسبة وليس موبايل»).
          if (DesktopScope.of(context))
            _deskHero()
          else ...[
            _heroCard(),
            const SizedBox(height: Sp.md),
            _statsRow(),
            _checkNoteSlot(),
          ],
          // ICMP sparkline log أُزيل (2026-08-11) — لا فائدة عمليّة له
          // Live Panels حسب البراند — تحتاج devices.monitor (2026-08-18).
          // الـview-only يشوف كارت hint بدل الـpanel.
          if (Perms.has('devices.monitor')) ...[
            if (_d.brand == 'mikrotik') ...[
              const SizedBox(height: Sp.md),
              // API (ثمّ الويب وSSH تلقائيّاً حين يكون منفذه مقفولاً) أو SSH أو SNMP — ٢٧ أكتوبر: «اكو اجهزه هواي
              // مقفول عليها». `null` للأجهزة القديمة المسجّلة بلا بروتوكول.
              if (_isMikrotikMonitorable(_d) && _d.hasCredentials) ...[
                if (_flowAvailable()) ...[_flowSwitch(), const SizedBox(height: Sp.md)],
                // لوحةٌ واحدة على الجهاز في كلّ لحظة: «التوزيع» جلسته المعمَّرة مكان قراءة اللوحة لا معها
                if (_flowMode && _flowAvailable())
                  SectorFlowView(key: ValueKey('flow-${_d.id}'), device: _d)
                else
                  MikrotikLivePanel(device: _d, onApClients: _onApClients),
              ] else
                _mikrotikHint(),
            ] else if (_d.brand == 'ubnt') ...[
              const SizedBox(height: Sp.md),
              // ⚠️ `ssh` مقبول كـ`api`: اتّصال UBNT في هذا التطبيق **هو**
              // SSH على المنفذ 22 (mca-status — يعمل على airOS 5/6/7/8 بلا
              // فروق). و«api» هنا تسمية عامّة للمراقبة الحيّة لا بروتوكولاً.
              // فمن يسجّل جهازه بـ`ssh` — وهو الأصحّ وصفاً — كان يُحرَم من
              // اللوحة كلّها ومن كشف الطراز معها.
              if (_isUbntMonitorable(_d) && _d.hasCredentials) ...[
                if (_flowAvailable()) ...[_flowSwitch(), const SizedBox(height: Sp.md)],
                if (_flowMode && _flowAvailable())
                  SectorFlowView(key: ValueKey('flow-${_d.id}'), device: _d)
                else
                  // 2026-08-18: نستعمل static detection من model + runtime
                  // detection من stats — الاثنين معاً يضمنان route صحيح
                  // للأجهزة الي model حقلها ما مضبوطة كـAF-60.
                  (_isEdgeSwitch(_d) || _edgeSwitchDetected)
                      ? EdgeSwitchLivePanel(device: _d)
                      : (_isAirFiber60(_d) || _af60RuntimeDetected)
                          ? AirFiber60LivePanel(device: _d)
                          : UbntLivePanel(
                              device: _d,
                              onApClients: _onApClients,
                              onAirFiber60Detected: () {
                                if (mounted && !_af60RuntimeDetected) {
                                  setState(() => _af60RuntimeDetected = true);
                                }
                              },
                            ),
              ] else
                _ubntHint(),
            ] else if (_d.brand == 'mimosa') ...[
              const SizedBox(height: Sp.md),
              if (_d.protocol == 'snmp' && _d.hasCredentials)
                MimosaLivePanel(device: _d)
              else
                _mimosaHint(),
            ] else if (_d.brand == 'cisco') ...[
              const SizedBox(height: Sp.md),
              if ({'ssh', 'telnet'}.contains(_d.protocol) && _d.hasCredentials)
                CiscoLivePanel(device: _d)
              else
                _ciscoHint(),
            ] else if (_d.brand == 'ruijie') ...[
              const SizedBox(height: Sp.md),
              if (_d.protocol == 'snmp' && _d.hasCredentials)
                RuijieLivePanel(device: _d)
              else
                _ruijieHint(),
            ] else if (_isVsolOlt(_d)) ...[
              // 🐛 كان هذا الفرع **خارج** كتلة `devices.monitor` — بديلاً
              // عنها لا جزءاً منها. فالمدير (‏`Perms.has` تُرجع له true
              // دائماً) يدخل الكتلة، ولا علامة فيها تطابق، فلا يرى اللوحة
              // أبداً. ولا يراها إلّا موظّفٌ **محرومٌ** من المراقبة.
              const SizedBox(height: Sp.md),
              // OLT من VSOL — SNMP وحده. الجهاز يكشف كلّ ONU كواجهةٍ
              // مستقلّة، فمسحةٌ واحدة تعطي حالة المشتركين كلّهم.
              if (_d.protocol == 'snmp' && _d.hasCredentials)
                VsolLivePanel(device: _d)
              else
                _vsolHint(),
            ],
          ] else if ({'mikrotik', 'ubnt', 'mimosa', 'ruijie', 'cisco', 'vsol', 'bdcom'}
                  .contains(_d.brand) ||
              _isVsolOlt(_d)) ...[
            const SizedBox(height: Sp.md),
            _noMonitorPermHint(),
          ],
          // «إعدادات الراديو» (المرحلة الثالثة، ٢٥ ديسمبر): للموظّف بلا الصلاحيّة مقفلةٌ بسببها لا مخفيّة — ومعها ما فتحه الخادم لهذا
          // الحساب من عمليّاتٍ أخرى (٢٦ ديسمبر: ما لم يُجرَّب على جهازٍ حقيقيّ لا يظهر مدخله)، ثمّ سجلّها كلّها.
          ValueListenableBuilder<int>(
            valueListenable: DeviceCaps.version,
            builder: (context, _, __) {
              final radio = _radioEditAvailable();
              final backup = RouterBackupScreen.available(_d);
              final ports = RouterPortsScreen.available(_d);
              final ppp = RouterPppScreen.available(_d);
              final link = LinkEditScreen.available(_d);
              final wifiKey = WifiKeyScreen.available(_d);
              if (!radio && !backup && !ports && !ppp && !link && !wifiKey) return const SizedBox.shrink();
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                if (radio) ...[const SizedBox(height: Sp.md), _radioEditTile()],
                if (link) ...[
                  const SizedBox(height: Sp.md),
                  _deviceEditTile(
                    key: const ValueKey('device-link-edit'),
                    icon: LucideIcons.arrowLeftRight300,
                    title: tl('الوصلة بطرفيها'),
                    detail: tl('تغييرٌ يلزمه طرفا الوصلة معاً (اسم الشبكة، العرض، تردّدٌ خارج قائمة المحطّة): البعيد أوّلاً ثمّ القريب، ويرجعان وحدهما إن لم تعد.'),
                    open: () => LinkEditScreen(device: _d),
                  ),
                ],
                if (wifiKey) ...[
                  const SizedBox(height: Sp.md),
                  _deviceEditTile(
                    key: const ValueKey('device-wifi-key'),
                    icon: LucideIcons.keyRound300,
                    title: tl('كلمة سرّ الشبكة'),
                    detail: tl('تغيير كلمة WPA لشبكةٍ مشفَّرة — تجربةً ترجع وحدها إن لم تثبّتها.'),
                    open: () => WifiKeyScreen(device: _d),
                  ),
                ],
                if (backup) ...[
                  const SizedBox(height: Sp.md),
                  _deviceEditTile(
                    key: const ValueKey('device-router-backup'),
                    icon: LucideIcons.hardDriveDownload300,
                    title: tl('نسخة احتياطيّة على الراوتر'),
                    detail: tl('نسخةٌ من إعداد الراوتر تُحفظ عليه نفسه — نقطة رجوعٍ قبل أيّ تعديل.'),
                    open: () => RouterBackupScreen(device: _d),
                  ),
                ],
                if (ports) ...[
                  const SizedBox(height: Sp.md),
                  _deviceEditTile(
                    key: const ValueKey('device-router-ports'),
                    icon: LucideIcons.network300,
                    title: tl('منافذ الراوتر'),
                    detail: RouterPortsScreen.tileDetail(),
                    open: () => RouterPortsScreen(device: _d),
                  ),
                ],
                if (ppp) ...[
                  const SizedBox(height: Sp.md),
                  _deviceEditTile(
                    key: const ValueKey('device-router-ppp'),
                    icon: LucideIcons.users300,
                    title: tl('جلسات PPP'),
                    detail: tl('المشتركون المتّصلون بالراوتر الآن، وقطع جلسة مشتركٍ ليعيد جهازه الاتّصال.'),
                    open: () => RouterPppScreen(device: _d),
                  ),
                ],
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    key: const ValueKey('device-changes-log'),
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DeviceChangesScreen(device: _d))),
                    icon: const Icon(LucideIcons.history300, size: 16),
                    label: Text(tl('سجلّ التعديلات')),
                  ),
                ),
              ]);
            },
          ),
          // معلومات الجهاز + protocol انتقلا للـhero card (2026-08-12)
          if (_d.notes != null && _d.notes!.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            _notesCard(),
          ],
          const SizedBox(height: Sp.xl),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // Hero card — الأيقونة + الاسم + IP + status hero + pulse
  // ══════════════════════════════════════════════════════════════
  /// اسم الجهاز في شريط العنوان بلا «…»: بحجمه إن وسعه سطره، وإلّا أصغر قليلاً، وإلّا على سطرين — وحين لا يسعه الشريط بحجمٍ
  /// مقروء (320 بخطّ 120٪، أو اسمٌ طويل بجانب أربعة أزرار) يُخلى الشريط منه ويُعرض كاملاً رأساً لبطاقة الهويّة ([_nameInHero]).
  /// ٢٩ نوفمبر — المالك: «صلحه» (كان «السكتر…» على أصغر شاشة بالخطّ المكبَّر).
  Widget _barTitle() => LayoutBuilder(builder: (context, c) {
        final style = DefaultTextStyle.of(context).style;
        final base = style.fontSize ?? 22;
        final ambient = MediaQuery.textScalerOf(context).scale(base) / base;
        final fit = NetworkDeviceDetailsScreen.fitTitle(
          _d.name,
          style: style,
          ambient: ambient,
          direction: Directionality.of(context),
          maxWidth: c.maxWidth,
          maxHeight: c.maxHeight.isFinite ? c.maxHeight : kToolbarHeight,
        );
        final inHero = fit == null;
        if (_nameInHero.value != inHero) {
          // القرار من عرض الشريط الفعليّ، وأثره في بطاقة الهويّة (شجرةٌ أخرى) ⇒ بعد هذا الإطار لا أثناء بنائه
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _nameInHero.value = inHero;
          });
        }
        if (fit == null) return const SizedBox.shrink();
        return Text(_d.name,
            key: const ValueKey('device-name-bar'),
            maxLines: fit.lines,
            overflow: TextOverflow.ellipsis,
            textScaler: TextScaler.linear(ambient * fit.scale));
      });

  /// النوع والطراز: «سكترات • BaseBox 5» على سطرٍ حين يسعهما، وإلّا الطراز تحت النوع (يصغر قليلاً إن كان أطول من السطر) —
  /// كان الطراز يُقصّ «BaseBo…» على الشاشة الضيّقة.
  Widget _typeAndModel() {
    final type = Text(NetworkDeviceLabels.typeLabel(_d.type), style: AppType.subtitle());
    final model = (_d.model ?? '').trim();
    if (model.isEmpty) return Align(alignment: AlignmentDirectional.centerStart, child: type);
    final modelStyle = AppType.body(color: AppColors.textMid);
    return LayoutBuilder(builder: (context, c) {
      final scaler = MediaQuery.textScalerOf(context);
      final dir = Directionality.of(context);
      double w(String text, TextStyle st) {
        final tp = TextPainter(text: TextSpan(text: text, style: st), textDirection: dir, textScaler: scaler, maxLines: 1)..layout();
        final x = tp.width;
        tp.dispose();
        return x;
      }

      final oneLine =
          w(NetworkDeviceLabels.typeLabel(_d.type), AppType.subtitle()) + w(' • ', AppType.muted()) + w(model, modelStyle) + 1 <= c.maxWidth;
      if (oneLine) {
        return Row(children: [
          type,
          Text(' • ', style: AppType.muted()),
          Text(model, key: const ValueKey('device-model'), style: modelStyle, maxLines: 1),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        type,
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(model, key: const ValueKey('device-model'), style: modelStyle, maxLines: 1),
        ),
      ]);
    });
  }

  Widget _heroCard() {
    final online = _d.lastStatus == 'online';
    return Container(
      key: const ValueKey('device-hero'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(R.card),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.brandSoftBg,
            AppColors.brandSoftBg,
          ],
        ),
        border: Border.all(color: AppColors.border, width: 1),
      ),
      padding: const EdgeInsets.all(Sp.lg),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // اسم الجهاز كاملاً هنا حين لا يسعه شريط العنوان ([_barTitle]) — لا «…» في أيّ الموضعين.
        ValueListenableBuilder<bool>(
          valueListenable: _nameInHero,
          builder: (_, show, __) => show
              ? Padding(
                  padding: const EdgeInsets.only(bottom: Sp.md),
                  child: Text(_d.name,
                      key: const ValueKey('device-name-hero'),
                      style: AppType.cardTitleBold(color: AppColors.textHi),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis),
                )
              : const SizedBox.shrink(),
        ),
        Row(children: [
          // Big brand badge with type icon corner + pulse ring
          Stack(clipBehavior: Clip.none, children: [
            // نقرة على الصورة تفتح المنتقي: أسماء الطُرُز ثنائيّة وغير
            // منتظمة، وانتظار إصدار جديد لكلّ طراز لا يُطابق ليس حلّاً.
            GestureDetector(
              onTap: Perms.has('devices.manage') ? _pickImage : null,
              child: DeviceImage(brand: _d.brand, model: _d.model, size: 64),
            ),
            // Pulse ring when online
            if (online)
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _pulseCtrl,
                    builder: (_, __) {
                      final t = _pulseCtrl.value;
                      return Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(R.lg + 6 * t),
                          border: Border.all(
                            color:
                                _statusColor.withValues(alpha: (1 - t) * 0.5),
                            width: 2,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            // Type icon (router/switch/link/sector) في زاوية علوى — يوضّح النوع
            Positioned(
              top: -4,
              right: -4,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.border, width: 1.5),
                ),
                child:
                    TypeIcon(type: _d.type, size: 12, color: AppColors.textHi),
              ),
            ),
          ]),
          const SizedBox(width: Sp.md),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                _pulseDot(online),
                const SizedBox(width: 6),
                Text(
                  online
                      ? tl('متّصل')
                      : (_d.lastStatus == 'offline' ? tl('غير متّصل') : tl('لم يُفحص')),
                  style: AppType.bodyBold(color: _statusColor),
                ),
              ]),
              const SizedBox(height: 4),
              // Type + Model على نفس السطر (لو model موجود) — وحين لا يسعهما السطر ينزل الطراز تحت النوع كاملاً بدل «…»
              _typeAndModel(),
              const SizedBox(height: 2),
              // IP
              Row(children: [
                Icon(LucideIcons.globe300, size: 12, color: AppColors.textLow),
                const SizedBox(width: 4),
                // النقر يفتح صفحة الجهاز داخل التطبيق (ويندوز: المتصفح)، والمطوّل ينسخ (المالك ٣٠ أكتوبر، ٧ ديسمبر).
                DeviceIpLink(_d.ip, title: _d.name, logins: DeviceWebSavedLogins.ofDevice(_d), style: AppType.bodyStrong()),
              ]),
              // Region (لو مُسند لواحدة) — 2026-08-18
              if (_region != null) ...[
                const SizedBox(height: 4),
                Builder(builder: (_) {
                  final color =
                      _parseRegionColorHex(_region!.color) ?? AppColors.brand;
                  return Row(children: [
                    Icon(LucideIcons.mapPin300, size: 12, color: color),
                    const SizedBox(width: 4),
                    // مرنة: اسم منطقةٍ طويل يلتفّ داخل حبّته بدل أن يفيض خارج البطاقة
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(R.pill),
                          border:
                              Border.all(color: color.withValues(alpha: 0.35)),
                        ),
                        child: Text(_region!.name,
                            style: AppType.microBold(color: color),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ]);
                }),
              ],
              // Location (لو موجود)
              if (_d.location != null && _d.location!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Icon(LucideIcons.building2300,
                        size: 12, color: AppColors.textLow),
                  ),
                  const SizedBox(width: 4),
                  // الموقع يُقرأ كاملاً: يلتفّ أسطراً (عنوانٌ طويل) بدل «…» بعد كلمتين
                  Flexible(
                    child: Text(_d.location!,
                        style:
                            AppType.muted(color: AppColors.textMid),
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis),
                  ),
                ]),
              ],
              // Protocol chip (لو محدَّد)
              if (_d.protocol != null) ...[
                const SizedBox(height: 6),
                Row(children: [
                  // ٢٩ نوفمبر: على 320 بخطّ 120٪ كانت الحبّة («API (HTTP):8728» + المفتاح) أعرض من عمودها بـ3.4 نقطة فتفيض — تصغر
                  // كلّها قليلاً حين تضيق (لا يُقصّ منها حرفٌ ولا رقم)، وبعرضها الطبيعيّ حين تتّسع.
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Container(
                        padding:
                            const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.brandSoftBg,
                          borderRadius: BorderRadius.circular(R.pill),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(_protocolIcon(_d.protocol!),
                              size: 10, color: AppColors.brand),
                          const SizedBox(width: 3),
                          Text(
                            '${NetworkDeviceLabels.protocolLabel(_d.protocol!)}${_d.apiPort != null ? ":${_d.apiPort}" : ""}',
                            style: AppType.daysWordBold(color: AppColors.brand),
                          ),
                          if (_d.hasCredentials) ...[
                            const SizedBox(width: 4),
                            Icon(LucideIcons.keyRound300,
                                size: 9, color: AppColors.success),
                          ],
                        ]),
                      ),
                    ),
                  ),
                ]),
              ],
            ]),
          ),
          // Response time + compact ICMP ping button
          Column(mainAxisSize: MainAxisSize.min, children: [
            if (online && _d.lastResponseMs != null) ...[
              Text(
                '${_d.lastResponseMs}',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: _statusColor,
                  height: 1,
                ),
              ),
              Text('ms',
                  style: TextStyle(fontSize: 9.5, height: 1.2, color: AppColors.textMid)),
              const SizedBox(height: 6),
            ],
            // زر ICMP مدمج — icon فقط
            InkWell(
              onTap: _probing ? null : _probe,
              borderRadius: BorderRadius.circular(R.sm),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: AppColors.brandSoftBg,
                  borderRadius: BorderRadius.circular(R.sm),
                ),
                child: _probing
                    ? SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                            strokeWidth: 1.5, color: AppColors.brand))
                    : Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(LucideIcons.zap300, size: 11, color: AppColors.brand),
                        const SizedBox(width: 3),
                        Text('ping',
                            style: AppType.microBold(color: AppColors.brand)),
                      ]),
              ),
            ),
          ]),
        ]),
      ]),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // الحاسبة: شريط الهويّة — الصورة كبيرة بالنقر، والحقائق بخطٍّ أكبر
  // ══════════════════════════════════════════════════════════════
  Widget _deskHero() {
    final online = _d.lastStatus == 'online';
    final statusText = online ? tl('متّصل') : (_d.lastStatus == 'offline' ? tl('غير متّصل') : tl('لم يُفحص'));
    final times = _history.where((h) => h.ms != null).map((h) => h.ms!).toList();
    final avg = times.isEmpty ? null : (times.reduce((a, b) => a + b) / times.length).round();
    final min = times.isEmpty ? null : times.reduce(math.min);
    final max = times.isEmpty ? null : times.reduce(math.max);
    final facts = <(IconData, String, String)>[
      (LucideIcons.globe300, tl('العنوان'), _d.ip),
      (LucideIcons.tag300, tl('النوع'), NetworkDeviceLabels.typeLabel(_d.type)),
      if (_d.model != null && _d.model!.isNotEmpty) (LucideIcons.box300, tl('الطراز'), _d.model!),
      if (_region != null) (LucideIcons.mapPin300, tl('المنطقة'), _region!.name),
      if (_d.location != null && _d.location!.isNotEmpty) (LucideIcons.building2300, tl('الموقع'), _d.location!),
      if (_d.protocol != null)
        (
          _protocolIcon(_d.protocol!),
          tl('الاتصال'),
          '${NetworkDeviceLabels.protocolLabel(_d.protocol!)}${_d.apiPort != null ? ":${_d.apiPort}" : ""}'
              '${_d.hasCredentials ? ' · بيانات الدخول محفوظة' : ''}',
        ),
    ];
    return Container(
      padding: const EdgeInsets.all(Sp.xl),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.border),
      )),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // الصورة: كبيرة، والنقر يفتحها بحجمٍ كامل قابلٍ للتكبير.
            Tooltip(
              message: tl('عرض الصورة بحجمٍ كبير'),
              child: Material(
                color: AppColors.surfaceSunken,
                borderRadius: BorderRadius.circular(R.lg),
                child: InkWell(
                  borderRadius: BorderRadius.circular(R.lg),
                  onTap: _viewImage,
                  child: Container(
                    width: 220,
                    padding: const EdgeInsets.all(Sp.md),
                    alignment: Alignment.center,
                    child: Stack(clipBehavior: Clip.none, children: [
                      DeviceImage(brand: _d.brand, model: _d.model, size: 180),
                      PositionedDirectional(
                        bottom: 0,
                        end: 0,
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            shape: BoxShape.circle,
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Icon(LucideIcons.zoomIn300, size: 14, color: AppColors.textMid),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
            const SizedBox(width: Sp.xl),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: _statusColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(R.pill),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        _pulseDot(online),
                        const SizedBox(width: 6),
                        Text(statusText, style: AppType.bodyBold(color: _statusColor)),
                      ]),
                    ),
                    const SizedBox(width: Sp.sm),
                    TypeIcon(type: _d.type, size: 16, color: AppColors.textMid),
                  ]),
                  const SizedBox(height: Sp.sm),
                  Text(
                    _d.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 24, height: 1.25),
                  ),
                  const SizedBox(height: Sp.md),
                  Wrap(
                    spacing: Sp.xl,
                    runSpacing: Sp.md,
                    children: [
                      for (final f in facts)
                        ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 150, maxWidth: 320),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(f.$1, size: 16, color: AppColors.textLow),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(f.$2, style: AppType.micro(color: AppColors.textMid)),
                                  // الزرّ الأيمن (أو الضغط المطوّل) ينسخ القيمة — المالك ٢٤ أكتوبر؛ والعنوان رابطٌ يفتح الجهاز
                                  // بالمتصفح (٣٠ أكتوبر).
                                  if (tlIs(f.$2, 'العنوان'))
                                    DeviceIpLink(f.$3, title: _d.name, logins: DeviceWebSavedLogins.ofDevice(_d), style: AppType.bodyBold())
                                  else
                                    Copyable(
                                      label: f.$2,
                                      value: f.$3,
                                      child: Text(
                                        f.$3,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppType.bodyBold(color: AppColors.textHi),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ]),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: Sp.xl),
            // الاستجابة: الرقم كبير، وزرّ الفحص، وإحصاء الجلسة.
            SizedBox(
              width: 230,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(Sp.md),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceSunken,
                      borderRadius: BorderRadius.circular(R.md),
                    ),
                    child: Column(children: [
                      Text(tl('زمن الاستجابة'), style: AppType.micro(color: AppColors.textMid)),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            online && _d.lastResponseMs != null ? '${_d.lastResponseMs}' : '—',
                            style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700, color: _statusColor, height: 1.1),
                          ),
                          if (online && _d.lastResponseMs != null) ...[
                            const SizedBox(width: 4),
                            Text('ms', style: AppType.body(color: AppColors.textMid)),
                          ],
                        ],
                      ),
                    ]),
                  ),
                  const SizedBox(height: Sp.sm),
                  SizedBox(
                    height: 40,
                    child: OutlinedButton.icon(
                      onPressed: _probing ? null : _probe,
                      icon: _probing
                          ? SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brand))
                          : Icon(LucideIcons.zap300, size: 16, color: AppColors.brand),
                      label: Text(tl('فحص الآن (ping)'), style: AppType.bodyBold(color: AppColors.brand)),
                      style: OutlinedButton.styleFrom(side: BorderSide(color: AppColors.border)),
                    ),
                  ),
                  const SizedBox(height: Sp.sm),
                  _deskStat(tl('المتوسّط'), avg == null ? '—' : '$avg ms'),
                  _deskStat(tl('الأدنى / الأقصى'), (min == null || max == null) ? '—' : '$min / $max ms'),
                  _deskStat(
                    tl('فقدان الحزم'),
                    _lastPacketLoss == null ? '—' : '${_lastPacketLoss!.toInt()}%',
                    color: _lastPacketLoss != null && _lastPacketLoss! > 0 ? AppColors.error : null,
                  ),
                  if (_checkNote() case final note?) ...[const SizedBox(height: Sp.sm), note],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _deskStat(String label, String value, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textMid)),
          ),
          Text(value, textDirection: TextDirection.ltr, style: AppType.bodyBold(color: color ?? AppColors.textHi)),
        ]),
      );

  /// الصورة بحجمٍ كبير (تكبير وتحريك بالفأرة)، ولمن يدير الأجهزة «تغيير الصورة» منها.
  Future<void> _viewImage() async {
    final canPick = Perms.has('devices.manage');
    final pick = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      barrierColor: AppColors.scrim,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.surface,
        insetPadding: const EdgeInsets.all(40),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.card)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 720),
          child: Padding(
            padding: const EdgeInsets.all(Sp.lg),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Expanded(
                  child: Text(
                    [_d.name, if (_d.model != null && _d.model!.isNotEmpty) _d.model!].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.title(color: AppColors.textHi),
                  ),
                ),
                IconButton(
                  tooltip: MaterialLocalizations.of(ctx).closeButtonTooltip,
                  icon: Icon(LucideIcons.x300, color: AppColors.textMid),
                  onPressed: () => Navigator.of(ctx).pop(false),
                ),
              ]),
              const SizedBox(height: Sp.sm),
              Flexible(
                child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  child: Center(child: DeviceImage(brand: _d.brand, model: _d.model, size: 520)),
                ),
              ),
              const SizedBox(height: Sp.sm),
              Text(tl('اسحب للتحريك، وعجلة الفأرة للتكبير'), style: AppType.micro(color: AppColors.textLow)),
              if (canPick) ...[
                const SizedBox(height: Sp.md),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.of(ctx).pop(true),
                    icon: Icon(LucideIcons.images300, size: 16, color: AppColors.brand),
                    label: Text(tl('تغيير الصورة'), style: AppType.bodyBold(color: AppColors.brand)),
                  ),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
    if (pick == true && mounted) await _pickImage();
  }

  Widget _pulseDot(bool online) {
    if (!online) {
      return Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: _statusColor, shape: BoxShape.circle),
      );
    }
    return AnimatedBuilder(
      animation: _pulseCtrl,
      builder: (_, __) {
        final t = _pulseCtrl.value;
        return Stack(alignment: Alignment.center, children: [
          Container(
            width: 8 + 6 * t,
            height: 8 + 6 * t,
            decoration: BoxDecoration(
              color: _statusColor.withValues(alpha: (1 - t) * 0.4),
              shape: BoxShape.circle,
            ),
          ),
          Container(
            width: 8,
            height: 8,
            decoration:
                BoxDecoration(color: _statusColor, shape: BoxShape.circle),
          ),
        ]);
      },
    );
  }

  // ══════════════════════════════════════════════════════════════
  // Stats row — 3 stat cards (ping avg / packet loss / آخر فحص)
  // ══════════════════════════════════════════════════════════════
  /// سطر الفحص تحت «فحص الآن (ping)» (المالك ١ نوفمبر): يردّ على الاتصال وخدمته المسجّلة أو قراءة لوحته لا ⇒ «الجهاز يردّ على
  /// الاتصال (ping) — تأكّد من إعدادات الجهاز: …» والحالة «متّصل» لا «مفصول»؛ لا يردّ شيء ⇒ «لا يردّ على ping — تأكّد من العنوان
  /// والشبكة». (٣٠ أكتوبر كان: «يردّ على ping، لكن SNMP:444 لا يردّ».)
  ///
  /// «يردّ» لا يُقال إلّا بفحصٍ انتهى بعد بدء فشل القراءة ([ReachVerdict.covers]): خطأٌ أحدث من الفحص = ربّما انطفأ الجهاز بعده،
  /// فلا سطر إعدادات (ولا من الخدمة) حتى يُعاد الفحص ([_onReadHealth] يعيده الآن) — ويبقى خطأ اللوحة وحده (المراجعة ١ نوفمبر).
  /// سطر الفحص في قائمة الهاتف **عنصرٌ واحد دائماً** (فارغٌ أو السطر). ٢١ ديسمبر: كان يُضاف عنصرين ويُحذف في `ListView` بلا مفاتيح،
  /// فيُزيح ما تحته — فتُهدم لوحة الجهاز وتُبنى من جديد مع كلّ ظهورٍ واختفاء: بياناتها ترمش وقراءتها تبدأ من أوّلها (دخولٌ جديد —
  /// عبر الـVPN أوّل قراءة مايكروتك مقفلٍ منفذ الـAPI فيه ~١٠ث)، وإن أُغلقت الشاشة أثناءها بقي مؤقّتها الدوريّ يتيماً.
  Widget _checkNoteSlot() {
    final note = _checkNote();
    return note == null ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.only(top: Sp.sm), child: note);
  }

  Widget? _checkNote() {
    final failure = DeviceReadHealth.instance.failureOf(_d.id);
    final c = _check;
    if (failure != null &&
        c != null &&
        c.reachable &&
        !ReachVerdict.covers(checkedAt: _checkAt, since: failure.since, now: DeviceReadHealth.clock())) {
      return null;
    }
    final note = DeviceCheckText.note(_d, c, readError: failure?.error, readOk: DeviceReadHealth.instance.okRecently(_d.id));
    if (note == null) return null;
    final tone = note.tone;
    return Container(
      key: const ValueKey('device-check-note'),
      padding: const EdgeInsets.all(Sp.sm),
      decoration: BoxDecoration(
        color: tone.softBg,
        border: Border.all(color: tone.softBorder),
        borderRadius: BorderRadius.circular(R.md),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(note.icon, size: 16, color: tone.onSoft),
        const SizedBox(width: 6),
        Expanded(
          child: Text.rich(
            TextSpan(children: [
              TextSpan(text: note.title, style: const TextStyle(fontWeight: FontWeight.w700)),
              TextSpan(text: ' — ${note.detail}'),
            ]),
            style: AppType.micro(color: tone.onSoft),
          ),
        ),
      ]),
    );
  }

  Widget _statsRow() {
    final times =
        _history.where((h) => h.ms != null).map((h) => h.ms!).toList();
    final avg = times.isEmpty
        ? null
        : (times.reduce((a, b) => a + b) / times.length).round();
    final min = times.isEmpty ? null : times.reduce(math.min);
    final max = times.isEmpty ? null : times.reduce(math.max);

    return Row(key: const ValueKey('device-ping-stats'), children: [
      Expanded(
          child: _statCard(
        icon: LucideIcons.zap300,
        label: tl('المتوسّط'),
        value: avg == null ? '—' : '$avg',
        unit: avg == null ? '' : 'ms',
        color: AppColors.brand,
      )),
      const SizedBox(width: 8),
      Expanded(
          child: _statCard(
        icon: LucideIcons.chartLine300,
        label: tl('الأدنى/الأقصى'),
        value: (min == null || max == null) ? '—' : '$min/$max',
        unit: '',
        color: AppColors.info,
      )),
      const SizedBox(width: 8),
      Expanded(
          child: _statCard(
        icon: LucideIcons.packageX300,
        label: tl('فقدان الحزم'),
        value: _lastPacketLoss == null ? '—' : '${_lastPacketLoss!.toInt()}',
        unit: _lastPacketLoss == null ? '' : '%',
        color: _lastPacketLoss != null && _lastPacketLoss! > 0
            ? AppColors.error
            : AppColors.success,
      )),
    ]);
  }

  Widget _statCard({
    required IconData icon,
    required String label,
    required String value,
    required String unit,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          // ٢٩ نوفمبر (المالك: «صلحه»): على 320 بخطّ 120٪ كان «الأدنى/الأقصى» و«فقدان الحزم» يُقصّان بـ«…» — العنوان يصغر قليلاً
          // ليسعه سطره (الثلاث بارتفاعٍ واحد)، وبحجمه حين يتّسع.
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                label,
                style: AppType.daysWord(color: AppColors.textMid),
                maxLines: 1,
              ),
            ),
          ),
          // دعامةٌ بارتفاع سطر العنوان بحجمه الأصليّ (محرفٌ بلا عرض): العنوان المصغَّر لا يقصّر بلاطته عن جارتَيها.
          Text('\u200B', style: AppType.daysWord(color: AppColors.textMid), maxLines: 1),
        ]),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            // ابنٌ بلا flex يحصل على قيدٍ غير محدود، فيفيض بدل أن
            // يُقصّ — و«min/max» هنا البلاطة **الوسطى** من ثلاث، فيسيل
            // الفائض تحت جارتها في RTL ويُرسَم فوقه. `Flexible` فضفاضة
            // فلا فرق حيث يتّسع أصلاً.
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textHi,
                  height: 1,
                ),
              ),
            ),
            if (unit.isNotEmpty) ...[
              const SizedBox(width: 3),
              Text(unit,
                  style: TextStyle(fontSize: 10.5, height: 1.3, color: AppColors.textLow)),
            ],
          ],
        ),
      ]),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // Notes card
  // ══════════════════════════════════════════════════════════════
  /// راديو ميكروتك/يوبيكويتي يُعدَّل من هنا — لا السويتش ولا الكاميرا ولا راديو 60 GHz (إعداده شيءٌ آخر).
  bool _radioEditAvailable() {
    if (!_d.hasCredentials || !RadioEditScreen.supports(_d)) return false;
    if (_d.type == 'switch' || _d.type == 'camera') return false;
    if (_d.brand == 'mikrotik') return _isMikrotikMonitorable(_d);
    return _isUbntMonitorable(_d) && !_isEdgeSwitch(_d) && !_edgeSwitchDetected && !_isAirFiber60(_d) && !_af60RuntimeDetected;
  }

  Widget _radioEditTile() => _deviceEditTile(
        key: const ValueKey('device-radio-edit'),
        icon: LucideIcons.slidersHorizontal300,
        title: tl('إعدادات الراديو'),
        detail: tl('التردّد وعرض القناة وقدرة الإرسال واسم الشبكة — تجربةً ترجع وحدها إن لم تُثبَّت.'),
        open: () => RadioEditScreen(device: _d),
      );

  /// مدخل عمليّةٍ تكتب على الجهاز: للموظّف بلا صلاحيّة «تعديل الأجهزة» مقفلٌ بسببه لا مخفيّ.
  Widget _deviceEditTile({required Key key, required IconData icon, required String title, required String detail, required Widget Function() open}) {
    final can = Perms.has(RadioEditScreen.permission);
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.lg), side: BorderSide(color: AppColors.border)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        onTap: () {
          if (!can) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(tl('تعديل إعدادات الأجهزة يحتاج صلاحيّة «تعديل الأجهزة»')),
              behavior: SnackBarBehavior.floating,
            ));
            return;
          }
          Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => open()));
        },
        child: Padding(
          padding: const EdgeInsets.all(Sp.md),
          child: Row(children: [
            Icon(icon, size: 18, color: AppColors.brand),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, style: AppType.bodyBold()),
                const SizedBox(height: 2),
                Text(detail, style: AppType.micro(color: AppColors.textMid)),
              ]),
            ),
            const SizedBox(width: Sp.sm),
            Icon(can ? LucideIcons.chevronLeft300 : LucideIcons.lock300, size: 18, color: AppColors.textLow),
          ]),
        ),
      ),
    );
  }

  Widget _notesCard() {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(LucideIcons.stickyNote300, size: 14, color: AppColors.brand),
          const SizedBox(width: 6),
          Text(tl('ملاحظات'),
              style: AppType.bodyBold()),
        ]),
        const SizedBox(height: 8),
        Text(_d.notes!,
            style: TextStyle(
                fontSize: 12.5, color: AppColors.textMid, height: 1.6)),
      ]),
    );
  }
}

/// airFiber 60 يُكتشف من model أو name — المستخدم يكتب أي variation:
/// "airFiber 60 LR" / "AF-60-LR" / "LR 60" / "60 GP" / "GP60" ...
/// نبحث في الحقلين معاً لتغطية كل الحالات.
///
/// 2026-08-18: نستثني موديلات AF-60-XG (5 GHz — مو 60 GHz) — كانت
/// `af60` تُطابقها بالخطأ. نتحقّق من variants الـ60 GHz الحقيقيّة:
/// LR / XR / XG (raw) لا / gp.
/// تمييزٌ ساكن من الطراز — يوفّر فحصاً شبكيّاً حين يكون الطراز معروفاً.
///
/// رموز EdgeSwitch تبدأ بـ`ES-` (‏ES-24-250W، ES-8-150W، ES-16-XG…)
/// ولا يبدأ بها أيّ راديو airOS. ومن سجّل الجهاز يدويّاً وكتب الاسم
/// الطويل «EdgeSwitch 24 250W» يُلتقط كذلك.
bool _isEdgeSwitch(NetworkDevice d) {
  final c = '${d.model ?? ''} ${d.name}'.toLowerCase();
  return c.contains('edgeswitch') ||
      RegExp(r'\bes-\d').hasMatch(c);
}

/// هل هذا OLT من VSOL — بالعلامة، أو بالطراز للأجهزة القديمة.
///
/// قبل ٢٠٢٦-١٠-٠١ كان الخادم يرفض علامة `vsol` («براند غير صالح»)،
/// فسُجّلت أجهزةٌ `other` وتُعرَف بطرازها. و`sysDescr` عبر SNMP
/// يُرجع `V1600D` نصّاً، فيكتبه كاشف الطراز في السجلّ وتلتقطه هذه
/// الدالّة بعدها.
///
/// والمطابقة ضيّقةٌ عمداً: «olt» وحدها تلتقط أسماءً كثيرةً لا تخصّنا،
/// فنشترط اسم المصنّع أو رمز السلسلة.
///
/// ٢٢ أكتوبر: صارت اللوحة لأولتيات BDCOM EPON كذلك — والحكم لـ[OltProfile]
/// (العلامة، أو طرازٌ يقول BDCOM على سجلٍّ قديم، لا سويتش BDCOM).
bool _isVsolOlt(NetworkDevice d) => OltProfile.fromDevice(d).opensOltPanel;

bool _isAirFiber60(NetworkDevice d) {
  final combined = '${d.model ?? ''} ${d.name}'.toLowerCase();
  if (combined.trim().isEmpty) return false;
  // عائلة Wave (Wave Long-Range · Wave Pro · Wave AP · Wave Nano…) راديو 60 GHz باحتياطيّ 5 GHz — لوحتها لوحة
  // الـ60 GHz. من الطراز وحده (الاسم يكتبه الوكيل).
  if (RegExp(r'\bwave\b').hasMatch((d.model ?? '').toLowerCase())) return true;
  // Explicit 60 GHz mentions
  if (combined.contains('60ghz') || combined.contains('60 ghz')) return true;
  if (combined.contains('airfiber 60') || combined.contains('airfiber60')) {
    return true;
  }
  // AF-60 variants — لكن ليس AF-60-XG (5GHz backhaul)
  final af60Match =
      RegExp(r'af[\s-]?60[\s-]?(lr|xr|gp|lite)?\b').firstMatch(combined);
  if (af60Match != null) {
    // إذا كان جزء من "af-60-xg" → false
    if (combined.contains('af-60-xg') ||
        combined.contains('af60-xg') ||
        combined.contains('af 60 xg')) {
      return false;
    }
    return true;
  }
  // Suffix variants: "LR 60" / "60 LR" / "gp 60" / "60 gp"
  if (RegExp(r'\b(lr|xr|gp)\s?60\b').hasMatch(combined)) return true;
  if (RegExp(r'\b60\s?(lr|xr|gp)\b').hasMatch(combined)) return true;
  return false;
}

/// هل يمكن مراقبة جهاز UBNT هذا حيّاً؟
///
/// اتّصاله SSH فعليّاً، والمشروع يسمّيه «api» تاريخيّاً — فنقبل الاثنين.
/// و`null` كذلك: أجهزة قديمة سُجّلت بلا بروتوكول.
bool _isUbntMonitorable(NetworkDevice d) =>
    d.protocol == null || d.protocol == 'api' || d.protocol == 'ssh';

/// ميكروتك يُراقَب بالـAPI (ومعه الويب وSSH تلقائيّاً) أو SSH أو SNMP — Telnet وحده لا.
bool _isMikrotikMonitorable(NetworkDevice d) => d.protocol != 'telnet';

extension _UbntHint on _NetworkDeviceDetailsScreenState {
  Widget _ubntHint() {
    final needsApi = _d.protocol != 'api';
    // UBNT: `ssh` يعادل `api` — الاتّصال واحد.
    final needsCreds = (_d.protocol == 'api' ||
            (_d.brand == 'ubnt' && _isUbntMonitorable(_d))) &&
        !_d.hasCredentials;
    final msg = needsApi
        ? tl('اختر بروتوكول API + أدخل user/password للـUBNT لعرض signal + throughput + stations')
        : (needsCreds
            ? tl('أدخل user/password لعرض المراقبة الحيّة (default: ubnt/ubnt)')
            : '');
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.brandSoftBg,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.brandSoftBorder),
      ),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppColors.brandSoftBg,
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Icon(LucideIcons.radioTower300,
              color: AppColors.brandAccent, size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tl('مراقبة UBNT airOS متوفّرة'),
                style: AppType.bodyBold()),
            const SizedBox(height: 4),
            Text(msg,
                style: TextStyle(
                    fontSize: 11, color: AppColors.textMid, height: 1.4)),
          ]),
        ),
        IconButton(
          icon: Icon(LucideIcons.pencil300, size: 18, color: AppColors.brand),
          onPressed: _edit,
        ),
      ]),
    );
  }

  /// كارت مختصر لموظّف بدون صلاحيّة devices.monitor — يوضّح إنّ Live Panel
  /// يحتاج إذن، بدلاً من إخفاء الصف كاملاً (المستخدم قد يظنّ إنّ الميزة عاطلة).
  Widget _noMonitorPermHint() {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.textLow.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppColors.textLow.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Icon(LucideIcons.lock300, color: AppColors.textMid, size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tl('المراقبة الحيّة مقفلة'),
                style: AppType.bodyBold()),
            const SizedBox(height: 4),
            Text(tl('تحتاج صلاحيّة "مراقبة Live" — راجع المدير.'),
                style: TextStyle(
                    fontSize: 11, color: AppColors.textMid, height: 1.4)),
          ]),
        ),
      ]),
    );
  }
}

extension _MikrotikHint on _NetworkDeviceDetailsScreenState {
  Widget _mikrotikHint() {
    final msg = !_isMikrotikMonitorable(_d)
        ? tl('اختر API أو SSH أو SNMP للراوتر لتفعيل المراقبة الحيّة — مع API يُجرَّب الويب وSSH تلقائيّاً إن كان منفذه مقفلاً')
        : (_d.protocol == 'snmp'
            ? tl('أدخل الـcommunity لتفعيل المراقبة الحيّة عبر SNMP')
            : tl('أدخل user/password للراوتر لتفعيل المراقبة الحيّة'));
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.brandSoftBg,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.brandSoftBorder),
      ),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppColors.brandSoftBg,
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Icon(LucideIcons.zap300, color: AppColors.info, size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tl('مراقبة حيّة متوفّرة لـMikrotik'),
                style: AppType.bodyBold()),
            const SizedBox(height: 4),
            Text(msg,
                style: TextStyle(
                    fontSize: 11, color: AppColors.textMid, height: 1.4)),
          ]),
        ),
        IconButton(
          icon: Icon(LucideIcons.pencil300, size: 18, color: AppColors.brand),
          onPressed: _edit,
          tooltip: tl('تعديل'),
        ),
      ]),
    );
  }
}

extension _MimosaHint on _NetworkDeviceDetailsScreenState {
  Widget _mimosaHint() {
    final needsSnmp = _d.protocol != 'snmp';
    final needsCreds = _d.protocol == 'snmp' && !_d.hasCredentials;
    final msg = needsSnmp
        ? tl('اختر بروتوكول SNMP + أدخل الـcommunity string (في حقل كلمة المرور) لعرض signal + throughput + margin.\n'
            'Mimosa يعطّل SSH/Telnet بشكل نهائي — SNMP هو الخيار الوحيد.')
        : (needsCreds
            ? tl('أدخل SNMP community string (default: public). '
                'فعّل SNMP من web UI للجهاز: Preferences → Management → SNMP.')
            : '');
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.warningSoftBg,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.warningSoftBorder),
      ),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppColors.warningSoftBg,
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Center(
            child: Text('M',
                style: AppType.statValue(color: AppColors.warning)),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tl('مراقبة Mimosa عبر SNMP'),
                style: AppType.bodyBold()),
            const SizedBox(height: 4),
            Text(msg,
                style: TextStyle(
                    fontSize: 11, color: AppColors.textMid, height: 1.4)),
          ]),
        ),
        IconButton(
          icon: Icon(LucideIcons.pencil300, size: 18, color: AppColors.brand),
          onPressed: _edit,
        ),
      ]),
    );
  }
}

extension _RuijieHint on _NetworkDeviceDetailsScreenState {
  /// إرشادٌ يقول **أين** يُفعَّل SNMP على الـOLT، لا «فعّله» وحدها.
  ///
  /// المشغّل يقف أمام جهازٍ لا يعرف قوائمه، وإرشادٌ عامٌّ يُبقيه واقفاً.
  Widget _vsolHint() {
    final needsSnmp = _d.protocol != 'snmp';
    final vendor = OltProfile.fromDevice(_d).vendor;
    final bdcom = vendor == OltVendor.bdcom;
    // HSGQ: المسار كما في واجهة الجهاز نفسها (لقطة المالك ٢٨ أكتوبر).
    final hsgqWhere = tl('HSGQ: من واجهة الجهاز Advanced Setting ← Service ← SNMP، والمطلوب «Read Community» (الافتراضيّة "public").');
    final cdataWhere = tl('C-Data: المطلوب «Read Community» للقراءة — الافتراضيّة "public".');
    // هواوي (١٨ ديسمبر): تُعرض بـdisplay snmp-agent community read وتُضاف من وضع الإعداد بالأمر أدناه.
    final huaweiWhere = tl('هواوي: المطلوب «Read Community» للقراءة — تُضاف من الـCLI بالأمر snmp-agent community read <الاسم>.');
    final where = switch (vendor) {
      OltVendor.hsgq => hsgqWhere,
      OltVendor.cdata => cdataWhere,
      OltVendor.huawei => huaweiWhere,
      _ => null,
    };
    final msg = where != null
        ? (needsSnmp ? tl('اختر بروتوكول SNMP وأدخل الـcommunity.\n{0}', [where]) : tl('أدخل الـcommunity string.\n{0}', [where]))
        : needsSnmp
            ? tl('اختر بروتوكول SNMP وأدخل الـcommunity.\n'
                '{0}', [bdcom ? tl('BDCOM: تُضبط بالأمر snmp-server community <الاسم> ro من الـCLI.') : tl('VSOL V1600D: الافتراضيّة عادةً "public" للقراءة، وتُضبط من واجهة الجهاز أو بالأمر snmp-server community.')])
            : tl('أدخل الـcommunity string.{0}', [bdcom ? '' : tl(' الافتراضيّة على V1600D عادةً "public".')]);
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.brandSoftBg,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.brandSoftBorder),
      ),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppColors.brandSoftBg,
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Icon(LucideIcons.server300, color: AppColors.brandAccent),
        ),
        const SizedBox(width: 12),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tl('مراقبة OLT عبر SNMP'), style: AppType.bodyBold()),
            const SizedBox(height: 4),
            Text(msg,
                style: TextStyle(
                    fontSize: 11, color: AppColors.textMid, height: 1.4)),
          ]),
        ),
        IconButton(
          icon: Icon(LucideIcons.pencil300, size: 18, color: AppColors.brand),
          onPressed: _edit,
        ),
      ]),
    );
  }

  Widget _ruijieHint() {
    final needsSnmp = _d.protocol != 'snmp';
    final needsCreds = _d.protocol == 'snmp' && !_d.hasCredentials;
    final msg = needsSnmp
        ? tl('اختر بروتوكول SNMP + أدخل الـcommunity string (في حقل كلمة المرور).\n'
            'Ruijie/Reyee: فعّل SNMP من web UI (Advanced → Basics → SNMP) وأنشئ Read Community.')
        : (needsCreds
            ? tl('أدخل SNMP community string. '
                'أنشئه من Reyee web UI: Advanced → Basics → SNMP → أضف Community مع صلاحية Read.')
            : '');
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.brandSoftBg,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.brandSoftBorder),
      ),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppColors.brandSoftBg,
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Center(
            child: Text('R',
                style: AppType.statValue(color: AppColors.brandAccent)),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tl('مراقبة Ruijie / Reyee عبر SNMP'),
                style: AppType.bodyBold()),
            const SizedBox(height: 4),
            Text(msg,
                style: TextStyle(
                    fontSize: 11, color: AppColors.textMid, height: 1.4)),
          ]),
        ),
        IconButton(
          icon: Icon(LucideIcons.pencil300, size: 18, color: AppColors.brand),
          onPressed: _edit,
        ),
      ]),
    );
  }
}

class _PingSample {
  final DateTime at;
  final int? ms;
  final bool online;
  const _PingSample({required this.at, this.ms, required this.online});
}

/// نفس منطق _parseRegionColor في الشاشات الأخرى — top-level helper.
Color? _parseRegionColorHex(String? hex) {
  if (hex == null || hex.isEmpty) return null;
  final s = hex.startsWith('#') ? hex.substring(1) : hex;
  final n = int.tryParse(s, radix: 16);
  if (n == null) return null;
  return Color(0xFF000000 | n);
}

extension _CiscoHint on _NetworkDeviceDetailsScreenState {
  Widget _ciscoHint() => Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: BoxDecoration(
          color: AppColors.brandSoftBg,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.brandSoftBorder),
        ),
        child: Row(children: [
          Icon(LucideIcons.network300, color: AppColors.brand, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tl('مراقبة سويتش Cisco'), style: AppType.bodyBold()),
              const SizedBox(height: 4),
              Text(
                tl('اختر SSH وأدخل بيانات دخول السويتش لعرض النظام والمنافذ. '
                'إذا كان الجهاز يدعم Telnet فقط، اختره وحدّد منفذه. '
                'تحتاج صلاحية قراءة أوامر show.'),
                style: AppType.body(color: AppColors.textMid),
              ),
            ]),
          ),
          if (Perms.has('devices.manage'))
            IconButton(
              icon: Icon(LucideIcons.pencil300, size: 18, color: AppColors.brand),
              onPressed: _edit,
              tooltip: tl('إعداد الاتصال'),
            ),
        ]),
      );
}

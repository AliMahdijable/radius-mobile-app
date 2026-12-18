import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/device_identity.dart';
import '../../api/network_devices_api.dart';
import '../../core/net/device_net.dart';
import '../../core/util/format.dart';
import '../../models/device_region.dart';
import '../../models/network_device.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../core/widgets/app_sheet.dart';
import '../../widgets/list_kit.dart';
import '../desktop/desk_widgets.dart';
import '../../core/widgets/copyable.dart';
import '../dashboard/widgets/pill_tabs.dart';
import 'scan_range.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Bulk scanner — يفحص شبكةً (‎/24‎ أو أيّ ‎/N‎) أو مدى «من – إلى» ([ScanRange]) بالتوازي على 6 ports شائعة،
/// يعرض النتائج live، ويسمح للمستخدم يختار أجهزة يضيفها دفعة واحدة.
///
/// **اسم الجهاز من الجهاز (١٣ ديسمبر ٢٠٢٦ — المالك: «قسم اضافة الاجهزه بالسكان نحتاج نرتبه اكثر… اريد يجلب اسم الجهاز تلقائي او
/// اختياري بحيث التلقائي ياخذ اسم الجهاز device name»):**
/// 1. كلّ جهازٍ يظهر يُسأل عن اسمه بلا دخول ([DeviceIdentityProbe.quick]: اكتشاف يوبيكويتي + SNMP) — يظهر اسمه وطرازه في صفّه،
///    ويُصحَّح صانعه حين يحسمه الجهاز نفسه.
/// 2. نافذة الإضافة: «الاسم: من الجهاز | بادئة + رقم»، وبيانات دخولٍ لكلّ صانع؛ «من الجهاز» يقرأ بالدخول اسمَ ما لم يُرسله
///    ([DeviceIdentityProbe.byLogin]) — ويتوقّف عن صانعٍ رُفضت بياناته مرّتين بلا نجاح.
/// 3. القلم في كلّ صفّ: اسمٌ يكتبه المستخدم بيده يتقدّم كلّ شيء.
/// 4. شرائح الصانع («الكل · Mikrotik · Ubiquiti…») تصفّي القائمة، و«تحديد الكل» يحدّد الظاهر.
///
/// **طريقة الاتّصال (١٣ ديسمبر — المالك: «المايكروتيك يجب ان يضاف api وبالبحث يظهر هم api ميمسوسا snmp جهاز ubnt ssh وهكذا حسب
/// الاجهزه الي متوفره يمنا لازم تفهم كيف تضاف الاجهزه تلقائي»):** كلّ جهازٍ يُضاف بالطريق الذي تقرؤه به لوحته
/// ([NetworkDeviceLabels.autoRoute]: مايكروتك API، يوبيكويتي SSH، ميموسا وروجي والأولتات SNMP، سيسكو SSH/Telnet) — لا بأوّل منفذٍ
/// فُتح. الطريق شارةٌ في الصفّ («API»، «SSH»…) تنبّه حين لم يُجب منفذه أثناء الفحص، وبالنقر عليها يُغيَّر النوع والطريق قبل
/// الإضافة. والعلامة تُعرف بلا دخول: منفذا مايكروتك (8728 · Winbox 8291)، والترويسة، والاكتشاف وSNMP، وصفحة الويب
/// ([WebFingerprint]) — وتخمين المنفذ وحده يظهر بـ«؟».
class BulkScanScreen extends StatefulWidget {
  const BulkScanScreen({super.key, this.existingIps = const {}});

  /// IPs موجودة مسبقاً في قائمة أجهزة المدير — تظهر بالقائمة كـ"مضاف مسبقاً"
  /// وغير قابلة للتحديد (dedup ضد إضافة نفس الجهاز مرّتين). 2026-08-18.
  final Set<String> existingIps;

  @override
  State<BulkScanScreen> createState() => _BulkScanScreenState();
}

/// مجموعات بيانات الدخول في نافذة الإضافة — لكلّ صانعٍ بياناته (كلمة سرّ مايكروتك غير يوبيكويتي غالباً).
enum ScanCredGroup { mikrotik, ubnt, snmp, other }

/// عددٌ بتمييزه: «جهاز» · «جهازين» · «5 أجهزة» · «12 جهازاً».
String arDevices(int n) => arCount(n, one: tl('جهاز'), two: tl('جهازين'), few: tl('أجهزة'), many: tl('جهازاً'));

class _BulkScanScreenState extends State<BulkScanScreen> {
  final _baseCtrl = TextEditingController(text: '192.168.1');

  /// «من – إلى» (المالك ١٤ نوفمبر: «نخلي اختياري يختار رينج من الى مثلا 10.10.10.2-10.10.10.20») بدل خانة الشبكة.
  bool _fromTo = false;
  final _fromCtrl = TextEditingController();
  final _toCtrl = TextEditingController();

  bool _scanning = false;
  int _done = 0;
  int _total = 254;
  final List<ScanResult> _found = [];
  final Set<String> _selected = {}; // ip strings

  /// نسخةٌ **حيّة** من `widget.existingIps`.
  ///
  /// 🐛 كان الصفّ يقرأ `widget.existingIps` مباشرةً — وهي لقطةٌ تُلتقط
  /// عند فتح الشاشة ولا تتغيّر أبداً. فبعد إضافةٍ ناجحة يُمسح التحديد
  /// فتختفي علامة الاختيار، ولا تظهر شارة «مضاف مسبقاً» لأنّ المجموعة
  /// لم تنمُ — فيعود الصفّ كأنّ شيئاً لم يحدث، ويظنّ المستخدم أنّ
  /// الإضافة فشلت.
  late final Set<String> _existing = {...widget.existingIps};
  bool _adding = false;
  int _added = 0;
  int _mutated = 0; // كم جهاز أُضيف — للـcaller
  List<DeviceRegion> _regions = const [];

  // ── اسم الجهاز ──
  /// ما قاله كلّ جهازٍ عن نفسه (بالعنوان).
  final Map<String, DeviceIdentity> _ident = {};

  /// أجهزةٌ يُنتظر جواب سؤالها بلا دخول.
  final Set<String> _identPending = {};
  final List<ScanResult> _identQueue = [];
  int _identActive = 0;

  /// فحصٌ جديد يُبطل أجوبة الفحص السابق.
  int _scanGen = 0;

  /// أسماءٌ كتبها المستخدم بيده (بالعنوان) — تبقى بين فحصٍ وآخر في الشاشة نفسها.
  final Map<String, String> _manual = {};

  /// نوعٌ وطريقٌ اختارهما المستخدم بيده (بالعنوان) — يتقدّمان ما عرفه الفحص، ويبقيان بين فحصٍ وآخر.
  final Map<String, String> _brandSet = {};
  final Map<String, String> _protoSet = {};

  /// تصفية القائمة بالصانع — null = الكل.
  String? _filter;

  /// قراءة الأسماء بالدخول عند الإضافة: كم قُرئ من كم.
  int _namesDone = 0;
  int _namesTotal = 0;

  /// آخر ما اختاره المستخدم في نافذة الإضافة — يعود كما تركه.
  String _prefix = tl('جهاز');
  bool _fromDevice = true;

  @override
  void initState() {
    super.initState();
    _detectLocalSubnet();
    _loadRegions();
  }

  Future<void> _loadRegions() async {
    try {
      final r = await NetworkDevicesApi.listRegions();
      if (mounted) setState(() => _regions = r);
    } catch (_) {}
  }

  @override
  void dispose() {
    _baseCtrl.dispose();
    _fromCtrl.dispose();
    _toCtrl.dispose();
    super.dispose();
  }

  /// الصانع: ما اختاره المستخدم، ثمّ ما حسمه الجهاز نفسه، وإلّا تخمين المنفذ.
  String _brandOf(ScanResult r) => _brandSet[r.ip] ?? _ident[r.ip]?.brand ?? r.guessBrand;

  /// الصانع تخمينٌ من المنفذ وحده (لا منفذ مايكروتك ولا ترويسة ولا جوابٌ منه ولا اختيار) — وقد انتهى سؤاله.
  bool _brandWeak(ScanResult r) =>
      !r.brandSure &&
      !_brandSet.containsKey(r.ip) &&
      _ident[r.ip]?.brand == null &&
      !_identPending.contains(r.ip) &&
      _brandOf(r) != 'other';

  /// تبديل الطريقة: ما كُتب في الأولى يملأ الثانية (الشبكة ⇒ أوّل عنوانٍ وآخره، والمدى ⇒ ‎أ-ب‎) — لا يُعاد من الصفر.
  void _setFromTo(bool v) {
    if (v == _fromTo) return;
    setState(() {
      if (v) {
        final r = parseScanNetwork(_baseCtrl.text).range;
        if (r != null && _fromCtrl.text.trim().isEmpty && _toCtrl.text.trim().isEmpty) {
          _fromCtrl.text = r.firstIp;
          _toCtrl.text = r.lastIp;
        }
      } else {
        final r = parseScanFromTo(_fromCtrl.text, _toCtrl.text).range;
        if (r != null) _baseCtrl.text = '${r.firstIp}-${r.lastIp}';
      }
      _fromTo = v;
    });
  }

  /// يجرّب استخراج WiFi IP من NetworkInterface — يقترحه في الحقل.
  Future<void> _detectLocalSubnet() async {
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in ifaces) {
        for (final a in iface.addresses) {
          final ip = a.address;
          // نتجاهل link-local (169.254.*) والـcellular typically 10.x
          if (ip.startsWith('169.254.')) continue;
          if (ip.startsWith('192.168.') ||
              ip.startsWith('10.') ||
              ip.startsWith('172.')) {
            final parts = ip.split('.');
            if (parts.length == 4) {
              final base = '${parts[0]}.${parts[1]}.${parts[2]}';
              if (mounted) setState(() => _baseCtrl.text = base);
              return;
            }
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _startScan() async {
    final parsed = _fromTo ? parseScanFromTo(_fromCtrl.text, _toCtrl.text) : parseScanNetwork(_baseCtrl.text);
    final range = parsed.range;
    if (range == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(parsed.error ?? tl('صيغة غير صحيحة')),
        backgroundColor: AppColors.errorFill,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
      ));
      return;
    }
    final total = range.count;
    setState(() {
      _scanning = true;
      _done = 0;
      _total = total;
      _found.clear();
      _selected.clear();
      _scanGen++;
      _ident.clear();
      _identPending.clear();
      _identQueue.clear();
      _filter = null;
    });
    HapticFeedback.mediumImpact();
    try {
      final results = await NetworkDevicesApi.bulkScanIps(
        ips: range.ips,
        onProgress: (done, total) {
          if (mounted) {
            setState(() {
              _done = done;
              _total = total;
            });
          }
        },
        onFound: (r) {
          if (mounted) {
            setState(() {
              _found.add(r);
              // 2026-08-18: لا نُحدّد أي جهاز افتراضياً (كان يُحدّد الكل
              // → subnet /24 = 200 جهاز يُضاف بضغطة واحدة بدون قصد).
              // المستخدم يختار يدوياً أو يستعمل "تحديد الكل" من bottom bar.
            });
            if (!_existing.contains(r.ip)) _queueIdentity(r);
            HapticFeedback.selectionClick();
          }
        },
      );
      if (mounted) {
        // ترتيب القائمة بالعنوان كاملاً كما يرتّبه الماسح (كانت بترتيب الوصول).
        setState(() {
          _scanning = false;
          final order = {for (var i = 0; i < results.length; i++) results[i].ip: i};
          _found.sort((a, b) => (order[a.ip] ?? 0).compareTo(order[b.ip] ?? 0));
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tl('انتهى الفحص — وُجد {0}', [arDevices(results.length)])),
          backgroundColor: AppColors.brand,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _scanning = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tl('فشل: {0}', [e])),
          backgroundColor: AppColors.errorFill,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  // ── السؤال بلا دخول: طابورٌ بسقف (٦ على شبكة الجهاز، ٣ عبر ممرّ «وضع VPN» — كلّ رسالةٍ هناك طلبٌ للخادم) ──

  void _queueIdentity(ScanResult r) {
    _identPending.add(r.ip);
    _identQueue.add(r);
    _pumpIdentity();
  }

  void _pumpIdentity() {
    final gen = _scanGen;
    while (_identQueue.isNotEmpty) {
      final cap = DeviceNet.viaPipe(_identQueue.first.ip) ? 3 : 6;
      if (_identActive >= cap) return;
      final r = _identQueue.removeAt(0);
      _identActive++;
      DeviceIdentityProbe.quick(r.ip, brandGuess: r.guessBrand, brandSure: r.brandSure, openPort: r.openPort).then((id) {
        if (!mounted || gen != _scanGen) return;
        setState(() {
          _identPending.remove(r.ip);
          if (id != null) _ident[r.ip] = id.merge(_ident[r.ip]);
        });
      }, onError: (Object _) {
        if (mounted && gen == _scanGen) setState(() => _identPending.remove(r.ip));
      }).whenComplete(() {
        _identActive--;
        if (mounted && gen == _scanGen) _pumpIdentity();
      });
    }
  }

  // ── الاسم اليدويّ ──

  Future<void> _rename(ScanResult r) async {
    final id = _ident[r.ip];
    final ctrl = TextEditingController(text: _manual[r.ip] ?? id?.name ?? '');
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tl('اسم الجهاز')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(r.ip, textDirection: TextDirection.ltr, textAlign: TextAlign.end, style: AppType.muted(color: AppColors.textMid)),
            const SizedBox(height: Sp.sm),
            TextField(
              key: const ValueKey('bulk-scan-rename-field'),
              controller: ctrl,
              autofocus: true,
              maxLength: DeviceNames.maxLength,
              decoration: InputDecoration(
                hintText: tl('مثال: سكتر الحيّ 3'),
                isDense: true,
                filled: true,
                fillColor: AppColors.surfaceInput,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(R.sm), borderSide: BorderSide.none),
              ),
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
            if (id?.reported != null)
              Text(tl('اسمه في الجهاز: {0}', [id!.reported!]), style: AppType.muted(color: AppColors.textMid)),
          ],
        ),
        actions: [
          if (_manual.containsKey(r.ip))
            TextButton(
              key: const ValueKey('bulk-scan-rename-reset'),
              onPressed: () => Navigator.pop(ctx, ''),
              child: Text(tl('أعد اسم الجهاز')),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tl('إلغاء'))),
          FilledButton(
            key: const ValueKey('bulk-scan-rename-save'),
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            style: FilledButton.styleFrom(backgroundColor: AppColors.brand),
            child: Text(tl('حفظ')),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => ctrl.dispose());
    if (res == null || !mounted) return;
    setState(() {
      final v = DeviceNames.clean(res);
      if (v == null) {
        _manual.remove(r.ip);
      } else {
        _manual[r.ip] = v;
        // اسمٌ كُتب لجهاز = نيّة إضافته.
        if (!_existing.contains(r.ip)) _selected.add(r.ip);
      }
    });
  }

  // ── الإضافة ──

  /// طريق القراءة المحفوظ مع الجهاز: ما اختاره المستخدم (إن كان من طرق نوعه)، وإلّا طريق نوعه ([NetworkDeviceLabels.autoRoute]) —
  /// مايكروتك API ولو فُتح غيره، يوبيكويتي SSH، ميموسا وروجي والأولتات SNMP، سيسكو SSH أو Telnet.
  ({String protocol, int apiPort}) _routeOf(ScanResult r) {
    final brand = _brandOf(r);
    final set = _protoSet[r.ip];
    if (set != null && NetworkDeviceLabels.protocolsFor(brand).contains(set)) {
      return (protocol: set, apiPort: _portFor(brand, set, r));
    }
    final a = NetworkDeviceLabels.autoRoute(brand, openPort: r.openPort);
    return (protocol: a.protocol, apiPort: a.port);
  }

  static int _portFor(String brand, String protocol, ScanResult r) => scanRoutePort(brand, protocol, r.openPort);

  /// منفذ الطريق لم يُجب أثناء الفحص؟ الماسح يجرّب المنافذ بترتيبها ويقف عند أوّل ما يُفتح — فكلّ منفذٍ قبله لم يُجب، وما بعده
  /// لا يُعرف. SNMP (UDP) لا يقيسه الفحص.
  bool _routeClosed(ScanResult r, ({String protocol, int apiPort}) route) {
    if (route.protocol == 'snmp') return false;
    const order = NetworkDevicesApi.scanPorts;
    final at = order.indexOf(route.apiPort);
    final found = order.indexOf(r.openPort);
    return at >= 0 && found >= 0 && at < found;
  }

  static ScanCredGroup _groupOf(String brand, String protocol) {
    if (protocol == 'snmp') return ScanCredGroup.snmp;
    return switch (brand) {
      'mikrotik' => ScanCredGroup.mikrotik,
      'ubnt' => ScanCredGroup.ubnt,
      _ => ScanCredGroup.other,
    };
  }

  ScanCredGroup _groupOfResult(ScanResult r) => _groupOf(_brandOf(r), _routeOf(r).protocol);

  /// جهازٌ يُقرأ اسمه بالدخول ببيانات مجموعته — أو null (لا بيانات، أو طريقٌ لا اسم فيه).
  LoginTarget? _loginTargetOf(ScanResult r, ScanAddOptions o) {
    final brand = _brandOf(r);
    final route = _routeOf(r);
    switch (_groupOf(brand, route.protocol)) {
      case ScanCredGroup.snmp:
        final c = o.community.trim();
        if (c.isEmpty) return null;
        // `public` سُئل به أثناء الفحص فلم يُجب — لا يُعاد.
        if (c == 'public' && !_identPending.contains(r.ip)) return null;
        return LoginTarget(ip: r.ip, brand: brand, protocol: 'snmp', port: route.apiPort, community: c);
      case ScanCredGroup.mikrotik:
        final c = o.creds[ScanCredGroup.mikrotik];
        if (c == null || c.user.trim().isEmpty) return null;
        return LoginTarget(ip: r.ip, brand: 'mikrotik', protocol: route.protocol, port: route.apiPort, user: c.user, pass: c.pass);
      case ScanCredGroup.ubnt:
        final c = o.creds[ScanCredGroup.ubnt];
        if (c == null || c.user.trim().isEmpty) return null;
        // airOS يُقرأ بـSSH: جهازٌ لم يفتح ٢٢ أثناء الفحص لا يُنتظر عليه.
        if (r.openPort != 22 && r.guessProtocol != 'ssh') return null;
        return LoginTarget(ip: r.ip, brand: 'ubnt', protocol: 'ssh', port: 22, user: c.user, pass: c.pass);
      case ScanCredGroup.other:
        return null;
    }
  }

  /// يقرأ بالدخول اسم كلّ جهازٍ في [need]. لكلّ مجموعة: جهازٌ واحدٌ في كلّ مرّة حتى يُقبل دخول — كلمة سرٍّ خاطئة لا تُرسَل لأكثر
  /// من جهازين (رفضان بلا نجاح ⇒ تتوقّف المجموعة) — ثمّ البقيّة بسقف (SSH يوبيكويتي يُتعب معالجه: ٢). يرجع المجموعات التي وقفت.
  Future<Set<ScanCredGroup>> _readNamesByLogin(List<ScanResult> need, ScanAddOptions o) async {
    final refused = <ScanCredGroup>{};
    final byGroup = <ScanCredGroup, List<LoginTarget>>{};
    for (final r in need) {
      final t = _loginTargetOf(r, o);
      if (t == null) continue;
      byGroup.putIfAbsent(_groupOf(t.brand, t.protocol), () => []).add(t);
    }
    final total = byGroup.values.fold<int>(0, (a, l) => a + l.length);
    if (total == 0) return refused;
    setState(() {
      _namesTotal = total;
      _namesDone = 0;
    });
    void tick(int n) {
      if (mounted && n > 0) setState(() => _namesDone += n);
    }

    await Future.wait(byGroup.entries.map((e) async {
      final queue = [...e.value];
      var oks = 0;
      var fails = 0;
      Future<void> one(LoginTarget t) async {
        try {
          final id = await DeviceIdentityProbe.byLogin(t);
          if (id != null) {
            oks++;
            _ident[t.ip] = id.merge(_ident[t.ip]);
          }
        } on DeviceAuthException {
          fails++;
        } catch (_) {/* جهازٌ واحد لا يُسقط البقيّة */}
        tick(1);
      }

      // تجربة البيانات: واحداً واحداً حتى يُقبل دخول (أو أربع محاولاتٍ بلا حسم — أجهزةٌ لا تردّ).
      var tries = 0;
      while (queue.isNotEmpty && oks == 0 && fails < 2 && tries < 4) {
        tries++;
        await one(queue.removeAt(0));
      }
      if (oks == 0 && fails >= 2) {
        refused.add(e.key);
        tick(queue.length);
        queue.clear();
        return;
      }
      final cap = switch (e.key) {
        ScanCredGroup.ubnt => 2,
        ScanCredGroup.mikrotik => 4,
        _ => 6,
      };
      Future<void> worker() async {
        while (queue.isNotEmpty) {
          await one(queue.removeAt(0));
        }
      }

      await Future.wait([for (var i = 0; i < math.min(cap, queue.length); i++) worker()]);
    }));
    return refused;
  }

  Future<void> _addSelected() async {
    final targets = _found.where((r) => _selected.contains(r.ip) && !_existing.contains(r.ip)).toList();
    if (targets.isEmpty) return;
    final count = targets.length;

    // 2026-08-18: confirm صريح لو >20 جهاز — يحمي من ضغطة خطأ
    if (count > 20) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: Icon(LucideIcons.triangleAlert300,
              color: AppColors.warning, size: 32),
          title: Text(tl('إضافة {0}', [arDevices(count)])),
          content: Text(
            tl('ستُضاف {0} دفعةً واحدة. هل أنت متأكّد؟', [arDevices(count)]),
            style: const TextStyle(fontSize: 14, height: 1.3),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tl('إلغاء'))),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: AppColors.brand),
              child: Text(tl('تابع')),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
    }

    // ما تعرفه النافذة عن الأسماء الآن — تقوله للمستخدم قبل أن يختار.
    final groups = <ScanCredGroup, Set<String>>{};
    var manual = 0, named = 0, factory = 0;
    for (final r in targets) {
      groups.putIfAbsent(_groupOfResult(r), () => <String>{}).add(_brandOf(r));
      final id = _ident[r.ip];
      if (_manual.containsKey(r.ip)) {
        manual++;
      } else if (id?.name != null) {
        named++;
      } else if (id?.reported != null) {
        factory++;
      }
    }

    // Sheet قبل الإضافة — الاسم والمنطقة وبيانات الدخول لكلّ صانع
    final opts = await showAppSheet<ScanAddOptions>(
      barrierColor: AppColors.scrim,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(R.card)),
      ),
      builder: (_) => ScanAddOptionsSheet(
        count: count,
        regions: _regions,
        initialPrefix: _prefix,
        initialFromDevice: _fromDevice,
        groups: {for (final e in groups.entries) e.key: (count: targets.where((r) => _groupOfResult(r) == e.key).length, brands: e.value)},
        manual: manual,
        named: named,
        factory: factory,
      ),
    );
    if (opts == null || !mounted) return;
    _prefix = opts.prefix;
    _fromDevice = opts.fromDevice;

    setState(() {
      _adding = true;
      _added = 0;
      _namesDone = 0;
      _namesTotal = 0;
    });
    HapticFeedback.mediumImpact();

    // «من الجهاز»: ما لم يُرسل اسمه بلا دخول يُقرأ بالدخول ببيانات صانعه.
    var refused = <ScanCredGroup>{};
    if (opts.fromDevice) {
      final need = targets.where((r) => !_manual.containsKey(r.ip) && _ident[r.ip]?.reported == null).toList();
      if (need.isNotEmpty) refused = await _readNamesByLogin(need, opts);
      if (!mounted) return;
    }

    // 2026-08-18: بنِ payload كامل واستدع bulk-create endpoint (طلب واحد
    // بدل N — يتفادى rate-limit + سرعة أعلى + atomic transaction).
    final payload = <Map<String, dynamic>>[];
    var fromDeviceNames = 0;
    for (final r in targets) {
      final id = _ident[r.ip];
      final brand = _brandOf(r);
      final route = _routeOf(r);
      final group = _groupOf(brand, route.protocol);
      final creds = <String, dynamic>{};
      if (group == ScanCredGroup.snmp) {
        if (opts.community.trim().isNotEmpty) {
          creds['community'] = opts.community.trim();
          creds['version'] = 'v2c';
        }
      } else {
        final c = opts.creds[group];
        if (c != null && c.user.trim().isNotEmpty) creds['user'] = c.user.trim();
        if (c != null && c.pass.isNotEmpty) creds['pass'] = c.pass;
      }
      if (opts.fromDevice && !_manual.containsKey(r.ip) && id?.name != null) fromDeviceNames++;
      payload.add({
        // بادئةٌ فارغة كانت تُنتج اسماً يبدأ بمسافة («‏ 254») يبدو فارغاً في القائمة — نسقط إلى اسم البراند بدل ذلك.
        'name': DeviceNames.compose(
          ip: r.ip,
          manual: _manual[r.ip],
          fromDevice: opts.fromDevice,
          identity: id,
          prefix: opts.prefix,
          fallbackLabel: NetworkDeviceLabels.brandLabel(brand),
        ),
        'type': _typeFromBrand(brand),
        'brand': brand,
        'ip': r.ip,
        // 🐛 كان ٨٠ ثابتاً مهما كان المفتوح فعلاً — فجهازٌ لا ويب له
        // يُسجَّل بمنفذٍ مغلق.
        'port': r.openPort,
        'api_port': route.apiPort,
        'protocol': route.protocol,
        'region_id': opts.regionId,
        // الطراز والماك كما قالهما الجهاز (صورته تُطابَق من أوّل فتح).
        'model': id?.model,
        'mac': id?.mac,
        'location': null,
        'notes': tl('أُضيف عبر Bulk scan'),
        'credentials': creds.isEmpty ? null : creds,
      });
    }

    // العناوين التي نحاول إضافتها — لنعلّمها فور نجاح الطلب.
    final attemptedIps = targets.map((r) => r.ip).toList();

    String snackText;
    Color snackColor;
    try {
      final created = await NetworkDevicesApi.bulkCreate(payload);
      _added = created.length;
      _mutated += created.length;
      _existing.addAll(attemptedIps);
      final parts = <String>[tl('أُضيف {0}', [arDevices(created.length)])];
      if (opts.fromDevice && fromDeviceNames > 0) {
        parts.add(tl('{0} بأسمائها من الأجهزة', [fromDeviceNames]));
      }
      if (refused.isNotEmpty) {
        parts.add(tl('لم تُقبل بيانات دخول {0} — سُمّيت بالبادئة',
            [refused.map(ScanAddOptionsSheet.groupTitle).join(tl('، '))]));
      }
      snackText = parts.join(' — ');
      snackColor = refused.isEmpty ? AppColors.success : AppColors.warning;
    } catch (e) {
      snackText = tl('فشل: {0}', [e.toString().replaceFirst('Exception: ', '')]);
      snackColor = AppColors.error;
    }
    if (!mounted) return;
    setState(() {
      _adding = false;
      if (snackColor != AppColors.error) _selected.clear();
    });
    // نتيجة الإضافة لا تنتظر في الطابور خلف «انتهى الفحص».
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
      content: Text(snackText),
      backgroundColor: snackColor,
      behavior: SnackBarBehavior.floating,
      duration: Duration(seconds: refused.isEmpty ? 3 : 6),
    ));
  }

  String _typeFromBrand(String brand) {
    return switch (brand) {
      'mikrotik' => 'router',
      'ubnt' => 'link',
      'mimosa' => 'link',
      'ruijie' => 'ap',
      'cisco' => 'switch',
      _ => 'other',
    };
  }

  // ── الواجهة ──

  List<ScanResult> get _visible =>
      _filter == null ? _found : _found.where((r) => _brandOf(r) == _filter).toList();

  @override
  Widget build(BuildContext context) {
    // شريحة صانعٍ لم يبقَ منه جهاز (صُحّح صانعه) ⇒ الكل.
    if (_filter != null && !_found.any((r) => _brandOf(r) == _filter)) _filter = null;
    final visible = _visible;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        Navigator.pop(context, _mutated > 0);
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: deskPageBar(
          context,
          mobile: AppBar(
            title: Text(tl('اكتشاف الأجهزة')),
            backgroundColor: AppColors.appBar,
            foregroundColor: AppColors.textHi,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(LucideIcons.arrowRight300, size: 20),
              onPressed: () => Navigator.pop(context, _mutated > 0),
            ),
          ),
        ),
        body: Column(children: [
          _scannerBar(),
          _progressBar(),
          _filters(),
          Expanded(
            child: _found.isEmpty
                ? _empty()
                : ListView.separated(
                    key: const ValueKey('bulk-scan-results'),
                    padding: EdgeInsets.fromLTRB(
                        Sp.md, 8, Sp.md, Inset.route(context)),
                    itemCount: visible.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, i) => _resultTile(visible[i]),
                  ),
          ),
        ]),
        // 2026-08-18: BottomBar يظهر لو فيه نتائج (حتى لو ما مُحدَّد)
        // — يعرض زرّ "تحديد الكل" مفيد بعد ما شلنا auto-select.
        bottomNavigationBar: _found.isEmpty ? null : _bottomBar(visible),
      ),
    );
  }

  Widget _scannerBar() {
    final fieldStyle = AppType.body(color: AppColors.textHi).copyWith(fontSize: 14);
    InputDecoration deco(String label, String hint, {IconData? icon}) => InputDecoration(
          labelText: label,
          hintText: hint,
          prefixIcon: icon == null ? null : Icon(icon, size: 18, color: AppColors.textMid),
          filled: true,
          fillColor: AppColors.surfaceInput,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(R.sm),
            borderSide: BorderSide.none,
          ),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(Sp.md, 10, Sp.md, 8),
      color: AppColors.surface,
      child: Column(children: [
        // الطريقة («شبكة» أو «من – إلى») وزرّ البدء في صفٍّ واحد — فتأخذ الخانتان عرض الشاشة كلّه (عنوانٌ كامل بلا قصّ على ٣٢٠).
        Row(children: [
          PillTabs<bool>(
            options: [(false, tl('شبكة')), (true, tl('من – إلى'))],
            current: _fromTo,
            onSelect: _scanning ? (_) {} : _setFromTo,
          ),
          const Spacer(),
          FilledButton.icon(
            key: const ValueKey('bulk-scan-start'),
            onPressed: _scanning ? null : _startScan,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.brand,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              visualDensity: VisualDensity.compact,
            ),
            icon: _scanning
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onBrand))
                : const Icon(LucideIcons.radar300, size: 16),
            label: Text(_scanning ? tl('يمسح…') : tl('ابدأ')),
          ),
        ]),
        const SizedBox(height: 8),
        if (!_fromTo)
          TextField(
            key: const ValueKey('bulk-scan-network'),
            controller: _baseCtrl,
            enabled: !_scanning,
            textDirection: TextDirection.ltr,
            keyboardType: TextInputType.text,
            style: fieldStyle,
            decoration: deco(tl('الشبكة أو النطاق'), '10.70.241.0/24', icon: LucideIcons.network300),
            onSubmitted: (_) => _scanning ? null : _startScan(),
          )
        else
          Row(children: [
            Expanded(
              child: TextField(
                key: const ValueKey('bulk-scan-from'),
                controller: _fromCtrl,
                enabled: !_scanning,
                textDirection: TextDirection.ltr,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: fieldStyle,
                textInputAction: TextInputAction.next,
                decoration: deco(tl('من'), '10.10.10.2'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const ValueKey('bulk-scan-to'),
                controller: _toCtrl,
                enabled: !_scanning,
                textDirection: TextDirection.ltr,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: fieldStyle,
                decoration: deco(tl('إلى'), tl('10.10.10.20 أو 20')),
                onSubmitted: (_) => _scanning ? null : _startScan(),
              ),
            ),
          ]),
        // Helper text — أمثلة الصيغ المقبولة للطريقة المختارة
        Padding(
          padding: const EdgeInsets.only(top: 4, right: 4, left: 4),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              _fromTo
                  ? tl('أوّل عنوان كاملاً، والأخير كاملاً أو رقمه الأخير وحده — حتى {0} عنواناً بالمرّة', [ScanRange.maxCount])
                  : tl('الصيغ المدعومة: 192.168.1  •  10.70.241.0/24  •  10.70.241.5-100  •  10.10.10.2-10.10.10.20'),
              style: TextStyle(color: AppColors.textLow, fontSize: 10.5, height: 1.4),
              textDirection: TextDirection.rtl,
            ),
          ),
        ),
      ]),
    );
  }

  Widget _progressBar() {
    if (_total == 0) return const SizedBox.shrink();
    final pct = _done / _total;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.md, 6, Sp.md, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text('$_done / $_total IP',
              style: AppType.muted(color: AppColors.textMid)),
          Text(tl('وُجد {0}', [arDevices(_found.length)]),
              key: const ValueKey('bulk-scan-found'),
              style: AppType.pillBold(color: AppColors.brand)),
        ]),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(R.pill),
          child: LinearProgressIndicator(
            value: _scanning ? pct : (pct == 1.0 ? 1.0 : 0.0),
            minHeight: 4,
            backgroundColor: AppColors.surfaceInput,
            valueColor: AlwaysStoppedAnimation(AppColors.brand),
          ),
        ),
      ]),
    );
  }

  /// شرائح الصانع — حين تجمع النتائج أكثر من صانع.
  Widget _filters() {
    final counts = <String, int>{};
    for (final r in _found) {
      counts.update(_brandOf(r), (v) => v + 1, ifAbsent: () => 1);
    }
    if (counts.length < 2) return const SizedBox.shrink();
    final brands = counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    Widget chip(String? brand, String label, int n) => Padding(
          padding: const EdgeInsetsDirectional.only(end: Sp.x6),
          child: ListFilterChip(
            key: ValueKey('bulk-scan-filter-${brand ?? 'all'}'),
            label: label,
            count: n,
            active: _filter == brand,
            onTap: () => setState(() => _filter = brand),
          ),
        );
    return SizedBox(
      height: H.chip + 8,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(Sp.md, 4, Sp.md, 4),
        children: [
          chip(null, tl('الكل'), _found.length),
          for (final b in brands) chip(b, NetworkDeviceLabels.brandLabel(b), counts[b]!),
        ],
      ),
    );
  }

  Widget _empty() {
    return Center(
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(LucideIcons.radar300, size: 56, color: AppColors.textLow),
        const SizedBox(height: 12),
        Text(
          _scanning
              ? tl('جارٍ الفحص… تظهر النتائج مباشرةً')
              : tl('اضغط "ابدأ" لفحص الشبكة'),
          style: AppType.subtitle(),
        ),
      ]),
    );
  }

  Widget _resultTile(ScanResult r) {
    final alreadyExists = _existing.contains(r.ip);
    final selected = _selected.contains(r.ip);
    final brand = _brandOf(r);
    final id = _ident[r.ip];
    final manual = _manual[r.ip];
    final name = manual ?? id?.name;
    final pending = _identPending.contains(r.ip);
    final model = id?.model;
    final brandLabel = NetworkDeviceLabels.brandLabel(brand);
    // الصانع ثمّ الطراز — بلا تكرار حين يبدأ الطراز باسم الصانع.
    final shownBrand = _brandWeak(r) ? tl('{0}؟', [brandLabel]) : brandLabel;
    final what = model == null
        ? shownBrand
        : (model.toLowerCase().startsWith(brandLabel.split(' ').first.toLowerCase()) ? model : '$shownBrand $model');
    final route = _routeOf(r);
    final closed = _routeClosed(r, route);
    final muted = AppType.muted(color: AppColors.textMid);
    // أجهزة مضافة مسبقاً: تظهر باهتة + badge + لا تُختار + لا onTap
    return Material(
      key: ValueKey('bulk-scan-row-${r.ip}'),
      color: alreadyExists
          ? AppColors.surfaceDisabled
          : (selected ? AppColors.brandSoftBg : AppColors.surface),
      borderRadius: BorderRadius.circular(R.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.sm),
        onTap: alreadyExists
            ? null
            : () => setState(() {
                  if (selected) {
                    _selected.remove(r.ip);
                  } else {
                    _selected.add(r.ip);
                  }
                }),
        child: Container(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 8, 4, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(
              color: alreadyExists
                  ? AppColors.border
                  : (selected ? AppColors.brand : AppColors.controlBorder),
              width: (selected && !alreadyExists) ? 1.5 : 1,
            ),
          ),
          child: Opacity(
            opacity: alreadyExists ? 0.55 : 1.0,
            child: Row(children: [
              if (alreadyExists)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Icon(LucideIcons.circleCheck300,
                      size: 18, color: AppColors.success),
                )
              else
                Checkbox(
                  value: selected,
                  activeColor: AppColors.brand,
                  visualDensity: VisualDensity.compact,
                  onChanged: (v) => setState(() {
                    if (v == true) {
                      _selected.add(r.ip);
                    } else {
                      _selected.remove(r.ip);
                    }
                  }),
                ),
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: _brandColor(brand).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(_brandIcon(brand),
                    size: 16, color: _brandColor(brand)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // الاسم حين يُعرف، وإلّا العنوان — كلاهما كاملٌ بلا قصّ (سطران للاسم الطويل).
                    if (name != null)
                      Text(name,
                          key: ValueKey('bulk-scan-name-${r.ip}'),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.cardTitleBold())
                    else
                      Copyable(
                        label: 'IP',
                        value: r.ip,
                        child: Text(r.ip,
                            textDirection: TextDirection.ltr,
                            style: AppType.cardTitleBold()),
                      ),
                    const SizedBox(height: 2),
                    // التفاصيل قطعٌ تلتفّ لسطرٍ ثانٍ بدل أن تُقصّ (العنوان رقمٌ لا يُقصّ أبداً).
                    Wrap(
                      spacing: 10,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (name != null)
                          Copyable(
                            label: 'IP',
                            value: r.ip,
                            child: Text(r.ip, textDirection: TextDirection.ltr, style: muted),
                          ),
                        Text(what, style: muted),
                        _routeChip(r, route, closed: closed, enabled: !alreadyExists && !_adding),
                        Text('${r.responseMs}ms', textDirection: TextDirection.ltr, style: muted),
                        // نصٌّ ثابت لا مؤشّرٌ دوّار: عشرات الصفوف تنتظر معاً، وجوابٌ لا يصل يُبقيها تتحرّك بلا نهاية.
                        if (pending && name == null)
                          Text(tl('يقرأ الاسم…'), style: AppType.muted(color: AppColors.textLow)),
                        if (closed && !alreadyExists)
                          Text(
                            route.protocol == 'api' && _brandOf(r) == 'mikrotik'
                                ? tl('منفذ API مغلق — فعّل خدمة api بالجهاز')
                                : tl('منفذ {0} لم يُجب', [NetworkDeviceLabels.protocolShort(route.protocol)]),
                            key: ValueKey('bulk-scan-route-closed-${r.ip}'),
                            style: AppType.muted(color: AppColors.warning),
                          ),
                        if (alreadyExists)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.successSoftBg,
                              borderRadius: BorderRadius.circular(R.pill),
                              border: Border.all(
                                color: AppColors.successSoftBorder,
                              ),
                            ),
                            child: Text(tl('مضاف مسبقاً'),
                                style: AppType.daysWordBold(
                                    color: AppColors.success)),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (!alreadyExists)
                IconButton(
                  key: ValueKey('bulk-scan-rename-${r.ip}'),
                  onPressed: _adding ? null : () => _rename(r),
                  tooltip: tl('غيّر الاسم'),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    manual != null ? LucideIcons.pencilLine300 : LucideIcons.pencil300,
                    size: 16,
                    color: manual != null ? AppColors.brand : AppColors.textMid,
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  /// شارة الطريق: «API» · «SSH» · «SNMP» · «Telnet» (والمنفذ حين لا يكون منفذ طريقه المعتاد) — بالنقر يُغيَّر النوع والطريق.
  Widget _routeChip(ScanResult r, ({String protocol, int apiPort}) route, {required bool closed, required bool enabled}) {
    final usual = NetworkDeviceLabels.protocolPorts[route.protocol];
    final label = route.protocol == 'api' && _brandOf(r) != 'mikrotik' || usual != route.apiPort && route.protocol != 'api'
        ? '${NetworkDeviceLabels.protocolShort(route.protocol)} ${route.apiPort}'
        : NetworkDeviceLabels.protocolShort(route.protocol);
    final set = _protoSet.containsKey(r.ip) || _brandSet.containsKey(r.ip);
    final color = closed ? AppColors.warning : AppColors.brand;
    return Material(
      color: closed ? AppColors.warningSoftBg : AppColors.brandSoftBg,
      shape: StadiumBorder(side: BorderSide(color: closed ? AppColors.warningSoftBorder : AppColors.brandSoftBorder)),
      child: InkWell(
        key: ValueKey('bulk-scan-route-${r.ip}'),
        customBorder: const StadiumBorder(),
        onTap: enabled ? () => _editRoute(r) : null,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(8, 2, 6, 2),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(label, textDirection: TextDirection.ltr, style: AppType.daysWordBold(color: color)),
            if (set) ...[
              const SizedBox(width: 3),
              Icon(LucideIcons.pencilLine300, size: 11, color: color),
            ],
            if (enabled) Icon(LucideIcons.chevronDown300, size: 13, color: color),
          ]),
        ),
      ),
    );
  }

  /// يغيّر نوع الجهاز وطريقه قبل الإضافة — أو يعيده لما عرفه الفحص.
  Future<void> _editRoute(ScanResult r) async {
    HapticFeedback.selectionClick();
    final res = await showAppSheet<({String brand, String protocol})?>(
      barrierColor: AppColors.scrim,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(R.card)),
      ),
      builder: (_) => ScanRouteSheet(
        ip: r.ip,
        brand: _brandOf(r),
        protocol: _routeOf(r).protocol,
        autoBrand: _ident[r.ip]?.brand ?? r.guessBrand,
        openPort: r.openPort,
      ),
    );
    if (!mounted || res == null) return;
    setState(() {
      final autoBrand = _ident[r.ip]?.brand ?? r.guessBrand;
      if (res.brand == autoBrand) {
        _brandSet.remove(r.ip);
      } else {
        _brandSet[r.ip] = res.brand;
      }
      final auto = NetworkDeviceLabels.autoRoute(res.brand, openPort: r.openPort).protocol;
      if (res.protocol == auto) {
        _protoSet.remove(r.ip);
      } else {
        _protoSet[r.ip] = res.protocol;
      }
      if (!_existing.contains(r.ip)) _selected.add(r.ip);
    });
  }

  Color _brandColor(String b) => switch (b) {
        'mikrotik' => AppColors.brandAccent,
        'ubnt' => AppColors.info,
        'mimosa' => AppColors.brandAccent,
        'ruijie' => AppColors.brandAccent,
        'vsol' || 'bdcom' || 'hsgq' || 'cdata' || 'huawei' => AppColors.brandAccent,
        'cisco' => AppColors.info,
        _ => AppColors.textMid,
      };

  IconData _brandIcon(String b) => switch (b) {
        'mikrotik' => LucideIcons.router300,
        'ubnt' => LucideIcons.satellite300,
        'mimosa' => LucideIcons.radioTower300,
        'ruijie' => LucideIcons.wifi300,
        'vsol' || 'bdcom' || 'hsgq' || 'cdata' || 'huawei' => LucideIcons.server300,
        'cisco' => LucideIcons.network300,
        _ => LucideIcons.circuitBoard300,
      };

  Widget _bottomBar(List<ScanResult> visible) {
    // ما يمكن اختياره ممّا يظهر (ما عدا المضاف مسبقاً) — «تحديد الكل» يحدّد الظاهر بالتصفية.
    final selectable = visible.where((r) => !_existing.contains(r.ip)).toList();
    final allSelected = selectable.isNotEmpty && selectable.every((r) => _selected.contains(r.ip));
    final reading = _adding && _namesTotal > 0 && _namesDone < _namesTotal;
    return Material(
      elevation: 8,
      color: AppColors.surface,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Sp.md, 10, Sp.md, 10),
          child: Row(children: [
            // زرّ "تحديد الكل / إلغاء التحديد" — يظهر لو فيه جهاز واحد+
            if (selectable.isNotEmpty)
              TextButton.icon(
                key: const ValueKey('bulk-scan-select-all'),
                onPressed: _adding
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          if (allSelected) {
                            for (final r in selectable) {
                              _selected.remove(r.ip);
                            }
                          } else {
                            for (final r in selectable) {
                              _selected.add(r.ip);
                            }
                          }
                        });
                      },
                icon: Icon(
                    allSelected ? LucideIcons.square300 : LucideIcons.checkSquare300,
                    size: 16,
                    color: AppColors.brand),
                label: Text(allSelected ? tl('إلغاء') : tl('تحديد الكل'),
                    style: AppType.body(color: AppColors.brand)),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                tl('محدَّد: {0}', [_selected.where((ip) => !_existing.contains(ip)).length]),
                style: AppType.rowLabelBold(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            FilledButton.icon(
              key: const ValueKey('bulk-scan-add'),
              onPressed: (_adding || _selected.where((ip) => !_existing.contains(ip)).isEmpty) ? null : _addSelected,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.brand,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
              icon: _adding
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: AppColors.onBrand))
                  : const Icon(LucideIcons.plus300, size: 14),
              label: Text(
                  reading
                      ? tl('يقرأ الأسماء {0}/{1}…', [_namesDone, _namesTotal])
                      : (_adding
                          ? tl('يُضيف {0}…', [_added])
                          : tl('أضف {0}', [_selected.where((ip) => !_existing.contains(ip)).length])),
                  style: const TextStyle(fontSize: 13, height: 1.45)),
            ),
          ]),
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════
// نافذة الإضافة — الاسم («من الجهاز» أو «بادئة + رقم») والمنطقة وبيانات الدخول لكلّ صانع.
// ═════════════════════════════════════════════════════════════════════

/// نتيجة النافذة — تُطبَّق على كلّ الأجهزة المحدَّدة.
@immutable
class ScanAddOptions {
  const ScanAddOptions({
    required this.prefix,
    required this.fromDevice,
    this.regionId,
    this.creds = const {},
    this.community = 'public',
  });

  /// بادئة الاسم (default "جهاز") — لكلّ الأجهزة في «بادئة + رقم»، وللتي بلا اسم في «من الجهاز».
  final String prefix;

  /// «من الجهاز»: كلّ جهازٍ باسمه المكتوب فيه.
  final bool fromDevice;
  final int? regionId; // null = بدون منطقة
  final Map<ScanCredGroup, ({String user, String pass})> creds;
  final String community; // للـsnmp
}

class ScanAddOptionsSheet extends StatefulWidget {
  const ScanAddOptionsSheet({
    super.key,
    required this.count,
    required this.regions,
    required this.initialPrefix,
    required this.initialFromDevice,
    required this.groups,
    this.manual = 0,
    this.named = 0,
    this.factory = 0,
  });
  final int count;
  final List<DeviceRegion> regions;
  final String initialPrefix;
  final bool initialFromDevice;

  /// المجموعات الحاضرة في التحديد: عددها وصانعوها.
  final Map<ScanCredGroup, ({int count, Set<String> brands})> groups;

  /// كم جهازاً بعنوانٍ كتبه المستخدم · باسمٍ من الجهاز · باسم المصنع وحده.
  final int manual;
  final int named;
  final int factory;

  /// عنوان المجموعة كما يُعرض.
  static String groupTitle(ScanCredGroup g) => switch (g) {
        ScanCredGroup.mikrotik => 'Mikrotik',
        ScanCredGroup.ubnt => 'Ubiquiti',
        ScanCredGroup.snmp => 'SNMP',
        ScanCredGroup.other => tl('أجهزة أخرى'),
      };

  @override
  State<ScanAddOptionsSheet> createState() => _ScanAddOptionsSheetState();
}

class _ScanAddOptionsSheetState extends State<ScanAddOptionsSheet> {
  late final TextEditingController _prefixCtrl = TextEditingController(text: widget.initialPrefix);
  late final _users = {for (final g in ScanCredGroup.values) g: TextEditingController()};
  late final _passes = {for (final g in ScanCredGroup.values) g: TextEditingController()};
  final _communityCtrl = TextEditingController(text: 'public');
  late bool _fromDevice = widget.initialFromDevice;
  final Set<ScanCredGroup> _shown = {};
  int? _regionId;

  @override
  void dispose() {
    _prefixCtrl.dispose();
    for (final c in [..._users.values, ..._passes.values]) {
      c.dispose();
    }
    _communityCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final prefix = _prefixCtrl.text.trim().isEmpty ? tl('جهاز') : _prefixCtrl.text.trim();
    Navigator.pop(
        context,
        ScanAddOptions(
          prefix: prefix,
          fromDevice: _fromDevice,
          regionId: _regionId,
          creds: {
            for (final g in widget.groups.keys)
              if (g != ScanCredGroup.snmp) g: (user: _users[g]!.text.trim(), pass: _passes[g]!.text),
          },
          community: _communityCtrl.text.trim(),
        ));
  }

  InputDecoration _deco({String? label, String? hint, IconData? icon, Widget? suffix}) => InputDecoration(
        labelText: label,
        hintText: hint,
        prefixIcon: icon == null ? null : Icon(icon, size: 16, color: AppColors.textMid),
        suffixIcon: suffix,
        filled: true,
        fillColor: AppColors.surfaceInput,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.sm),
          borderSide: BorderSide.none,
        ),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      );

  Widget _section(String title, {IconData? icon}) => Padding(
        padding: const EdgeInsets.only(top: Sp.lg, bottom: Sp.sm),
        child: Row(children: [
          if (icon != null) ...[Icon(icon, size: 16, color: AppColors.brand), const SizedBox(width: Sp.x6)],
          Flexible(child: Text(title, style: AppType.bodyBold(color: AppColors.textHi))),
        ]),
      );

  /// ما يحدث للأسماء بالاختيار الحاليّ — بأرقامه.
  Widget _namesNote() {
    final lines = <String>[];
    final w = widget;
    final unknown = math.max(0, w.count - w.manual - w.named - w.factory);
    final prefix = _prefixCtrl.text.trim().isEmpty ? tl('جهاز') : _prefixCtrl.text.trim();
    if (_fromDevice) {
      lines.add(w.named > 0
          ? tl('{0} من {1} أرسلت أسماءها.', [w.named, w.count])
          : tl('لم يُرسل أيّ جهازٍ اسمه بعد.'));
      if (w.factory > 0) {
        lines.add(tl('{0} باسم المصنع وحده (مثل «MikroTik») — يُكتب معه رقمه الأخير.', [arDevices(w.factory)]));
      }
      if (unknown > 0) {
        lines.add(tl('{0} بلا اسمٍ بعد: يُقرأ اسمها بالدخول ببياناتها أدناه، وما لا يُقرأ يُسمّى «{1} + رقمه الأخير».',
            [arDevices(unknown), prefix]));
      }
    } else {
      lines.add(tl('كلّ جهاز: البادئة + رقمه الأخير — مثل «{0} 12».', [prefix]));
    }
    if (w.manual > 0) lines.add(tl('{0} بأسماءٍ كتبتها أنت — تبقى كما هي.', [arDevices(w.manual)]));
    return Container(
      key: const ValueKey('bulk-add-names-note'),
      width: double.infinity,
      margin: const EdgeInsets.only(top: Sp.sm),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Text(l, style: AppType.muted(color: AppColors.textBody).copyWith(height: 1.5)),
            ),
        ],
      ),
    );
  }

  Widget _userPass(ScanCredGroup g) {
    final shown = _shown.contains(g);
    final hint = switch (g) {
      ScanCredGroup.mikrotik => 'admin',
      ScanCredGroup.ubnt => 'ubnt',
      _ => 'admin',
    };
    final user = TextField(
      key: ValueKey('bulk-add-user-${g.name}'),
      controller: _users[g],
      textDirection: TextDirection.ltr,
      autocorrect: false,
      decoration: _deco(label: tl('اسم المستخدم'), hint: hint),
    );
    final pass = TextField(
      key: ValueKey('bulk-add-pass-${g.name}'),
      controller: _passes[g],
      obscureText: !shown,
      textDirection: TextDirection.ltr,
      autocorrect: false,
      enableSuggestions: false,
      decoration: _deco(
        label: tl('كلمة المرور'),
        suffix: IconButton(
          icon: Icon(shown ? LucideIcons.eyeOff300 : LucideIcons.eye300, size: 16),
          onPressed: () => setState(() => shown ? _shown.remove(g) : _shown.add(g)),
        ),
      ),
    );
    // جنباً إلى جنب حين يتّسع كلٌّ لعنوانه كاملاً، وإلّا واحدٌ تحت الآخر — «كلمة الـ…» مقصوصةً على ٣٢٠ بخطّ ١٫٢ لا تُقرأ.
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= MediaQuery.textScalerOf(context).scale(360);
      if (wide) {
        return Row(children: [
          Expanded(child: user),
          const SizedBox(width: Sp.sm),
          Expanded(child: pass),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        user,
        const SizedBox(height: Sp.lg),
        pass,
      ]);
    });
  }

  Widget _group(ScanCredGroup g) {
    final info = widget.groups[g]!;
    final brands = info.brands.map(NetworkDeviceLabels.brandLabel).toList()..sort();
    final head = g == ScanCredGroup.snmp ? tl('SNMP Community') : ScanAddOptionsSheet.groupTitle(g);
    final title = g == ScanCredGroup.snmp || g == ScanCredGroup.other
        ? '$head (${info.count}) — ${brands.join(tl('، '))}'
        : '$head (${info.count})';
    return Padding(
      key: ValueKey('bulk-add-group-${g.name}'),
      padding: const EdgeInsets.only(bottom: Sp.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: EdgeInsets.only(bottom: g == ScanCredGroup.snmp ? Sp.sm : Sp.lg),
          child: Text(title, style: AppType.labelBold(color: AppColors.textMid)),
        ),
        if (g == ScanCredGroup.snmp)
          TextField(
            key: const ValueKey('bulk-add-community'),
            controller: _communityCtrl,
            textDirection: TextDirection.ltr,
            autocorrect: false,
            decoration: _deco(hint: 'public', icon: LucideIcons.keyRound300),
          )
        else
          _userPass(g),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = [for (final g in ScanCredGroup.values) if (widget.groups.containsKey(g)) g];
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.plus300,
        title: tl('إضافة {0}', [arDevices(widget.count)]),
        subtitle: tl('الاسم والمنطقة وبيانات الدخول'),
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('bulk-add-confirm'),
        label: tl('أضف {0}', [arDevices(widget.count)]),
        icon: LucideIcons.check300,
        onPressed: _submit,
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. الاسم
          Padding(
            padding: const EdgeInsets.only(bottom: Sp.sm),
            child: Text(tl('اسم الجهاز'), style: AppType.bodyBold(color: AppColors.textHi)),
          ),
          SheetSegmented(
            key: const ValueKey('bulk-add-name-mode'),
            labels: [tl('من الجهاز'), tl('بادئة + رقم')],
            icons: const [LucideIcons.cpu300, LucideIcons.tag300],
            selectedIndex: _fromDevice ? 0 : 1,
            onSelect: (i) => setState(() => _fromDevice = i == 0),
          ),
          _namesNote(),
          const SizedBox(height: Sp.xl),
          TextField(
            key: const ValueKey('bulk-add-prefix'),
            controller: _prefixCtrl,
            textDirection: TextDirection.rtl,
            onChanged: (_) => setState(() {}),
            decoration: _deco(
              label: _fromDevice ? tl('البادئة للأجهزة بلا اسم') : tl('البادئة'),
              hint: tl('جهاز'),
              icon: LucideIcons.tag300,
            ),
          ),

          // 2. المنطقة (dropdown)
          _section(tl('المنطقة'), icon: LucideIcons.mapPin300),
          DropdownButtonFormField<int?>(
            initialValue: _regionId,
            isExpanded: true,
            decoration: _deco(icon: LucideIcons.mapPin300),
            items: [
              DropdownMenuItem<int?>(
                value: null,
                child: Text(tl('بدون منطقة'),
                    style: TextStyle(color: AppColors.textMid)),
              ),
              for (final r in widget.regions)
                DropdownMenuItem<int?>(
                  value: r.id,
                  child: Row(children: [
                    Icon(LucideIcons.mapPin300,
                        size: 12,
                        color: _parseRegionColor(r.color) ?? AppColors.brand),
                    const SizedBox(width: 6),
                    Expanded(
                        child: Text(r.name, overflow: TextOverflow.ellipsis)),
                    if (r.deviceCount > 0)
                      Text(' (${r.deviceCount})', style: AppType.muted()),
                  ]),
                ),
            ],
            onChanged: (v) => setState(() => _regionId = v),
          ),

          // 3. بيانات الدخول — لكلّ صانعٍ في التحديد
          _section(tl('بيانات الدخول'), icon: LucideIcons.keyRound300),
          Padding(
            padding: const EdgeInsets.only(bottom: Sp.md),
            child: Text(
              _fromDevice
                  ? tl('تُحفظ مع كلّ جهازٍ لتعمل لوحته، وبها يُقرأ اسم الجهاز الذي لم يُرسله. اتركها فارغةً إن لم تعرفها.')
                  : tl('تُحفظ مع كلّ جهازٍ لتعمل لوحته. اتركها فارغةً إن لم تعرفها.'),
              style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5),
            ),
          ),
          for (final g in groups) _group(g),
        ],
      ),
    );
  }
}

Color? _parseRegionColor(String? hex) {
  if (hex == null || hex.isEmpty) return null;
  final s = hex.startsWith('#') ? hex.substring(1) : hex;
  final n = int.tryParse(s, radix: 16);
  if (n == null) return null;
  return Color(0xFF000000 | n);
}

/// منفذ الطريق: الثابت لكلّ طريق (API مايكروتك 8728 · SSH 22 · Telnet 23 · SNMP 161)، وAPI لغير مايكروتك = منفذ الويب الذي فُتح.
int scanRoutePort(String brand, String protocol, int openPort) {
  if (protocol == 'api' && brand != 'mikrotik') {
    return const {80, 443, 8080, 8443}.contains(openPort) ? openPort : 80;
  }
  return NetworkDeviceLabels.portForBrandProtocol(brand, protocol);
}

/// نوع الجهاز وطريق قراءته قبل الإضافة (١٣ ديسمبر): الأنواع كلّها، وطرق النوع المختار وحدها ([NetworkDeviceLabels.protocolsFor]) —
/// نوعٌ جديد يبدأ بطريقه ([NetworkDeviceLabels.autoRoute]). «تمّ» يُرجع الاختيار، و«كما عرفه الفحص» يُرجع ما عرفه الفحص بطريقه.
class ScanRouteSheet extends StatefulWidget {
  const ScanRouteSheet({
    super.key,
    required this.ip,
    required this.brand,
    required this.protocol,
    required this.autoBrand,
    required this.openPort,
  });

  final String ip;
  final String brand;
  final String protocol;

  /// ما عرفه الفحص (بلا اختيار المستخدم).
  final String autoBrand;
  final int openPort;

  @override
  State<ScanRouteSheet> createState() => _ScanRouteSheetState();
}

class _ScanRouteSheetState extends State<ScanRouteSheet> {
  late String _brand = widget.brand;
  late String _protocol = widget.protocol;

  void _pickBrand(String b) => setState(() {
        _brand = b;
        if (!NetworkDeviceLabels.protocolsFor(b).contains(_protocol)) {
          _protocol = NetworkDeviceLabels.autoRoute(b, openPort: widget.openPort).protocol;
        }
      });

  @override
  Widget build(BuildContext context) {
    final auto = NetworkDeviceLabels.autoRoute(widget.autoBrand, openPort: widget.openPort).protocol;
    final usual = NetworkDeviceLabels.autoRoute(_brand, openPort: widget.openPort).protocol;
    final changed = _brand != widget.autoBrand || _protocol != auto;
    Widget title(String t) => Padding(
          padding: const EdgeInsets.only(bottom: Sp.sm),
          child: Text(t, style: AppType.bodyBold(color: AppColors.textHi)),
        );
    return DesignSheet(
      key: const ValueKey('bulk-scan-route-sheet'),
      header: SheetHeaderBar(
        icon: LucideIcons.plug300,
        title: tl('طريقة الاتّصال'),
        subtitle: widget.ip,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('bulk-scan-route-save'),
        label: tl('تمّ'),
        icon: LucideIcons.check300,
        onPressed: () => Navigator.of(context).pop((brand: _brand, protocol: _protocol)),
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title(tl('نوع الجهاز')),
          Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: [
            for (final b in NetworkDeviceLabels.brands.keys)
              ListFilterChip(
                key: ValueKey('bulk-scan-route-brand-$b'),
                label: NetworkDeviceLabels.brandLabel(b),
                active: b == _brand,
                onTap: () => _pickBrand(b),
              ),
          ]),
          const SizedBox(height: Sp.xl),
          title(tl('الطريقة')),
          Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: [
            for (final p in NetworkDeviceLabels.protocolsFor(_brand))
              ListFilterChip(
                key: ValueKey('bulk-scan-route-proto-$p'),
                label: '${NetworkDeviceLabels.protocolShort(p)} · ${scanRoutePort(_brand, p, widget.openPort)}',
                active: p == _protocol,
                onTap: () => setState(() => _protocol = p),
              ),
          ]),
          Padding(
            padding: const EdgeInsets.only(top: Sp.md),
            child: Text(
              tl('{0} يُضاف تلقائيّاً بـ{1} — الطريقة التي تُقرأ بها لوحته.',
                  [NetworkDeviceLabels.brandLabel(_brand), NetworkDeviceLabels.protocolShort(usual)]),
              style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5),
            ),
          ),
          if (changed)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('bulk-scan-route-auto'),
                onPressed: () => Navigator.of(context).pop((brand: widget.autoBrand, protocol: auto)),
                icon: const Icon(LucideIcons.rotateCcw300, size: 16),
                label: Text(tl('كما عرفه الفحص')),
              ),
            ),
        ],
      ),
    );
  }
}

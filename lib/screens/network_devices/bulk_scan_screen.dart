import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/network_devices_api.dart';
import '../../models/device_region.dart';
import '../../models/network_device.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../core/widgets/app_sheet.dart';
import '../desktop/desk_widgets.dart';
import '../../core/widgets/copyable.dart';
import '../dashboard/widgets/pill_tabs.dart';
import 'scan_range.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Bulk scanner — يفحص شبكةً (‎/24‎ أو أيّ ‎/N‎) أو مدى «من – إلى» ([ScanRange]) بالتوازي على 6 ports شائعة،
/// يعرض النتائج live، ويسمح للمستخدم يختار أجهزة يضيفها دفعة واحدة.
///
/// الاستعمال:
/// 1. المستخدم يدخل base (مثلاً 192.168.88) — نخمّنها من الـWiFi حالياً.
/// 2. يضغط "ابدأ" → workers 30 يفحصون .1-.254
/// 3. النتائج تظهر live مع icon البراند المُخمّن
/// 4. يختار الي يريد + prefix اسم + region → "أضف N جهاز"
class BulkScanScreen extends StatefulWidget {
  const BulkScanScreen({super.key, this.existingIps = const {}});

  /// IPs موجودة مسبقاً في قائمة أجهزة المدير — تظهر بالقائمة كـ"مضاف مسبقاً"
  /// وغير قابلة للتحديد (dedup ضد إضافة نفس الجهاز مرّتين). 2026-08-18.
  final Set<String> existingIps;

  @override
  State<BulkScanScreen> createState() => _BulkScanScreenState();
}

class _BulkScanScreenState extends State<BulkScanScreen> {
  final _baseCtrl = TextEditingController(text: '192.168.1');
  final _prefixCtrl = TextEditingController(text: tl('جهاز'));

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
    _prefixCtrl.dispose();
    _fromCtrl.dispose();
    _toCtrl.dispose();
    super.dispose();
  }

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
            HapticFeedback.selectionClick();
          }
        },
      );
      if (mounted) {
        setState(() => _scanning = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tl('انتهى الـscan — {0} جهاز موجود', [results.length])),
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

  Future<void> _addSelected() async {
    if (_selected.isEmpty) return;
    final count = _selected.length;

    // 2026-08-18: confirm صريح لو >20 جهاز — يحمي من ضغطة خطأ
    if (count > 20) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: Icon(LucideIcons.triangleAlert300,
              color: AppColors.warning, size: 32),
          title: Text(tl('إضافة {0} جهاز', [count])),
          content: Text(
            tl('ستُضاف {0} جهاز دفعة واحدة. هل أنت متأكّد؟', [count]),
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

    // Sheet قبل الإضافة — يجمع region + creds + prefix تُطبّق على كل المُحدَّد
    final opts = await showAppSheet<_BulkAddOptions>(
      barrierColor: AppColors.scrim,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(R.card)),
      ),
      builder: (_) => _BulkAddOptionsSheet(
        count: count,
        regions: _regions,
        initialPrefix:
            _prefixCtrl.text.trim().isEmpty ? tl('جهاز') : _prefixCtrl.text.trim(),
      ),
    );
    if (opts == null || !mounted) return;

    setState(() {
      _adding = true;
      _added = 0;
    });
    HapticFeedback.mediumImpact();

    // 2026-08-18: بنِ payload كامل واستدع bulk-create endpoint (طلب واحد
    // بدل N — يتفادى rate-limit + سرعة أعلى + atomic transaction).
    final payload = <Map<String, dynamic>>[];
    for (final r in _found.where((r) => _selected.contains(r.ip))) {
      final lastOctet = r.ip.split('.').last;
      final creds = <String, dynamic>{};
      if (r.guessProtocol == 'snmp') {
        if (opts.community != null && opts.community!.isNotEmpty) {
          creds['community'] = opts.community!;
          creds['version'] = 'v2c';
        }
      } else {
        if (opts.user != null && opts.user!.isNotEmpty) {
          creds['user'] = opts.user!;
        }
        if (opts.pass != null && opts.pass!.isNotEmpty) {
          creds['pass'] = opts.pass!;
        }
      }
      // بادئةٌ فارغة كانت تُنتج اسماً يبدأ بمسافة («‏ 254») يبدو فارغاً
      // في القائمة — نسقط إلى اسم البراند بدل ذلك.
      final prefix = opts.prefix.trim().isEmpty
          ? NetworkDeviceLabels.brandLabel(r.guessBrand)
          : opts.prefix.trim();
      payload.add({
        'name': '$prefix $lastOctet',
        'type': _typeFromBrand(r.guessBrand),
        'brand': r.guessBrand,
        'ip': r.ip,
        // 🐛 كان ٨٠ ثابتاً مهما كان المفتوح فعلاً — فجهازٌ لا ويب له
        // يُسجَّل بمنفذٍ مغلق.
        'port': r.openPort,
        'api_port': r.guessApiPort,
        'protocol': r.guessProtocol,
        'region_id': opts.regionId,
        'model': null,
        'mac': null,
        'location': null,
        'notes': tl('أُضيف عبر Bulk scan'),
        'credentials': creds.isEmpty ? null : creds,
      });
    }

    // العناوين التي نحاول إضافتها — لنعلّمها فور نجاح الطلب.
    final attemptedIps = _found
        .where((r) => _selected.contains(r.ip))
        .map((r) => r.ip)
        .toList();

    String snackText;
    Color snackColor;
    try {
      final created = await NetworkDevicesApi.bulkCreate(payload);
      _added = created.length;
      _mutated += created.length;
      _existing.addAll(attemptedIps);
      snackText = tl('أُضيف {0} جهاز بنجاح', [created.length]);
      snackColor = AppColors.success;
    } catch (e) {
      snackText = tl('فشل: {0}', [e.toString().replaceFirst('Exception: ', '')]);
      snackColor = AppColors.error;
    }
    if (!mounted) return;
    setState(() {
      _adding = false;
      if (snackColor != AppColors.error) _selected.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(snackText),
      backgroundColor: snackColor,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 3),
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

  @override
  Widget build(BuildContext context) {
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
          Expanded(
            child: _found.isEmpty
                ? _empty()
                : ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                        Sp.md, 8, Sp.md, Inset.route(context)),
                    itemCount: _found.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, i) => _resultTile(_found[i]),
                  ),
          ),
        ]),
        // 2026-08-18: BottomBar يظهر لو فيه نتائج (حتى لو ما مُحدَّد)
        // — يعرض زرّ "تحديد الكل" مفيد بعد ما شلنا auto-select.
        bottomNavigationBar: _found.isEmpty ? null : _bottomBar(),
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
        const SizedBox(height: 8),
        TextField(
          controller: _prefixCtrl,
          enabled: !_scanning,
          textDirection: TextDirection.rtl,
          decoration: InputDecoration(
            labelText: tl('بادئة الاسم عند الإضافة'),
            hintText: tl('مثال: "جهاز" → جهاز 5، جهاز 10…'),
            prefixIcon:
                Icon(LucideIcons.tag300, size: 16, color: AppColors.textMid),
            filled: true,
            fillColor: AppColors.surfaceInput,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(R.sm),
              borderSide: BorderSide.none,
            ),
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
          Text(tl('{0} جهاز', [_found.length]),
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
    final label = NetworkDeviceLabels.brandLabel(r.guessBrand);
    // أجهزة مضافة مسبقاً: تظهر باهتة + badge + لا تُختار + لا onTap
    return Material(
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
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                  padding: const EdgeInsets.symmetric(horizontal: 6),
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
                  color: _brandColor(r.guessBrand).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(_brandIcon(r.guessBrand),
                    size: 16, color: _brandColor(r.guessBrand)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      // ⚠️ مرنٌ ليتنازل قبل شارتَي الاستجابة و«مضاف
                      // مسبقاً»: قِيس عند ٣٢٠ فبلغ المجموع ٢٠٨ نقطة في
                      // ٢٠٠ متاحة — فيضٌ بثمان نقاط، ويزيد مع عنوانٍ أطول.
                      Flexible(
                        // العنوان يُنسخ بالضغط المطوّل أو الزرّ الأيمن؛ النقر يبقى للاختيار.
                        child: Copyable(
                          label: 'IP',
                          value: r.ip,
                          child: Text(r.ip,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.cardTitleBold()),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceInput,
                          borderRadius: BorderRadius.circular(R.pill),
                        ),
                        child: Text('${r.responseMs}ms',
                            style: TextStyle(
                                color: AppColors.textLow,
                                fontSize: 10.5,
                                height: 1.3)),
                      ),
                      if (alreadyExists) ...[
                        const SizedBox(width: 6),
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
                    ]),
                    const SizedBox(height: 2),
                    Text('$label · port ${r.openPort} · ${r.guessProtocol}',
                        style: AppType.muted(color: AppColors.textMid)),
                  ],
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Color _brandColor(String b) => switch (b) {
        'mikrotik' => AppColors.brandAccent,
        'ubnt' => AppColors.info,
        'mimosa' => AppColors.brandAccent,
        'ruijie' => AppColors.brandAccent,
        'vsol' => AppColors.brandAccent,
        'bdcom' => AppColors.brandAccent,
        _ => AppColors.textMid,
      };

  IconData _brandIcon(String b) => switch (b) {
        'mikrotik' => LucideIcons.router300,
        'ubnt' => LucideIcons.satellite300,
        'mimosa' => LucideIcons.radioTower300,
        'ruijie' => LucideIcons.wifi300,
        'vsol' => LucideIcons.server300,
        'bdcom' => LucideIcons.server300,
        _ => LucideIcons.circuitBoard300,
      };

  Widget _bottomBar() {
    // كم جهاز يمكن اختياره (ما عدا المضاف مسبقاً)
    final selectable =
        _found.where((r) => !widget.existingIps.contains(r.ip)).length;
    final allSelected = _selected.length == selectable && selectable > 0;
    return Material(
      elevation: 8,
      color: AppColors.surface,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Sp.md, 10, Sp.md, 10),
          child: Row(children: [
            // زرّ "تحديد الكل / إلغاء التحديد" — يظهر لو فيه جهاز واحد+
            if (selectable > 0)
              TextButton.icon(
                onPressed: _adding
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          if (allSelected) {
                            _selected.clear();
                          } else {
                            for (final r in _found) {
                              if (!widget.existingIps.contains(r.ip)) {
                                _selected.add(r.ip);
                              }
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
                tl('محدَّد: {0}', [_selected.length]),
                style: AppType.rowLabelBold(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            FilledButton.icon(
              onPressed: (_adding || _selected.isEmpty) ? null : _addSelected,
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
                  _adding ? tl('يُضيف {0}…', [_added]) : tl('أضف {0}', [_selected.length]),
                  style: const TextStyle(fontSize: 13, height: 1.45)),
            ),
          ]),
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════
// Bulk add options sheet — يظهر قبل تنفيذ الإضافة
// كل الحقول اختياريّة. لو المستخدم ما ضاف شي → أسماء تلقائيّة من الـIP.
// ═════════════════════════════════════════════════════════════════════

/// نتيجة الـsheet — options تُطبَّق على كل الأجهزة المُحدَّدة.
class _BulkAddOptions {
  final String prefix; // بادئة الاسم (default "جهاز")
  final int? regionId; // null = بدون منطقة
  final String? user; // للـapi/ssh
  final String? pass;
  final String? community; // للـsnmp
  const _BulkAddOptions({
    required this.prefix,
    this.regionId,
    this.user,
    this.pass,
    this.community,
  });
}

class _BulkAddOptionsSheet extends StatefulWidget {
  const _BulkAddOptionsSheet({
    required this.count,
    required this.regions,
    required this.initialPrefix,
  });
  final int count;
  final List<DeviceRegion> regions;
  final String initialPrefix;

  @override
  State<_BulkAddOptionsSheet> createState() => _BulkAddOptionsSheetState();
}

class _BulkAddOptionsSheetState extends State<_BulkAddOptionsSheet> {
  late final TextEditingController _prefixCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  late final TextEditingController _communityCtrl;
  int? _regionId;
  bool _obscurePass = true;
  bool _showAdvanced = false;

  @override
  void initState() {
    super.initState();
    _prefixCtrl = TextEditingController(text: widget.initialPrefix);
    _userCtrl = TextEditingController();
    _passCtrl = TextEditingController();
    _communityCtrl = TextEditingController(text: 'public');
  }

  @override
  void dispose() {
    _prefixCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _communityCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final prefix =
        _prefixCtrl.text.trim().isEmpty ? tl('جهاز') : _prefixCtrl.text.trim();
    Navigator.pop(
        context,
        _BulkAddOptions(
          prefix: prefix,
          regionId: _regionId,
          user: _userCtrl.text.trim().isEmpty ? null : _userCtrl.text.trim(),
          pass: _passCtrl.text.isEmpty ? null : _passCtrl.text,
          community: _communityCtrl.text.trim().isEmpty
              ? null
              : _communityCtrl.text.trim(),
        ));
  }

  @override
  Widget build(BuildContext context) {
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.plus300,
        title: tl('إضافة {0} جهاز', [widget.count]),
        subtitle: tl('اضبط الاسم والمنطقة وبيانات الدخول قبل الإضافة'),
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: tl('تأكيد إضافة {0} جهاز', [widget.count]),
        icon: LucideIcons.check300,
        onPressed: _submit,
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 16),

          // 1. بادئة الاسم
          TextField(
            controller: _prefixCtrl,
            textDirection: TextDirection.rtl,
            textAlign: TextAlign.right,
            decoration: InputDecoration(
              labelText: tl('بادئة الاسم'),
              hintText: tl('مثال: "جهاز" → جهاز 5، جهاز 88'),
              prefixIcon:
                  Icon(LucideIcons.tag300, size: 16, color: AppColors.textMid),
              filled: true,
              fillColor: AppColors.surfaceInput,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(R.sm),
                borderSide: BorderSide.none,
              ),
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            ),
          ),
          const SizedBox(height: 10),

          // 2. المنطقة (dropdown)
          DropdownButtonFormField<int?>(
            initialValue: _regionId,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: tl('المنطقة'),
              prefixIcon:
                  Icon(LucideIcons.mapPin300, size: 16, color: AppColors.textMid),
              filled: true,
              fillColor: AppColors.surfaceInput,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(R.sm),
                borderSide: BorderSide.none,
              ),
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            ),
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
          const SizedBox(height: 10),

          // 3. Advanced — user/pass/community (طيّ افتراضي)
          InkWell(
            onTap: () => setState(() => _showAdvanced = !_showAdvanced),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Icon(
                    _showAdvanced
                        ? LucideIcons.chevronDown300
                        : tlChevronFwd,
                    size: 16,
                    color: AppColors.brand),
                const SizedBox(width: 4),
                Text(tl('بيانات الدخول المشتركة (اختياريّة)'),
                    style: AppType.bodyBold(color: AppColors.brand)),
              ]),
            ),
          ),
          if (_showAdvanced) ...[
            const SizedBox(height: 6),
            Text(
                tl('تُطبَّق على كل الأجهزة — Mikrotik/UBNT (user+pass) و Mimosa (community)'),
                style: TextStyle(
                    color: AppColors.textLow, fontSize: 10.5, height: 1.4)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                  child: TextField(
                controller: _userCtrl,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: 'User',
                  hintText: 'admin / ubnt',
                  filled: true,
                  fillColor: AppColors.surfaceInput,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(R.sm),
                    borderSide: BorderSide.none,
                  ),
                  isDense: true,
                ),
              )),
              const SizedBox(width: 8),
              Expanded(
                  child: TextField(
                controller: _passCtrl,
                obscureText: _obscurePass,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: 'Password',
                  filled: true,
                  fillColor: AppColors.surfaceInput,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(R.sm),
                    borderSide: BorderSide.none,
                  ),
                  isDense: true,
                  suffixIcon: IconButton(
                    icon: Icon(
                        _obscurePass ? LucideIcons.eye300 : LucideIcons.eyeOff300,
                        size: 16),
                    onPressed: () =>
                        setState(() => _obscurePass = !_obscurePass),
                  ),
                ),
              )),
            ]),
            const SizedBox(height: 8),
            TextField(
              controller: _communityCtrl,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                labelText: tl('SNMP Community (لأجهزة Mimosa)'),
                hintText: 'public',
                filled: true,
                fillColor: AppColors.surfaceInput,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(R.sm),
                  borderSide: BorderSide.none,
                ),
                isDense: true,
              ),
            ),
          ],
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

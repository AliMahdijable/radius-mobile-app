import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:dio/dio.dart';

import '../../../api/api_client.dart';
import '../../../api/company_route.dart';
import '../../../api/national_sheet_api.dart';
import '../../../core/util/bidi.dart';
import '../../../core/widgets/permission_locked.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../models/merged_company.dart';
import '../../../models/subscriber.dart';
import '../../../services/fiber/fiber_band.dart';
import '../../../services/merged_mode.dart';
import '../../../services/permissions_service.dart';
import '../../../services/provider_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../network_devices/fiber/fiber_widgets.dart';
import '../../national/national_device_sheet.dart';
import '../../national/national_ticket_write.dart' show nationalWriteLocked;
import '../../../services/employee_visibility.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// قراءة «الليف والموقع» من الخادم (GET /api/v2/subscribers/:idx/fiber) — الحقول كما يرسلها محوّل الشركة.
class KitFiberInfo {
  const KitFiberInfo({
    this.rx,
    this.ontStatus,
    this.down = false,
    this.ontError,
    this.opticsAt,
    this.serial,
    this.fdt,
    this.fat,
    this.fatPort,
    this.lat,
    this.lng,
    this.address,
    this.nearest,
    this.zone,
    this.optics,
    this.vendor,
    this.mac,
    this.ip,
    this.lockedMac,
    this.plan,
  });

  /// قدرة الضوء المستلمة (dBm) — null بلا قياس (لا 0).
  final double? rx;
  final String? ontStatus;

  /// لا ضوء (الـONT مفصول) — يُقال صراحةً بدل رقمٍ كاذب.
  final bool down;

  /// busy | forbidden | failed — تعذّرت قراءة الضوء وحدها.
  final String? ontError;
  final String? opticsAt;
  final String? serial;
  final String? fdt;
  final String? fat;
  final int? fatPort;
  final double? lat;
  final double? lng;
  final String? address;
  final String? nearest;
  final String? zone;

  /// ساسات FTTH (١٩ نوفمبر — الوطني البصرة/الناصريّة، الخادم `server/sasFtthInfo.js`): false ⇒ لا قياس ضوءٍ لدى الشركة فلا حبّة
  /// «لا قياس» ولا سطر إشارة؛ null (الشركات المُضافة) ⇒ كما كان. والحقول بعده من جهاز المشترك في المشروع الوطنيّ.
  final bool? optics;
  final String? vendor;
  final String? mac;
  final String? ip;
  final String? lockedMac;
  final String? plan;

  /// لا قياس ضوءٍ لدى الشركة أصلاً (لا «لا قياس» لقراءةٍ لم تُطلب).
  bool get noOptics => optics == false;

  static String? _str(Object? v) {
    final s = v?.toString().trim() ?? '';
    return s.isEmpty ? null : s;
  }

  static double? _num(Object? v) => v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '');

  factory KitFiberInfo.fromJson(Map<dynamic, dynamic> m) {
    final loc = m['location'] is Map ? m['location'] as Map : const {};
    return KitFiberInfo(
      rx: _num(m['rxDbm']),
      ontStatus: _str(m['ontStatus']),
      down: m['ontDown'] == true,
      ontError: _str(m['ontError']),
      opticsAt: _str(m['opticsAt']),
      serial: _str(m['serial']),
      fdt: _str(m['fdt']),
      fat: _str(m['fat']),
      fatPort: _num(m['fatPort'])?.round(),
      lat: _num(loc['lat']),
      lng: _num(loc['lng']),
      address: _str(loc['text']),
      nearest: _str(loc['nearestPoint']),
      zone: _str(loc['zone']),
      optics: m['optics'] is bool ? m['optics'] as bool : null,
      vendor: _str(m['vendor']),
      mac: _str(m['mac']),
      ip: _str(m['ip']),
      lockedMac: _str(m['lockedMac']),
      plan: _str(m['plan']),
    );
  }


  /// المسار كما في الموقع: FDT ← FAT (منفذ N).
  String get path => [
        if (fdt != null) fdt!,
        if (fat != null) fatPort != null ? tl('{0} (منفذ {1})', [fat, fatPort]) : fat!,
      ].join(' ← ');

  String get place => [if (address != null) address!, if (nearest != null) tl('قرب {0}', [nearest])].join(' — ');

  bool get hasMap => lat != null && lng != null;
}

/// «الليف والموقع» بصفحة مشترك الشركة المُضافة التي يقرأ خادمها ضوء الـONT وعنوان الزبون (المشروع الوطنيّ، ٣١ أكتوبر — المالك:
/// «الباور والموقع مال مشترك مايظهر»). مطويٌّ كـ«جهاز الألياف»: العنوان يحمل الضوء بقيمته ولونه (أو «لا ضوء»)، والنقر يفتح المسار
/// والجهاز والعنوان وزرّ الخريطة. مزوّدٌ لا يقرؤها (409) أو بلا بيانات ⇒ لا كرت.
class KitFiberCard extends StatefulWidget {
  const KitFiberCard({super.key, required this.sub});

  final Subscriber sub;

  /// للاختبار: جلب القراءة.
  @visibleForTesting
  static Future<KitFiberInfo?> Function(String idx) fetch = _fetch;

  /// للاختبار: فتح الخريطة.
  @visibleForTesting
  static Future<bool> Function(Uri uri) openMap = _openMap;

  static Future<KitFiberInfo?> _fetch(String idx) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/subscribers/${Uri.encodeComponent(idx)}/fiber');
      final b = r.data ?? const {};
      if (b['success'] != true || b['data'] is! Map) return null;
      return KitFiberInfo.fromJson(b['data'] as Map);
    } catch (_) {
      return null;
    }
  }

  /// «كل الشركات» (١١ ديسمبر — الدفعة هـ؛ والمُضافة ١٧ ديسمبر): قراءة صفّ شركة ساسٍ أو مُضافةٍ بمفتاحها — موجَّهةٌ لشركته صراحةً
  /// (companyRoutingAllow subscriber-fiber). ساسٌ بلا حقول FTTH أو مُضافةٌ لا تقرأ الضوء (409 PROVIDER_UNSUPPORTED) ⇒ لا يُسأل لها
  /// ثانيةً بهذه الجلسة ([_unsupported]) فلا كرت لصفوفها. للاختبار: [fetchKeyed].
  @visibleForTesting
  static Future<KitFiberInfo?> Function(String companyKey, String idx) fetchKeyed = _fetchKeyed;

  static final Set<String> _unsupported = <String>{};

  static Future<KitFiberInfo?> _fetchKeyed(String companyKey, String idx) async {
    // مفتاحٌ ليس مفتاح شركة لا يُرسل به شيء (وإلّا ذهب للمفتوحة باسم غيرها)
    if (!CompanyRoute.keyRe.hasMatch(companyKey)) return null;
    Object? body;
    try {
      final r = await ApiClient.dio.get<Object?>('/api/v2/subscribers/${Uri.encodeComponent(idx)}/fiber', options: CompanyRoute.explicit(companyKey));
      body = r.data;
    } on DioException catch (e) {
      body = e.response?.data;
    } catch (_) {
      return null;
    }
    if (body is! Map) return null;
    if (body['success'] == true && body['data'] is Map) return KitFiberInfo.fromJson(body['data'] as Map);
    if (body['code'] == 'PROVIDER_UNSUPPORTED') _unsupported.add(companyKey);
    return null;
  }

  /// جلسةٌ جديدة (خروج/تبديل حساب): ما حُفظ عن شركات سابقه لا يعبر.
  static void resetSession() => _unsupported.clear();

  static Future<bool> _openMap(Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

  /// للاختبار: «إرسال الموقع» (ورقة المشاركة في النظام — لا قناة منصّة في `flutter test`).
  @visibleForTesting
  static Future<void> Function(String text, Rect origin) shareText = _systemShare;

  static Future<void> _systemShare(String text, Rect origin) =>
      // ignore: deprecated_member_use
      Share.share(text, sharePositionOrigin: origin);

  /// للاختبار: ما يقوله الخادم عن نافذة الجهاز (المشروع الوطنيّ — `lookups.fat_edit`/`device_edit`).
  @visibleForTesting
  static Future<NationalBeta?> Function() beta = NationalSheetApi.beta;

  @visibleForTesting
  static void debugReset() {
    fetch = _fetch;
    fetchKeyed = _fetchKeyed;
    _unsupported.clear();
    openMap = _openMap;
    shareText = _systemShare;
    beta = NationalSheetApi.beta;
  }

  /// يظهر لشركةٍ مُضافة خارج «كل الشركات»: لصاحب الحساب بقدرة شركته (`subscribers.fiber_info` من الخادم)، ولموظّفنا بعرض المشتركين
  /// (والكرت يختفي إن قالت الشركة إنّها لا تقرؤها). وساس فور (١٩ نوفمبر — ساسات FTTH: الوطني البصرة/الناصريّة): المدير بصلاحيّة
  /// ساسه `prm_ftth_device` (⇐ `subscribers.fiber_info`)، والموظّف بعرض المشتركين — وساسٌ بلا حقول FTTH يردّ 409 فلا كرت.
  ///
  /// «كل الشركات» (١١ ديسمبر — الدفعة هـ): صفّ شركة **ساسٍ** بمفتاحها ⇒ القراءة موجَّهةٌ لساسه والخادم يحكم (ساسٌ بلا حقول FTTH أو
  /// مديرٌ بلا الصلاحيّة ⇒ لا كرت)؛ صلاحيّة ساس المدير هناك لا تُعرف هنا (Perms للمفتوحة وحدها) فلا تُسأل، والموظّف بعرض المشتركين
  /// في صفحتها. و**المُضافة** أيضاً (١٧ ديسمبر، الخادم `c87fb13d`): قراءتها موجَّهةٌ لشركتها، ومُضافةٌ لا تقرأ الضوء
  /// (PROVIDER_UNSUPPORTED) ⇒ لا كرت لصفوفها بالجلسة ([_unsupported]). ايرث لنك وفايبر اكس والوطنيّ القديم بلا كرت كما كانت.
  static bool shownFor(Subscriber sub) {
    if ((sub.idx ?? '').isEmpty) return false;
    final key = sub.companyKey;
    if (key != null) {
      if (_unsupported.contains(key)) return false;
      final c = MergedMode.companyOf(key);
      if (c == null || (c.provider != MergedProvider.sas4 && c.provider != MergedProvider.kit)) return false;
      return !Perms.isEmployee || MergedMode.can(key, 'subscribers.view');
    }
    return (ProviderService.isKit || _sas4) && (Perms.isEmployee ? Perms.has('subscribers.view') : Perms.has('subscribers.fiber_info'));
  }

  /// ساس فور عاديّ: لا ايرث لنك ولا المشروع الوطنيّ القديم ولا فايبر اكس ولا شركةٌ مُضافة.
  static bool get _sas4 =>
      !ProviderService.isKit && !ProviderService.isEarthlink && !ProviderService.isFtth && !ProviderService.isFiberx;

  @override
  State<KitFiberCard> createState() => _KitFiberCardState();
}

class _KitFiberCardState extends State<KitFiberCard> {
  KitFiberInfo? _info;
  bool _loading = true;
  bool _open = false;

  /// المشروع الوطنيّ: «تغيير الفات» / «تعديل معلومات الجهاز» مفتوحان لهذا الحساب؟ (يقوله الخادم — null حتى يُعرف)
  NationalBeta? _beta;

  bool get _national => widget.sub.companyKey == null && ProviderService.isKit && ProviderService.parentIsZone;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    if (_national) {
      unawaited(KitFiberCard.beta().then((b) {
        if (mounted && b != null) setState(() => _beta = b);
      }));
    }
  }

  bool get _editOn => _national && _beta != null && (_beta!.fatEdit || _beta!.deviceEdit);

  Future<void> _openEdit() async {
    final b = _beta;
    final idx = widget.sub.idx;
    if (b == null || idx == null) return;
    if (nationalWriteLocked) {
      showNoPermission(context, action: true);
      return;
    }
    final changed = await showNationalDeviceSheet(
      context,
      sid: idx,
      name: Sees.nameOf(widget.sub.fullName, widget.sub.username),
      fatOn: b.fatEdit,
      devOn: b.deviceEdit,
    );
    if (changed == true && mounted) {
      setState(() => _loading = true);
      unawaited(_load());
    }
  }

  String _coords(KitFiberInfo d) => '${d.lat!.toStringAsFixed(6)}, ${d.lng!.toStringAsFixed(6)}';
  String _link(KitFiberInfo d) => 'https://www.google.com/maps?q=${d.lat!.toStringAsFixed(6)},${d.lng!.toStringAsFixed(6)}';

  Future<void> _copyCoords(KitFiberInfo d) async {
    await Clipboard.setData(ClipboardData(text: _coords(d)));
    if (mounted) showSheetSnack(context, tl('نُسخت الإحداثيّات'));
  }

  Future<void> _share(BuildContext btn, KitFiberInfo d) async {
    final box = btn.findRenderObject() as RenderBox?;
    final origin = box == null ? const Rect.fromLTWH(0, 0, 1, 1) : box.localToGlobal(Offset.zero) & box.size;
    final who = widget.sub.fullName.trim().isEmpty ? widget.sub.username : widget.sub.fullName.trim();
    try {
      await KitFiberCard.shareText(tl('موقع {0}\n{1}', [who, _link(d)]), origin);
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: _link(d)));
      if (mounted) showSheetSnack(context, tl('نُسخ رابط الموقع'));
    }
  }

  Future<void> _load() async {
    final idx = widget.sub.idx;
    final key = widget.sub.companyKey;
    KitFiberInfo? info;
    if (idx == null) {
      info = null;
    } else if (key == null) {
      info = await KitFiberCard.fetch(idx);
    } else if (!Perms.isEmployee && !Perms.has('subscribers.fiber_info') && await MergedMode.isOpenKey(key)) {
      // صفّ الصفحة المفتوحة بمفتاحها: صلاحيّة ساس مديرها معروفةٌ هنا (Perms) فتحكم كما في الوضع العاديّ — لا كرت ولا طلب
      info = null;
    } else {
      info = await KitFiberCard.fetchKeyed(key, idx);
    }
    if (!mounted) return;
    setState(() {
      _info = info;
      _loading = false;
    });
  }

  Future<void> _map(KitFiberInfo d) async {
    final ok = await KitFiberCard.openMap(Uri.parse('https://www.google.com/maps?q=${d.lat},${d.lng}'));
    if (!ok && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tl('تعذّر فتح الخريطة'))));
    }
  }

  /// token: قيمةٌ لا تنكسر (ماك، آيبي، سيريال) — سطرٌ واحد يصغر حين يضيق بدل أن ينشطر رقمها (٣٢٠ بخطّ ١٫٢).
  Widget _row(IconData icon, String label, String value, {bool ltr = false, bool token = false}) {
    return Padding(
      padding: const EdgeInsets.only(top: Sp.sm),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 16, color: AppColors.textLow),
        const SizedBox(width: Sp.sm),
        Text(label, style: AppType.muted(color: AppColors.textMid), maxLines: 1),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: token
              ? Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerEnd,
                    child: Text(iso(value), style: AppType.rowValue(), maxLines: 1, softWrap: false),
                  ),
                )
              : Text(
                  ltr ? iso(value) : value,
                  style: AppType.rowValue(),
                  textAlign: TextAlign.end,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
        ),
      ]),
    );
  }

  /// «نسخ الإحداثيّات» و«إرسال الموقع» متجاوران إن اتّسع السطر لنصّيهما بخطّ الجهاز، وإلّا كلٌّ بسطرٍ كاملاً — لا كلمةٌ تنكسر
  /// (٣٢٠ بخطّ ١٫٢ كانت «نسخ / الإحداثيّا / ت»). القياس بنمط زرّ Material نفسه (labelLarge) ومقياس الخطّ والخطّ العريض.
  Widget _mapButtons(KitFiberInfo d) {
    return LayoutBuilder(builder: (context, box) {
      final base = Theme.of(context).textTheme.labelLarge ?? AppType.bodyStrong();
      final style = MediaQuery.boldTextOf(context) ? base.copyWith(fontWeight: FontWeight.bold) : base;
      final scaler = MediaQuery.textScalerOf(context);
      double width(String s) {
        final tp = TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.rtl, textScaler: scaler, maxLines: 1)
          ..layout();
        final w = tp.width;
        tp.dispose();
        return w;
      }

      const chrome = 72.0; // الأيقونة (١٦) ومسافتها وحشوة الزرّ وحدّه
      final half = (box.maxWidth - Sp.sm) / 2;
      final side = width(tl('نسخ الإحداثيّات')) + chrome <= half && width(tl('إرسال الموقع')) + chrome <= half;
      final copy = OutlinedButton.icon(
        onPressed: () => _copyCoords(d),
        icon: const Icon(LucideIcons.copy300, size: 16),
        label: Text(tl('نسخ الإحداثيّات'), maxLines: 1, softWrap: false),
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
      );
      final share = Builder(
        builder: (btn) => OutlinedButton.icon(
          onPressed: () => _share(btn, d),
          icon: const Icon(LucideIcons.share2300, size: 16),
          label: Text(tl('إرسال الموقع'), maxLines: 1, softWrap: false),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
        ),
      );
      return side
          ? Row(children: [Expanded(child: copy), const SizedBox(width: Sp.sm), Expanded(child: share)])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [copy, const SizedBox(height: Sp.sm), share]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final d = _info;
    // نافذة الجهاز (الوطنيّ) تبقى ولو تعذّرت قراءة الضوء — كالموقع
    if (!_loading && d == null && !_editOn) return const SizedBox.shrink();
    final rx = d?.rx;
    final band = FiberBands.of(rx);
    final Widget? pill = _loading
        ? FiberPill(tl('يقرأ…'), tone: AppTone.neutral)
        : d != null && d.noOptics
            // لا قياس ضوءٍ لدى الشركة: الباقة بدل «لا قياس»، أو سبب تعذّر قراءة الجهاز
            ? (d.ontError != null
                ? FiberPill(d.ontError == 'busy' ? tl('البوّابة مشغولة') : tl('تعذّرت قراءة الجهاز'), tone: AppTone.neutral)
                : d.plan != null
                    ? FiberPill(d.plan!, tone: AppTone.neutral)
                    : null)
        : rx != null
            ? FiberPill('${iso('${rx.toStringAsFixed(1)} dBm')}${band != null ? ' · ${FiberBands.label(band)}' : ''}',
                tone: FiberBands.tone(rx))
            : d == null
                ? FiberPill(tl('لا قياس'), tone: AppTone.neutral)
                : d.down
                ? FiberPill(tl('لا ضوء — مفصول'), tone: AppTone.danger)
                : FiberPill(d.ontError == 'busy' ? tl('البوّابة مشغولة') : tl('لا قياس'), tone: AppTone.neutral);
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.sm),
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(R.card),
          side: BorderSide(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            onTap: d == null ? null : () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.all(Sp.lg),
              child: Row(children: [
                Icon(LucideIcons.cable300, size: 18, color: AppColors.brandAccent),
                const SizedBox(width: Sp.sm),
                Expanded(child: Text(tl('الليف والموقع'), style: AppType.cardTitle(), maxLines: 1, overflow: TextOverflow.ellipsis)),
                // الحبّة تصغر حين يضيق السطر (٣٢٠ بخطّ ١٫٢) — FiberPill المشتركة لا تقصّ نصّها بنفسها فكانت تفيض
                if (pill != null)
                  Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerEnd, child: pill)),
                const SizedBox(width: Sp.xs),
                AnimatedRotation(
                  turns: _open ? 0.5 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Icon(LucideIcons.chevronDown300, size: 18, color: AppColors.textLow),
                ),
              ]),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            alignment: Alignment.topCenter,
            child: !_open || d == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.lg),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (d.down) _row(LucideIcons.signal300, tl('الإشارة'), tl('لا ضوء — الجهاز مفصول')),
                      if (d.noOptics && d.ontError != null)
                        _row(LucideIcons.cpu300, tl('الجهاز'),
                            d.ontError == 'busy' ? tl('البوّابة مشغولة — أعد فتح البطاقة بعد قليل') : tl('تعذّرت قراءة الجهاز من المشروع')),
                      if (d.plan != null) _row(LucideIcons.package300, tl('الباقة'), d.plan!),
                      if (d.path.isNotEmpty) _row(LucideIcons.cable300, tl('المسار'), d.path, ltr: true),
                      if (d.serial != null) _row(LucideIcons.cpu300, tl('جهاز الـONT'), d.serial!, token: true),
                      if (d.vendor != null) _row(LucideIcons.router300, tl('نوع الجهاز'), d.vendor!),
                      if (d.mac != null) _row(LucideIcons.network300, tl('الماك'), d.mac!, token: true),
                      if (d.lockedMac != null) _row(LucideIcons.lock300, tl('الماك المقفول'), d.lockedMac!, token: true),
                      if (d.ip != null) _row(LucideIcons.globe300, tl('الآيبي'), d.ip!, token: true),
                      if (d.zone != null) _row(LucideIcons.mapPin300, tl('المنطقة'), d.zone!),
                      if (d.place.isNotEmpty) _row(LucideIcons.mapPin300, tl('العنوان'), d.place),
                      if (rx != null && d.opticsAt != null) _row(LucideIcons.clock300, tl('وقت القياس'), d.opticsAt!, ltr: true),
                      if (d.hasMap) ...[
                        const SizedBox(height: Sp.md),
                        OutlinedButton.icon(
                          onPressed: () => _map(d),
                          icon: const Icon(LucideIcons.navigation300, size: 16),
                          label: Text(tl('افتح الموقع على الخريطة')),
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                        ),
                        // نسخ الإحداثيّات أو إرسالها رابطاً (المالك ٢ نوفمبر: «امكانيه نسخ الاحداثيات او ارساله كرابط احداثي»)
                        const SizedBox(height: Sp.sm),
                        _mapButtons(d),
                      ],
                    ]),
                  ),
          ),
          // المشروع الوطنيّ: «تعديل معلومات الجهاز» (أو «تغيير الفات» وحده) — يبقى ظاهراً تحت القسم كالموقع
          if (_editOn)
            Padding(
              padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.lg),
              child: OutlinedButton.icon(
                onPressed: _openEdit,
                icon: Icon(nationalWriteLocked ? LucideIcons.lock300 : (_beta!.deviceEdit ? LucideIcons.cpu300 : LucideIcons.network300), size: 16),
                label: Text(_beta!.deviceEdit ? tl('تعديل معلومات الجهاز') : tl('تغيير الفات')),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              ),
            ),
        ]),
      ),
    );
  }
}

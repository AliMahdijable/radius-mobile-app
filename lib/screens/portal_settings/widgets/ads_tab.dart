import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../../../api/managers_api.dart';
import '../../../api/portal_ads_api.dart';
import '../../../api/portal_settings_api.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../services/provider_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../widgets/merged_section.dart';
import 'ad_image.dart';
import 'package_image.dart' show packageImageSizeLabel;
import 'package:rad_mysvcs/core/util/format.dart' show arDays, arHours;

/// «الإعلانات» ببوّابة المشترك (٩ ديسمبر ٢٠٢٦ — المالك: «يكدر الوكيل يضيف اعلان … يظهر كبوب بالواجهه الصورة تنضغط وتنشر مده الاعلان
/// ثابت محدد بمده» ثمّ «اي دخل الاعلانات بالنسخه»). التبويب الخامس، كتبويب الموقع /v2 حرفاً: القائمة (شغّالة · مجدولة · موقوفة ·
/// منتهية) بإحصائها، ونافذة الإعلان (الصورة تُضغط هنا، والزرّ، والمدّة، ولمن يطلع، والتكرار) و«اعرضه كما يراه المشترك». يظهر لمن فُتح
/// له المفتاح portal_ads وحده، وبـsettings.edit (مقفلٌ بمكانه بدونه) كبقيّة تبويبات البوّابة. الخادم server/portalAds.js.

const _durationLabels = {1: 'يوم', 3: '3 أيّام', 7: 'أسبوع', 14: 'أسبوعين', 30: 'شهر'};
const _weekdays = ['الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'];

String _durationLabel(int d) => _durationLabels[d] != null ? tl(_durationLabels[d]!) : arDays(d);

/// وقتٌ بتوقيت بغداد (UTC+3 بلا صيفيّ) — كالخادم والموقع، أيّاً كانت منطقة الهاتف.
DateTime _baghdad(DateTime t) => t.toUtc().add(const Duration(hours: 3));

String _dayText(DateTime t) {
  final b = _baghdad(t);
  return '${b.day}/${b.month}';
}

String _timeText(DateTime t) {
  final b = _baghdad(t);
  final h12 = b.hour % 12 == 0 ? 12 : b.hour % 12;
  final m = b.minute.toString().padLeft(2, '0');
  return b.hour < 12 ? tl('{0}:{1} ص', [h12, m]) : tl('{0}:{1} م', [h12, m]);
}

String _endsText(DateTime ends) =>
    tl('ينتهي {0} {1} الساعة {2}', [tl(_weekdays[_baghdad(ends).weekday - 1]), _dayText(ends), _timeText(ends)]);

String _remainingText(DateTime ends, DateTime now) {
  final ms = ends.difference(now).inMilliseconds;
  if (ms <= 3600 * 1000) return tl('ينتهي خلال ساعة');
  if (ms < 86400 * 1000) return tl('باقي {0}', [arHours((ms / 3600000).ceil())]);
  final d = (ms / 86400000).ceil();
  if (d == 2) return tl('باقي يومين');
  return d == 1 ? tl('باقي يوم') : tl('باقي {0}', [arDays(d)]);
}

/// سطر الحالة: النصّ ولونه.
(String, Color, Color) _stateLine(PortalAd a, DateTime now) {
  switch (a.state) {
    case AdState.live:
      return (tl('يعمل · {0}', [_remainingText(a.endsAt, now)]), AppColors.success, AppColors.successSoftBg);
    case AdState.scheduled:
      return (
        tl('يبدأ {0} {1}', [tl(_weekdays[_baghdad(a.startsAt).weekday - 1]), _dayText(a.startsAt)]),
        AppColors.info,
        AppColors.infoSoftBg,
      );
    case AdState.paused:
      return (tl('موقوف'), AppColors.warning, AppColors.warningSoftBg);
    case AdState.stopped:
      return (tl('أوقفه فريق MyServices'), AppColors.error, AppColors.dangerSoftBg);
    case AdState.ended:
      return (tl('انتهى {0}', [_dayText(a.endsAt)]), AppColors.textMid, AppColors.surfaceSunken);
  }
}

String _statsText(AdStats s) {
  final base = tl('{0} شافوه · {1} ضغطوا', [s.viewers, s.tappers]);
  return s.requests > 0 ? tl('{0} · {1} طلب', [base, s.requests]) : base;
}

String _actionLabel(AdActionType t) => switch (t) {
      AdActionType.none => tl('بلا زرّ'),
      AdActionType.renew => tl('اطلب الباقة'),
      AdActionType.whatsapp => tl('واتساب'),
      AdActionType.call => tl('اتصال'),
      AdActionType.link => tl('رابط'),
    };

String _subStatusLabel(String s) => switch (s) {
      'active' => tl('فعّال'),
      'expiring' => tl('قريب الانتهاء'),
      'expired' => tl('منتهي'),
      _ => s,
    };

String _audienceText(PortalAd a) => switch (a.audience) {
      AdAudienceType.all => tl('كلّ المشتركين'),
      AdAudienceType.managers => tl('مشتركو {0} مدير فرعي', [a.audienceValues.length]),
      AdAudienceType.packages => tl('مشتركو {0} باقة', [a.audienceValues.length]),
      AdAudienceType.status => a.audienceValues.map(_subStatusLabel).join(tl(' و')),
    };

String _rowMeta(PortalAd a) =>
    '${_audienceText(a)} · ${a.action == AdActionType.none ? tl('بلا زرّ') : tl('زرّ: {0}', [_actionLabel(a.action)])}';

/// الساس وحده يعرف «المدير الفرعيّ» للمشترك (parent_id).
bool get _sas => !ProviderService.isEarthlink && !ProviderService.isFtth && !ProviderService.isFiberx && !ProviderService.isKit;

class AdsTab extends StatefulWidget {
  const AdsTab({super.key, this.picker = pickAdImage, this.now});

  /// اختيار الصورة وضغطها — يُستبدل في الاختبارات.
  final AdImagePicker picker;

  /// الساعة (للاختبارات).
  final DateTime Function()? now;

  @override
  State<AdsTab> createState() => _AdsTabState();
}

class _AdsTabState extends State<AdsTab> {
  List<PortalAd> _ads = const [];
  AdsLimits _limits = const AdsLimits();
  AdsLoad _state = AdsLoad.ok;
  bool _loading = true;

  DateTime get _now => widget.now?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final r = await PortalAdsApi.list();
    if (!mounted) return;
    setState(() {
      _state = r.state;
      _ads = r.ads;
      _limits = r.limits;
      _loading = false;
    });
  }

  int get _running => _ads.where((a) => a.state == AdState.live || a.state == AdState.scheduled).length;

  Future<void> _open(PortalAd? ad) async {
    final msg = await showAppSheet<String>(
      barrierColor: AppColors.scrim,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AdEditorSheet(
        ad: ad,
        limits: _limits,
        picker: widget.picker,
        canAdd: _running < _limits.maxLive,
        now: _now,
      ),
    );
    if (msg == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (_loading) return const Center(child: CircularProgressIndicator());
    final viewOnly = MergedSection.viewOnlyOf(context);
    final now = _now;
    final groups = <(String, List<PortalAd>)>[
      (tl('تعمل الآن'), [for (final a in _ads) if (a.state == AdState.live) a]),
      (tl('مجدولة'), [for (final a in _ads) if (a.state == AdState.scheduled) a]),
      (tl('موقوفة'), [for (final a in _ads) if (a.state == AdState.paused || a.state == AdState.stopped) a]),
      (tl('المنتهية'), [for (final a in _ads) if (a.state == AdState.ended) a]),
    ].where((g) => g.$2.isNotEmpty).toList();
    final full = _running >= _limits.maxLive;
    return RefreshIndicator(
      onRefresh: _load,
      color: AppColors.brand,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(Sp.lg),
        children: [
          _Header(
            running: _running,
            limit: _limits.maxLive,
            showAdd: !viewOnly && _state == AdsLoad.ok,
            canAdd: !full,
            onAdd: () => _open(null),
          ),
          const SizedBox(height: Sp.md),
          if (_state == AdsLoad.failed || _state == AdsLoad.denied)
            _Notice(
              icon: LucideIcons.wifiOff300,
              text: _state == AdsLoad.denied ? tl('ليس لديك صلاحيّة لعرض الإعلانات') : tl('تعذّر جلب الإعلانات الآن'),
              onRetry: _state == AdsLoad.failed ? _load : null,
            )
          else if (_state == AdsLoad.off)
            _Notice(icon: LucideIcons.clock300, text: tl('الإعلانات غير متاحة لحسابك بعد'))
          else if (_state == AdsLoad.unavailable)
            _Notice(icon: LucideIcons.clock300, text: tl('الإعلانات غير متاحة بعد — حاول لاحقاً'))
          else if (_ads.isEmpty)
            _Notice(
              icon: LucideIcons.megaphone300,
              title: tl('لم تنشر إعلاناً بعد'),
              text: tl('ارفع صورة عرضك (مثل منشور انستغرام) واختر مدّته ولمن يظهر — تُضغط الصورة تلقائيّاً'),
            )
          else ...[
            if (full)
              Padding(
                padding: const EdgeInsets.only(bottom: Sp.md),
                child: Text(
                  tl('وصلت الحدّ: {0} إعلانات تعمل في الوقت نفسه — أوقف واحداً أو انتظر انتهاءه', [_limits.maxLive]),
                  style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5),
                ),
              ),
            for (final g in groups) ...[
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 2, bottom: Sp.sm),
                child: Text('${g.$1} (${g.$2.length})',
                    style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
              for (final a in g.$2) ...[
                _AdRow(ad: a, now: now, onTap: viewOnly ? null : () => _open(a)),
                const SizedBox(height: Sp.sm),
              ],
              const SizedBox(height: Sp.sm),
            ],
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(LucideIcons.info300, size: 15, color: AppColors.textMid),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Text(
                  tl('تظهر للمشترك نافذةٌ واحدة كلّما فتح التطبيق أو الموقع (الأحدث أوّلاً)، وتُغلق فوراً بزرّ ×. الإعلان يختفي تلقائيّاً حين تنتهي مدّته.'),
                  style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.5),
                ),
              ),
            ]),
          ],
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.running, required this.limit, required this.showAdd, required this.canAdd, required this.onAdd});
  final int running;
  final int limit;
  final bool showAdd;
  final bool canAdd;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.textMid.withValues(alpha: 0.15)),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: AppColors.brandSoftBg, borderRadius: BorderRadius.circular(R.sm)),
            child: Icon(LucideIcons.megaphone300, color: AppColors.brand, size: 20),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tl('الإعلانات'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 15)),
              const SizedBox(height: 2),
              Text(tl('نافذةٌ تظهر لمشتركيك فوق رئيسيّة تطبيقهم وموقعهم'),
                  style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 11.5, height: 1.45)),
              const SizedBox(height: 2),
              Text(tl('{0} من {1} تعمل', [running, limit]),
                  softWrap: false,
                  style: AppType.subtitle(color: AppColors.textBody).copyWith(fontSize: 11.5, fontWeight: FontWeight.w600)),
            ]),
          ),
        ]),
        if (showAdd) ...[
          const SizedBox(height: Sp.md),
          SizedBox(
            height: 44,
            child: FilledButton.icon(
              key: const ValueKey('ad-new'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.brand,
                foregroundColor: AppColors.onBrand,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.sm)),
              ),
              onPressed: canAdd ? onAdd : null,
              icon: const Icon(LucideIcons.plus300, size: 18),
              label: Text(tl('إعلان جديد'), style: AppType.button(color: AppColors.onBrand).copyWith(fontSize: 14)),
            ),
          ),
        ],
      ]),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, this.title, this.onRetry});
  final IconData icon;
  final String text;
  final String? title;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(Sp.xl),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.textMid.withValues(alpha: 0.15)),
      )),
      child: Column(children: [
        Icon(icon, size: 40, color: AppColors.textMid.withValues(alpha: 0.5)),
        const SizedBox(height: Sp.md),
        if (title != null) ...[
          Text(title!, textAlign: TextAlign.center, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 15)),
          const SizedBox(height: Sp.xs),
        ],
        Text(text, textAlign: TextAlign.center, style: AppType.subtitle(color: AppColors.textMid)),
        if (onRetry != null) ...[
          const SizedBox(height: Sp.md),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(LucideIcons.refreshCw300, size: 16),
            label: Text(tl('إعادة المحاولة')),
          ),
        ],
      ]),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.width, this.url, this.bytes, this.aspect = 0.8});
  final double width;
  final String? url;
  final Uint8List? bytes;
  final double aspect;

  @override
  Widget build(BuildContext context) {
    final h = width / math.max(0.75, math.min(aspect, 2.0));
    final fallback = Icon(LucideIcons.image300, size: 20, color: AppColors.textMid);
    Widget child = fallback;
    if (bytes != null) {
      child = Image.memory(bytes!, fit: BoxFit.cover, gaplessPlayback: true);
    } else if (url != null) {
      child = Image.network(url!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => fallback);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(R.sm),
      child: Container(
        width: width,
        height: h,
        color: AppColors.surfaceSunken,
        alignment: Alignment.center,
        child: SizedBox(width: width, height: h, child: child),
      ),
    );
  }
}

class _AdRow extends StatelessWidget {
  const _AdRow({required this.ad, required this.now, required this.onTap});
  final PortalAd ad;
  final DateTime now;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final (label, fg, bg) = _stateLine(ad, now);
    return Look.shadowed(
      radius: R.md,
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(Look.radius(R.md)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('ad-row-${ad.id}'),
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.textMid.withValues(alpha: 0.15)),
              borderRadius: BorderRadius.circular(Look.radius(R.md)),
            ),
            padding: const EdgeInsetsDirectional.fromSTEB(Sp.md, Sp.md, Sp.sm, Sp.md),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _Thumb(width: 56, url: ad.image, aspect: ad.aspect),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(ad.name, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 14)),
                  const SizedBox(height: Sp.xs),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
                    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(R.chip)),
                    child: Text(label, style: AppType.subtitle(color: fg).copyWith(fontSize: 11.5, fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(height: 6),
                  Text(_statsText(ad.stats), style: AppType.subtitle(color: AppColors.textBody).copyWith(fontSize: 12.5)),
                  const SizedBox(height: 2),
                  Text(_rowMeta(ad), style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 11.5)),
                ]),
              ),
              if (onTap != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(Directionality.of(context) == TextDirection.rtl ? LucideIcons.chevronLeft300 : LucideIcons.chevronRight300,
                      size: 18, color: AppColors.textMid),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

// ─────────────── نافذة الإعلان (جديد · تعديل · أفعال القائم) ───────────────

class AdEditorSheet extends StatefulWidget {
  const AdEditorSheet({
    super.key,
    required this.ad,
    required this.limits,
    required this.canAdd,
    required this.now,
    this.picker = pickAdImage,
  });

  /// null = إعلانٌ جديد.
  final PortalAd? ad;
  final AdsLimits limits;
  final bool canAdd;
  final DateTime now;
  final AdImagePicker picker;

  @override
  State<AdEditorSheet> createState() => _AdEditorSheetState();
}

class _AdEditorSheetState extends State<AdEditorSheet> {
  PortalAd? get _ad => widget.ad;
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _link = TextEditingController();
  PreparedAdImage? _image;
  AdActionType _action = AdActionType.none;
  String? _packageId;
  AdAudienceType _audience = AdAudienceType.all;
  final Set<String> _managers = {};
  final Set<String> _packages = {};
  final Set<String> _statuses = {};
  String _frequency = 'daily';
  bool _startNow = true;
  late DateTime _startAt = widget.now.add(const Duration(days: 1));
  int _days = 7;
  int _copyDays = 7;
  bool _busy = false;
  bool _picking = false;
  String? _err;
  List<PortalPackage> _pkgList = const [];
  Branding _branding = Branding.empty;
  List<Manager>? _managerList;
  bool _managersFailed = false;

  bool get _isNew => _ad == null;
  bool get _editable => _ad?.editable ?? true;
  bool get _scheduled => _isNew || _ad?.state == AdState.scheduled;

  @override
  void initState() {
    super.initState();
    final a = widget.ad;
    if (a != null) {
      _name.text = a.name;
      _action = a.action;
      if (a.action == AdActionType.whatsapp || a.action == AdActionType.call) _phone.text = '+${a.actionValue ?? ''}';
      if (a.action == AdActionType.link) _link.text = a.actionValue ?? '';
      if (a.action == AdActionType.renew) _packageId = a.actionValue;
      _audience = a.audience;
      switch (a.audience) {
        case AdAudienceType.managers:
          _managers.addAll(a.audienceValues);
        case AdAudienceType.packages:
          _packages.addAll(a.audienceValues);
        case AdAudienceType.status:
          _statuses.addAll(a.audienceValues);
        case AdAudienceType.all:
          break;
      }
      _frequency = a.frequency;
      if (a.startsAt.isAfter(widget.now)) {
        _startNow = false;
        _startAt = a.startsAt;
      }
      final d = (a.endsAt.difference(a.startsAt).inHours / 24).round();
      _days = widget.limits.durations.contains(d) ? d : 7;
    }
    _loadBits();
    if (_audience == AdAudienceType.managers) _loadManagers();
  }

  Future<void> _loadBits() async {
    final p = await PortalSettingsApi.loadPackages();
    final b = await PortalSettingsApi.loadBranding();
    if (!mounted) return;
    setState(() {
      _pkgList = p.packages;
      _branding = b.branding;
      if (_phone.text.isEmpty) _phone.text = b.branding.whatsappNumber ?? b.branding.supportPhone ?? '';
    });
  }

  Future<void> _loadManagers() async {
    if (_managerList != null) return;
    final r = await ManagersApi.listFull(count: 500);
    if (!mounted) return;
    setState(() {
      _managerList = r.rows;
      _managersFailed = r.error != null;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() {
      _picking = true;
      _err = null;
    });
    try {
      final im = await widget.picker();
      if (!mounted) return;
      if (im != null) setState(() => _image = im);
    } on AdImageError catch (e) {
      if (mounted) {
        setState(() => _err = switch (e.reason) {
              'small' => tl('الصورة صغيرة — ارفع صورةً أوضح'),
              'too-big' => tl('الصورة كبيرة — اختر صورةً أصغر'),
              _ => tl('تعذّرت قراءة الصورة — اختر غيرها'),
            });
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  String? _validate() {
    final name = _name.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (_isNew && _image == null) return tl('اختر صورة الإعلان');
    if (name.isEmpty) return tl('اكتب اسم الإعلان');
    if (name.runes.length > PortalAdsApi.nameMax) return tl('الاسم طويل — حتى {0} حرفاً', [PortalAdsApi.nameMax]);
    if ((_action == AdActionType.whatsapp || _action == AdActionType.call) && normalizeAdPhone(_phone.text) == null) {
      return tl('رقم الهاتف غير صالح — اكتبه مثل 07801234567');
    }
    if (_action == AdActionType.link && normalizeAdLink(_link.text) == null) {
      return tl('الرابط غير صالح — الصق الرابط كاملاً (يبدأ بـ https://)');
    }
    if (_audience == AdAudienceType.managers && _managers.isEmpty) return tl('اختر مديراً فرعيّاً واحداً على الأقلّ');
    if (_audience == AdAudienceType.packages && _packages.isEmpty) return tl('اختر باقةً واحدة على الأقلّ');
    if (_audience == AdAudienceType.status && _statuses.isEmpty) return tl('اختر حالةً واحدة على الأقلّ');
    if (_scheduled && !_startNow) {
      final now = DateTime.now();
      if (_startAt.isBefore(now.subtract(const Duration(minutes: 10))) ||
          _startAt.isAfter(now.add(Duration(days: widget.limits.maxAheadDays)))) {
        return tl('تاريخ البداية غير صالح — من الآن حتى شهرين');
      }
    }
    return null;
  }

  AdDraft get _draft => AdDraft(
        name: _name.text,
        action: _action,
        actionValue: switch (_action) {
          AdActionType.renew => _packageId,
          AdActionType.whatsapp || AdActionType.call => normalizeAdPhone(_phone.text),
          AdActionType.link => normalizeAdLink(_link.text),
          AdActionType.none => null,
        },
        audience: _audience,
        audienceValues: switch (_audience) {
          AdAudienceType.managers => _managers.toList(),
          AdAudienceType.packages => _packages.toList(),
          AdAudienceType.status => [for (final s in adSubStatuses) if (_statuses.contains(s)) s],
          AdAudienceType.all => const [],
        },
        frequency: _frequency,
      );

  String _failText(bool denied, String? message, String fallback) => denied
      ? tl('ليس لديك صلاحيّة لتغيير هذا الإعداد — اطلب صلاحيّة «تعديل إعدادات النظام» من مديرك')
      : (message ?? fallback);

  Future<void> _save() async {
    final bad = _validate();
    if (bad != null) return setState(() => _err = bad);
    setState(() {
      _busy = true;
      _err = null;
    });
    final a = _ad;
    final AdWrite r;
    if (a == null) {
      r = await PortalAdsApi.create(_draft, image: _image!.image, days: _days, start: _startNow ? null : _startAt);
    } else {
      r = await PortalAdsApi.update(a.id, _draft,
          image: _image?.image, days: _days, start: _startNow ? null : _startAt, timing: a.state == AdState.scheduled);
    }
    if (!mounted) return;
    if (r.ok) {
      Navigator.of(context).pop(a == null
          ? (_startNow ? tl('نُشر الإعلان — يظهر لمشتركيك الآن') : tl('تمّت جدولة الإعلان'))
          : tl('حُفظ الإعلان'));
      return;
    }
    setState(() {
      _busy = false;
      _err = _failText(r.denied, r.message, tl('تعذّر الحفظ — حاول مرّة ثانية'));
    });
  }

  Future<void> _act(Future<AdWrite> Function() call, String ok) async {
    setState(() {
      _busy = true;
      _err = null;
    });
    final r = await call();
    if (!mounted) return;
    if (r.ok) {
      Navigator.of(context).pop(ok);
      return;
    }
    setState(() {
      _busy = false;
      _err = _failText(r.denied, r.message, tl('تعذّر — حاول مرّة ثانية'));
    });
  }

  Future<void> _delete() async {
    final a = _ad;
    if (a == null) return;
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: AppColors.scrim,
      builder: (ctx) => AlertDialog(
        title: Text(tl('حذف الإعلان؟')),
        content: Text(tl('«{0}» يُحذف مع إحصائه.', [a.name])),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tl('تراجع'))),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tl('حذف نهائياً'), style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final r = await PortalAdsApi.remove(a.id);
    if (!mounted) return;
    if (r.ok) {
      Navigator.of(context).pop(tl('حُذف الإعلان'));
      return;
    }
    setState(() {
      _busy = false;
      _err = _failText(r.denied, r.message, tl('تعذّر الحذف — حاول مرّة ثانية'));
    });
  }

  Future<void> _pickStart() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _startAt.isBefore(now) ? now : _startAt,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(Duration(days: widget.limits.maxAheadDays)),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_startAt));
    if (!mounted) return;
    setState(() {
      _startAt = DateTime(d.year, d.month, d.day, t?.hour ?? 10, t?.minute ?? 0);
      _startNow = false;
    });
  }

  void _preview() {
    showDialog<void>(
      context: context,
      barrierColor: AppColors.scrim,
      builder: (_) => _AdPreview(
        bytes: _image?.image.bytes,
        url: _image == null ? _ad?.image : null,
        aspect: _image != null ? _image!.width / _image!.height : (_ad?.aspect ?? 0.8),
        agent: (_branding.displayName ?? '').trim().isEmpty ? tl('شبكتك') : _branding.displayName!.trim(),
        action: _action,
      ),
    );
  }

  InputDecoration _dec(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: AppType.subtitle(color: AppColors.textMid.withValues(alpha: 0.5)),
        filled: true,
        fillColor: AppColors.surfaceInput,
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.sm),
          borderSide: BorderSide(color: AppColors.textMid.withValues(alpha: 0.2)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.sm),
          borderSide: BorderSide(color: AppColors.textMid.withValues(alpha: 0.2)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.sm),
          borderSide: BorderSide(color: AppColors.brand),
        ),
      );

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: Sp.sm),
        child: Text(t, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 14)),
      );

  Widget _hint(String t) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(t, style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.5)),
      );

  Widget _section(String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: Sp.xl),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_label(title), ...children]),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final a = _ad;
    final hasImage = _image != null || a?.image != null;
    const actionChoices = AdActionType.values;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.megaphone300,
        title: _isNew ? tl('إعلان جديد') : a!.name,
        subtitle: _isNew ? tl('يظهر لمشتركيك نافذةً فوق رئيسيّة التطبيق والموقع') : _stateLine(a!, widget.now).$1,
        onClose: _busy ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _editable ? (_isNew ? tl('نشر الإعلان') : tl('حفظ')) : tl('إغلاق'),
        icon: _editable ? (_isNew ? LucideIcons.send300 : LucideIcons.save300) : LucideIcons.x300,
        busy: _busy,
        onPressed: _picking || (_isNew && !widget.canAdd) ? null : (_editable ? _save : () => Navigator.of(context).pop()),
        leading: _isNew ? null : SheetFooterIconButton(icon: LucideIcons.trash2300, color: AppColors.error, onTap: _busy ? null : _delete),
      ),
      body: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: Sp.lg),
        Flexible(
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (a != null) ...[_manage(a), const SizedBox(height: Sp.xl)],
              _section(tl('الصورة'), [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (hasImage)
                    _Thumb(
                      width: 96,
                      bytes: _image?.image.bytes,
                      url: _image == null ? a?.image : null,
                      aspect: _image != null ? _image!.width / _image!.height : (a?.aspect ?? 0.8),
                    )
                  else
                    InkWell(
                      key: const ValueKey('ad-pick'),
                      onTap: _busy || _picking ? null : _pick,
                      borderRadius: BorderRadius.circular(R.sm),
                      child: Container(
                        width: 96,
                        height: 120,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(R.sm),
                          border: Border.all(color: AppColors.textMid.withValues(alpha: 0.35)),
                        ),
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          _picking
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                              : Icon(LucideIcons.imagePlus300, color: AppColors.textMid),
                          const SizedBox(height: 6),
                          Text(tl('اختر صورة'), style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5)),
                        ]),
                      ),
                    ),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (_image != null) ...[
                        Text(tl('انضغطت: {0}', [packageImageSizeLabel(_image!.bytes)]),
                            style: AppType.bodyStrong(color: AppColors.textHi).copyWith(fontSize: 13)),
                        const SizedBox(height: 2),
                        Text(
                          tl('كانت {0} · {1}', [packageImageSizeLabel(_image!.sourceBytes), '${_image!.width}×${_image!.height}']) +
                              (_image!.cropped ? tl(' · قُصّت من وسطها لتناسب النافذة') : ''),
                          textDirection: TextDirection.rtl,
                          style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5),
                        ),
                        const SizedBox(height: Sp.sm),
                      ] else
                        _hint(tl('عموديّة 4:5 مثل منشور انستغرام، أو مربّعة — تنضغط تلقائيّاً قبل الرفع')),
                      if (_editable && hasImage)
                        OutlinedButton.icon(
                          onPressed: _busy || _picking ? null : _pick,
                          icon: _picking
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(LucideIcons.imagePlus300, size: 16),
                          label: Text(tl('تغيير الصورة')),
                        ),
                    ]),
                  ),
                ]),
              ]),
              if (_editable) ...[
                _section(tl('اسم الإعلان'), [
                  TextField(
                    key: const ValueKey('ad-name'),
                    controller: _name,
                    maxLength: PortalAdsApi.nameMax + 10,
                    style: AppType.subtitle(color: AppColors.textHi),
                    decoration: _dec(tl('مثلاً: عرض الشتاء')).copyWith(counterText: ''),
                  ),
                  _hint(tl('يظهر للمشترك تحت دائرة الإعلان بـ«عروض وكيلك»، ولك بالقائمة')),
                ]),
                _section(tl('زرّ تحت الصورة'), [
                  Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
                    for (final t in actionChoices)
                      _Choice(
                        key: ValueKey('ad-action-${t.name}'),
                        text: _actionLabel(t),
                        selected: _action == t,
                        onTap: () => setState(() => _action = t),
                      ),
                  ]),
                  if (_action == AdActionType.renew) ...[
                    const SizedBox(height: Sp.md),
                    DropdownButtonFormField<String?>(
                      key: const ValueKey('ad-package'),
                      initialValue: _pkgList.any((p) => '${p.profileId}' == _packageId) ? _packageId : null,
                      isExpanded: true,
                      decoration: _dec(tl('الباقة')),
                      items: [
                        DropdownMenuItem<String?>(value: null, child: Text(tl('باقته الحاليّة'))),
                        for (final p in _pkgList)
                          DropdownMenuItem<String?>(
                            value: '${p.profileId}',
                            child: Text(
                              '${(p.displayName ?? '').trim().isEmpty ? p.sasName : p.displayName!.trim()}'
                              '${p.price > 0 ? ' — ${_money(p.price)}' : ''}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(() => _packageId = v),
                    ),
                    _hint(tl('يفتح عنده «طلب تجديد» والباقة مختارة — يحتاج «طلب تجديد الاشتراك» مفعّلاً عندك')),
                  ],
                  if (_action == AdActionType.whatsapp || _action == AdActionType.call) ...[
                    const SizedBox(height: Sp.md),
                    TextField(
                      key: const ValueKey('ad-phone'),
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      textDirection: TextDirection.ltr,
                      style: AppType.subtitle(color: AppColors.textHi),
                      decoration: _dec('07801234567'),
                    ),
                    _hint(_action == AdActionType.whatsapp ? tl('يفتح عنده محادثة واتساب على هذا الرقم') : tl('يتّصل بهذا الرقم')),
                  ],
                  if (_action == AdActionType.link) ...[
                    const SizedBox(height: Sp.md),
                    TextField(
                      key: const ValueKey('ad-link'),
                      controller: _link,
                      keyboardType: TextInputType.url,
                      textDirection: TextDirection.ltr,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: AppType.subtitle(color: AppColors.textHi),
                      decoration: _dec('https://instagram.com/…'),
                    ),
                    _hint(tl('صفحتك أو قناتك أو أيّ رابط — يفتح عنده بنقرة')),
                  ],
                ]),
                if (_scheduled)
                  _section(tl('المدّة'), [
                    Wrap(spacing: Sp.sm, runSpacing: Sp.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      SizedBox(width: 44, child: Text(tl('يبدأ'), style: AppType.subtitle(color: AppColors.textMid))),
                      _Choice(key: const ValueKey('ad-start-now'), text: tl('الآن'), selected: _startNow, onTap: () => setState(() => _startNow = true)),
                      _Choice(
                        key: const ValueKey('ad-start-date'),
                        text: _startNow ? tl('بتاريخ') : '${_dayText(_startAt)} · ${_timeText(_startAt)}',
                        icon: LucideIcons.calendarClock300,
                        selected: !_startNow,
                        onTap: _pickStart,
                      ),
                    ]),
                    const SizedBox(height: Sp.sm),
                    Wrap(spacing: Sp.sm, runSpacing: Sp.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      SizedBox(width: 44, child: Text(tl('يبقى'), style: AppType.subtitle(color: AppColors.textMid))),
                      for (final d in widget.limits.durations)
                        _Choice(key: ValueKey('ad-days-$d'), text: _durationLabel(d), selected: _days == d, onTap: () => setState(() => _days = d)),
                    ]),
                    const SizedBox(height: Sp.md),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm + 2),
                      decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.sm)),
                      child: Text(
                        tl('{0} — ويختفي وحده', [_endsText((_startNow ? DateTime.now() : _startAt).add(Duration(days: _days)))]),
                        style: AppType.subtitle(color: AppColors.textBody).copyWith(fontSize: 12.5),
                      ),
                    ),
                  ]),
                _section(tl('لمن يظهر'), [
                  Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
                    _Choice(key: const ValueKey('ad-aud-all'), text: tl('كلّ المشتركين'), selected: _audience == AdAudienceType.all,
                        onTap: () => setState(() => _audience = AdAudienceType.all)),
                    if (_sas)
                      _Choice(
                        key: const ValueKey('ad-aud-managers'),
                        text: tl('مشتركو مدير فرعي'),
                        selected: _audience == AdAudienceType.managers,
                        onTap: () {
                          setState(() => _audience = AdAudienceType.managers);
                          _loadManagers();
                        },
                      ),
                    _Choice(key: const ValueKey('ad-aud-packages'), text: tl('باقات معيّنة'), selected: _audience == AdAudienceType.packages,
                        onTap: () => setState(() => _audience = AdAudienceType.packages)),
                    _Choice(key: const ValueKey('ad-aud-status'), text: tl('حسب الحالة'), selected: _audience == AdAudienceType.status,
                        onTap: () => setState(() => _audience = AdAudienceType.status)),
                  ]),
                  if (_audience == AdAudienceType.managers) ...[
                    const SizedBox(height: Sp.md),
                    if (_managerList == null)
                      const Center(child: Padding(padding: EdgeInsets.all(Sp.md), child: CircularProgressIndicator()))
                    else if (_managersFailed)
                      _hint(tl('تعذّر جلب المدراء — يحتاج صلاحيّة «المدراء»'))
                    else
                      _CheckList(
                        items: [for (final m in _managerList!) ('${m.id}', m.username, null)],
                        selected: _managers,
                        empty: tl('ليس لديك مدراء فرعيّون'),
                        onChanged: () => setState(() {}),
                      ),
                  ],
                  if (_audience == AdAudienceType.packages) ...[
                    const SizedBox(height: Sp.md),
                    _CheckList(
                      items: [
                        for (final p in _pkgList)
                          (
                            '${p.profileId}',
                            (p.displayName ?? '').trim().isEmpty ? p.sasName : p.displayName!.trim(),
                            p.price > 0 ? _money(p.price) : null,
                          ),
                      ],
                      selected: _packages,
                      empty: tl('ما وصلت باقاتك بعد'),
                      onChanged: () => setState(() {}),
                    ),
                  ],
                  if (_audience == AdAudienceType.status) ...[
                    const SizedBox(height: Sp.md),
                    _CheckList(
                      items: [for (final s in adSubStatuses) (s, _subStatusLabel(s), s == 'expiring' ? tl('باقي 3 أيّام أو أقل') : null)],
                      selected: _statuses,
                      empty: '',
                      onChanged: () => setState(() {}),
                    ),
                  ],
                ]),
                _section(tl('كم مرّةً يظهر للمشترك'), [
                  Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
                    _Choice(key: const ValueKey('ad-freq-daily'), text: tl('مرّة باليوم'), selected: _frequency == 'daily',
                        onTap: () => setState(() => _frequency = 'daily')),
                    _Choice(key: const ValueKey('ad-freq-once'), text: tl('مرّة وحدة'), selected: _frequency == 'once',
                        onTap: () => setState(() => _frequency = 'once')),
                  ]),
                  _hint(tl('نافذةٌ واحدة في كلّ فتحٍ للتطبيق، وتُغلق فوراً — ومن أغلقها يجدها في «عروض وكيلك»')),
                ]),
              ],
              if (_err != null) ...[
                Container(
                  key: const ValueKey('ad-error'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(Sp.sm),
                  decoration: BoxDecoration(color: AppColors.dangerSoftBg, borderRadius: BorderRadius.circular(R.sm)),
                  child: Text(_err!, style: AppType.subtitle(color: AppColors.error)),
                ),
                const SizedBox(height: Sp.md),
              ],
              SizedBox(
                height: 44,
                child: OutlinedButton.icon(
                  key: const ValueKey('ad-preview'),
                  onPressed: hasImage ? _preview : null,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textHi,
                    side: BorderSide(color: AppColors.controlBorder),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.sm)),
                  ),
                  icon: const Icon(LucideIcons.eye300, size: 18),
                  label: Text(tl('اعرضه كما يراه المشترك')),
                ),
              ),
              const SizedBox(height: Sp.md),
            ]),
          ),
        ),
      ]),
    );
  }

  /// إحصاء القائم وأفعاله: إيقاف/تشغيل، تمديد، نسخة جديدة للمنتهي، وملاحظة الموقوف من الفريق.
  Widget _manage(PortalAd a) {
    final children = <Widget>[
      Text(_statsText(a.stats), style: AppType.bodyStrong(color: AppColors.textHi).copyWith(fontSize: 14)),
      const SizedBox(height: 4),
      Text(tl('من {0} · {1}', [_dayText(a.startsAt), _endsText(a.endsAt)]),
          style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5)),
    ];
    if (a.state == AdState.stopped) {
      children.addAll([
        const SizedBox(height: Sp.sm),
        Text(tl('أوقف فريق MyServices هذا الإعلان — تواصل مع الدعم'), style: AppType.subtitle(color: AppColors.error)),
      ]);
    }
    if (a.editable) {
      children.addAll([
        const SizedBox(height: Sp.md),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            key: const ValueKey('ad-toggle'),
            onPressed: _busy
                ? null
                : () => a.state == AdState.paused
                    ? _act(() => PortalAdsApi.resume(a.id), tl('عاد الإعلان يظهر'))
                    : _act(() => PortalAdsApi.pause(a.id), tl('أُوقف الإعلان')),
            icon: Icon(a.state == AdState.paused ? LucideIcons.play300 : LucideIcons.pause300, size: 16),
            label: Text(a.state == AdState.paused ? tl('تشغيل') : tl('إيقاف')),
          ),
        ),
        const SizedBox(height: Sp.md),
        Text(tl('مدّد الإعلان'), style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: Sp.sm),
        Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
          for (final d in widget.limits.durations)
            _Choice(
              key: ValueKey('ad-extend-$d'),
              text: _durationLabel(d),
              selected: false,
              onTap: _busy ? null : () => _act(() => PortalAdsApi.extend(a.id, d), tl('مُدّد {0}', [_durationLabel(d)])),
            ),
        ]),
      ]);
    }
    if (a.state == AdState.ended) {
      children.addAll([
        const SizedBox(height: Sp.md),
        Text(tl('انشره من جديد بنفس الصورة والزرّ'),
            style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: Sp.sm),
        Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
          for (final d in widget.limits.durations)
            _Choice(key: ValueKey('ad-copy-$d'), text: _durationLabel(d), selected: _copyDays == d, onTap: () => setState(() => _copyDays = d)),
        ]),
        const SizedBox(height: Sp.sm),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.icon(
            key: const ValueKey('ad-copy'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.brand,
              foregroundColor: AppColors.onBrand,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.sm)),
            ),
            onPressed: _busy || !widget.canAdd ? null : () => _act(() => PortalAdsApi.copy(a.id, _copyDays), tl('نُشرت نسخةٌ جديدة')),
            icon: const Icon(LucideIcons.copy300, size: 16),
            label: Text(tl('انشر نسخة جديدة')),
          ),
        ),
        if (!widget.canAdd) _hint(tl('وصلت الحدّ — أوقف إعلاناً شغّالاً أوّلاً')),
      ]);
    }
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }
}

String _money(num v) {
  final s = v.round().abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

class _Choice extends StatelessWidget {
  const _Choice({super.key, required this.text, required this.selected, required this.onTap, this.icon});
  final String text;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return Material(
      color: selected ? AppColors.brandSoftBg : AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(R.chip),
        side: BorderSide(color: selected ? AppColors.brand : AppColors.controlBorder, width: selected ? 1.4 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: Sp.md),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: selected ? AppColors.brand : AppColors.textMid),
              const SizedBox(width: 6),
            ],
            Text(
              text,
              style: AppType.subtitle(color: selected ? AppColors.brand : AppColors.textBody)
                  .copyWith(fontSize: 13, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
            ),
          ]),
        ),
      ),
    );
  }
}

class _CheckList extends StatelessWidget {
  const _CheckList({required this.items, required this.selected, required this.empty, required this.onChanged});
  final List<(String, String, String?)> items;
  final Set<String> selected;
  final String empty;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    if (items.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(color: AppColors.controlBorder),
        ),
        child: Text(empty, style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5)),
      );
    }
    return Container(
      constraints: const BoxConstraints(maxHeight: 260),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.controlBorder),
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(Sp.xs),
        children: [
          for (final it in items)
            InkWell(
              key: ValueKey('ad-check-${it.$1}'),
              borderRadius: BorderRadius.circular(R.sm),
              onTap: () {
                selected.contains(it.$1) ? selected.remove(it.$1) : selected.add(it.$1);
                onChanged();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.sm),
                decoration: BoxDecoration(
                  color: selected.contains(it.$1) ? AppColors.brandSoftBg : null,
                  borderRadius: BorderRadius.circular(R.sm),
                ),
                child: Row(children: [
                  Icon(selected.contains(it.$1) ? LucideIcons.squareCheck300 : LucideIcons.square300,
                      size: 20, color: selected.contains(it.$1) ? AppColors.brand : AppColors.textMid),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: Text(it.$2,
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.subtitle(color: AppColors.textHi).copyWith(fontSize: 14)),
                  ),
                  if (it.$3 != null) Text(it.$3!, style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5)),
                ]),
              ),
            ),
        ],
      ),
    );
  }
}

/// «اعرضه كما يراه المشترك»: النافذة كما تطلع فوق رئيسيّة تطبيقه — صورةٌ وسطر الوكيل وزرّاه.
class _AdPreview extends StatelessWidget {
  const _AdPreview({required this.aspect, required this.agent, required this.action, this.bytes, this.url});
  final Uint8List? bytes;
  final String? url;
  final double aspect;
  final String agent;
  final AdActionType action;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final w = math.min(MediaQuery.sizeOf(context).width - 48, 340.0);
    final hasAction = action != AdActionType.none;
    final closeBox = Container(
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.controlBorder),
      ),
      child: Text(hasAction ? tl('لاحقاً') : tl('إغلاق'), style: AppType.button(color: AppColors.textHi).copyWith(fontSize: 14)),
    );
    final label = switch (action) {
      AdActionType.renew => tl('اطلب الباقة'),
      AdActionType.whatsapp => tl('راسلنا واتساب'),
      AdActionType.call => tl('اتصل بنا'),
      AdActionType.link => tl('افتح الرابط'),
      AdActionType.none => tl('إغلاق'),
    };
    return Center(
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(R.card),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: w,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Stack(children: [
              _Thumb(width: w, bytes: bytes, url: url, aspect: aspect),
              PositionedDirectional(
                top: Sp.sm,
                end: Sp.sm,
                child: Material(
                  color: AppColors.card,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => Navigator.of(context).pop(),
                    child: SizedBox(width: 34, height: 34, child: Icon(LucideIcons.x300, size: 18, color: AppColors.textHi)),
                  ),
                ),
              ),
            ]),
            Padding(
              padding: const EdgeInsets.all(Sp.lg),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Container(
                    width: 26,
                    height: 26,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: AppColors.brandSoftBg, shape: BoxShape.circle),
                    child: Text(agent.isEmpty ? '' : String.fromCharCode(agent.runes.first),
                        style: AppType.title(color: AppColors.brand).copyWith(fontSize: 12.5)),
                  ),
                  const SizedBox(width: Sp.sm),
                  Flexible(child: Text(agent, overflow: TextOverflow.ellipsis, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 13))),
                  const SizedBox(width: Sp.sm),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.check)),
                    child: Text(tl('إعلان'), style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 11.5)),
                  ),
                ]),
                const SizedBox(height: Sp.md),
                Row(children: [
                  if (hasAction) ...[
                    Expanded(
                      child: Container(
                        height: 44,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: AppColors.brand, borderRadius: BorderRadius.circular(R.md)),
                        child: Text(label, style: AppType.button(color: AppColors.onBrand).copyWith(fontSize: 14)),
                      ),
                    ),
                    const SizedBox(width: Sp.sm),
                    SizedBox(width: 92, child: closeBox),
                  ] else
                    Expanded(child: closeBox),
                ]),
              ]),
            ),
            Container(
              padding: const EdgeInsets.symmetric(vertical: Sp.sm),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.divider))),
              child: Text(tl('هكذا تظهر لمشتركيك فوق رئيسيّة التطبيق'),
                  textAlign: TextAlign.center, style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5)),
            ),
          ]),
        ),
      ),
    );
  }
}

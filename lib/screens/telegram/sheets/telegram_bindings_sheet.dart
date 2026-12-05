
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';

import '../../../api/big_subscribers_api.dart';
import '../../../api/subscribers_api.dart';
import '../../../api/telegram_api.dart';
import '../../../models/subscriber.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../services/merged_mode.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// telegramBindingsSheet — قائمة المشتركين المربوطين ببوت تلغرام.
/// - بحث نصّي (اسم / يوزر / phone)
/// - Unbind بضغطة (بتأكيد)
/// - عرض اسم المشترك الحقيقي (join مع subscribers list محلياً)
///
/// «كل الشركات» (٨ نوفمبر): [companyKey] = شركةٌ غير المفتوحة (قسم تلغرام موجَّهٌ لها) ⇒ أسماء المرتبطين من قائمة مشتركيها
/// هي ([MergedSubscribers.fetchCompany] — كانت تُقرأ من قائمة المفتوحة فيظهر اسم مشتركٍ آخر بنفس الرقم)، و[readOnly] ⇒ بلا
/// «فكّ الربط» (للعرض — من صفحتها).
Future<void> showTelegramBindingsSheet(
  BuildContext context, {
  required String adminId,
  required VoidCallback onChanged,
  bool readOnly = false,
  String? companyKey,
}) {
  return showAppSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => _BindingsSheet(adminId: adminId, onChanged: onChanged, readOnly: readOnly, companyKey: companyKey),
  );
}

class _BindingsSheet extends StatefulWidget {
  const _BindingsSheet({required this.adminId, required this.onChanged, this.readOnly = false, this.companyKey});
  final String adminId;
  final VoidCallback onChanged;
  final bool readOnly;
  final String? companyKey;

  @override
  State<_BindingsSheet> createState() => _BindingsSheetState();
}

class _BindingsSheetState extends State<_BindingsSheet> {
  final _searchCtrl = TextEditingController();
  List<TelegramBinding> _all = const [];
  Map<String, Subscriber> _subsByIdx = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    final key = widget.companyKey;
    if (key != null) {
      // شركةٌ غير المفتوحة: الارتباطات موجَّهةٌ لها (بادئة القسم) والأسماء من قائمتها هي — كبيرةٌ أو تعذّرت ⇒ بلا أسماء
      // (اسمه في تلغرام ورقمه)، لا قائمة المفتوحة.
      final company = MergedMode.companyOf(key);
      final results = await Future.wait([
        TelegramApi.listBindings(widget.adminId),
        company == null ? Future<MergedCompanyList?>.value(null) : MergedSubscribers.fetchCompany(company),
      ]);
      if (!mounted) return;
      final rows = (results[1] as MergedCompanyList?)?.rows ?? const <Subscriber>[];
      setState(() {
        _all = results[0] as List<TelegramBinding>;
        _subsByIdx = {for (final s in rows) if (s.idx != null) s.idx!: s};
        _loading = false;
      });
      return;
    }
    // الحساب الكبير (≥ ٥٠٠٠): أصحاب الارتباطات بأعيانهم من الساس (≤ ١٠٠) — لا القائمة الكاملة
    final big = await BigSubscribersApi.probe() > 0;
    final results = await Future.wait([
      TelegramApi.listBindings(widget.adminId),
      big ? Future<List<Subscriber>?>.value(null) : SubscribersApi.loadAll(),
    ]);
    if (!mounted) return;
    final bindings = results[0] as List<TelegramBinding>;
    var subs = (results[1] as List<Subscriber>?) ?? const <Subscriber>[];
    if (big && bindings.isNotEmpty) {
      subs = await BigSubscribersApi.lookup(idxs: [for (final b in bindings) b.sas4Idx]);
      if (!mounted) return;
    }
    final map = <String, Subscriber>{};
    for (final s in subs) {
      if (s.idx != null) map[s.idx!] = s;
    }
    setState(() {
      _all = bindings;
      _subsByIdx = map;
      _loading = false;
    });
  }

  Future<void> _unbind(TelegramBinding b) async {
    final sub = _subsByIdx[b.sas4Idx];
    final display = sub?.fullName ?? sub?.username ?? tl('مشترك {0}', [b.sas4Idx]);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(tl('فكّ الربط'),
            style: TextStyle(fontFamily: AppType.family, fontWeight: FontWeight.w700)),
        content: Text(tl('فكّ ربط "{0}" من بوت تلغرام؟', [display]),
            style: TextStyle(fontFamily: AppType.family, height: 1.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tl('إلغاء'), style: TextStyle(fontFamily: AppType.family)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.errorFill),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tl('فكّ'),
                style: TextStyle(
                    fontFamily: AppType.family, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final done = await TelegramApi.unbind(widget.adminId, b.sas4Idx);
    if (!mounted) return;
    if (done) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:
            Text(tl('تمّ فكّ الربط'), style: TextStyle(fontFamily: AppType.family)),
        backgroundColor: AppColors.brand,
        behavior: SnackBarBehavior.floating,
      ));
      widget.onChanged();
      _load();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:
            Text(tl('فشل فكّ الربط'), style: TextStyle(fontFamily: AppType.family)),
        backgroundColor: AppColors.errorFill,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  List<TelegramBinding> get _filtered {
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return _all;
    return _all.where((b) {
      final sub = _subsByIdx[b.sas4Idx];
      final hay = [
        sub?.fullName ?? '',
        sub?.username ?? '',
        sub?.phone ?? '',
        b.tgUsername ?? '',
        b.tgFirstName ?? '',
        b.sas4Idx,
      ].join(' ').toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.link2300,
        title: tl('المرتبطون'),
        subtitle: tl('المشتركون المربوطون ببوت تلغرام'),
        tint: AppColors.channelTelegram,
        tintBg: AppColors.channelTelegramSoftBg,
        onClose: () => Navigator.of(context).pop(),
      ),
      scrollable: false,
      bodyPadding: EdgeInsets.zero,
      body: Column(
        children: [
          const SizedBox(height: 12),
          // Search
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: AppColors.surfaceInput,
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Row(
                children: [
                  Icon(LucideIcons.search300, size: 16, color: AppColors.textMid),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      style: AppType.subtitle(color: AppColors.textHi),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        isCollapsed: true,
                        hintText: tl('بحث بالاسم / اليوزر / الرقم'),
                        hintStyle: AppType.body(color: AppColors.textLow),
                      ),
                    ),
                  ),
                  if (_searchCtrl.text.isNotEmpty)
                    IconButton(
                      icon: Icon(LucideIcons.x300,
                          size: 14, color: AppColors.textMid),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() {});
                      },
                      splashRadius: 14,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          // List
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _all.isEmpty
                    ? _emptyState()
                    : _filtered.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                tl('لا نتائج مطابقة للبحث'),
                                style: AppType.subtitle(),
                              ),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.only(bottom: 24),
                            itemCount: _filtered.length,
                            itemBuilder: (_, i) => _bindingTile(_filtered[i]),
                          ),
          ),
        ],
      ),
    );
  }

  Widget _bindingTile(TelegramBinding b) {
    final sub = _subsByIdx[b.sas4Idx];
    final display = sub?.fullName ?? sub?.username ?? tl('مشترك {0}', [b.sas4Idx]);
    final tgHandle = b.tgUsername != null && b.tgUsername!.isNotEmpty
        ? '@${b.tgUsername}'
        : (b.tgFirstName ?? '');
    return Material(
      color: AppColors.surface,
      child: InkWell(
        onTap: null,
        child: Container(
          padding: const EdgeInsetsDirectional.only(
              start: 12, end: 4, top: 10, bottom: 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: AppColors.border, width: 0.5),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 3,
                height: 36,
                decoration: BoxDecoration(
                  color: b.isBlocked ? AppColors.error : AppColors.success,
                  borderRadius: BorderRadius.circular(R.pill),
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.channelTelegram.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(R.button),
                ),
                alignment: Alignment.center,
                child: const Icon(ChannelIcons.telegram,
                    size: 15, color: AppColors.channelTelegram),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(display,
                              style: AppType.cardTitleBold(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                        ),
                        if (b.isBlocked) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: AppColors.dangerSoftBg,
                              borderRadius: BorderRadius.circular(R.pill),
                            ),
                            child: Text(tl('محظور'),
                                style: AppType.daysWordBold(color: AppColors.error)),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        if (sub?.username != null) '@${sub!.username}',
                        if (tgHandle.isNotEmpty) tgHandle,
                      ].join(' · '),
                      style: TextStyle(
                        fontFamily: AppType.family,
                        fontSize: 11, height: 1.25,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textMid,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (!widget.readOnly)
              IconButton(
                icon:
                    Icon(LucideIcons.unlink300, size: 15, color: AppColors.error),
                onPressed: () => _unbind(b),
                tooltip: tl('فكّ الربط'),
                splashRadius: 18,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(LucideIcons.userX300, size: 40, color: AppColors.textLow),
          const SizedBox(height: 10),
          Text(tl('لا يوجد مشتركون مربوطون بعد'),
              style: AppType.bodyStrong(color: AppColors.textMid)),
          const SizedBox(height: 6),
          Text(tl('استعمل "ربط مشترك" أو "بث روابط جماعي"'),
              style: AppType.muted()),
        ],
      ),
    );
  }
}

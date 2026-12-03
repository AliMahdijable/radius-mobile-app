import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/discounts_api.dart';
import '../../../api/big_subscribers_api.dart';
import '../../../api/subscribers_api.dart';
import '../../../core/util/format.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'edit_discount_sheet.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../core/widgets/app_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// عرض الخصومات الحالية فقط (المشتركون الذين لديهم خصم). الـscreen
/// الأساسية لقسم الخصومات صارت تطبيق + browse؛ هذه الـsheet تجاوب
/// على "عرضلي وين الخصومات الموجودة" — مع edit/delete لكل صف.
///
/// يرجّع `true` لو تم تعديل/حذف شيء (الـcaller يعيد التحميل).
Future<bool?> showExistingDiscountsSheet(BuildContext context) {
  return showAppSheet<bool>(
    barrierColor: AppColors.scrim,
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _ExistingDiscountsSheet(),
  );
}

class _ExistingDiscountsSheet extends StatefulWidget {
  const _ExistingDiscountsSheet();

  @override
  State<_ExistingDiscountsSheet> createState() =>
      _ExistingDiscountsSheetState();
}

class _ExistingDiscountsSheetState extends State<_ExistingDiscountsSheet> {
  List<Discount> _rows = const [];
  bool _loading = true;
  bool _changed = false;
  final _searchCtrl = TextEditingController();
  String _query = '';

  /// خريطة username (lowercased) → الاسم العربي الكامل. تُجلب من
  /// قائمة المشتركين بالتوازي مع الخصومات. الـDiscount نفسه ما
  /// يحفظ fullName، نلحقه من هنا عند العرض.
  Map<String, String> _fullNames = const {};

  @override
  void initState() {
    super.initState();
    _load();
    _searchCtrl.addListener(() {
      final q = _searchCtrl.text.trim();
      if (q == _query) return;
      setState(() => _query = q);
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    // مطلب 2026-06-11: الخصومات تظهر فوراً (الأهم)، ثم نزيّنها
    // بالاسم العربي على ركضة ثانية fire-and-forget. كان جلب
    // الـsubs بالتوازي يُسبّب فشلاً لجلب الخصومات في بعض
    // الـbuilds (user reported: "كان يشتغل قبل ما تظهر الاسم").
    final rows = await DiscountsApi.list();
    if (!mounted) return;
    if (kDebugMode) {
      debugPrint('🟢 existing_discounts (discounts only): ${rows.length}');
    }
    setState(() {
      _rows = rows;
      _loading = false;
    });
    // بعد ما الـlist ظهرت، نزيّن بالأسماء العربية في الخلفية.
    _loadFullNames();
  }

  /// fire-and-forget — يجلب الـsubs ويبني map الأسماء العربية. لو
  /// فشل لأي سبب، الـlist يبقى عاملاً (يظهر username فقط).
  Future<void> _loadFullNames() async {
    try {
      // الحساب الكبير (≥ ٥٠٠٠): أصحاب الخصومات بأعيانهم من الساس (≤ ١٠٠) — لا القائمة الكاملة
      final big = await BigSubscribersApi.probe() > 0;
      final subs = big
          ? await BigSubscribersApi.lookup(usernames: [for (final d in _rows) d.subscriberUsername])
          : await SubscribersApi.loadAll();
      if (!mounted || subs == null) return;
      final map = <String, String>{};
      for (final s in subs) {
        final un = s.username.toLowerCase();
        final fn = s.fullName.trim();
        if (fn.isNotEmpty && fn != s.username) map[un] = fn;
      }
      if (!mounted) return;
      setState(() => _fullNames = map);
    } catch (e) {
      if (kDebugMode) debugPrint('🔴 existing_discounts (fullNames): $e');
    }
  }

  String? _fullNameFor(String username) => _fullNames[username.toLowerCase()];

  List<Discount> get _filtered {
    if (_query.isEmpty) return _rows;
    final q = _query.toLowerCase();
    return _rows.where((d) {
      final fn = _fullNameFor(d.subscriberUsername) ?? '';
      return d.subscriberUsername.toLowerCase().contains(q) ||
          fn.toLowerCase().contains(q) ||
          (d.packageName ?? '').toLowerCase().contains(q);
    }).toList();
  }

  num get _total => _rows.fold<num>(0, (acc, d) => acc + d.discountAmount);

  Future<void> _openEdit(Discount d) async {
    final changed = await showEditDiscountSheet(context, d);
    if (changed == true) {
      _changed = true;
      _load();
    }
  }

  Future<void> _confirmDelete(Discount d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(tl('حذف الخصم'),
            style:
                AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        content: Text(
          tl('إزالة خصم {0} {1} للمشترك '
          '{2}؟', [kCurrencyCode, formatIQD(d.discountAmount), d.subscriberUsername]),
          style:
              AppType.subtitle(color: AppColors.textMid).copyWith(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(tl('إلغاء')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.errorFill),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(tl('حذف')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final r = await DiscountsApi.delete(d.id);
    if (!mounted) return;
    showSheetSnack(context, r.ok ? tl('تم الحذف') : (r.message ?? tl('تعذّر الحذف')),
        isError: (r.ok) ? false : true);
    if (r.ok) {
      _changed = true;
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final filtered = _filtered;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.tag300,
        title: tl('الخصومات القائمة'),
        // العدّ والإجمالي كانا في ترويسة الشيت قبل الهجرة (d5ee6f6)
        // فسقطا مع الترويسة القديمة. السطر الفرعي مكانهما الطبيعي.
        subtitle: tl('{0} خصم · إجمالي {1} {2}', [_rows.length, kCurrencyCode, formatIQD(_total)]),
        tint: AppColors.success,
        tintBg: AppColors.successSoftBg,
        onClose: () => Navigator.of(context).pop(_changed),
      ),
      scrollable: false,
      bodyPadding: EdgeInsets.zero,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.sm),
            child: Container(
              decoration: Look.decor(BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(R.pill),
                border: Border.all(color: AppColors.borderSoft),
              )),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md),
              child: Row(
                children: [
                  Icon(LucideIcons.search300, size: 16, color: AppColors.textMid),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      style: AppType.input(color: AppColors.textHi),
                      decoration: InputDecoration(
                        hintText: tl('بحث في الخصومات…'),
                        hintStyle: AppType.input(color: AppColors.textLow),
                        border: InputBorder.none,
                        isCollapsed: true,
                        contentPadding:
                            const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(Sp.huge),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(LucideIcons.percent300,
                                  size: 32, color: AppColors.textLow),
                              const SizedBox(height: 10),
                              Text(
                                _query.isEmpty
                                    ? tl('لا توجد خصومات مطبّقة بعد')
                                    : tl('لا توجد نتائج لـ "{0}"', [_query]),
                                style: AppType.muted().copyWith(fontSize: 12.5),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding:
                            const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.huge),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, i) => _Tile(
                          discount: filtered[i],
                          fullName:
                              _fullNameFor(filtered[i].subscriberUsername),
                          onEdit: () => _openEdit(filtered[i]),
                          onDelete: () => _confirmDelete(filtered[i]),
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.discount,
    required this.fullName,
    required this.onEdit,
    required this.onDelete,
  });
  final Discount discount;

  /// الاسم العربي الكامل للمشترك إن وُجد. لو null أو فارغ نخفي
  /// السطر ولا نظهر username مرّتين.
  final String? fullName;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final hasName = (fullName ?? '').trim().isNotEmpty &&
        fullName!.trim() != discount.subscriberUsername;
    return Look.shadowed(radius: R.md, child: Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Look.radius(R.md)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onEdit,
        child: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.md),
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(Look.radius(R.md)),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.successSoftBg,
                  borderRadius: BorderRadius.circular(Look.radius(R.md)),
                ),
                alignment: Alignment.center,
                child: Icon(LucideIcons.percent300,
                    color: AppColors.success, size: 16),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // الاسم العربي بالأعلى لو موجود — هو الأبرز
                    // للقراءة السريعة (مطلب 2026-06-11).
                    if (hasName) ...[
                      Text(
                        fullName!,
                        style: AppType.label(color: AppColors.textHi)
                            .copyWith(fontWeight: FontWeight.w700),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        discount.subscriberUsername,
                        style: AppType.muted(color: AppColors.textMid)
                            .copyWith(fontSize: 11),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ] else
                      Text(
                        discount.subscriberUsername,
                        style: AppType.label(color: AppColors.textHi)
                            .copyWith(fontWeight: FontWeight.w700),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if ((discount.packageName ?? '').isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          discount.packageName!,
                          style: AppType.label(color: AppColors.success)
                              .copyWith(
                                  fontSize: 10.5, fontWeight: FontWeight.w700),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
              // «سعر البيع الحالي» بارزاً + الخصم المطبّق تحته — بموازاة
              // صفّ «الأسعار الحاليّة» الذي يُبرز السعر النهائيّ.
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (discount.effectivePrice != null)
                    Text(
                      '$kCurrencyCode ${formatIQD(discount.effectivePrice!)}',
                      style: AppType.bodyStrong(color: AppColors.success),
                    ),
                  Text(
                    '-${formatIQD(discount.discountAmount)}',
                    textDirection: TextDirection.ltr, // الناقص يسار الرقم
                    style: discount.effectivePrice != null
                        ? AppType.muted(color: AppColors.warning)
                            .copyWith(fontSize: 11, fontWeight: FontWeight.w700)
                        : AppType.cardTitleBold(color: AppColors.warning),
                  ),
                ],
              ),
              const SizedBox(width: 6),
              IconButton(
                icon:
                    Icon(LucideIcons.trash2300, color: AppColors.error, size: 16),
                onPressed: onDelete,
                tooltip: tl('حذف'),
                splashRadius: 18,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              ),
            ],
          ),
        ),
      ),
    ));
  }
}

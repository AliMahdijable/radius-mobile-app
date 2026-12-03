import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/big_subscribers_api.dart';
import '../../../api/company_route.dart';
import '../../../api/subscribers_api.dart';
import '../../../core/util/format.dart';
import '../../../models/subscriber.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../services/merged_mode.dart';
import '../../../widgets/company_tag.dart';
import '../../../services/merged_text.dart';
import '../../../services/employee_visibility.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Bottom sheet that lets the admin pick a subscriber to operate on.
/// Used by the FAB → 'إضافة سريعة' shortcuts for تفعيل / تجديد /
/// تسديد دين / إضافة دين — same flow as the quick search overlay
/// but returns the picked Subscriber via Navigator.pop so the
/// caller can route to the relevant operation sheet.
///
/// [debtorsOnly] hides any subscriber without debt — used by the
/// 'تسديد دين' shortcut so the admin can't pick a sub with nothing
/// to pay.
Future<Subscriber?> showSubscriberPickerSheet(
  BuildContext context, {
  required String title,
  bool debtorsOnly = false,
}) {
  return showAppSheet<Subscriber>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _PickerSheet(title: title, debtorsOnly: debtorsOnly),
  );
}

class _PickerSheet extends StatefulWidget {
  const _PickerSheet({required this.title, required this.debtorsOnly});
  final String title;
  final bool debtorsOnly;

  @override
  State<_PickerSheet> createState() => _PickerSheetState();
}

class _PickerSheetState extends State<_PickerSheet> {
  final _searchCtrl = TextEditingController();
  final _focusNode = FocusNode();
  List<Subscriber>? _all;
  bool _loading = true;
  String _query = '';

  /// الحساب الكبير (≥ ٥٠٠٠): لا قائمة كاملة — صفحةٌ من الساس بالبحث بعد توقّف الكتابة (كالبحث السريع)،
  /// و«عليه دين» يُرشَّح من نتائج البحث (الساس لا يفلتر الدين). جيلٌ لكلّ طلب فلا يُكتب جوابٌ قديم.
  bool _big = false;
  List<Subscriber>? _bigRows;
  String? _bigError;
  bool _bigLoading = false;
  int _bigGen = 0;
  Timer? _bigDebounce;

  /// «كل الشركات» (٨ نوفمبر — الفحص العامّ: «طبق مبدا الخدمتين»): مشتركو كلّ الشركات («الكل» أو المختارة في الشريط) بشارة كلٍّ
  /// منها — والشيت التالي (تجديد/تسديد/دين) يعمل موجَّهاً لشركة المختار (Subscriber.companyKey). الكبيرة بحثها بنصّه موجَّهاً لها.
  final bool _merged = MergedMode.active.value;
  List<MergedCompanyList> _mergedBig = const [];
  List<Subscriber> _mergedBigRows = const [];
  int _mergedBigGen = 0;

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(() {
      if (!mounted) return;
      final changed = _searchCtrl.text != _query;
      setState(() => _query = _searchCtrl.text);
      if (_big && changed) {
        _bigDebounce?.cancel();
        _bigDebounce = Timer(const Duration(milliseconds: 350), _bigSearch);
      }
      if (_merged && _mergedBig.isNotEmpty && changed) {
        _bigDebounce?.cancel();
        _bigDebounce = Timer(const Duration(milliseconds: 350), _mergedBigSearch);
      }
    });
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _bigDebounce?.cancel();
    _searchCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_merged) return _loadMerged();
    if (await BigSubscribersApi.probe() > 0) {
      if (!mounted) return;
      setState(() {
        _big = true;
        _loading = false;
      });
      unawaited(_bigSearch());
      return;
    }
    final list = await SubscribersApi.loadAll();
    if (!mounted) return;
    setState(() {
      _all = list;
      _loading = false;
    });
  }

  Future<void> _loadMerged() async {
    final focus = MergedMode.focused?.key;
    MergedListResult? r;
    try {
      r = await MergedSubscribers.withSessions(await MergedSubscribers.load());
    } catch (_) {
      r = null;
    }
    if (!mounted) return;
    setState(() {
      _all = r?.rowsFor(focus);
      _mergedBig = [
        for (final p in r?.big ?? const <MergedCompanyList>[])
          if (focus == null || p.company.key == focus) p,
      ];
      _loading = false;
    });
    if (_mergedBig.isNotEmpty) unawaited(_mergedBigSearch());
  }

  /// «كل الشركات»: الكبيرة (≥ ٥٠٠٠) بنصّ البحث في ساسها موجَّهةً لها — كلّ صفٍّ بشركته.
  Future<void> _mergedBigSearch() async {
    final gen = ++_mergedBigGen;
    final q = _query.trim();
    if (q.isEmpty) {
      if (_mergedBigRows.isNotEmpty) setState(() => _mergedBigRows = const []);
      return;
    }
    final out = <Subscriber>[];
    for (final p in _mergedBig) {
      final key = p.company.key;
      try {
        final page = await CompanyRoute.run(key, () => BigSubscribersApi.page(page: 1, size: 30, tab: 'all', query: q));
        out.addAll(page.rows.map((s) => s.withCompany(key)));
      } catch (_) {/* كبيرةٌ تعذّرت: البقيّة تُعرض */}
      if (!mounted || gen != _mergedBigGen) return;
    }
    if (!mounted || gen != _mergedBigGen) return;
    setState(() => _mergedBigRows = out);
  }

  Future<void> _bigSearch() async {
    final gen = ++_bigGen;
    final q = _query.trim();
    if (widget.debtorsOnly && q.isEmpty) {
      // أوّل خمسين من ٨٩ ألفاً لا تقول من عليه دين — ننتظر البحث
      setState(() {
        _bigRows = null;
        _bigError = null;
        _bigLoading = false;
      });
      return;
    }
    setState(() {
      _bigLoading = true;
      _bigError = null;
    });
    try {
      final p = await BigSubscribersApi.page(page: 1, size: 50, tab: 'all', query: q.isEmpty ? null : q);
      if (!mounted || gen != _bigGen) return;
      setState(() {
        _bigRows = p.rows;
        _bigLoading = false;
      });
    } on BigListException catch (e) {
      if (!mounted || gen != _bigGen) return;
      setState(() {
        _bigError = e.message;
        _bigLoading = false;
      });
    }
  }

  List<Subscriber> get _filtered {
    if (_big) {
      final rows = _bigRows ?? const <Subscriber>[];
      return widget.debtorsOnly ? rows.where((s) => s.hasDebt).toList() : rows;
    }
    final list = _all ?? const [];
    Iterable<Subscriber> it = list;
    if (widget.debtorsOnly) it = it.where((s) => s.hasDebt);
    // «كل الشركات»: نتائج الكبيرة (بحثها بالنصّ) بعد نتائج القوائم
    final bigRows = widget.debtorsOnly ? _mergedBigRows.where((s) => s.hasDebt) : _mergedBigRows;
    if (_query.trim().isEmpty) return it.take(50).toList();
    if (bigRows.isNotEmpty) return [..._scored(it), ...bigRows].take(60).toList();
    return _scored(it);
  }

  List<Subscriber> _scored(Iterable<Subscriber> it) {
    final q = _query.toLowerCase().trim();
    final qDigits = q.replaceAll(RegExp(r'\D'), '');
    final scored = <(int, Subscriber)>[];
    for (final s in it) {
      var score = 0;
      final username = s.username.toLowerCase();
      if (username == q) {
        score += 100;
      } else if (username.startsWith(q)) {
        score += 60;
      } else if (username.contains(q)) {
        score += 30;
      }
      if (s.firstname.contains(_query) ||
          s.lastname.contains(_query) ||
          s.fullName.contains(_query)) {
        score += 40;
      }
      if (qDigits.isNotEmpty && qDigits.length >= 3) {
        final phone = (s.phone ?? s.mobile ?? '').replaceAll(RegExp(r'\D'), '');
        if (phone.contains(qDigits)) score += 35;
      }
      if (score > 0) scored.add((score, s));
    }
    scored.sort((a, b) => b.$1.compareTo(a.$1));
    return scored.map((e) => e.$2).take(50).toList();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.userSearch300,
        title: widget.title,
        subtitle: (widget.debtorsOnly ? tl('اختر مشتركاً عليه دين') : tl('اختر مشتركاً')) +
            (!_merged
                ? ''
                : MergedMode.focused == null
                    ? mergedWord(tl(' — من كلّ شركاتك'), tl(' — من كلّ صفحاتك'))
                    : tl(' — من «{0}»', [MergedMode.focused!.name])),
        onClose: () => Navigator.of(context).pop(),
      ),
      scrollable: false,
      bodyPadding: EdgeInsets.zero,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.md, Sp.xl, Sp.md),
            child: SheetBox(
              icon: LucideIcons.search300,
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 4),
              child: TextField(
                controller: _searchCtrl,
                focusNode: _focusNode,
                style: AppType.input(),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: tl('ابحث بالاسم أو اليوزر أو الهاتف…'),
                  hintStyle: AppType.input(color: AppColors.textPlaceholder),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(LucideIcons.x300, size: 16),
                          color: AppColors.textMid,
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _searchCtrl.clear(),
                        ),
                ),
              ),
            ),
          ),
          Divider(height: 1, color: AppColors.divider),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return Center(
        child: CircularProgressIndicator(color: AppColors.brand),
      );
    }
    if (_big && _bigRows == null) {
      if (_bigError == null && (_bigLoading || !widget.debtorsOnly || _query.trim().isNotEmpty)) {
        return Center(child: CircularProgressIndicator(color: AppColors.brand));
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Sp.lg),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(_bigError == null ? LucideIcons.search300 : LucideIcons.circleAlert300,
                  size: 32, color: _bigError == null ? AppColors.textLow : AppColors.error),
              const SizedBox(height: Sp.sm),
              Text(
                _bigError ?? tl('اكتب اسم المشترك أو يوزره أو هاتفه — قائمة المدينين غير متاحة بعد للحسابات الكبيرة'),
                style: AppType.subtitle(color: _bigError == null ? AppColors.textMid : AppColors.error),
                textAlign: TextAlign.center,
              ),
              if (_bigError != null) ...[
                const SizedBox(height: Sp.sm),
                OutlinedButton.icon(
                  onPressed: _bigSearch,
                  icon: const Icon(LucideIcons.refreshCw300, size: 14),
                  label: Text(tl('إعادة المحاولة')),
                ),
              ],
            ],
          ),
        ),
      );
    }
    if (!_big && _all == null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(LucideIcons.circleAlert300, color: AppColors.error, size: 32),
            const SizedBox(height: Sp.sm),
            Text(
              tl('تعذّر جلب المشتركين'),
              style: AppType.subtitle(color: AppColors.error),
            ),
            const SizedBox(height: Sp.sm),
            OutlinedButton.icon(
              onPressed: () {
                setState(() => _loading = true);
                _load();
              },
              icon: const Icon(LucideIcons.refreshCw300, size: 14),
              label: Text(tl('إعادة المحاولة')),
            ),
          ],
        ),
      );
    }
    // «كل الشركات» والمختارة كبيرة: قائمتها لا تُجلب — تُبحث بالاسم
    if (_merged && _mergedBig.isNotEmpty && (_all?.isEmpty ?? true) && _query.trim().isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Sp.lg),
          child: Text(
            tl('اكتب اسم المشترك أو يوزره أو هاتفه — «{0}» كبيرة تُبحث بالاسم', [_mergedBig.first.company.name]),
            style: AppType.subtitle(color: AppColors.textMid),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final list = _filtered;
    if (list.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Sp.lg),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(LucideIcons.searchX300, size: 36, color: AppColors.textLow),
              const SizedBox(height: Sp.sm),
              Text(
                widget.debtorsOnly && _query.trim().isEmpty
                    ? tl('لا يوجد مشترك عليه دين')
                    : widget.debtorsOnly && _big
                        ? tl('لا يوجد مدين يطابق البحث')
                        : tl('لا توجد نتائج'),
                style: AppType.subtitle(color: AppColors.textMid),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(Sp.md, Sp.sm, Sp.md, Sp.md),
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 4),
      itemBuilder: (_, i) {
        final s = list[i];
        return _Row(
          sub: s,
          onTap: () {
            HapticFeedback.selectionClick();
            Navigator.of(context).pop(s);
          },
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.sub, required this.onTap});
  final Subscriber sub;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final statusColor = _statusColor(sub);
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(R.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(R.md),
        child: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.sm),
          decoration: Look.decor(BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: AppColors.border),
          )),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                  border: Border.all(color: statusColor.withValues(alpha: 0.3)),
                ),
                alignment: Alignment.center,
                child: Icon(
                  sub.isOnline ? LucideIcons.wifi300 : LucideIcons.wifiOff300,
                  color: statusColor,
                  size: 14,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        // الاسم يبتلع الباقي، والمعرّف يأخذ مقاسه.
                        // مرنان بالوزن نفسه يقتسمان مناصفةً ولا يتنازل
                        // أحدهما لأخيه — راجع `report_log_tile`.
                        Expanded(
                          child: Text(
                            Sees.nameOf(sub.fullName, sub.username),
                            style:
                                AppType.label(color: AppColors.textHi).copyWith(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (Sees.usernames && sub.username != sub.fullName) ...[
                          const SizedBox(width: 4),
                          Text(
                            '(${sub.username})',
                            style: AppType.muted(color: AppColors.textLow)
                                .copyWith(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                    // «كل الشركات»: شركة المشترك بلونها — الشيت التالي يعمل على سيرفرها
                    if (sub.companyKey != null && MergedMode.active.value) ...[
                      const SizedBox(height: 2),
                      CompanyTag(companyKey: sub.companyKey!, fontSize: 11),
                    ],
                    if (sub.profileName != null || sub.hasDebt) ...[
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          if (sub.profileName?.isNotEmpty ?? false)
                            Flexible(
                              child: Text(
                                sub.profileName!,
                                style: AppType.muted(color: AppColors.textMid)
                                    .copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          if (sub.hasDebt) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: AppColors.dangerSoftBg,
                                borderRadius: BorderRadius.circular(R.pill),
                                border: Border.all(
                                  color: AppColors.dangerSoftBorder,
                                ),
                              ),
                              child: Text(
                                tl('دين {0}', [formatIQD(sub.debtAbs.round())]),
                                style: AppType.muted(color: AppColors.error)
                                    .copyWith(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              Icon(tlChevronFwd, size: 16, color: AppColors.textLow),
            ],
          ),
        ),
      ),
    );
  }

  static Color _statusColor(Subscriber s) {
    if (s.isDisabled) return AppColors.textLabel;
    if (s.isOnline) {
      if (s.isExpired) return AppColors.brandAccent;
      if (s.isNearExpiry) return AppColors.warning;
      return AppColors.brandAccent;
    }
    if (s.isExpired) return AppColors.error;
    if (s.isNearExpiry) return AppColors.warning;
    return AppColors.success;
  }
}

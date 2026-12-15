import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/auto_activate_api.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../theme/colors.dart';
import '../../widgets/skeleton.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/merged_section.dart';
import '../desktop/desk_widgets.dart';
import 'auto_activate_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «التفعيل التلقائي» — كلّ مشتركي الصفحة المجدولين (١٠ ديسمبر ٢٠٢٦، الخادم ffbaf389): متى يتفعّل كلٌّ وبأيّ دفع، آخر نتيجة،
/// و«تعديل» و«ألغِ هالمرّة» و«إيقاف». الضبط لمشتركٍ جديد من صفحة المشترك. يفتحها إشعار «تفعيل تلقائي قريب» ونتيجته.
class AutoActivateScreen extends StatefulWidget {
  const AutoActivateScreen({super.key, this.load});

  /// بديلٌ للاختبار.
  final Future<AaResult<AaList>> Function()? load;

  static final title = tl('التفعيل التلقائي');

  /// «كل الشركات»: للمفتوحة وحدها (القواعد لصفحة الجلسة).
  static Widget mergedPage() =>
      MergedSection.openOnly(title: title, reason: tl('التفعيل التلقائي للصفحة المفتوحة وحدها'), child: const AutoActivateScreen());

  @override
  State<AutoActivateScreen> createState() => _AutoActivateScreenState();
}

class _AutoActivateScreenState extends State<AutoActivateScreen> {
  AaResult<AaList>? _res;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final r = await (widget.load ?? AutoActivateApi.list)();
    if (!mounted) return;
    if (r.ok && r.data != null) AutoActivateState.seen(r.data!);
    setState(() {
      _res = r;
      _loading = false;
    });
  }

  Future<void> _open(AaRule r) async {
    final l = _res?.data;
    final out = await showAutoActivateSheet(context, idx: r.idx, title: r.display, username: r.username, current: r, notifyDaysMax: l?.notifyDaysMax ?? 30, frozen: l?.frozen ?? false);
    if (out == null || !mounted) return;
    final saved = r.isFree ? tl('حُفظ التجديد التلقائي') : tl('حُفظ التفعيل التلقائي');
    final stopped = r.isFree ? tl('توقّف التجديد التلقائي') : tl('توقّف التفعيل التلقائي');
    unawaited(showSheetSnack(context, out.removed ? stopped : saved));
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          iconTheme: IconThemeData(color: AppColors.textHi),
          title: Text(AutoActivateScreen.title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        ),
        title: AutoActivateScreen.title,
      ),
      body: _loading
          ? const LookLoading(child: Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
                children: _body(),
              ),
            ),
    );
  }

  List<Widget> _body() {
    final r = _res;
    final l = r?.data;
    if (r == null || !r.ok || l == null) {
      return [_center(LucideIcons.wifiOff300, r?.message ?? tl('تعذّرت قراءة التفعيل التلقائي'), tl('اسحب للأسفل لإعادة المحاولة'))];
    }
    if (!l.supported) return [_center(LucideIcons.calendarClock300, l.reason ?? tl('غير متاحٍ لشركتك بعد'), '')];
    if (!l.enabled) {
      return [_center(LucideIcons.calendarClock300, l.frozen ? tl('التفعيل التلقائي موقوفٌ مؤقّتاً') : tl('التفعيل التلقائي غير مفتوحٍ لصفحتك بعد'), '')];
    }
    final rules = [...l.rules]..sort((a, b) {
        int rank(AaRule x) => !x.enabled ? 2 : (x.nextAt != null ? 0 : 1);
        final c = rank(a) - rank(b);
        if (c != 0) return c;
        return (a.nextAt ?? DateTime(2100)).compareTo(b.nextAt ?? DateTime(2100));
      });
    return [
      Text(tl('مشتركون يُفعَّلون تلقائيّاً في موعدهم بطريقة الدفع التي اخترتها، ويصلك إشعار قبله. تضبطه من صفحة المشترك ← «التفعيل التلقائي».'),
          style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5)),
      const SizedBox(height: Sp.md),
      if (rules.isEmpty)
        _center(LucideIcons.calendarClock300, tl('ليس لديك مشتركٌ بتفعيلٍ تلقائيّ بعد'), tl('افتح المشترك واضغط «التفعيل التلقائي»'))
      else
        for (final x in rules) ...[_card(x), const SizedBox(height: Sp.sm)],
    ];
  }

  Widget _card(AaRule r) {
    final head = aaHeadline(r);
    final last = aaLastText(r);
    return Material(
      key: ValueKey('aa-row-${r.idx}'),
      color: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md), side: BorderSide(color: AppColors.border, width: 0.5)),
      child: InkWell(
        customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
        onTap: () => _open(r),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.calendarClock300, size: 16, color: head.ok ? AppColors.brand : AppColors.textMid),
                  const SizedBox(width: Sp.x6),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(r.display, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: AppType.bodyBold().copyWith(color: AppColors.textHi)),
                        ),
                        // «فري» (١٥ ديسمبر): يوزرٌ من قسم الفري يُجدَّد ببيع شهر — كوسم الموقع
                        if (r.isFree) ...[
                          const SizedBox(width: Sp.x6),
                          Container(
                            key: ValueKey('aa-row-free-${r.idx}'),
                            padding: const EdgeInsets.symmetric(horizontal: Sp.x6, vertical: 1),
                            decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.pill)),
                            child: Text(tl('فري'), style: AppType.microBold(color: AppColors.textMid)),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(LucideIcons.chevronLeft300, size: 16, color: AppColors.textMid),
                ],
              ),
              if ((r.name ?? '').isNotEmpty && (r.username ?? '').isNotEmpty)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 22),
                  child: Text(r.username!, textDirection: TextDirection.ltr, style: AppType.muted(color: AppColors.textMid)),
                ),
              const SizedBox(height: Sp.xxs),
              Text(head.text, style: AppType.label(color: head.ok ? AppColors.textHi : AppColors.textMid).copyWith(height: 1.45)),
              if (last != null) ...[
                const SizedBox(height: Sp.xxs),
                Text(last, style: AppType.muted(color: r.lastStatus == 'applied' ? AppColors.success : AppColors.warning).copyWith(height: 1.4)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _center(IconData icon, String title, String sub) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.huge),
      child: Column(
        children: [
          Icon(icon, size: 40, color: AppColors.textMid),
          const SizedBox(height: Sp.sm),
          Text(title, textAlign: TextAlign.center, style: AppType.bodyBold().copyWith(color: AppColors.textHi)),
          if (sub.isNotEmpty) ...[
            const SizedBox(height: Sp.xxs),
            Text(sub, textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
          ],
        ],
      ),
    );
  }
}

/// نقرة إشعار «التفعيل التلقائي» (قريب أو نتيجته) ⇒ هذه الشاشة.
Future<bool> openAutoActivatePush(NavigatorState nav, Map<String, dynamic> data) async {
  if (data['type'] != 'auto_activate') return false;
  await nav.push(MaterialPageRoute<void>(builder: (_) => const AutoActivateScreen()));
  return true;
}

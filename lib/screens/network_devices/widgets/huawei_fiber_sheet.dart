import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/huawei_cli.dart';
import '../../../api/huawei_cli_reads.dart';
import '../../../api/vsol_olt_api.dart';
import '../../../core/i18n/tl.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/format.dart';
import '../../../models/network_device.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';

/// «جودة الليف» لأولت هواوي (١٨ ديسمبر، بطلب المالك: «أخطاء الليف لكلّ جهاز — يكشف ليفاً ضعيفاً أو موصلةً وسخة قبل الانقطاع»).
/// نسبة الخطأ الصاعد كما يقدّرها المنفذ وأحداث الإطار، من `display statistics ont-line-quality` — عرضٌ لا يغيّر شيئاً.

/// كلمة الوكيل لكلّ درجة: الحكم، وما يفعله، ولونه.
class HuaweiFiberText {
  HuaweiFiberText._();

  static String verdict(HuaweiFiberGrade g) => switch (g) {
        HuaweiFiberGrade.good => tl('الليف سليم'),
        HuaweiFiberGrade.weak => tl('أخطاءٌ قليلة في الليف'),
        HuaweiFiberGrade.bad => tl('أخطاءٌ كثيرة في الليف'),
      };

  /// نسبة الخطأ بكلام (المالك ٢١ ديسمبر: «أخطاء الضوء للمشترك ما مفهومة»): «‎1E-8» ⇐ «خطأ واحد في كلّ مئة مليون». `null` حين لا
  /// تُقدَّر.
  static String? berWords(HuaweiLineQuality q) {
    if (q.berZero) return tl('لا أخطاء');
    final e = q.berExp;
    if (e == null) return null;
    if (e > -3) return tl('أخطاءٌ كثيرة جدّاً');
    return switch (e) {
      -3 => tl('خطأ واحد في كلّ ألف'),
      -4 => tl('خطأ واحد في كلّ عشرة آلاف'),
      -5 => tl('خطأ واحد في كلّ مئة ألف'),
      -6 => tl('خطأ واحد في كلّ مليون'),
      -7 => tl('خطأ واحد في كلّ عشرة ملايين'),
      -8 => tl('خطأ واحد في كلّ مئة مليون'),
      -9 => tl('خطأ واحد في كلّ مليار'),
      -10 => tl('خطأ واحد في كلّ عشرة مليارات'),
      _ => tl('أقلّ من خطأ في كلّ عشرة مليارات'),
    };
  }

  static String? advice(HuaweiFiberGrade g) => switch (g) {
        HuaweiFiberGrade.good => null,
        HuaweiFiberGrade.weak => tl('راقبه — إن زادت فنظّف الموصلات.'),
        HuaweiFiberGrade.bad => tl('افحص الموصلات والليف (نظّف الموصلة أو بدّل الوصلة) — قد ينقطع قريباً.'),
      };

  static (Color fg, Color bg, Color border, IconData icon) tone(HuaweiFiberGrade g) => switch (g) {
        HuaweiFiberGrade.good => (
            AppColors.success,
            AppColors.successSoftBg,
            AppColors.successSoftBorder,
            LucideIcons.circleCheck300
          ),
        HuaweiFiberGrade.weak => (
            AppColors.warning,
            AppColors.warningSoftBg,
            AppColors.warningSoftBorder,
            LucideIcons.triangleAlert300
          ),
        HuaweiFiberGrade.bad => (AppColors.error, AppColors.dangerSoftBg, AppColors.dangerSoftBorder, LucideIcons.circleX300),
      };
}

/// جودة ليف مشتركٍ واحد في «التفاصيل من البدالة»: الحكم ثمّ أرقامه.
class HuaweiFiberView extends StatelessWidget {
  const HuaweiFiberView({super.key, required this.q});
  final HuaweiLineQuality q;

  @override
  Widget build(BuildContext context) {
    final g = q.grade;
    final (fg, _, _, icon) = HuaweiFiberText.tone(g);
    final advice = HuaweiFiberText.advice(g);
    // بكلام الوكيل لا بمصطلحات الجهاز (BIP · FEC · BER · LOFi · DOWi).
    final ber = HuaweiFiberText.berWords(q);
    final rows = <(String, String)>[
      if (ber != null) (tl('نسبة الأخطاء'), ber),
      if (q.bipUp != null || q.bipDown != null)
        (
          tl('بياناتٌ وصلت تالفة'),
          isoJoin([
            if (q.bipUp != null) tl('من جهازه إلى البدالة {0}', [iso(formatIQD(q.bipUp!))]),
            if (q.bipDown != null) tl('من البدالة إلى جهازه {0}', [iso(formatIQD(q.bipDown!))]),
          ], ' · '),
        ),
      if ((q.lofi ?? 0) > 0) (tl('انقطاعاتٌ خاطفة'), arTimes(q.lofi!)),
      if ((q.dowi ?? 0) > 0) (tl('اضطرابٌ في التوقيت'), arTimes(q.dowi!)),
      if ((q.fecUncorrected ?? 0) > 0) (tl('أخطاءٌ تعذّر تصحيحها'), iso(formatIQD(q.fecUncorrected!))),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 16, color: fg),
        const SizedBox(width: 6),
        Expanded(
          child: Text(HuaweiFiberText.verdict(g),
              key: const ValueKey('ont-fiber-verdict'), style: AppType.microBold(color: fg)),
        ),
      ]),
      if (advice != null) ...[
        const SizedBox(height: 3),
        Text(advice, style: AppType.micro(color: AppColors.textMid)),
      ],
      const SizedBox(height: 4),
      for (final (label, value) in rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 110, child: Text(label, style: AppType.micro(color: AppColors.textMid))),
            Expanded(
              child: Text(value,
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.microBold(color: AppColors.textHi)),
            ),
          ]),
        ),
    ]);
  }
}

/// «جودة الليف» لكلّ مشتركي البدالة: فحصٌ بجلسةٍ واحدة (~٢٠ث)، والسيّئ ثمّ الضعيف — والنقر يفتح تفاصيل المشترك.
class HuaweiFiberSheet extends StatefulWidget {
  const HuaweiFiberSheet({
    super.key,
    required this.target,
    required this.onus,
    this.cached,
    required this.onScanned,
    required this.onOpen,
    this.scroll,
  });

  final HuaweiCliTarget target;

  /// لقطة اللوحة: الأسماء والإشارة ومنافذ الفحص.
  final List<VsolOnu> onus;
  final HuaweiFiberScan? cached;
  final ValueChanged<HuaweiFiberScan> onScanned;
  final ValueChanged<VsolOnu> onOpen;
  final ScrollController? scroll;

  /// نتيجةٌ أحدث من هذا تُعرض بلا فحصٍ جديد.
  static const fresh = Duration(minutes: 10);

  static Future<void> show(BuildContext context,
          {required HuaweiCliTarget target,
          required List<VsolOnu> onus,
          HuaweiFiberScan? cached,
          required ValueChanged<HuaweiFiberScan> onScanned,
          required ValueChanged<VsolOnu> onOpen}) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        barrierColor: AppColors.scrim,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.85,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          builder: (ctx, sc) => HuaweiFiberSheet(
              target: target, onus: onus, cached: cached, onScanned: onScanned, onOpen: onOpen, scroll: sc),
        ),
      );

  /// منافذ الفحص: كلّ منفذٍ عليه مشتركٌ متّصل (المفصول لا يُقاس ليفه).
  static Map<int, Set<int>> portsOf(List<VsolOnu> onus) {
    final out = <int, Set<int>>{};
    for (final o in onus) {
      if (o.online) out.putIfAbsent(o.slot, () => <int>{}).add(o.ponPort);
    }
    return out;
  }

  /// عدد كلّ درجةٍ بين المشتركين المتّصلين في اللقطة.
  static Map<HuaweiFiberGrade, int> counts(HuaweiFiberScan scan, List<VsolOnu> onus) {
    final out = {for (final g in HuaweiFiberGrade.values) g: 0};
    for (final o in onus) {
      if (!o.online) continue;
      final q = scan.of(o.slot, o.ponPort, o.onuId);
      if (q != null) out[q.grade] = out[q.grade]! + 1;
    }
    return out;
  }

  @override
  State<HuaweiFiberSheet> createState() => _HuaweiFiberSheetState();
}

class _HuaweiFiberSheetState extends State<HuaweiFiberSheet> {
  HuaweiFiberScan? _scan;
  String? _error;
  bool _busy = false;
  int _done = 0, _total = 0;

  @override
  void initState() {
    super.initState();
    final c = widget.cached;
    if (c != null && DateTime.now().difference(c.readAt) < HuaweiFiberSheet.fresh) {
      _scan = c;
    } else {
      _run();
    }
  }

  Future<void> _run() async {
    if (_busy) return;
    final ports = HuaweiFiberSheet.portsOf(widget.onus);
    setState(() {
      _busy = true;
      _error = null;
      _done = 0;
      _total = ports.values.fold<int>(0, (a, b) => a + b.length);
    });
    try {
      final s = await HuaweiOltReads.fiberScan(widget.target, ports: ports, onProgress: (d, t) {
        if (!mounted) return;
        setState(() {
          _done = d;
          _total = t;
        });
      });
      widget.onScanned(s);
      if (!mounted) return;
      setState(() => _scan = s);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e is HuaweiCliException ? e.message : tl('تعذّرت القراءة: {0}', [e]));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scan = _scan;
    final rows = <({VsolOnu o, HuaweiLineQuality q})>[];
    if (scan != null) {
      for (final o in widget.onus) {
        if (!o.online) continue;
        final q = scan.of(o.slot, o.ponPort, o.onuId);
        if (q != null && q.grade != HuaweiFiberGrade.good) rows.add((o: o, q: q));
      }
      rows.sort((a, b) => HuaweiLineQuality.worseFirst(a.q, b.q));
    }
    final counts = scan == null ? null : HuaweiFiberSheet.counts(scan, widget.onus);
    return ListView(
      controller: widget.scroll,
      padding: const EdgeInsets.fromLTRB(Sp.md, 0, Sp.md, Sp.lg),
      children: [
        Text(tl('جودة الليف'), style: AppType.sheetTitle()),
        const SizedBox(height: 4),
        Text(tl('كم من البيانات يصل تالفاً في ليف كلّ مشترك — الأخطاء الكثيرة تسبق الانقطاع غالباً (موصلةٌ وسخة أو ليفٌ مثنيّ).'),
            style: AppType.muted()),
        const SizedBox(height: 10),
        if (_busy) ...[
          Text(
              _total > 0
                  ? tl('يقرأ المنفذ {0} من {1}…', [_done < _total ? _done + 1 : _total, _total])
                  : tl('يقرأ من البدالة…'),
              key: const ValueKey('fiber-progress'),
              style: AppType.micro(color: AppColors.textMid)),
          const SizedBox(height: 6),
          LinearProgressIndicator(value: _total > 0 ? _done / _total : null),
          const SizedBox(height: 10),
        ],
        if (_error != null && !_busy)
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.dangerSoftBg,
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(color: AppColors.dangerSoftBorder),
            ),
            child: Row(children: [
              Expanded(
                child: Text(_error!,
                    maxLines: 4, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.dangerOnSoft)),
              ),
              TextButton(onPressed: _run, child: Text(tl('إعادة المحاولة'))),
            ]),
          ),
        if (scan != null && counts != null) ...[
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final g in const [HuaweiFiberGrade.bad, HuaweiFiberGrade.weak, HuaweiFiberGrade.good])
              _count(g, counts[g]!),
          ]),
          if (scan.failures.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(tl('منافذ لم تُقرأ ({0}): {1}', [scan.failures.length, scan.failures.values.first]),
                maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.error)),
          ],
          const SizedBox(height: 8),
          if (rows.isEmpty)
            Text(tl('لا أخطاء تُذكر في ليف أيّ مشترك.'),
                key: const ValueKey('fiber-all-good'), style: AppType.body(color: AppColors.success))
          else
            for (final r in rows) _row(r.o, r.q),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: Text(tl('قُرئت {0}', [NetworkDeviceLabels.since(scan.readAt) ?? tl('الآن')]),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textLow)),
            ),
            TextButton.icon(
              key: const ValueKey('fiber-rescan'),
              onPressed: _busy ? null : _run,
              icon: const Icon(LucideIcons.refreshCw300, size: 16),
              label: Text(tl('افحص من جديد')),
            ),
          ]),
        ],
      ],
    );
  }

  Widget _count(HuaweiFiberGrade g, int n) {
    final (fg, bg, border, _) = HuaweiFiberText.tone(g);
    final label = switch (g) {
      HuaweiFiberGrade.bad => tl('سيّئ {0}', [n]),
      HuaweiFiberGrade.weak => tl('ضعيف {0}', [n]),
      HuaweiFiberGrade.good => tl('سليم {0}', [n]),
    };
    return Container(
      key: ValueKey('fiber-count-${g.name}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: border),
      ),
      child: Text(label, style: AppType.microBold(color: fg)),
    );
  }

  Widget _row(VsolOnu o, HuaweiLineQuality q) {
    final (fg, _, _, icon) = HuaweiFiberText.tone(q.grade);
    final rx = o.reading?.rxDbm;
    final name = (o.name ?? '').trim();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('fiber-ont-${o.label}'),
        borderRadius: BorderRadius.circular(R.sm),
        onTap: () => widget.onOpen(o),
        child: Container(
          margin: const EdgeInsets.only(top: 4),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.surfaceSunken,
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(children: [
            Icon(icon, size: 16, color: fg),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name.isEmpty ? o.label : name,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.microBold(color: AppColors.textHi)),
                Text(
                  isoJoin([
                    o.label,
                    if (HuaweiFiberText.berWords(q) case final ber?) ber,
                    if (rx != null) tl('الضوء {0}', [iso('${rx.toStringAsFixed(1)} dBm')]),
                    if ((q.lofi ?? 0) > 0) tl('انقطاعاتٌ خاطفة {0}', [arTimes(q.lofi!)]),
                  ], ' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.micro(color: AppColors.textMid),
                ),
              ]),
            ),
            Icon(LucideIcons.chevronLeft300, size: 16, color: AppColors.textLow),
          ]),
        ),
      ),
    );
  }
}

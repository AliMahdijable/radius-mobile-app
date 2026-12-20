import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/agent_alerts_mt_api.dart';
import '../../api/network_devices_api.dart';
import '../../core/util/server_time.dart';
import '../../services/mt_watch_installer.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arDays;

/// «الإنذار الفوريّ من راوترك» (١٢ ديسمبر — المالك: «شعارات انطفاء الاجهزه … مجاي توصل بسرعه» ثمّ «الاثنين بس لاتنسى اهم شي
/// الدقة»): زرٌّ واحد يضيف على المايكروتك فحصاً لكلّ جهاز كلّ ١٠ ثوانٍ يبلغ الخادم فوراً ([MtWatchInstaller])، فيصل «انقطع» خلال
/// نصف دقيقة والتطبيق مغلق. البطاقة تحمّل حالها وتتحدّث كلّ [refreshEvery]؛ تختفي حين لا يكون مفتوحاً للحساب. الموظّف بلا «إدارة
/// الأجهزة» يراها مقفلةً لا مخفيّة.
class MtWatchCard extends StatefulWidget {
  const MtWatchCard({super.key, this.onChanged, this.gapBefore = 0});

  /// تثبيتٌ أو إطفاء ⇒ تعيد الشاشة قراءة حالها.
  final VoidCallback? onChanged;

  /// المسافة قبلها — داخلها، فلا تترك فراغاً حين تختفي.
  final double gapBefore;

  static const refreshEvery = Duration(seconds: 20);

  @visibleForTesting
  static Future<MtStatus?> Function() loadStatus = AgentAlertsMtApi.status;
  @visibleForTesting
  static Future<Map<String, dynamic>> Function(int id) loadCreds = (id) => NetworkDevicesApi.getCredentials(id);
  @visibleForTesting
  static Future<MtInstallResult> Function(MtCandidate c, Map<String, dynamic> creds, void Function(MtInstallStep) onStep) runInstall =
      (c, creds, onStep) =>
          MtWatchInstaller.install(routerId: c.id, ip: c.ip, protocol: c.protocol, apiPort: c.apiPort, creds: creds, onStep: onStep);
  @visibleForTesting
  static Future<({bool ok, String? routerError})> Function(MtCandidate c, Map<String, dynamic> creds) runUninstall =
      (c, creds) => MtWatchInstaller.uninstall(ip: c.ip, protocol: c.protocol, apiPort: c.apiPort, creds: creds);

  /// «افحص الربط» (١٧ ديسمبر): هل يصل الراوتر نفسه خادمَنا؟
  @visibleForTesting
  static Future<({bool ok, String? reason, String? raw})> Function(MtCandidate c, Map<String, dynamic> creds) runReach =
      (c, creds) => MtWatchInstaller.checkReach(ip: c.ip, protocol: c.protocol, apiPort: c.apiPort, creds: creds);

  @override
  State<MtWatchCard> createState() => _MtWatchCardState();
}

class _MtWatchCardState extends State<MtWatchCard> {
  MtStatus? _st;
  int? _pick;
  String? _busy; // install · off · reach
  MtInstallStep? _step;

  /// نتيجة «افحص الربط» الأخيرة (تُمحى حين يتّصل الراوتر)
  ({bool ok, String? reason, String? raw})? _reach;

  /// الفحص قبل التركيب (١٨ ديسمبر) لم يمرّ — لهذا المرشّح وحده (يختفي باختيار راوترٍ آخر)
  ({int id, String? reason, String? raw})? _pre;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _reload();
    _timer = Timer.periodic(MtWatchCard.refreshEvery, (_) {
      if (mounted && _busy == null) _reload();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    final st = await MtWatchCard.loadStatus();
    if (!mounted || st == null) return;
    setState(() {
      _st = st;
      if (st.router != null && !st.router!.pending && !st.router!.silent) _reach = null;
    });
  }

  Future<void> _checkReach(MtCandidate c) async {
    setState(() => _busy = 'reach');
    try {
      final creds = await MtWatchCard.loadCreds(c.id);
      final r = await MtWatchCard.runReach(c, creds);
      if (mounted) setState(() => _reach = r);
    } catch (e) {
      if (mounted) {
        setState(() => _reach = (ok: false, reason: tl(e is MtInstallException ? e.message : 'تعذّر الدخول إلى الراوتر الآن'), raw: null));
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  MtCandidate? get _chosen {
    final st = _st;
    if (st == null) return null;
    if (_pick != null) {
      for (final c in st.candidates) {
        if (c.id == _pick) return c;
      }
    }
    return st.suggested;
  }

  void _snack(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  /// التركيب. [precheck] (١٨ ديسمبر — المالك: «الراوترات كلها مابيها انترنت … احنه فحصنه على الايبي فقط»): الإنذار الفوريّ يرسله
  /// الراوتر نفسه لخادمنا عبر الإنترنت — راوترٌ داخليّ بلا إنترنت يُركَّب عليه ثمّ يبقى «ينتظر الاتّصال» أبداً. فيُفحص الربط أوّلاً
  /// (تركيبٌ جديد، أو «تحديث» راوترٍ عالق)، ولا يُركَّب على راوترٍ لا يصل: يُقال السبب، والراوتر الرئيسيّ حين يكون الإنترنت.
  Future<void> _install(MtCandidate c, {bool precheck = true}) async {
    setState(() {
      _busy = 'install';
      _step = MtInstallStep(precheck ? 'reach' : 'read');
      _pre = null;
    });
    try {
      final creds = await MtWatchCard.loadCreds(c.id);
      if (precheck) {
        final reach = await MtWatchCard.runReach(c, creds);
        if (!reach.ok) {
          if (mounted) {
            setState(() {
              _pre = (id: c.id, reason: reach.reason, raw: reach.raw);
              _reach = reach;
            });
          }
          return;
        }
        if (mounted) setState(() => _step = const MtInstallStep('read'));
      }
      final r = await MtWatchCard.runInstall(c, creds, (s) {
        if (mounted) setState(() => _step = s);
      });
      if (!mounted) return;
      _snack(r.beat
          ? tl('فُعّل ✓ — راوترك يفحص {0} ويخبرنا فوراً', [_count(r.entries)])
          : tl('ثُبّت على الراوتر ولم يتّصل بنا بعد — تأكّد أنّه يصل الإنترنت'));
    } catch (e) {
      if (mounted) _snack(tl(e is MtInstallException ? e.message : 'تعذّر التفعيل الآن — حاول بعد قليل'));
    } finally {
      if (mounted) {
        setState(() {
          _busy = null;
          _step = null;
        });
        await _reload();
        widget.onChanged?.call();
      }
    }
  }

  Future<void> _off(MtCandidate c) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tl('إيقاف الإنذار الفوريّ؟')),
        content: Text(tl('نحذف الفحص من راوترك، وتبقى تنبيهات هاتفك والخادم كما كانت')),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tl('إلغاء'))),
          TextButton(
              key: const ValueKey('mt-off-confirm'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(tl('إيقاف'), style: TextStyle(color: AppColors.error))),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => _busy = 'off');
    try {
      Map<String, dynamic> creds = const {};
      try {
        creds = await MtWatchCard.loadCreds(c.id);
      } catch (_) {}
      final r = await MtWatchCard.runUninstall(c, creds);
      if (!mounted) return;
      _snack(r.routerError == null
          ? tl('أُوقف — وحُذف الفحص من الراوتر')
          : tl('أُوقف عندنا، وتعذّر الحذف من الراوتر الآن: احذف من Tools ← Netwatch ما يبدأ تعليقه بـ mysvcs'));
    } catch (e) {
      if (mounted) _snack(tl(e is MtInstallException ? e.message : 'تعذّر الإيقاف الآن — حاول بعد قليل'));
    } finally {
      if (mounted) {
        setState(() => _busy = null);
        await _reload();
        widget.onChanged?.call();
      }
    }
  }

  Future<void> _choose() async {
    final st = _st;
    if (st == null) return;
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: AppColors.surface,
      barrierColor: AppColors.scrim,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: Sp.sm), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.sm),
            child: Text(tl('على أيّ مايكروتك؟'), style: AppType.bodyStrong(color: AppColors.textHi)),
          ),
          for (final c in st.candidates)
            ListTile(
              key: ValueKey('mt-cand-${c.id}'),
              enabled: c.hasCreds,
              leading: Icon(LucideIcons.router300, color: c.hasCreds ? AppColors.brand : AppColors.textMid),
              title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(c.hasCreds ? c.ip : tl('{0} · لم يُحفظ يوزره', [c.ip]), maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: c.hasCreds ? () => Navigator.of(ctx).pop(c.id) : null,
            ),
        ]),
      ),
    );
    if (picked != null && mounted) setState(() => _pick = picked);
  }

  /// مدّةٌ بعد «منذ»: «7 د» · «2 س 5 د» · «3 أيّام» (لا «منذ قبل…»)
  static String _since(int ms) {
    final m = (ms / 60000).round().clamp(1, 1 << 30);
    if (m < 60) return tl('{0} د', [m]);
    final h = m ~/ 60;
    final r = m % 60;
    if (h < 24) return r > 0 ? tl('{0} س {1} د', [h, r]) : tl('{0} س', [h]);
    return arDays(h ~/ 24);
  }

  static String _count(int n) => switch (n) {
        1 => tl('جهازاً واحداً'),
        2 => tl('جهازين'),
        final n when n >= 3 && n <= 10 => tl('{0} أجهزة', [n]),
        _ => tl('{0} جهازاً', [n]),
      };

  String _stepText(MtInstallStep s) => switch (s.phase) {
        'reach' => tl('يتأكّد أنّ الراوتر يصل الإنترنت…'),
        'read' => tl('يقرأ الراوتر…'),
        'plan' => tl('يجهّز الفحص…'),
        'clean' => tl('يحذف الفحص القديم…'),
        'add' => tl('يضيف الفحص {0} من {1}', [s.done, s.total]),
        'verify' => tl('يتحقّق…'),
        _ => tl('ينتظر أوّل اتّصال من الراوتر…'),
      };

  @override
  Widget build(BuildContext context) {
    final st = _st;
    if (st == null || !st.available || !st.canUse) return const SizedBox.shrink();
    final r = st.router;
    final c = _chosen;
    final busy = _busy != null;
    final (String? pill, Color pillBg, Color pillFg) = r == null
        ? (null, AppColors.surface, AppColors.textMid)
        : r.silent
            ? (tl('لا يتّصل'), AppColors.dangerSoftBg, AppColors.dangerOnSoft)
            : r.pending
                ? (tl('ينتظر الاتّصال'), AppColors.warningSoftBg, AppColors.warningOnSoft)
                : r.fresh
                    ? (tl('يعمل'), AppColors.successSoftBg, AppColors.success)
                    : (tl('متأخّر'), AppColors.warningSoftBg, AppColors.warningOnSoft);

    return Padding(
      padding: EdgeInsets.only(top: widget.gapBefore),
      child: Container(
        key: const ValueKey('mt-card'),
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        )),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(LucideIcons.zap300, size: 20, color: AppColors.brand),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Text(tl('الإنذار الفوريّ من راوترك'),
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.bodyStrong(color: AppColors.textHi)),
            ),
            if (pill != null) ...[
              const SizedBox(width: Sp.sm),
              Container(
                key: const ValueKey('mt-pill'),
                padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
                decoration: BoxDecoration(color: pillBg, borderRadius: BorderRadius.circular(R.pill)),
                child: Text(pill, style: AppType.micro(color: pillFg)),
              ),
            ],
          ]),
          const SizedBox(height: 4),
          Text(
            tl('راوترك يفحص أجهزتك كلّ 10 ثوانٍ ويخبرنا فوراً — يصلك «انقطع» خلال نصف دقيقة ولو كان التطبيق مغلقاً'),
            style: AppType.micro(color: AppColors.textMid),
          ),
          const SizedBox(height: Sp.sm),
          if (r != null) ..._installed(st, r) else ..._notInstalled(st, c),
          if (busy && _step != null) ...[
            const SizedBox(height: Sp.sm),
            const LinearProgressIndicator(minHeight: 3),
            const SizedBox(height: 4),
            Text(_stepText(_step!), key: const ValueKey('mt-step'), style: AppType.micro(color: AppColors.textMid)),
          ],
          if (!st.canEdit) ...[
            const SizedBox(height: Sp.xs),
            Text(tl('التفعيل والإيقاف للمدير أو لمن يملك «إدارة الأجهزة»'), style: AppType.micro(color: AppColors.textMid)),
          ],
        ]),
      ),
    );
  }

  List<Widget> _notInstalled(MtStatus st, MtCandidate? c) {
    if (st.candidates.isEmpty) {
      return [Text(tl('لا مايكروتك ضمن أجهزتك — أضف راوترك في قسم الأجهزة أوّلاً'), style: AppType.body(color: AppColors.textHi))];
    }
    if (c == null) {
      return [Text(tl('احفظ يوزر وباسورد المايكروتك في قسم الأجهزة أوّلاً'), style: AppType.body(color: AppColors.textHi))];
    }
    final many = st.candidates.where((x) => x.hasCreds).length > 1;
    return [
      Row(children: [
        Icon(LucideIcons.router300, size: 16, color: AppColors.textMid),
        const SizedBox(width: Sp.xs),
        Expanded(
          // اسم الراوتر لا يُقصّ (٢٠ ديسمبر — شاشة «المراقبة الدائمة» بعرض ٣٢٠ وخطٍّ مكبَّر): يلتفّ على سطرٍ ثانٍ وثالث
          child: Text(tl('على «{0}»', [c.name]),
              key: const ValueKey('mt-router'), maxLines: 3, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textHi)),
        ),
        if (many) TextButton(key: const ValueKey('mt-choose'), onPressed: _busy == null ? _choose : null, child: Text(tl('تغيير'))),
      ]),
      Text(tl('ركّبه على الراوتر الرئيسيّ المتّصل بالإنترنت — نتأكّد من ذلك قبل التركيب'),
          key: const ValueKey('mt-main-hint'), style: AppType.micro(color: AppColors.textMid)),
      if (_pre != null && _pre!.id == c.id) ...[
        const SizedBox(height: Sp.xs),
        _reachBox(ok: false, reason: _pre!.reason, raw: _pre!.raw, many: many, key: const ValueKey('mt-pre')),
      ],
      const SizedBox(height: Sp.xs),
      FilledButton.icon(
        key: const ValueKey('mt-install'),
        onPressed: st.canEdit && _busy == null ? () => _install(c) : null,
        icon: _busy == 'install'
            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onBrand))
            : const Icon(LucideIcons.zap300, size: 18),
        label: Text(tl('فعّل الإنذار الفوريّ')),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
      ),
    ];
  }

  List<Widget> _installed(MtStatus st, MtRouterState r) {
    MtCandidate? cand;
    for (final x in st.candidates) {
      if (x.id == r.routerId) cand = x;
    }
    final name = r.name ?? cand?.name ?? '#${r.routerId}';
    final ago = r.lastHbMs != null ? timeAgoAr(DateTime.fromMillisecondsSinceEpoch(r.lastHbMs!)) : null;
    final line = r.silent
        ? tl('«{0}» لا يتّصل بنا منذ {1}', [name, _since(DateTime.now().millisecondsSinceEpoch - r.silentSinceMs!)])
        : r.pending
            ? tl('«{0}» — ينتظر أوّل اتّصال من الراوتر', [name])
            : tl('«{0}» يفحص {1} · آخر اتّصال {2}', [name, _count(r.entries), ago ?? '—']);
    final stuck = r.pending || r.silent;
    final reach = _reach;
    return [
      Text(line, key: const ValueKey('mt-line'), style: AppType.body(color: r.silent ? AppColors.error : AppColors.textHi)),
      // ١٧ ديسمبر: ثُبّت ولم يتّصل (أو سكت) — السبب غالباً عند الراوتر نفسه (لا DNS، أو لا طريق له للإنترنت)؛ «افحص الربط» يقوله بالضبط
      if (stuck && reach == null) ...[
        const SizedBox(height: 2),
        Text(
          r.pending
              ? tl('الراوتر ثُبّت عليه الفحص لكنّه لم يتّصل بنا بعد — غالباً راوترٌ داخليّ لا يصل الإنترنت بنفسه، أو بلا DNS')
              : tl('قد يكون انقطع عنه الإنترنت أو الكهرباء — أو تغيّر شيءٌ في إعداده'),
          key: const ValueKey('mt-stuck-why'),
          style: AppType.micro(color: AppColors.textMid),
        ),
      ],
      if (reach != null) ...[
        const SizedBox(height: Sp.xs),
        _reachBox(
            ok: reach.ok,
            reason: reach.reason,
            raw: reach.raw,
            many: st.candidates.where((x) => x.hasCreds).length > 1,
            key: const ValueKey('mt-reach')),
      ],
      if (r.missing > 0) ...[
        const SizedBox(height: 2),
        Text(tl('{0} أُضيفت بعد التفعيل ولا يفحصها — اضغط «تحديث»', [_count(r.missing)]),
            key: const ValueKey('mt-missing'), style: AppType.micro(color: AppColors.warningOnSoft)),
      ],
      const SizedBox(height: Sp.xs),
      Wrap(spacing: Sp.sm, runSpacing: Sp.xs, children: [
        OutlinedButton.icon(
          key: const ValueKey('mt-update'),
          onPressed: st.canEdit && _busy == null && cand != null ? () => _install(cand!, precheck: stuck) : null,
          icon: const Icon(LucideIcons.refreshCw300, size: 16),
          label: Text(tl('تحديث')),
        ),
        if (stuck)
          OutlinedButton.icon(
            key: const ValueKey('mt-reach-check'),
            onPressed: st.canEdit && _busy == null && cand != null ? () => _checkReach(cand!) : null,
            icon: _busy == 'reach'
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(LucideIcons.stethoscope300, size: 16),
            label: Text(tl('افحص الربط')),
          ),
        TextButton.icon(
          key: const ValueKey('mt-off'),
          onPressed: st.canEdit && _busy == null && cand != null ? () => _off(cand!) : null,
          icon: Icon(LucideIcons.unplug300, size: 16, color: st.canEdit ? AppColors.error : AppColors.textMid),
          label: Text(tl('إيقاف'), style: TextStyle(color: st.canEdit ? AppColors.error : AppColors.textMid)),
        ),
      ]),
    ];
  }

  /// نتيجة فحص الربط: يصل ✓ أو السبب ورسالة الراوتر؛ وسببٌ يعني «لا إنترنت لهذا الراوتر» (لا DNS، لا طريق، مهلة) يضيف الحلّ الأغلب:
  /// الراوتر الرئيسيّ المتّصل بالإنترنت (ومنه تُفحص كلّ الأجهزة بعناوينها)، و«تغيير» حين يكون للحساب أكثر من مايكروتك.
  Widget _reachBox({required bool ok, String? reason, String? raw, required bool many, Key? key}) {
    final noNet = !ok && MtWatchInstaller.reachNoInternet(raw);
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xs),
      decoration: BoxDecoration(
        color: ok ? AppColors.successSoftBg : AppColors.dangerSoftBg,
        borderRadius: BorderRadius.circular(R.md),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          ok ? tl('الراوتر يصل خادمنا ✓ — اضغط «تحديث» ليُعاد التثبيت ويتّصل') : (reason ?? tl('الراوتر لم يصل خادمنا')),
          style: AppType.body(color: ok ? AppColors.success : AppColors.dangerOnSoft),
        ),
        if (noNet) ...[
          const SizedBox(height: 2),
          Text(
            many
                ? tl(
                    'إن كان راوتراً داخليّاً بلا إنترنت فاختر الراوتر الرئيسيّ المتّصل بخطّ المزوّد من «تغيير» — ومنه يُفحص كلّ جهازٍ في شبكتك بعنوانه')
                : tl(
                    'إن كان راوتراً داخليّاً بلا إنترنت فأضف الراوتر الرئيسيّ المتّصل بخطّ المزوّد في قسم الأجهزة وركّبه عليه — ومنه يُفحص كلّ جهازٍ بعنوانه'),
            key: const ValueKey('mt-main-fix'),
            style: AppType.micro(color: AppColors.textHi),
          ),
        ],
        if (!ok && (raw ?? '').isNotEmpty)
          Directionality(
            textDirection: TextDirection.ltr,
            child: Text(raw!, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
          ),
      ]),
    );
  }
}

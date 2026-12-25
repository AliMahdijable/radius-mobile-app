import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/main_traffic_api.dart';
import '../../api/network_devices_api.dart';
import '../../core/util/bidi.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../services/main_traffic_installer.dart';
import '../../services/main_traffic_live.dart';
import '../../services/mt_watch_installer.dart' show MtInstallException, MtWatchInstaller;
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'main_traffic_card.dart' show mtRateChip;
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// ورقة «السيرفر الرئيسيّ»: الجهاز (مايكروتك «الأجهزة»، المقترح أوّلاً) ⇒ منفذ خطّ المزوّد بقراءةٍ حيّة (المسار الافتراضيّ مقترح) ⇒
/// طريقة القراءة («يرسلها السيرفر كلّ دقيقة» مستحسنة / «من التطبيق وهو مفتوح») ⇒ «فعّل». يرجع true حين تمّ.
Future<bool?> showMainServerSheet(BuildContext context, MainTrafficStatus status) => showAppSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (_) => MainServerSheet(status: status),
    );

class MainServerSheet extends StatefulWidget {
  const MainServerSheet({super.key, required this.status});
  final MainTrafficStatus status;

  /// اعتمادات الجهاز (يُبدَّل بالاختبار).
  static Future<Map<String, dynamic>> Function(int id) credsOf = (id) => NetworkDevicesApi.getCredentials(id);

  @override
  State<MainServerSheet> createState() => _MainServerSheetState();
}

class _MainServerSheetState extends State<MainServerSheet> {
  late final List<MtServerCandidate> _devs;
  int? _dev;
  MtIfaceScan? _scan;
  bool _scanning = false;
  String? _scanErr;
  String? _iface;
  String _method = 'push';
  bool _busy = false;
  String? _phase;
  String? _err;
  String? _reachWhy;
  bool _done = false;
  bool _reached = true;

  /// كلّ قراءة منافذ برقمها: نتيجة قراءةٍ أقدم (جهازٌ آخر، أو إعادة) لا تُكتب فوق الأحدث
  int _scanGen = 0;

  /// تعذّرت القراءة والتطبيق خارج شبكة السيرفر ولصفحته طريق VPN ⇒ «اقرأ عبر VPN»
  bool _vpnOffer = false;

  /// المنافذ تُقرأ ولم يُعرف منفذٌ بعد ⇒ زرّ التفعيل يقول ذلك (لا زرّ مقفلٌ بلا سبب)
  bool get _waitingPorts => _scanning && _iface == null && !_busy && !_done;

  @override
  void initState() {
    super.initState();
    final s = widget.status.suggested;
    _devs = [...widget.status.candidates]..sort((a, b) {
        if (s != null && a.id == s.id) return -1;
        if (s != null && b.id == s.id) return 1;
        if (a.hasCreds != b.hasCreds) return a.hasCreds ? -1 : 1;
        return a.id.compareTo(b.id);
      });
    final cfg = widget.status.config;
    if (cfg != null) _method = cfg.method == 'app' ? 'app' : 'push';
    if (s != null && s.hasCreds) {
      _dev = s.id;
      WidgetsBinding.instance.addPostFrameCallback((_) => _readIfaces());
    }
  }

  MtServerCandidate? get _device {
    for (final d in _devs) {
      if (d.id == _dev) return d;
    }
    return null;
  }

  /// المنفذ المختار لقراءة: منفذ الإعداد الحاليّ إن كان على هذا الجهاز وما زال موجوداً، وإلّا المقترح.
  String? _pick(MtIfaceScan r, MtServerCandidate d) {
    final cfgIface = widget.status.config?.deviceId == d.id ? widget.status.config?.iface : null;
    return cfgIface != null && r.ifaces.any((i) => i.name == cfgIface) ? cfgIface : r.suggested;
  }

  Future<void> _readIfaces() async {
    final d = _device;
    if (d == null) return;
    final g = ++_scanGen;
    setState(() {
      _scanning = true;
      _scanErr = null;
      _vpnOffer = false;
      _scan = null;
      _iface = null;
    });
    try {
      final creds = await MainServerSheet.credsOf(d.id);
      final r = await MainTrafficInstaller.scan(
        ip: d.ip,
        protocol: d.protocol,
        apiPort: d.apiPort,
        creds: creds,
        // القراءة الأولى: الأسماء والمقترح ⇒ يُختار ويُفعَّل فوراً؛ المعدّلات تلحق بعد ثانيتين
        onFirst: (first) {
          if (!mounted || g != _scanGen) return;
          setState(() {
            _scan = first;
            _iface ??= _pick(first, d);
          });
        },
      );
      if (!mounted || g != _scanGen) return;
      setState(() {
        _scan = r;
        // ما اختاره الوكيل أثناء القراءة يبقى
        if (_iface == null || !r.ifaces.any((i) => i.name == _iface)) _iface = _pick(r, d);
      });
    } catch (e) {
      if (!mounted || g != _scanGen) return;
      // القراءة الأولى وصلت (القائمة معروضة والمنفذ مختار) ثمّ انقطعت الثانية: القائمة تبقى بلا معدّلات — لا خطأ يمسحها
      if (_scan != null) return;
      setState(() => _scanErr = MainTrafficInstaller.why(e));
      var offer = false;
      try {
        offer = await MainTrafficLive.vpnOffer();
      } catch (_) {}
      if (mounted && g == _scanGen && offer) setState(() => _vpnOffer = true);
    } finally {
      if (mounted && g == _scanGen) setState(() => _scanning = false);
    }
  }

  Future<void> _viaVpn() async {
    await MainTrafficLive.enterVpn();
    if (mounted) await _readIfaces();
  }

  Future<void> _go() async {
    final d = _device;
    final iface = _iface;
    if (d == null || iface == null) return;
    setState(() {
      _busy = true;
      _err = null;
      _reachWhy = null;
      _phase = 'read';
    });
    try {
      if (_method == 'app') {
        final r = await MainTrafficApi.setup(deviceId: d.id, iface: iface, method: 'app');
        if (r.result == null) throw MtInstallException(r.message ?? tl('تعذّر الآن — حاول بعد قليل'));
        if (mounted) setState(() => _done = true);
        return;
      }
      final creds = await MainServerSheet.credsOf(d.id);
      final r = await MainTrafficInstaller.install(
        deviceId: d.id,
        ip: d.ip,
        protocol: d.protocol,
        apiPort: d.apiPort,
        creds: creds,
        iface: iface,
        onStep: (p) {
          if (mounted) setState(() => _phase = p);
        },
      );
      String? why;
      if (!r.reached) {
        try {
          final c = await MtWatchInstaller.checkReach(ip: d.ip, protocol: d.protocol, apiPort: d.apiPort, creds: creds);
          why = c.ok ? null : c.reason;
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _done = true;
          _reached = r.reached;
          _reachWhy = why;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _err = e is MtInstallException ? e.message : MainTrafficInstaller.why(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _phaseText(String? p) => switch (p) {
        'plan' => tl('يجهّز الخطّة…'),
        'add' => tl('يضيف السكربت على السيرفر…'),
        'wait' => tl('ننتظر أوّل بلاغٍ من السيرفر…'),
        _ => tl('يقرأ الراوتر…'),
      };

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final canGo = !_busy && !_done && _device != null && _iface != null && MainTrafficInstaller.validName(_iface!);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.server300,
        title: tl('السيرفر الرئيسيّ'),
        subtitle: tl('المايكروتك الذي يدخل منه خطّ المزوّد'),
        onClose: () => Navigator.of(context).pop(_done),
      ),
      footer: _done
          ? SheetFooterBar(label: tl('تمّ'), icon: LucideIcons.check300, onPressed: () => Navigator.of(context).pop(true))
          : SheetFooterBar(
              label: _waitingPorts ? tl('يقرأ منافذ السيرفر…') : tl('فعّل حركة المرور'),
              icon: LucideIcons.activity300,
              busy: _busy || _waitingPorts,
              enabled: canGo,
              onPressed: canGo ? _go : null,
            ),
      body: _done ? _doneBody() : _form(),
    );
  }

  Widget _doneBody() {
    final ok = _method == 'app' || _reached;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _note(
        icon: ok ? LucideIcons.circleCheck300 : LucideIcons.triangleAlert300,
        color: ok ? AppColors.success : AppColors.warning,
        bg: ok ? AppColors.successSoftBg : AppColors.warningSoftBg,
        title: _method == 'app'
            ? tl('تمّ — الأرقام تُقرأ والتطبيق مفتوح')
            : (ok ? tl('تمّ — السيرفر يرسل قراءته كلّ دقيقة') : tl('ثُبّت على السيرفر، ولم يصلنا منه شيءٌ بعد')),
        body: _method == 'app'
            ? tl('تبقى رسمة اليوم ناقصةً ما دام التطبيق مغلقاً.')
            : (ok ? tl('الأرقام اللحظيّة تظهر بالبطاقة الآن، ورسمة اليوم تكتمل وحدها.') : (_reachWhy ?? tl('السيرفر لا يصل خادمنا بعد — جرّب «افحص الربط» من البطاقة بعد دقيقة.'))),
      ),
    ]);
  }

  Widget _form() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _sec(tl('الجهاز — من «الأجهزة»')),
      if (_devs.isEmpty)
        _note(
          icon: LucideIcons.info300,
          color: AppColors.info,
          bg: AppColors.infoSoftBg,
          title: tl('لا مايكروتك في «الأجهزة» بعد'),
          body: tl('أضِف السيرفر الرئيسيّ إلى «الأجهزة» ببيانات دخوله، ثمّ ارجع هنا.'),
        )
      else
        _list([
          for (final d in _devs)
            _option(
              key: ValueKey('mt-dev-${d.id}'),
              on: _dev == d.id,
              enabled: d.hasCreds && !_busy,
              title: d.name,
              sub: d.hasCreds ? isoJoin([if ((d.model ?? '').isNotEmpty) d.model!, if (d.ip.isNotEmpty) d.ip], ' · ') : tl('بلا بيانات دخول — أضِفها من «الأجهزة»'),
              chip: d.id == widget.status.suggested?.id ? tl('مقترح') : null,
              onTap: () {
                // المختار يُقرأ الآن أو قُرئ: النقرة لا تعيد القراءة من الصفر (كانت كلّ نقرةٍ تمسح المنافذ وتقفل زرّ التفعيل من جديد)
                if (_dev == d.id && (_scanning || _scan != null)) return;
                setState(() => _dev = d.id);
                _readIfaces();
              },
            ),
        ]),
      if (_dev != null) ...[
        _sec(tl('منفذ خطّ المزوّد — القراءة الآن')),
        // القائمة تُعرض فور وصول القراءة الأولى — المعدّلات تلحق بها
        if (_scanning && _scan == null)
          _note(icon: LucideIcons.loaderCircle300, color: AppColors.textMid, bg: AppColors.surfaceInput, title: tl('يقرأ منافذ السيرفر…'))
        else if (_scanErr != null)
          _note(
            icon: LucideIcons.triangleAlert300,
            color: AppColors.warning,
            bg: AppColors.warningSoftBg,
            title: tl('تعذّر قراءة السيرفر'),
            body: _scanErr,
            action: _vpnOffer ? tl('اقرأ عبر VPN') : tl('أعد المحاولة'),
            onAction: _vpnOffer ? _viaVpn : _readIfaces,
          )
        else if (_scan != null)
          _list([
            for (final i in _scan!.ifaces.where((i) => !i.disabled).take(12))
              _option(
                key: ValueKey('mt-if-${i.name}'),
                on: _iface == i.name,
                enabled: i.usable && !_busy,
                title: i.name,
                titleLtr: true,
                sub: !i.usable ? tl('اسمٌ برموز لا تصلح — غيّره على الراوتر') : (i.defaultRoute ? tl('فيه المسار الافتراضيّ') : (i.type ?? '')),
                chip: i.name == _scan!.suggested ? tl('مقترح') : null,
                trailing: _rates(i.rxBps, i.txBps),
                onTap: () => setState(() => _iface = i.name),
              ),
          ]),
        _sec(tl('طريقة القراءة')),
        _list([
          _option(
            key: const ValueKey('mt-method-push'),
            on: _method == 'push',
            enabled: !_busy,
            title: tl('يرسلها السيرفر كلّ دقيقة'),
            sub: tl('سكربتٌ صغير يرسل عدّادَي المنفذ فقط، ولا يغيّر إعدادات شبكتك — فتكتمل رسمة اليوم والتطبيق مغلق.'),
            chip: tl('مستحسن'),
            onTap: () => setState(() => _method = 'push'),
          ),
          _option(
            key: const ValueKey('mt-method-app'),
            on: _method == 'app',
            enabled: !_busy,
            title: tl('من التطبيق وهو مفتوح'),
            sub: tl('بلا سكربت — لكنّ رسمة اليوم تبقى ناقصةً ما دام التطبيق مغلقاً.'),
            onTap: () => setState(() => _method = 'app'),
          ),
        ]),
      ],
      if (_busy) ...[
        const SizedBox(height: Sp.md),
        _note(icon: LucideIcons.loaderCircle300, color: AppColors.textMid, bg: AppColors.surfaceInput, title: _phaseText(_phase)),
      ],
      if (_err != null) ...[
        const SizedBox(height: Sp.md),
        _note(icon: LucideIcons.triangleAlert300, color: AppColors.error, bg: AppColors.dangerSoftBg, title: tl('لم يكتمل'), body: _err),
      ],
    ]);
  }

  Widget _sec(String s) => Padding(
        padding: const EdgeInsetsDirectional.only(top: Sp.lg, bottom: Sp.sm, start: Sp.xs),
        child: Text(s, style: AppType.labelBold(color: AppColors.textMid)),
      );

  Widget _list(List<Widget> rows) => Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: AppColors.borderSoft),
            rows[i],
          ],
        ]),
      );

  // التحميل يمين (يُقرأ أوّلاً) والرفع يساره
  Widget _rates(int? rx, int? tx) => Row(mainAxisSize: MainAxisSize.min, children: [
        mtRateChip(LucideIcons.arrowDown300, rx, AppColors.textHi, small: true),
        const SizedBox(width: Sp.sm),
        mtRateChip(LucideIcons.arrowUp300, tx, AppColors.textHi, small: true),
      ]);

  Widget _option({
    required Key key,
    required bool on,
    required bool enabled,
    required String title,
    String? sub,
    String? chip,
    Widget? trailing,
    bool titleLtr = false,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      onTap: enabled ? onTap : null,
      child: Opacity(
        opacity: enabled ? 1 : 0.55,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm + 2),
          child: Row(children: [
            Icon(on ? LucideIcons.circleDot300 : LucideIcons.circle300, size: 19, color: on ? AppColors.brand : AppColors.borderStrong),
            const SizedBox(width: Sp.sm + 2),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: Sp.xs + 2, runSpacing: 2, children: [
                  Text(titleLtr ? iso(title) : title, style: AppType.bodyBold(color: AppColors.textHi), maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (chip != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 1),
                      decoration: BoxDecoration(color: AppColors.successSoftBg, borderRadius: BorderRadius.circular(R.pill)),
                      child: Text(chip, style: AppType.microBold(color: AppColors.success)),
                    ),
                ]),
                if (sub != null && sub.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(sub, style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5), maxLines: 3, overflow: TextOverflow.ellipsis),
                ],
              ]),
            ),
            if (trailing != null) ...[const SizedBox(width: Sp.sm), trailing],
          ]),
        ),
      ),
    );
  }

  Widget _note({
    required IconData icon,
    required Color color,
    required Color bg,
    required String title,
    String? body,
    String? action,
    VoidCallback? onAction,
  }) {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(R.lg)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: AppType.bodyBold(color: AppColors.textHi)),
            if (body != null) ...[
              const SizedBox(height: 2),
              Text(body, style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.55)),
            ],
            if (action != null && onAction != null)
              TextButton(
                onPressed: onAction,
                style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(44, 32), foregroundColor: AppColors.brand),
                child: Text(action, style: AppType.bodyBold(color: AppColors.brand)),
              ),
          ]),
        ),
      ]),
    );
  }
}

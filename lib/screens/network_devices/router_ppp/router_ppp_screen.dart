import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/device_caps.dart';
import '../../../api/device_changes_api.dart';
import '../../../api/mikrotik_ppp.dart';
import '../../../api/network_devices_api.dart';
import '../../../core/i18n/tl.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/error_text.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/fit_line.dart';
import '../../../models/network_device.dart';
import '../../../models/radio_edit.dart' show RadioEditException;
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../widgets/list_kit.dart' show ListSearchField;
import '../device_vitals.dart' show routerOsSeconds;
import '../radio_edit/device_changes_screen.dart';
import '../radio_edit/router_link.dart';
import '../spectrum/spectrum_widgets.dart';
import '../widgets/desk_device_kit.dart' show deskUptimeAr;

/// «جلسات PPP» (٢٦ ديسمبر — السطر ٨ من جدول تعديل الأجهزة؛ المالك: «لا كلها ب ٢٢٢»): المشتركون المتّصلون بالراوتر الآن، وقطع جلسة
/// مشتركٍ ليعيد جهازه الاتّصال (باقةٌ تغيّرت، عنوانٌ علق) — من الراوتر مباشرةً لمن راوتره خادم الـPPPoE.
///
/// راوترٌ صغير تُقرأ قائمته كلّها ويُبحث فيها بأيّ جزءٍ من الاسم؛ والكبير (أكثر من [MikrotikPpp.listMax]) يُبحث فيه بالاسم كاملاً —
/// آلاف الصفوف لا تُقرأ في كلّ فتح. كلّ قطعٍ يفتح سطر السجلّ قبل لمس الراوتر ([DeviceChangesApi.startOp]). القدرة [cap] مغلقةٌ بالخادم
/// حتى تنجح تجربتها على راوترٍ حقيقيّ — وما لم تُفتح لا يظهر مدخل الشاشة.
class RouterPppScreen extends StatefulWidget {
  const RouterPppScreen({super.key, required this.device});

  final NetworkDevice device;

  static const permission = 'devices.configure';
  static const cap = 'ppp:routeros';
  static const engine = 'routeros';

  /// ما يُعرض من نتيجة بحثٍ في قائمةٍ كاملة — ما زاد يُقال عدده ويُضيَّق البحث.
  static const shownMax = 60;

  /// ميكروتك ببيانات دخول — الـAPI يُجرَّب عند الفتح (ولو سُجّل الجهاز بـSSH).
  static bool supports(NetworkDevice d) =>
      d.brand.toLowerCase() == 'mikrotik' && d.hasCredentials && d.protocol != 'snmp' && d.protocol != 'telnet';

  /// هل يُعرض مدخلها لهذا الجهاز؟ جهازٌ يُدعم **و**قدرةٌ فتحها الخادم لهذا الحساب.
  static bool available(NetworkDevice d) => supports(d) && DeviceCaps.has(cap);

  /// صيغة العدد: 1 · 2 · 3–10 (ومثلها في كلّ مئة) · غيرها.
  static int _form(int n) => n == 1 ? 1 : (n == 2 ? 2 : (n % 100 >= 3 && n % 100 <= 10 ? 3 : 4));

  /// «على الراوتر الآن …» بالعدد وتمييزه — لكلّ صيغةٍ جملتها كاملةً: مفتاح الترجمة المطبَّع (بلا تشكيل) لا يفرّق «جلسة» المفرد عن
  /// تمييز الأحد عشر، فكلمةٌ وحدها كانت تُترجَم بالمفرد.
  static String totalText(int n) => switch (_form(n)) {
        1 => tl('على الراوتر الآن جلسة واحدة.'),
        2 => tl('على الراوتر الآن جلستان.'),
        3 => tl('على الراوتر الآن {0} جلسات.', ['$n']),
        _ => tl('على الراوتر الآن {0} جلسة.', ['$n']),
      };

  /// ما بقي خارج العرض من نتيجة البحث.
  static String moreText(int n) => switch (_form(n)) {
        1 => tl('خارج العرض جلسة واحدة — ضيّق البحث لتراها.'),
        2 => tl('خارج العرض جلستان — ضيّق البحث لتراهما.'),
        3 => tl('خارج العرض {0} جلسات — ضيّق البحث لتراها.', ['$n']),
        _ => tl('خارج العرض {0} جلسة — ضيّق البحث لتراها.', ['$n']),
      };

  @visibleForTesting
  static Future<RouterPppLink> Function(NetworkDevice d) opener = _open;

  @visibleForTesting
  static void resetForTest() => opener = _open;

  static Future<RouterPppLink> _open(NetworkDevice d) async {
    final creds = await NetworkDevicesApi.getCredentials(d.id);
    return MikrotikPpp.open(ip: d.ip, protocol: d.protocol, apiPort: d.apiPort, creds: creds);
  }

  @override
  State<RouterPppScreen> createState() => _RouterPppScreenState();
}

class _RouterPppScreenState extends State<RouterPppScreen> {
  final _search = TextEditingController();
  late final _router = RouterLink<RouterPppLink>(open: () => RouterPppScreen.opener(widget.device), close: (s) => s.close(), alive: () => mounted);
  RosPppList? _list;

  /// نتيجة بحثٍ بالاسم كاملاً في راوترٍ كبير (واسمه)؛ null = لم يُبحث بعد.
  List<RosPppSession>? _found;
  String _foundFor = '';
  String? _loadError;
  String? _error;
  ({String text, AppTone tone})? _result;
  bool _loading = true;
  bool _searching = false;

  /// معرّف الجلسة الجاري قطعها.
  String? _busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _router.drop();
    super.dispose();
  }

  static String _text(Object e, String fallback) => e is RadioEditException
      ? e.message
      : e is DeviceChangeRefused
          ? e.message
          : humanError(e, fallback: fallback);

  void _drop() => _router.drop();

  /// الطريق إلى الراوتر — يُفتح من جديد إن أُسقط، وطلبان معاً يفتحان طريقاً واحداً ([RouterLink]).
  Future<RouterPppLink> _link() => _router.get();

  Future<void> _load({bool reopen = false}) async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      if (reopen) _drop();
      final s = await _link();
      final l = await s.list();
      // راوترٌ كبير وبحثٌ قائم: يُعاد البحث نفسه ليُعرض حاله الآن
      List<RosPppSession>? found;
      if (!l.complete && _foundFor.isNotEmpty) found = await s.find(_foundFor);
      if (!mounted) return;
      setState(() {
        _list = l;
        _found = l.complete ? null : found;
        if (l.complete) _foundFor = '';
        _loading = false;
      });
    } catch (e) {
      _drop();
      if (!mounted) return;
      setState(() {
        _loadError = _text(e, tl('تعذّرت قراءة الراوتر'));
        _loading = false;
      });
    }
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));

  bool _allowed() {
    if (Perms.has(RouterPppScreen.permission)) return true;
    _snack(tl('تعديل إعدادات الأجهزة يحتاج صلاحيّة «تعديل الأجهزة»'));
    return false;
  }

  /// بحثٌ بالاسم كاملاً في راوترٍ كبير.
  Future<void> _find() async {
    final name = _search.text.trim();
    if (name.isEmpty || _searching || _busy != null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _error = null;
      _result = null;
    });
    try {
      final s = await _link();
      final rows = await s.find(name);
      if (!mounted) return;
      setState(() {
        _found = rows;
        _foundFor = name;
        _searching = false;
      });
    } catch (e) {
      final lost = e is RadioEditException && e.code == 'net';
      if (lost) _drop();
      if (!mounted) return;
      setState(() {
        _searching = false;
        _error = _text(e, tl('تعذّر البحث في جلسات الراوتر'));
      });
    }
  }

  Future<void> _disconnect(RosPppSession x) async {
    if (_busy != null || !_allowed()) return;
    final ok = await showConfirmSheet(
      context,
      title: tl('قطع الجلسة'),
      subtitle: widget.device.name,
      message: tl('تُقطع جلسة {0} الآن — جهاز المشترك يعيد الاتّصال وحده خلال ثوانٍ.', [iso(x.name)]),
      confirmLabel: tl('اقطع'),
      icon: LucideIcons.unplug300,
      tone: AppTone.warning,
    );
    if (ok != true || !mounted || _busy != null) return;
    setState(() {
      _busy = x.id;
      _error = null;
      _result = null;
    });
    int? journal;
    var reopen = false;
    try {
      final s = await _link();
      journal = await DeviceChangesApi.startOp(
        widget.device.id,
        kind: 'ppp',
        engine: RouterPppScreen.engine,
        iface: x.name,
        lines: [(what: 'ppp_disconnect', from: x.name, to: '')],
      );
      await s.disconnect(x);
      unawaited(DeviceChangesApi.finish(journal, DeviceChangesApi.done));
      if (mounted) setState(() => _result = (text: tl('قُطعت جلسة {0} — جهازه يعيد الاتّصال الآن.', [iso(x.name)]), tone: AppTone.success));
    } catch (e) {
      final code = e is RadioEditException ? e.code : null;
      final lost = code == 'net';
      reopen = lost;
      if (journal != null) unawaited(DeviceChangesApi.finish(journal, lost ? DeviceChangesApi.lost : DeviceChangesApi.failed, note: _text(e, '$e')));
      if (mounted) {
        setState(() {
          // جلسةٌ انتهت وحدها قبل القطع: ليست عطلاً — تُقال كما هي
          if (code == 'gone') {
            _result = (text: _text(e, ''), tone: AppTone.warning);
          } else {
            _error = _text(e, tl('تعذّر قطع الجلسة'));
          }
        });
      }
    }
    if (!mounted) return;
    setState(() => _busy = null);
    await _load(reopen: reopen);
  }

  // ─────────────────────────── العرض ───────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: FitTitle(tl('جلسات PPP')),
        backgroundColor: AppColors.appBar,
        foregroundColor: AppColors.textHi,
        actions: [
          IconButton(
            key: const ValueKey('ppp-history'),
            tooltip: tl('سجلّ التعديلات'),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DeviceChangesScreen(device: widget.device))),
            icon: const Icon(LucideIcons.history300, size: 20),
          ),
        ],
      ),
      body: _body(),
    );
  }

  /// ما يُعرض الآن من الجلسات، وكم بقي خارج العرض.
  ({List<RosPppSession> rows, int more}) _shown(RosPppList l) {
    if (!l.complete) return (rows: _found ?? const [], more: 0);
    final q = _search.text.trim().toLowerCase();
    final all = q.isEmpty
        ? l.sessions
        : [
            for (final s in l.sessions)
              if (s.name.toLowerCase().contains(q) || s.address.contains(q) || s.callerId.toLowerCase().contains(q)) s,
          ];
    final rows = all.length > RouterPppScreen.shownMax ? all.sublist(0, RouterPppScreen.shownMax) : all;
    return (rows: rows, more: all.length - rows.length);
  }

  Widget _body() {
    final l = _list;
    if (_loadError != null && l == null) {
      return SpectrumEmpty(
        icon: LucideIcons.users300,
        title: widget.device.name,
        detail: _loadError!,
        action: OutlinedButton.icon(
          key: const ValueKey('ppp-retry'),
          onPressed: () => _load(reopen: true),
          icon: const Icon(LucideIcons.refreshCw300, size: 18),
          label: Text(tl('أعد المحاولة')),
        ),
      );
    }
    if (l == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.brand)),
          const SizedBox(height: Sp.md),
          Text(tl('يقرأ جلسات الراوتر…'), key: const ValueKey('ppp-loading'), style: AppType.body(color: AppColors.textMid)),
        ]),
      );
    }
    final shown = _shown(l);
    return LayoutBuilder(builder: (context, box) {
      final side = math.max(Sp.md, (box.maxWidth - kSpectrumMaxWidth) / 2);
      return ListView(
        padding: EdgeInsets.fromLTRB(side, Sp.md, side, Inset.route(context)),
        children: [
          if (_result != null) ...[_note(_result!.text, _result!.tone, key: const ValueKey('ppp-result')), const SizedBox(height: Sp.md)],
          if (_error != null) ...[_note(_error!, AppTone.danger, key: const ValueKey('ppp-error')), const SizedBox(height: Sp.md)],
          if (_loadError != null) ...[
            _note(tl('تعذّر تحديث الجلسات — المعروض آخر ما قُرئ. {0}', [_loadError!]), AppTone.warning, key: const ValueKey('ppp-stale')),
            const SizedBox(height: Sp.md),
          ],
          SpectrumCard(
            key: const ValueKey('ppp-card'),
            title: tl('الجلسات القائمة'),
            trailing: IconButton(
              key: const ValueKey('ppp-refresh'),
              tooltip: tl('تحديث'),
              visualDensity: VisualDensity.compact,
              onPressed: _loading || _busy != null || _searching ? null : _load,
              icon: const Icon(LucideIcons.refreshCw300, size: 18),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Text(
                l.total == 0 ? tl('لا جلسة PPP قائمة على هذا الراوتر الآن.') : RouterPppScreen.totalText(l.total),
                key: const ValueKey('ppp-total'),
                style: AppType.body(color: AppColors.textMid),
              ),
              if (l.total > 0) ...[
                const SizedBox(height: Sp.sm),
                _searchBox(l),
                if (!l.complete) ...[
                  const SizedBox(height: Sp.x6),
                  Text(tl('الجلسات كثيرة فلا تُقرأ كلّها: اكتب اسم المشترك كاملاً كما هو على الراوتر ثمّ ابحث.'),
                      key: const ValueKey('ppp-big'), style: AppType.micro(color: AppColors.textMid)),
                ],
                const SizedBox(height: Sp.md),
                if (shown.rows.isEmpty && (l.complete || _found != null))
                  Text(
                    l.complete ? tl('لا جلسة تطابق البحث.') : tl('لا جلسة قائمة باسم {0} — اكتبه كاملاً كما هو على الراوتر.', [iso(_foundFor)]),
                    key: const ValueKey('ppp-none'),
                    style: AppType.body(color: AppColors.textMid),
                  ),
                for (final s in shown.rows) _row(s),
                if (shown.more > 0)
                  Text(RouterPppScreen.moreText(shown.more), key: const ValueKey('ppp-more'), style: AppType.micro(color: AppColors.textMid)),
              ],
            ]),
          ),
        ],
      );
    });
  }

  Widget _searchBox(RosPppList l) => Row(children: [
        Expanded(
          child: ListSearchField(
            key: const ValueKey('ppp-search'),
            controller: _search,
            hint: tl('اسم المشترك'),
            onChanged: l.complete ? (_) => setState(() {}) : null,
            onSubmitted: l.complete ? null : (_) => _find(),
          ),
        ),
        if (!l.complete) ...[
          const SizedBox(width: Sp.sm),
          FilledButton(
            key: const ValueKey('ppp-find'),
            style: FilledButton.styleFrom(minimumSize: const Size(64, H.search)),
            onPressed: _searching || _busy != null ? null : _find,
            child: _searching
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.onBrand))
                : Text(tl('ابحث')),
          ),
        ],
      ]);

  Widget _note(String text, AppTone tone, {Key? key}) => Container(
        key: key,
        width: double.infinity,
        padding: const EdgeInsets.all(Sp.sm),
        decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.sm), border: Border.all(color: tone.softBorder)),
        child: Text(text, style: AppType.body(color: tone.onSoft)),
      );

  Widget _chip(String text, AppTone tone) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
        decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.pill), border: Border.all(color: tone.softBorder)),
        child: Text(text, maxLines: 1, softWrap: false, style: AppType.micro(color: tone.onSoft)),
      );

  Widget _ltr(String text) => Text(text, textDirection: TextDirection.ltr, maxLines: 1, softWrap: false, style: AppType.micro(color: AppColors.textMid));

  Widget _row(RosPppSession s) {
    final idle = _busy == null && !_loading && !_searching;
    final working = _busy == s.id;
    final secs = routerOsSeconds(s.uptime);
    return Padding(
      key: ValueKey('ppp-${s.id}'),
      padding: const EdgeInsets.only(bottom: Sp.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Icon(LucideIcons.user300, size: 18, color: AppColors.brand),
          const SizedBox(width: Sp.sm),
          Expanded(
            // اسم المشترك يصغر ليبقى كاملاً في سطره ولا يُقصّ
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(s.name, textDirection: TextDirection.ltr, maxLines: 1, style: AppType.bodyBold()),
            ),
          ),
          if (working) ...[
            const SizedBox(width: Sp.sm),
            SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brand)),
          ],
        ]),
        const SizedBox(height: Sp.x6),
        Wrap(spacing: Sp.sm, runSpacing: Sp.x6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (s.service.isNotEmpty) _chip(s.service.toUpperCase(), AppTone.info),
          if (secs != null) Text(tl('متّصل منذ {0}', [deskUptimeAr(Duration(seconds: secs))]), maxLines: 1, softWrap: false, style: AppType.micro(color: AppColors.textMid)),
          if (s.address.isNotEmpty) _ltr(s.address),
          if (s.callerId.isNotEmpty) _ltr(s.callerId),
        ]),
        const SizedBox(height: Sp.x6),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            key: ValueKey('ppp-cut-${s.id}'),
            onPressed: idle ? () => _disconnect(s) : null,
            icon: const Icon(LucideIcons.unplug300, size: 16),
            label: Text(tl('اقطع الجلسة')),
          ),
        ),
      ]),
    );
  }
}

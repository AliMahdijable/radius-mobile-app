import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/device_identity.dart';
import '../../api/network_devices_api.dart';
import '../../core/net/device_net.dart';
import '../../models/network_device.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/list_kit.dart';
import '../desktop/desk_widgets.dart';
import 'bulk_scan_screen.dart' show arDevices;
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «تحديث الأسماء من الأجهزة» (١٣ ديسمبر ٢٠٢٦ — المالك: «اي سوي زر يحدّث أسماء الأجهزة القديمة»، بعد «اكتشاف أجهزة الشبكة»
/// و«إضافة جهاز»).
///
/// أغلب أجهزة الوكلاء أُضيفت بـ«اكتشاف الأجهزة» القديم فاسمها «جهاز 12» (البادئة + الرقم الأخير من العنوان). الشاشة تقرأ اسم كلّ
/// جهازٍ من الجهاز نفسه ببياناته المحفوظة (كلوحته: مايكروتك identity، يوبيكويتي hostname، SNMP sysName — [DeviceIdentityProbe]) ثمّ
/// تعرض «الآن» و«من الجهاز» للمراجعة:
/// - **محدَّدٌ افتراضاً** ما اسمه من البرنامج ([isGeneratedName]) والجهاز يحمل اسماً كتبه صاحبه.
/// - ما سمّاه الوكيل بيده، واسم المصنع («MikroTik 12») — يظهر ولا يُحدَّد إلّا بيده.
/// - لا يُسأل المفصول، ولا يُكتب شيءٌ قبل «حدّث»؛ والحفظ الاسم وحده (صفّ الجهاز كاملاً بلا بيانات الدخول — الخادم يُبقيها).
class DeviceNamesScreen extends StatefulWidget {
  const DeviceNamesScreen({super.key, required this.devices});

  /// أجهزة الشركة المفتوحة (بـ«كل الشركات»: المفتوحة وحدها — الكتابة لها).
  final List<NetworkDevice> devices;

  /// بديل الحفظ في الاختبار.
  @visibleForTesting
  static Future<NetworkDevice> Function(int id, Map<String, dynamic> body)? debugUpdate;

  /// اسمٌ وضعه البرنامج لا صاحبه: فارغ، أو «بادئة + الرقم الأخير من العنوان» («جهاز 12» · «Mikrotik 12» — تسمية «اكتشاف الأجهزة»)،
  /// أو اسم المصنع («MikroTik»، الطراز نفسه).
  static bool isGeneratedName(String name, String ip, {String? model}) {
    final n = name.trim();
    if (n.isEmpty) return true;
    final m = RegExp(r'^(.{1,24}?)\s+(\d{1,3})$').firstMatch(n);
    if (m != null && m.group(2) == DeviceNames.lastOctet(ip.trim())) return true;
    return DeviceNames.isFactoryDefault(n, model: model);
  }

  @override
  State<DeviceNamesScreen> createState() => _DeviceNamesScreenState();
}

/// حال جهازٍ في الشاشة.
enum _St { queued, reading, proposed, same, offline, refused, noCreds, unread }

class _Row {
  _Row(this.d);
  NetworkDevice d;
  _St st = _St.queued;
  DeviceIdentity? id;

  /// الاسم المقترح من الجهاز (اسمه، أو اسم المصنع + رقمه الأخير).
  String? proposed;
  bool selected = false;
  bool saved = false;
  bool get canPick => st == _St.proposed && !saved;
}

class _DeviceNamesScreenState extends State<DeviceNamesScreen> {
  late final List<_Row> _rows = [for (final d in widget.devices) _Row(d)];
  bool _disposed = false;
  int _done = 0;
  bool _saving = false;
  int _savedCount = 0;
  int _saveTotal = 0;
  bool _changed = false;
  String _filter = 'all'; // all · proposed · unread

  @override
  void initState() {
    super.initState();
    _readAll();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  // ── القراءة ──

  /// سقف القراءة المتزامنة لكلّ طريق: SSH يُتعب معالج airOS (٢)، والـAPI أخفّ (٤)، وSNMP رسالة (٦)؛ عبر ممرّ «وضع VPN» النصف.
  int _capOf(String kind, bool piped) {
    final c = switch (kind) { 'ssh' => 2, 'api' => 4, _ => 6 };
    return piped ? math.max(1, c ~/ 2) : c;
  }

  String _kindOf(NetworkDevice d) {
    if (d.protocol == 'snmp') return 'snmp';
    if (d.brand == 'ubnt' || d.brand == 'cisco') return 'ssh';
    if (d.brand == 'mikrotik') return 'api';
    return 'snmp';
  }

  Future<void> _readAll() async {
    final groups = <String, List<_Row>>{};
    for (final r in _rows) {
      if (r.d.lastStatus == 'offline') {
        r.st = _St.offline;
        _done++;
        continue;
      }
      groups.putIfAbsent(_kindOf(r.d), () => []).add(r);
    }
    if (mounted) setState(() {});
    await Future.wait(groups.entries.map((e) async {
      final queue = [...e.value];
      final piped = queue.isNotEmpty && DeviceNet.viaPipe(queue.first.d.ip);
      Future<void> worker() async {
        while (queue.isNotEmpty && !_disposed) {
          final r = queue.removeAt(0);
          if (mounted) setState(() => r.st = _St.reading);
          await _readOne(r);
          _done++;
          if (mounted) setState(() {});
        }
      }

      await Future.wait([for (var i = 0; i < math.min(_capOf(e.key, piped), queue.length); i++) worker()]);
    }));
  }

  /// الجهاز ببياناته المحفوظة — كما تدخل لوحته.
  LoginTarget? _targetOf(NetworkDevice d, Map<String, dynamic> c) {
    final p = d.protocol;
    if (p == 'snmp') {
      final community = (c['community'] ?? c['pass'] ?? '').toString().trim();
      return LoginTarget(
          ip: d.ip, brand: d.brand, protocol: 'snmp', port: d.apiPort ?? 161, community: community.isEmpty ? 'public' : community);
    }
    final user = (c['user'] ?? '').toString().trim();
    if (user.isEmpty) return null;
    final pass = (c['pass'] ?? '').toString();
    switch (d.brand) {
      case 'mikrotik':
        final proto = p == 'ssh' ? 'ssh' : 'api';
        return LoginTarget(
            ip: d.ip,
            brand: 'mikrotik',
            protocol: proto,
            port: d.apiPort ?? NetworkDeviceLabels.portForBrandProtocol('mikrotik', proto),
            user: user,
            pass: pass);
      case 'ubnt':
        // جهازٌ سُجّل ببروتوكول ssh قد يحمل منفذه في `port` لا `api_port` (كما يقرؤه كاشف الطُرُز).
        return LoginTarget(
            ip: d.ip, brand: 'ubnt', protocol: 'ssh', port: d.apiPort ?? (p == 'ssh' ? d.port : 22), user: user, pass: pass);
    }
    return null;
  }

  Future<void> _readOne(_Row r) async {
    final d = r.d;
    Map<String, dynamic> creds = const {};
    if (d.hasCredentials) {
      try {
        creds = await NetworkDevicesApi.getCredentials(d.id);
      } catch (_) {/* بلا بيانات */}
    }
    DeviceIdentity? id;
    var refused = false;
    final t = _targetOf(d, creds);
    if (t != null) {
      try {
        id = await DeviceIdentityProbe.byLogin(t);
      } on DeviceAuthException {
        refused = true;
      } catch (_) {}
    }
    // لم يُعطِ اسماً بالدخول (أو لا دخول له) ⇒ ما يقوله بلا دخول.
    if (id?.reported == null && !_disposed) {
      try {
        final q = await DeviceIdentityProbe.quick(d.ip,
            brandGuess: d.brand, community: (creds['community'] ?? 'public').toString());
        id = id == null ? q : id.merge(q);
      } catch (_) {}
    }
    if (_disposed) return;
    r.id = id;
    final reported = id?.reported;
    final proposal = id?.name ?? (reported == null ? null : '$reported ${DeviceNames.lastOctet(d.ip)}');
    if (proposal == null) {
      r.st = refused ? _St.refused : (t == null && !d.hasCredentials ? _St.noCreds : _St.unread);
    } else if (proposal.trim() == d.name.trim()) {
      r.st = _St.same;
    } else {
      r.st = _St.proposed;
      r.proposed = proposal;
      // محدَّدٌ افتراضاً: اسمٌ من البرنامج والجهاز يحمل اسماً كتبه صاحبه — لا اسم المصنع، ولا ما سمّاه الوكيل بيده.
      r.selected = id?.name != null && DeviceNamesScreen.isGeneratedName(d.name, d.ip, model: d.model);
    }
  }

  // ── الحفظ ──

  Future<void> _save() async {
    final picks = [for (final r in _rows) if (r.selected && r.canPick) r];
    if (picks.isEmpty || _saving) return;
    setState(() {
      _saving = true;
      _savedCount = 0;
      _saveTotal = picks.length;
    });
    HapticFeedback.mediumImpact();
    final update = DeviceNamesScreen.debugUpdate ?? NetworkDevicesApi.update;
    var failed = 0;
    final queue = [...picks];
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final r = queue.removeAt(0);
        final d = r.d;
        try {
          // ⚠️ صفٌّ كامل لا حقلٌ واحد (PUT استبدالٌ يشترط الاسم والنوع والصانع والعنوان)، وبلا مفتاح البيانات: الخادم يُبقيها
          // حين يغيب، ويمحوها إن أُرسل فارغاً — كما يكتب كاشف الطُرُز.
          final saved = await update(d.id, {
            'name': r.proposed!,
            'type': d.type,
            'brand': d.brand,
            'ip': d.ip,
            'port': d.port,
            'api_port': d.apiPort,
            'protocol': d.protocol,
            'mac': d.mac,
            'location': d.location,
            'notes': d.notes,
            'region_id': d.regionId,
            'model': d.model,
          });
          r.d = saved;
          r.saved = true;
          r.selected = false;
          _changed = true;
        } catch (_) {
          failed++;
        }
        if (mounted) setState(() => _savedCount++);
      }
    }

    await Future.wait([for (var i = 0; i < math.min(3, queue.length); i++) worker()]);
    if (!mounted) return;
    setState(() => _saving = false);
    final ok = picks.length - failed;
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(failed == 0
            ? tl('حُدّث اسم {0}', [arDevices(ok)])
            : tl('حُدّث اسم {0} — وتعذّر حفظ {1}', [arDevices(ok), arDevices(failed)])),
        backgroundColor: failed == 0 ? AppColors.success : AppColors.warning,
        behavior: SnackBarBehavior.floating,
      ));
    if (failed == 0) Navigator.pop(context, true);
  }

  // ── الواجهة ──

  bool get _reading => _done < _rows.length;
  int get _proposedCount => _rows.where((r) => r.canPick).length;
  int get _unreadCount => _rows.where((r) => const {_St.offline, _St.refused, _St.noCreds, _St.unread}.contains(r.st)).length;
  int get _selectedCount => _rows.where((r) => r.selected && r.canPick).length;

  List<_Row> get _visible => switch (_filter) {
        'proposed' => [for (final r in _rows) if (r.canPick || r.saved) r],
        'unread' => [for (final r in _rows) if (const {_St.offline, _St.refused, _St.noCreds, _St.unread}.contains(r.st)) r],
        _ => _rows,
      };

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _saving) return;
        Navigator.pop(context, _changed);
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: deskPageBar(
          context,
          mobile: AppBar(
            title: Text(tl('تحديث الأسماء')),
            backgroundColor: AppColors.appBar,
            foregroundColor: AppColors.textHi,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(LucideIcons.arrowRight300, size: 20),
              onPressed: _saving ? null : () => Navigator.pop(context, _changed),
            ),
          ),
        ),
        body: Column(children: [
          _header(),
          _chips(),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(Sp.xl),
                      child: Text(
                          _reading ? tl('يقرأ الأسماء…') : tl('لا شيء هنا'),
                          style: AppType.subtitle(),
                          textAlign: TextAlign.center),
                    ),
                  )
                : ListView.separated(
                    key: const ValueKey('device-names-list'),
                    padding: EdgeInsets.fromLTRB(Sp.md, Sp.sm, Sp.md, Inset.route(context)),
                    itemCount: visible.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, i) => _tile(visible[i]),
                  ),
          ),
        ]),
        bottomNavigationBar: _bottomBar(),
      ),
    );
  }

  Widget _header() {
    final total = _rows.length;
    return Container(
      color: AppColors.surface,
      padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, Sp.sm),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          tl('يُقرأ اسم كلّ جهازٍ من الجهاز نفسه ببياناته المحفوظة. المحدَّد: الأسماء التي وضعها البرنامج (مثل «جهاز 12»)؛ والأسماء التي كتبتها لا تتغيّر إلّا إن حدّدتها.'),
          style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5),
        ),
        const SizedBox(height: Sp.sm),
        Row(children: [
          Expanded(
            child: Text(
              _reading ? tl('يقرأ {0} من {1}…', [_done, total]) : tl('قُرئت {0}', [arDevices(total)]),
              key: const ValueKey('device-names-progress'),
              style: AppType.pillBold(color: AppColors.brand),
            ),
          ),
        ]),
        const SizedBox(height: Sp.xs),
        ClipRRect(
          borderRadius: BorderRadius.circular(R.pill),
          child: LinearProgressIndicator(
            value: total == 0 ? 1 : _done / total,
            minHeight: 4,
            backgroundColor: AppColors.surfaceInput,
            valueColor: AlwaysStoppedAnimation(AppColors.brand),
          ),
        ),
      ]),
    );
  }

  Widget _chips() {
    Widget chip(String key, String label, int n) => Padding(
          padding: const EdgeInsetsDirectional.only(end: Sp.x6),
          child: ListFilterChip(
            key: ValueKey('device-names-filter-$key'),
            label: label,
            count: n,
            active: _filter == key,
            onTap: () => setState(() => _filter = key),
          ),
        );
    return SizedBox(
      height: H.chip + 8,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(Sp.md, 4, Sp.md, 4),
        children: [
          chip('all', tl('الكل'), _rows.length),
          chip('proposed', tl('مقترحة'), _proposedCount),
          chip('unread', tl('لم تُقرأ'), _unreadCount),
        ],
      ),
    );
  }

  Widget _tile(_Row r) {
    final d = r.d;
    final muted = AppType.muted(color: AppColors.textMid);
    final factory = r.id?.name == null && r.proposed != null;
    final (String text, Color color) = switch (r.st) {
      _St.queued => (tl('بالانتظار'), AppColors.textLow),
      _St.reading => (tl('يقرأ…'), AppColors.textLow),
      _St.proposed => r.saved
          ? (tl('حُدّث'), AppColors.success)
          : (factory
              ? (tl('من الجهاز: {0} (اسم المصنع)', [r.proposed!]), AppColors.textBody)
              : (tl('من الجهاز: {0}', [r.proposed!]), AppColors.brand)),
      _St.same => (tl('اسمه في الجهاز هو نفسه'), AppColors.success),
      _St.offline => (tl('مفصول — لم يُسأل'), AppColors.textLow),
      _St.refused => (tl('بيانات الدخول المحفوظة مرفوضة'), AppColors.warning),
      _St.noCreds => (tl('بلا بيانات دخول، ولم يُرسل اسمه بلا دخول'), AppColors.textLow),
      _St.unread => (tl('لم يُقرأ اسمه'), AppColors.textLow),
    };
    final picked = r.selected && r.canPick;
    return Material(
      key: ValueKey('device-names-row-${d.id}'),
      color: picked ? AppColors.brandSoftBg : AppColors.surface,
      borderRadius: BorderRadius.circular(R.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.sm),
        onTap: r.canPick && !_saving ? () => setState(() => r.selected = !r.selected) : null,
        child: Container(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 8, Sp.md, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(color: picked ? AppColors.brand : AppColors.controlBorder, width: picked ? 1.5 : 1),
          ),
          child: Row(children: [
            SizedBox(
              width: 44,
              child: r.canPick
                  ? Checkbox(
                      value: r.selected,
                      activeColor: AppColors.brand,
                      visualDensity: VisualDensity.compact,
                      onChanged: _saving ? null : (v) => setState(() => r.selected = v ?? false),
                    )
                  : Icon(
                      r.saved || r.st == _St.same ? LucideIcons.circleCheck300 : LucideIcons.minus300,
                      size: 18,
                      color: r.saved || r.st == _St.same ? AppColors.success : AppColors.textLow),
            ),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(d.name, style: AppType.cardTitleBold(), maxLines: 3, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(text,
                    key: ValueKey('device-names-state-${d.id}'),
                    style: AppType.body(color: color).copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Wrap(spacing: 10, runSpacing: 2, children: [
                  Text(d.ip, textDirection: TextDirection.ltr, style: muted),
                  Text(NetworkDeviceLabels.brandLabel(d.brand), style: muted),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _bottomBar() {
    final picks = _rows.where((r) => r.canPick).toList();
    final allPicked = picks.isNotEmpty && picks.every((r) => r.selected);
    return Material(
      elevation: 8,
      color: AppColors.surface,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Sp.md, 10, Sp.md, 10),
          child: Row(children: [
            if (picks.isNotEmpty)
              TextButton.icon(
                key: const ValueKey('device-names-select-all'),
                onPressed: _saving
                    ? null
                    : () => setState(() {
                          for (final r in picks) {
                            r.selected = !allPicked;
                          }
                        }),
                icon: Icon(allPicked ? LucideIcons.square300 : LucideIcons.checkSquare300, size: 16, color: AppColors.brand),
                label: Text(allPicked ? tl('إلغاء') : tl('تحديد الكل'), style: AppType.body(color: AppColors.brand)),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(tl('محدَّد: {0}', [_selectedCount]),
                  style: AppType.rowLabelBold(), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            FilledButton.icon(
              key: const ValueKey('device-names-save'),
              onPressed: _saving || _selectedCount == 0 ? null : _save,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.brand,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
              icon: _saving
                  ? const SizedBox(
                      width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onBrand))
                  : const Icon(LucideIcons.check300, size: 14),
              label: Text(
                  _saving ? tl('يحفظ {0}/{1}…', [_savedCount, _saveTotal]) : tl('حدّث {0}', [_selectedCount]),
                  style: const TextStyle(fontSize: 13, height: 1.45)),
            ),
          ]),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../services/device_alerts_service.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/alerts_pager.dart';
import '../desktop/desk_widgets.dart';
import '../../core/platform/desktop_layout.dart';
import 'widgets/desk_device_kit.dart';
import '../../core/widgets/fit_line.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// شاشة تنبيهات الأجهزة — تاريخ الـalerts + تحديد كمقروء + حذف.
///
/// **مصدر البيانات**: [DeviceAlertsService] (client-side فقط، لا سيرفر).
/// عند فتح الشاشة نُميّز كل الـalerts كمقروءة.
class DeviceAlertsScreen extends StatefulWidget {
  const DeviceAlertsScreen({super.key});

  @override
  State<DeviceAlertsScreen> createState() => _DeviceAlertsScreenState();
}

class _DeviceAlertsScreenState extends State<DeviceAlertsScreen> {
  /// عشرةٌ أوّلاً و«تحميل المزيد» يكشف عشرةً أخرى (٩ نوفمبر — المالك: «تنبيهات المشتركين والأجهزة — خلّي بيها ١٠ قراءات وتحميل
  /// المزيد»)؛ الهاتف يحفظ آخر ١٠٠ وحدها.
  final _reveal = AlertsReveal();

  @override
  void initState() {
    super.initState();
    // نميّز الكل كمقروء عند فتح الشاشة
    WidgetsBinding.instance.addPostFrameCallback((_) {
      DeviceAlertsService.instance.markAllRead();
    });
  }

  @override
  Widget build(BuildContext context) {
    final alerts = DeviceAlertsService.instance.all;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          title: FitTitle(tl('تنبيهات الأجهزة')),
          backgroundColor: AppColors.appBar,
          foregroundColor: AppColors.textHi,
          actions: [
            if (alerts.isNotEmpty)
              IconButton(
                onPressed: _confirmClear,
                icon: Icon(LucideIcons.trash2300, color: AppColors.error),
                tooltip: tl('حذف الكلّ'),
              ),
          ],
        ),
      ),
      body: alerts.isEmpty ? _empty() : (DesktopScope.of(context) ? _deskList(alerts) : _list(alerts)),
    );
  }

  Widget _empty() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: AppColors.brandSoftBg,
              shape: BoxShape.circle,
            ),
            child: Icon(LucideIcons.bellOff300, size: 32, color: AppColors.brand),
          ),
          const SizedBox(height: Sp.md),
          Text(tl('لا توجد تنبيهات'),
              style: AppType.buttonBold()),
          const SizedBox(height: 4),
          Text(tl('التنبيهات تظهر هنا لو جهاز فصل أو عاد للاتصال'),
              style: AppType.body(color: AppColors.textMid),
              textAlign: TextAlign.center),
        ],
      ),
    );
  }

  Widget _more() => AlertsMoreButton(key: const ValueKey('da-more'), onTap: () => setState(_reveal.more));

  Widget _list(List<DeviceAlert> alerts) {
    final shown = _reveal.take(alerts);
    final more = _reveal.hasMore(alerts);
    return ListView.separated(
      padding: const EdgeInsets.all(Sp.md),
      itemCount: shown.length + (more ? 1 : 0),
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, i) => i == shown.length ? _more() : _alertRow(shown[i]),
    );
  }

  /// الحاسبة: جدولٌ بأعمدة (الجهاز · الحالة · العنوان · الوقت) وحذفٌ بزرّ — السحب للحذف لا يُعرف بالفأرة.
  Widget _deskList(List<DeviceAlert> alerts) {
    return ListView(padding: const EdgeInsets.all(Sp.lg), children: [
      DeskTable(
        columns: [(tl('الجهاز'), 4), (tl('الحالة'), 3), (tl('العنوان'), 3), (tl('الوقت'), 2), ('', 1)],
        rows: [
          for (final a in _reveal.take(alerts))
            () {
              final off = a.kind == DeviceAlertKind.offline;
              return <Widget>[
                DeskNameCell(name: a.deviceName, sub: '', tone: off ? AppTone.danger : AppTone.success),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DeskPill(off ? tl('فصل عن الشبكة') : tl('عاد للاتصال'), off ? AppTone.danger : AppTone.success),
                ),
                DeskMonoCell(a.deviceIp, label: tl('العنوان')),
                Text(_formatTime(a.at), style: AppType.body(color: AppColors.textMid)),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: IconButton(
                    icon: Icon(LucideIcons.trash2300, size: 16, color: AppColors.error),
                    tooltip: tl('حذف'),
                    onPressed: () async {
                      await DeviceAlertsService.instance.dismiss(a.id);
                      if (mounted) setState(() {});
                    },
                  ),
                ),
              ];
            }(),
        ],
      ),
      if (_reveal.hasMore(alerts)) ...[const SizedBox(height: Sp.md), _more()],
    ]);
  }

  Widget _alertRow(DeviceAlert a) {
    final isOffline = a.kind == DeviceAlertKind.offline;
    final color = isOffline ? AppColors.error : AppColors.success;
    final icon = isOffline ? LucideIcons.wifiOff300 : LucideIcons.wifi300;
    final label = isOffline ? tl('فصل عن الشبكة') : tl('عاد للاتصال');
    return Dismissible(
      key: ValueKey(a.id),
      background: Container(
        // بلا `direction` فالسحب في الجهتين، والخلفيّة تُقرأ من بداية
        // السطر — تنعكس مع اللغة لا مع الشاشة.
        alignment: AlignmentDirectional.centerStart,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: AppColors.dangerSoftBg,
          borderRadius: BorderRadius.circular(R.md),
        ),
        child: Icon(LucideIcons.trash2300, color: AppColors.error),
      ),
      direction: DismissDirection.endToStart,
      onDismissed: (_) async {
        await DeviceAlertsService.instance.dismiss(a.id);
        if (mounted) setState(() {}); // إعادة بناء بعد الحذف
      },
      child: Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        )),
        child: Row(children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text(a.deviceName,
                      style: AppType.rowLabelBold(),
                      overflow: TextOverflow.ellipsis),
                ),
                Text(_formatTime(a.at),
                    style: TextStyle(fontSize: 10.5, height: 1.3, color: AppColors.textLow)),
              ]),
              const SizedBox(height: 2),
              Text('$label · ${a.deviceIp}',
                  style: AppType.pillBold(color: color)),
            ]),
          ),
        ]),
      ),
    );
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tl('حذف كل التنبيهات؟')),
        content: Text(tl('لا يمكن التراجع.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tl('إلغاء'))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: TextButton.styleFrom(foregroundColor: AppColors.error),
              child: Text(tl('حذف الكلّ'))),
        ],
      ),
    );
    if (ok == true) {
      await DeviceAlertsService.instance.clear();
      if (mounted) setState(() {});
    }
  }

  String _formatTime(DateTime at) {
    final now = DateTime.now();
    final diff = now.difference(at);
    if (diff.inMinutes < 1) return tl('الآن');
    if (diff.inMinutes < 60) return tl('قبل {0}د', [diff.inMinutes]);
    if (diff.inHours < 24) return tl('قبل {0}س', [diff.inHours]);
    if (diff.inDays < 7) return tl('قبل {0}ي', [diff.inDays]);
    return '${at.day}/${at.month}';
  }
}

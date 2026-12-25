import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/device_changes_api.dart';
import '../../../core/i18n/tl.dart';
import '../../../core/util/error_text.dart';
import '../../../core/widgets/fit_line.dart';
import '../../../models/network_device.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../spectrum/spectrum_widgets.dart';
import 'radio_edit_text.dart';

/// «سجلّ التعديلات» — من غيّر إعداد جهاز، وماذا، ومتى، وكيف انتهى (المرحلة الثالثة — المالك: «سجلّ تعديلات: منو/شنو/متى»).
/// قراءةٌ وحدها من سجلّ الخادم ([DeviceChangesApi.list])؛ السطر يُكتب قبل أن يُلمس الجهاز ويُحدَّث بمآله.
class DeviceChangesScreen extends StatefulWidget {
  const DeviceChangesScreen({super.key, this.device});

  /// جهازٌ بعينه، أو null لكلّ أجهزة الحساب.
  final NetworkDevice? device;

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @visibleForTesting
  static void resetForTest() => clock = DateTime.now;

  @override
  State<DeviceChangesScreen> createState() => _DeviceChangesScreenState();
}

class _DeviceChangesScreenState extends State<DeviceChangesScreen> {
  List<DeviceChange>? _rows;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await DeviceChangesApi.list(deviceId: widget.device?.id, limit: 100);
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = humanError(e, fallback: tl('تعذّر جلب سجلّ التعديلات'));
        _loading = false;
      });
    }
  }

  static AppTone _tone(String outcome) => switch (outcome) {
        DeviceChangesApi.confirmed => AppTone.success,
        DeviceChangesApi.reverted || DeviceChangesApi.failed => AppTone.info,
        DeviceChangesApi.autoReverted || DeviceChangesApi.left => AppTone.warning,
        DeviceChangesApi.lost || 'unknown' => AppTone.danger,
        _ => AppTone.brand,
      };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: FitTitle(tl('سجلّ التعديلات')),
        backgroundColor: AppColors.appBar,
        foregroundColor: AppColors.textHi,
        actions: [
          IconButton(
            key: const ValueKey('changes-refresh'),
            tooltip: tl('تحديث'),
            onPressed: _loading ? null : _load,
            icon: const Icon(LucideIcons.refreshCw300, size: 20),
          ),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    final rows = _rows;
    if (_error != null && rows == null) {
      return SpectrumEmpty(
        icon: LucideIcons.history300,
        title: tl('سجلّ التعديلات'),
        detail: _error!,
        action: OutlinedButton.icon(
          key: const ValueKey('changes-retry'),
          onPressed: _load,
          icon: const Icon(LucideIcons.refreshCw300, size: 18),
          label: Text(tl('أعد المحاولة')),
        ),
      );
    }
    if (rows == null) {
      return Center(
        child: SizedBox(key: const ValueKey('changes-loading'), width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.brand)),
      );
    }
    if (rows.isEmpty) {
      return SpectrumEmpty(
        key: const ValueKey('changes-empty'),
        icon: LucideIcons.history300,
        title: widget.device == null ? tl('لا تعديلات بعد') : tl('لا تعديلات على هذا الجهاز بعد'),
        detail: tl('كلّ تغييرٍ لإعداد جهازٍ من «إعدادات الراديو» يُسجَّل هنا: من غيّره، وماذا تغيّر، ومتى، وكيف انتهى.'),
      );
    }
    return LayoutBuilder(builder: (context, box) {
      final side = math.max(Sp.md, (box.maxWidth - kSpectrumMaxWidth) / 2);
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView.separated(
          key: const ValueKey('changes-list'),
          padding: EdgeInsets.fromLTRB(side, Sp.md, side, Sp.xl),
          itemCount: rows.length,
          separatorBuilder: (_, __) => const SizedBox(height: Sp.sm),
          itemBuilder: (_, i) => _row(rows[i]),
        ),
      );
    });
  }

  Widget _row(DeviceChange c) {
    final tone = _tone(c.outcome);
    final when = c.at == null ? '' : radioChangeWhen(c.at!, DeviceChangesScreen.clock());
    final lines = radioJournalLines(c.lines);
    return Container(
      key: ValueKey('change-${c.id}'),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(R.lg), border: Border.all(color: AppColors.border)),
      padding: const EdgeInsets.all(Sp.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Wrap(spacing: Sp.sm, runSpacing: Sp.x6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 3),
            decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.pill), border: Border.all(color: tone.softBorder)),
            child: Text(radioOutcomeLabel(c.outcome), key: ValueKey('change-outcome-${c.id}'), style: AppType.label(color: tone.onSoft)),
          ),
          if (when.isNotEmpty) Text(when, key: ValueKey('change-when-${c.id}'), style: AppType.micro(color: AppColors.textLow)),
        ]),
        if (widget.device == null && c.deviceName.isNotEmpty) ...[
          const SizedBox(height: Sp.x6),
          Text(c.deviceName, key: ValueKey('change-device-${c.id}'), style: AppType.bodyBold()),
        ],
        const SizedBox(height: Sp.x6),
        if (lines.isEmpty)
          Text(tl('تفاصيل التغيير لم تُسجَّل'), style: AppType.body(color: AppColors.textMid))
        else
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(tl('{0}: {1} ← {2}', [l.label, l.from, l.to]), style: AppType.body(color: AppColors.textHi)),
            ),
        if ((c.note ?? '').isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(c.note!, key: ValueKey('change-note-${c.id}'), style: AppType.micro(color: AppColors.textMid)),
        ],
        const SizedBox(height: Sp.x6),
        Text(radioChangeBy(actor: c.actor, byEmployee: c.byEmployee, iface: c.iface), key: ValueKey('change-by-${c.id}'), style: AppType.micro(color: AppColors.textMid)),
      ]),
    );
  }
}

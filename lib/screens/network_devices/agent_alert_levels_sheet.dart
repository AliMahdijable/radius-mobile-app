import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/agent_alerts_api.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «أهمّيّة الأجهزة» (١٧ ديسمبر — المالك: «تترتب الحدود حتى تكون شي مفهوم وواضح»): لكلّ جهازٍ «مهمّ · عاديّ · بلا تنبيه»، مجمّعةً
/// بنوعها (الراوترات والسويجات أوّلاً — افتراضها «مهمّ»). يُحفظ ما تغيّر وحده؛ وما عاد لافتراض نوعه يُرسل «default».
class AgentAlertLevelsSheet extends StatefulWidget {
  const AgentAlertLevelsSheet({super.key, required this.devices, required this.canEdit});

  final List<AgentAlertDeviceLevel> devices;
  final bool canEdit;

  /// الحفظ — بذرةٌ للاختبار
  @visibleForTesting
  static Future<({bool ok, String? message})> Function(Map<int, String>) save = AgentAlertsApi.setLevels;

  @override
  State<AgentAlertLevelsSheet> createState() => _AgentAlertLevelsSheetState();
}

class _AgentAlertLevelsSheetState extends State<AgentAlertLevelsSheet> {
  late final Map<int, String> _level = {for (final d in widget.devices) d.id: d.level};
  bool _busy = false;

  static const _typeOrder = ['router', 'switch', 'sector', 'link', 'other'];

  static String _typeTitle(String t) => switch (t) {
        'router' => tl('الراوترات'),
        'switch' => tl('السويجات'),
        'sector' => tl('السكترات'),
        'link' => tl('اللنكات'),
        _ => tl('أجهزةٌ أخرى'),
      };

  static String _levelName(String l) => switch (l) {
        'important' => tl('مهمّ'),
        'mute' => tl('بلا تنبيه'),
        _ => tl('عاديّ'),
      };

  /// ما تغيّر عمّا جاء من الخادم ⇒ {id ⇒ level|default}
  Map<int, String> get _changes {
    final out = <int, String>{};
    for (final d in widget.devices) {
      final now = _level[d.id] ?? d.level;
      if (now == d.level) continue;
      out[d.id] = now == d.levelDefault ? 'default' : now;
    }
    return out;
  }

  Future<void> _save() async {
    final ch = _changes;
    if (ch.isEmpty) {
      Navigator.of(context).pop(false);
      return;
    }
    setState(() => _busy = true);
    final r = await AgentAlertLevelsSheet.save(ch);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      Navigator.of(context).pop(true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.message ?? tl('تعذّر الحفظ'))));
    }
  }

  /// كلّ أجهزة نوعٍ بمستوىً واحد
  void _setAll(List<AgentAlertDeviceLevel> group, String level) => setState(() {
        for (final d in group) {
          _level[d.id] = level;
        }
      });

  Widget _segment(AgentAlertDeviceLevel d) {
    final cur = _level[d.id] ?? d.level;
    return SegmentedButton<String>(
      key: ValueKey('lv-seg-${d.id}'),
      showSelectedIcon: false,
      // هادئ لا مشبع: المختار بخلفيّة العلامة الخفيفة ونصّها، والحدود خفيفة (لا لون Material الافتراضيّ)
      style: SegmentedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: AppType.micro(),
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textMid,
        selectedBackgroundColor: AppColors.brandSoftBg,
        selectedForegroundColor: AppColors.brand,
        side: BorderSide(color: AppColors.border),
      ),
      segments: [
        for (final l in AgentAlertDeviceLevel.levels) ButtonSegment<String>(value: l, label: Text(_levelName(l), maxLines: 1)),
      ],
      selected: {cur},
      onSelectionChanged: widget.canEdit && !_busy ? (v) => setState(() => _level[d.id] = v.first) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final groups = <String, List<AgentAlertDeviceLevel>>{};
    for (final d in widget.devices) {
      final t = _typeOrder.contains(d.type) ? d.type! : 'other';
      groups.putIfAbsent(t, () => []).add(d);
    }
    final changed = _changes.length;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.listChecks300,
        title: tl('أهمّيّة الأجهزة'),
        subtitle: tl('ما ينبّهك عنه كلّ جهاز'),
        onClose: () => Navigator.of(context).pop(false),
      ),
      footer: widget.canEdit
          ? SheetFooterBar(
              label: changed == 0 ? tl('حفظ') : tl('حفظ ({0})', [changed]),
              icon: LucideIcons.check300,
              busy: _busy,
              onPressed: _save,
            )
          : null,
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tl('مهمّ: انقطاعه خلال ثوانٍ ورجوعه وحده · عاديّ: رجوعه مرّةً حين يرجع كلّ ما انقطع · بلا تنبيه: يُسجَّل فقط'),
            style: AppType.micro(color: AppColors.textMid)),
        for (final t in _typeOrder)
          if (groups[t] != null) ...[
            const SizedBox(height: Sp.md),
            Row(children: [
              Expanded(
                child: Text(tl('{0} ({1})', [_typeTitle(t), groups[t]!.length]),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyStrong(color: AppColors.textHi)),
              ),
              if (widget.canEdit && groups[t]!.length > 1)
                PopupMenuButton<String>(
                  key: ValueKey('lv-all-$t'),
                  tooltip: tl('الكلّ'),
                  enabled: !_busy,
                  onSelected: (l) => _setAll(groups[t]!, l),
                  itemBuilder: (_) => [
                    for (final l in AgentAlertDeviceLevel.levels)
                      PopupMenuItem(value: l, child: Text(tl('الكلّ: {0}', [_levelName(l)]))),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xs),
                    child: Text(tl('الكلّ'), style: AppType.body(color: AppColors.brand)),
                  ),
                ),
            ]),
            for (final d in groups[t]!)
              Padding(
                padding: const EdgeInsets.only(top: Sp.sm),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: Sp.sm,
                  runSpacing: Sp.xs,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 120, maxWidth: 220),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textHi)),
                        if (d.place != null)
                          Text(d.place!, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
                      ]),
                    ),
                    _segment(d),
                  ],
                ),
              ),
          ],
      ]),
    );
  }
}

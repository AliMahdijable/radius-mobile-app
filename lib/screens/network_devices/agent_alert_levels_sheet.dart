import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/agent_alerts_api.dart';
import '../../api/company_route.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «أجهزة بلا تنبيه» (٢٠ ديسمبر — المالك: «الاوضاع حساس عادي لاتنبهني شنو؟… كله مبهم»): لكلّ جهازٍ مفتاحٌ واحد — يصلك تنبيهه أو لا —
/// مجمّعةً بنوعها. كانت ثلاث درجات («مهمّ · عاديّ · بلا تنبيه»، ١٧ ديسمبر)؛ «مهمّ/عاديّ» يقرّرهما الخادم بنوع الجهاز وما حُفظ منهما يبقى.
/// يُحفظ ما تغيّر وحده؛ وما عاد لافتراض نوعه يُرسل «default».
class AgentAlertLevelsSheet extends StatefulWidget {
  const AgentAlertLevelsSheet({super.key, required this.devices, required this.canEdit, this.companyKey});

  /// «كل الشركات» (٢١ ديسمبر): الأهمّيّة تُحفظ لشركة الشاشة ([CompanyRoute.run]) — null ⇒ المفتوحة كما كانت.
  final String? companyKey;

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

  /// المستوى حين يُشغَّل تنبيهه: ما كان عليه إن لم يكن مكتوماً، وإلّا افتراض نوعه
  static String _onLevel(AgentAlertDeviceLevel d) =>
      d.level != 'mute' ? d.level : (d.levelDefault != 'mute' ? d.levelDefault : 'normal');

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
    final k = widget.companyKey;
    final r = k == null ? await AgentAlertLevelsSheet.save(ch) : await CompanyRoute.run(k, () => AgentAlertLevelsSheet.save(ch));
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      Navigator.of(context).pop(true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.message ?? tl('تعذّر الحفظ'))));
    }
  }

  /// كلّ أجهزة نوعٍ: يصلك تنبيهها أو لا
  void _setAll(List<AgentAlertDeviceLevel> group, bool on) => setState(() {
        for (final d in group) {
          _level[d.id] = on ? _onLevel(d) : 'mute';
        }
      });

  Widget _switch(AgentAlertDeviceLevel d) {
    final on = (_level[d.id] ?? d.level) != 'mute';
    return Switch(
      key: ValueKey('lv-sw-${d.id}'),
      value: on,
      onChanged: widget.canEdit && !_busy ? (v) => setState(() => _level[d.id] = v ? _onLevel(d) : 'mute') : null,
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
        title: tl('أجهزة بلا تنبيه'),
        subtitle: tl('أطفئ ما لا تريد إشعاراً عنه'),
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
        Text(tl('المُطفأ هنا يبقى يُفحص ويُسجَّل، ولا يصلك عنه إشعار'), style: AppType.micro(color: AppColors.textMid)),
        for (final t in _typeOrder)
          if (groups[t] != null) ...[
            const SizedBox(height: Sp.md),
            Row(children: [
              Expanded(
                child: Text(tl('{0} ({1})', [_typeTitle(t), groups[t]!.length]),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyStrong(color: AppColors.textHi)),
              ),
              if (widget.canEdit && groups[t]!.length > 1)
                PopupMenuButton<bool>(
                  key: ValueKey('lv-all-$t'),
                  tooltip: tl('الكلّ'),
                  enabled: !_busy,
                  onSelected: (on) => _setAll(groups[t]!, on),
                  itemBuilder: (_) => [
                    PopupMenuItem(value: true, child: Text(tl('الكلّ: نبّهني'))),
                    PopupMenuItem(value: false, child: Text(tl('الكلّ: لا تنبّهني'))),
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
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(d.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textHi)),
                      if (d.place != null)
                        Text(d.place!, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
                    ]),
                  ),
                  const SizedBox(width: Sp.sm),
                  _switch(d),
                ]),
              ),
          ],
      ]),
    );
  }
}

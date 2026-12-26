import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'main_traffic_visibility.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

void _snack(ScaffoldMessengerState? m, String text, {VoidCallback? undo}) {
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(
    behavior: SnackBarBehavior.floating,
    duration: const Duration(seconds: 6),
    content: Text(text, style: AppType.body(color: AppColors.onBrand)),
    action: undo == null ? null : SnackBarAction(label: tl('تراجع'), onPressed: undo),
  ));
}

/// «إخفاء من الرئيسيّة» و«ليس الآن»: تختفي الآن، وشريطٌ يقول من أين تعود ومعه «تراجع». البطاقة نفسها تزول من الشجرة، فالشريط يُمسك
/// قبلها.
Future<void> hideMainTraffic(BuildContext context) async {
  final m = ScaffoldMessenger.maybeOf(context);
  final saving = MainTrafficVisibility.hide();
  _snack(m, tl('أُخفيت «حركة المرور» — تعيدها من «الإعدادات»'), undo: () async {
    if (!await MainTrafficVisibility.show()) _snack(m, tl('تعذّر الإظهار — أعد المحاولة'));
  });
  await saving;
}

/// بعد «إظهار في الرئيسيّة» من ورقة «الترابط».
void tellMainTrafficShown(ScaffoldMessengerState? m, bool ok) =>
    _snack(m, ok ? tl('عادت «حركة المرور» إلى الرئيسيّة') : tl('تعذّر الإظهار — أعد المحاولة'));

/// «الإعدادات» › «حركة المرور»: تظهر في الرئيسيّة أو لا، ومكانها بين الأقسام من «تصميم الرئيسيّة».
Future<void> showMainTrafficSettingsSheet(BuildContext context) => showAppSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (_) => const _MainTrafficSettingsSheet(),
    );

class _MainTrafficSettingsSheet extends StatefulWidget {
  const _MainTrafficSettingsSheet();

  @override
  State<_MainTrafficSettingsSheet> createState() => _MainTrafficSettingsSheetState();
}

class _MainTrafficSettingsSheetState extends State<_MainTrafficSettingsSheet> {
  bool _busy = false;
  bool _failed = false;

  Future<void> _set(bool on) async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    var ok = true;
    if (on) {
      ok = await MainTrafficVisibility.show();
    } else {
      await MainTrafficVisibility.hide();
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failed = !ok;
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ListenableBuilder(
      listenable: MainTrafficVisibility.changes,
      builder: (context, _) {
        final locked = MainTrafficVisibility.lockedByManager;
        return DesignSheet(
          header: SheetHeaderBar(
            icon: LucideIcons.activity300,
            title: tl('حركة المرور'),
            subtitle: tl('التحميل والرفع من سيرفرك الرئيسيّ'),
            onClose: () => Navigator.of(context).pop(),
          ),
          body: Column(
            key: const ValueKey('traffic-settings'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetSwitchRow(
                key: const ValueKey('traffic-settings-switch'),
                label: tl('تظهر في الرئيسيّة'),
                icon: LucideIcons.activity300,
                value: MainTrafficVisibility.shown,
                enabled: !_busy && !locked,
                footnote: locked
                    ? tl('أخفاها مديرك من «تصميم الرئيسيّة».')
                    : tl('ومكانها بين الأقسام من «تصميم الرئيسيّة».'),
                onChanged: _set,
              ),
              if (_failed) ...[
                const SizedBox(height: Sp.md),
                Text(tl('تعذّر الحفظ — أعد المحاولة'), style: AppType.label(color: AppColors.error)),
              ],
            ],
          ),
        );
      },
    );
  }
}

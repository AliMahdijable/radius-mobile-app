import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/account_api.dart';
import '../../../api/wa_share_models.dart';
import '../../../core/i18n/tl.dart';
import '../../../core/util/bidi.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../services/auth_storage.dart';
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';

/// بطاقة «واتساب واحد لكلّ صفحاتك» بصفحة الواتساب (١٨ ديسمبر ٢٠٢٦ — [WaShareState]): المدير يجعل صفحاته الأخرى ترسل من واتساب
/// هذه الصفحة (مفتاحٌ لكلّ صفحة)، أو يجعل هذه الصفحة ترسل من رقم صفحةٍ أخرى. لمدير الحساب وحده (لا الموظّف)، وحين يكون مفتاح
/// المالك مفتوحاً لهذه الصفحة ولصفحةٍ أخرى على الأقلّ — وإلّا لا بطاقة. [onChanged]: بعد كلّ تغيير (الشاشة تعيد قراءة حال الاتّصال).
class WaShareCard extends StatefulWidget {
  const WaShareCard({super.key, this.onChanged});

  final VoidCallback? onChanged;

  @override
  State<WaShareCard> createState() => _WaShareCardState();
}

class _WaShareCardState extends State<WaShareCard> {
  WaShareState? _st;
  String? _me;
  String? _busy;

  @override
  void initState() {
    super.initState();
    if (!Perms.isEmployee) _load();
  }

  Future<void> _load() async {
    final ids = await Future.wait([AuthStorage.readAdminId(), AccountApi.waShare()]);
    if (!mounted) return;
    setState(() {
      _me = ids[0] as String?;
      _st = ids[1] as WaShareState?;
    });
  }

  Future<void> _apply(String key, Future<WaShareResult> Function() run, String ok) async {
    if (_busy != null) return;
    setState(() => _busy = key);
    final r = await run();
    if (!mounted) return;
    setState(() => _busy = null);
    if (r.data == null) {
      showSheetSnack(context, r.error ?? tl('تعذّر الحفظ الآن'), isError: true);
      _load();
      return;
    }
    setState(() => _st = r.data);
    widget.onChanged?.call();
    showSheetSnack(context, ok);
  }

  Future<bool> _confirm(String title, String message, String label) async =>
      await showConfirmSheet(context, title: title, message: message, confirmLabel: label, icon: LucideIcons.link2300) == true;

  Future<void> _toggle(WaSharePage me, WaSharePage p, bool on) async {
    final name = iso(p.name);
    if (on) {
      final tail = waPhoneTail(me.phoneTail);
      final ok = await _confirm(
        tl('ترسل «{0}» من رقم هذه الصفحة؟', [name]),
        tl('رسائلها تخرج من رقم هذه الصفحة {0} بقوالبها واسمها. واتسابها الخاصّ يتوقّف (لا يُفكّ ربطه) ويعود حين توقف المشاركة، والحدّ اليوميّ للأرقام الجديدة يصير واحداً للرقم.',
            [tail]),
        tl('نعم، ترسل من هذا الرقم'),
      );
      if (!ok || !mounted) return;
      await _apply('on:${p.adminId}', () => AccountApi.startWaShare(p.adminId, me.adminId), tl('«{0}» ترسل الآن من هذا الرقم', [name]));
    } else {
      final ok = await _confirm(
        tl('تعود «{0}» لواتسابها؟', [name]),
        tl('إن كان رقمها مربوطاً يعود وحده، وإلّا تربطه من صفحتها. ورسائلها المنتظرة تخرج من رقمها حين يعود.'),
        tl('نعم، أوقف المشاركة'),
      );
      if (!ok || !mounted) return;
      await _apply('off:${p.adminId}', () => AccountApi.stopWaShare(p.adminId), tl('عادت «{0}» لواتسابها', [name]));
    }
  }

  Future<void> _stopMine(WaSharePage me) async {
    final ok = await _confirm(
      tl('تعود هذه الصفحة لواتسابها؟'),
      tl('إن كان رقمها مربوطاً يعود وحده، وإلّا تربطه من هنا. ورسائلها المنتظرة تخرج من رقمها حين يعود.'),
      tl('نعم، أوقف المشاركة'),
    );
    if (!ok || !mounted) return;
    await _apply('stop:${me.adminId}', () => AccountApi.stopWaShare(me.adminId), tl('عادت الصفحة لواتسابها'));
  }

  Future<void> _useHost(WaSharePage me, List<WaSharePage> hosts) async {
    final picked = await showAppSheet<WaSharePage>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (ctx) => DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.link2300,
          title: tl('أرسل من رقم صفحةٍ أخرى'),
          subtitle: tl('اختر الصفحة صاحبة الرقم'),
          onClose: () => Navigator.of(ctx).pop(),
        ),
        // Material شفّاف: الورقة صندوقٌ ملوّن، وبلا Material تحته يختفي أثر لمس ListTile (تحذير الإطار)
        body: Material(
          type: MaterialType.transparency,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final h in hosts)
              ListTile(
                key: ValueKey('wa-share-host-${h.adminId}'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(LucideIcons.messageCircle300, color: AppColors.channelWhatsApp),
                title: Text(h.name, style: AppType.rowValue()),
                subtitle: Text(tl('واتسابها متّصل {0}', [waPhoneTail(h.phoneTail)]), style: AppType.muted()),
                onTap: () => Navigator.of(ctx).pop(h),
              ),
          ]),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final name = iso(picked.name);
    final ok = await _confirm(
      tl('ترسل هذه الصفحة من رقم «{0}»؟', [name]),
      me.connected
          ? tl('رسائلها تخرج من رقم {0} {1} بقوالبها واسمها. واتساب هذه الصفحة الخاصّ يتوقّف (لا يُفكّ ربطه) ويعود حين توقف المشاركة.',
              [name, waPhoneTail(picked.phoneTail)])
          : tl('رسائلها تخرج من رقم {0} {1} بقوالبها واسمها، وتوقفها متى شئت.', [name, waPhoneTail(picked.phoneTail)]),
      tl('نعم، استعمل رقمها'),
    );
    if (!ok || !mounted) return;
    await _apply('use:${picked.adminId}', () => AccountApi.startWaShare(me.adminId, picked.adminId),
        tl('هذه الصفحة ترسل الآن من رقم «{0}»', [name]));
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final st = _st;
    final me = st?.page(_me);
    if (Perms.isEmployee || st == null || me == null || !me.enabled) return const SizedBox.shrink();
    final others = [
      for (final p in st.pages)
        if (p.adminId != me.adminId && p.enabled) p
    ];
    if (others.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('wa-share-card'),
      margin: const EdgeInsets.only(top: Sp.md),
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(LucideIcons.link2300, size: 18, color: AppColors.channelWhatsApp),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(tl('واتساب واحد لكلّ صفحاتك'), style: AppType.label(color: AppColors.textHi))),
          if (_busy != null) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        const SizedBox(height: Sp.sm),
        ...(me.isSharer ? _sharerBody(st, me) : _hostBody(st, me, others)),
      ]),
    );
  }

  /// هذه الصفحة ترسل من واتساب صفحةٍ أخرى.
  List<Widget> _sharerBody(WaShareState st, WaSharePage me) {
    final host = st.page(me.sharesFrom);
    final name = iso(host?.name ?? me.sharesFrom!);
    return [
      Text(
        tl('هذه الصفحة ترسل من واتساب «{0}» {1}', [name, waPhoneTail(host?.phoneTail)]).trim(),
        key: const ValueKey('wa-share-from'),
        style: AppType.body(color: AppColors.textBody).copyWith(height: 1.6),
      ),
      const SizedBox(height: Sp.xs),
      Text(
        tl('الربط والفصل وإعدادات الإرسال والحدّ اليوميّ للأرقام الجديدة لذلك الرقم تُضبط من صفحته.'),
        style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.6),
      ),
      const SizedBox(height: Sp.sm),
      Align(
        alignment: AlignmentDirectional.centerEnd,
        child: OutlinedButton.icon(
          key: const ValueKey('wa-share-stop'),
          onPressed: _busy != null ? null : () => _stopMine(me),
          icon: Icon(LucideIcons.unlink300, size: 16, color: AppColors.error),
          label: Text(tl('إيقاف المشاركة'), style: TextStyle(color: AppColors.error)),
        ),
      ),
    ];
  }

  /// هذه الصفحة صاحبة رقم (أو بلا واتساب): صفحاتٌ أخرى ترسل من رقمها، أو ترسل هي من رقم صفحةٍ أخرى.
  List<Widget> _hostBody(WaShareState st, WaSharePage me, List<WaSharePage> others) {
    final hosts = [
      for (final p in others)
        if (p.connected && !p.isSharer) p
    ];
    final out = <Widget>[];
    if (me.connected) {
      out.add(Text(
        tl('صفحاتك الأخرى ترسل من رقم هذه الصفحة {0} بقوالبها واسمها، والحدّ اليوميّ للأرقام الجديدة واحدٌ للرقم.',
            [waPhoneTail(me.phoneTail)]),
        style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.6),
      ));
      out.add(const SizedBox(height: Sp.xs));
      for (final p in others) {
        final on = p.sharesFrom == me.adminId;
        final elsewhere = p.isSharer && !on;
        final why = elsewhere
            ? tl('ترسل من واتساب «{0}» — أوقفها من هناك أوّلاً', [iso(st.page(p.sharesFrom)?.name ?? p.sharesFrom!)])
            : p.isHost
                ? tl('صفحاتٌ أخرى ترسل من رقمها')
                : on
                    ? tl('ترسل من هذا الرقم')
                    : p.connected
                        ? tl('واتسابها متّصل {0}', [waPhoneTail(p.phoneTail)]).trim()
                        : tl('واتسابها غير متّصل');
        out.add(Padding(
          key: ValueKey('wa-share-row-${p.adminId}'),
          padding: const EdgeInsets.symmetric(vertical: Sp.xs),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, style: AppType.rowValue()),
                const SizedBox(height: Sp.xxs),
                Text(why, style: AppType.muted(color: on ? AppColors.success : AppColors.textHint)),
              ]),
            ),
            const SizedBox(width: Sp.sm),
            Switch(
              key: ValueKey('wa-share-toggle-${p.adminId}'),
              value: on,
              activeThumbColor: AppColors.onBrand,
              activeTrackColor: AppColors.brand,
              onChanged: _busy != null || elsewhere || p.isHost ? null : (v) => _toggle(me, p, v),
            ),
          ]),
        ));
      }
    } else {
      out.add(Text(
        tl('واتساب هذه الصفحة غير متّصل — اربطه لتستعمله صفحاتك الأخرى، أو أرسل من رقم صفحةٍ أخرى من صفحاتك.'),
        style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.6),
      ));
    }
    if (!me.isHost && hosts.isNotEmpty) {
      out.add(const SizedBox(height: Sp.sm));
      out.add(Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          key: const ValueKey('wa-share-use'),
          onPressed: _busy != null ? null : () => _useHost(me, hosts),
          icon: const Icon(LucideIcons.arrowLeftRight300, size: 16),
          label: Text(me.connected ? tl('أو أرسل من رقم صفحةٍ أخرى') : tl('أرسل من رقم صفحةٍ أخرى')),
        ),
      ));
    } else if (!me.connected && hosts.isEmpty) {
      out.add(const SizedBox(height: Sp.xs));
      out.add(Text(tl('لا صفحة أخرى من صفحاتك واتسابها متّصل الآن.'), style: AppType.micro(color: AppColors.textMid)));
    }
    return out;
  }
}

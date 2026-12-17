import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';

import '../../api/field_team_api.dart';
import '../../core/util/bidi.dart';
import '../../core/util/clipboard_helper.dart';
import '../../core/util/phone.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'field_team_qr.dart';
import 'field_team_share.dart';
import 'field_team_widgets.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الفريق» (الموقع StaffTab): رمز رابط تطبيق الفريق، والأشخاص بحال كلٍّ منهم (نشِطٌ الآن · آخر ظهور · موقوف) ومهامّه الجارية،
/// والإضافة (حسابٌ ميدانيّ مستقلّ يُحسب من حدّ الموظّفين، أو موظّفٌ موجود بحسابه نفسه)، والتعديل وكلمة المرور والحذف.
class FieldStaffTab extends StatefulWidget {
  const FieldStaffTab({
    super.key,
    required this.tick,
    required this.onChanged,
    required this.onRefresh,
    this.canAdmin = true,
    this.team,
    this.ownCount = 0,
    this.company,
    this.lockReason,
  });
  final int tick;
  final VoidCallback onChanged;
  final Future<void> Function() onRefresh;

  /// شركة القسم في «كل الشركات» (null ⇒ المفتوحة) — كلّ نداءٍ بها صراحةً، ومشاركة الفريق للمفتوحة وحدها (لا تُعرض لغيرها).
  final String? company;

  /// سبب قفل إدارة الفريق لشركة القسم («كل الشركات») — يتقدّم على سبب الصفحة؛ null: سببها كما كان.
  final String? lockReason;

  /// إدارة الفريق (الإضافة والتعديل وكلمات المرور والحذف والإيقاف) — مدير الصفحة وحده (٢٦ نوفمبر: الموظّف يرى ويقرأ الحركات)،
  /// وفي صفحةٍ لها فريقها (١١ ديسمبر: التي تستخدم فريق غيرها تُدار من صفحة الفريق).
  final bool canAdmin;

  /// «فريق واحد لكلّ صفحاتك»: الصفحة تستخدم فريق هذه الصفحة الأخرى ⇒ القائمة قائمته، وسبب القفل اسمها.
  final FieldTeamRef? team;

  /// عدد أشخاص فريق هذه الصفحة نفسها (٠ للمستعيرة) — لتأكيد «استخدم هذا الفريق».
  final int ownCount;

  @override
  State<FieldStaffTab> createState() => _FieldStaffTabState();
}

class _FieldStaffTabState extends State<FieldStaffTab> {
  /// سبب قفل الإدارة المعروض: شركة القسم أوّلاً، ثمّ فريق الصفحة الأخرى أو «للمدير وحده».
  String get _reason => widget.lockReason ?? fieldAdminReason(widget.team);

  List<FieldStaff>? _items;
  String? _error;
  bool _loading = true;

  /// شخصٌ يُفعَّل/يُوقف الآن.
  int? _toggling;
  int _seq = 0;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    // «نشِطٌ الآن» يتبع ظهور الفنّي (كلّ دقيقة)
    _poll = Timer.periodic(const Duration(seconds: 60), (_) => unawaited(_load(quiet: true)));
  }

  @override
  void didUpdateWidget(covariant FieldStaffTab old) {
    super.didUpdateWidget(old);
    if (old.tick != widget.tick) unawaited(_load(quiet: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    final seq = ++_seq;
    if (!quiet && _items == null) setState(() => _loading = true);
    final r = await FieldTeamApi.staff(company: widget.company);
    if (!mounted || seq != _seq) return;
    setState(() {
      _loading = false;
      if (r.items != null) {
        _items = r.items;
        _error = null;
      } else if (_items == null) {
        _error = r.error;
      }
    });
  }

  Future<void> _toggle(FieldStaff s, bool on) async {
    if (_toggling != null) return;
    setState(() => _toggling = s.id);
    final r = await FieldTeamApi.updateStaff(s.id, {'is_active': on}, company: widget.company);
    if (!mounted) return;
    setState(() => _toggling = null);
    if (!r.ok) {
      showSheetSnack(context, r.error ?? tl('تعذّر الحفظ'), isError: true);
      return;
    }
    showSheetSnack(
      context,
      on ? tl('فُعّل {0}', [s.fullName]) : tl('أُوقف {0}{1}', [s.fullName, r.released > 0 ? tl(' — رجعت {0} مهمّة بانتظار الإسناد', [r.released]) : '']),
    );
    widget.onChanged();
  }

  Future<void> _moves(int id, String name) =>
      showFieldSheet<void>(context, FieldActivitySheet(staffId: id, name: name, company: widget.company));

  Future<void> _add() async {
    final done = await showFieldSheet<bool>(context, FieldStaffSheet(existing: _items ?? const [], company: widget.company));
    if (mounted && done == true) widget.onChanged();
  }

  Future<void> _edit(FieldStaff s) async {
    final done = await showFieldSheet<bool>(context, FieldStaffSheet(existing: _items ?? const [], edit: s, company: widget.company));
    if (mounted && done == true) widget.onChanged();
  }

  Future<void> _password(FieldStaff s) async {
    final done = await showFieldSheet<bool>(context, FieldPasswordSheet(staff: s, company: widget.company));
    if (mounted && done == true) widget.onChanged();
  }

  Future<void> _delete(FieldStaff s) async {
    final ok = await showConfirmSheet(
      context,
      title: tl('حذف {0} من الفريق؟', [s.fullName]),
      message: s.isOwn
          ? tl('يُحذف حسابه الميدانيّ ويتحرّر مقعده، وتبقى مهامّه السابقة بسجلّها، وما كان جارياً يرجع بانتظار الإسناد. لا يمكن التراجع.')
          : tl('يخرج من الفريق وحده — حسابه كموظّف يبقى كما هو. لا يمكن التراجع.'),
      confirmLabel: tl('حذف'),
      icon: LucideIcons.trash2300,
      tone: AppTone.danger,
    );
    if (ok != true || !mounted) return;
    final r = await FieldTeamApi.deleteStaff(s.id, company: widget.company);
    if (!mounted) return;
    if (!r.ok) {
      showSheetSnack(context, r.error ?? tl('تعذّر الحذف'), isError: true);
      return;
    }
    showSheetSnack(context, tl('حُذف {0}{1}', [s.fullName, r.released > 0 ? tl(' — رجعت {0} مهمّة بانتظار الإسناد', [r.released]) : '']));
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final items = _items ?? const <FieldStaff>[];
    final now = DateTime.now();
    return RefreshIndicator(
      onRefresh: () => Future.wait([widget.onRefresh(), _load(quiet: true)]),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.huge),
        children: [
          // «فريق واحد لكلّ صفحاتك» يُقرأ ويُغيَّر للمفتوحة وحدها (الخادم لا يوجّهه) — لا يُعرض لشركة قسمٍ غيرها
          if (widget.company == null) FieldTeamShareCard(tick: widget.tick, ownCount: widget.ownCount, onChanged: widget.onChanged),
          const FieldTeamLinkCard(),
          const SizedBox(height: Sp.md),
          FieldTeamMovesCard(
            key: ValueKey('field-moves-${widget.tick}'),
            company: widget.company,
            onOpen: (id, name) => unawaited(_moves(id, name)),
          ),
          const SizedBox(height: Sp.lg),
          Row(children: [
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: tl('الفريق'), style: AppType.bodyBold(color: AppColors.textHi)),
                  if (items.isNotEmpty) TextSpan(text: ' (${items.length})', style: AppType.body(color: AppColors.textMid)),
                ]),
              ),
            ),
            if (widget.canAdmin)
              FieldFilledButton(
                key: const ValueKey('field-staff-add'),
                icon: LucideIcons.userPlus300,
                label: tl('إضافة للفريق'),
                onTap: () => unawaited(_add()),
              )
            else
              FieldOutlineButton(
                key: const ValueKey('field-staff-add-locked'),
                icon: LucideIcons.lock300,
                label: tl('إضافة للفريق'),
                onTap: () => fieldLockedTap(context, _reason),
              ),
          ]),
          const SizedBox(height: Sp.md),
          if (_loading && _items == null)
            const Padding(padding: EdgeInsets.only(top: Sp.huge), child: LookLoading(child: Center(child: CircularProgressIndicator())))
          else if (_items == null)
            FieldCenterState(
              key: const ValueKey('field-staff-error'),
              icon: LucideIcons.circleX300,
              tone: AppTone.danger,
              title: tl('تعذّر جلب الفريق'),
              sub: _error ?? tl('اسحب للأسفل لإعادة المحاولة'),
            )
          else if (items.isEmpty)
            FieldCenterState(
              key: ValueKey('field-staff-empty'),
              icon: LucideIcons.users300,
              title: widget.team != null ? tl('لا أحد في الفريق المشترك بعد') : tl('لا أحد في الفريق بعد'),
              sub: widget.team != null
                  ? tl('أضِف الأشخاص من صفحة الفريق «{0}»', [fieldTeamName(widget.team!)])
                  : tl('أضف حساباً ميدانيّاً جديداً (يُحسب من حدّ الموظّفين في باقتك) أو أحد موظّفيك'),
            )
          else
            for (final s in items) ...[
              _StaffCard(
                staff: s,
                now: now,
                toggling: _toggling == s.id,
                canAdmin: widget.canAdmin,
                lockReason: _reason,
                onToggle: _toggling != null || !widget.canAdmin ? null : (v) => unawaited(_toggle(s, v)),
                onEdit: () => unawaited(_edit(s)),
                onPassword: () => unawaited(_password(s)),
                onDelete: () => unawaited(_delete(s)),
                onMoves: () => unawaited(_moves(s.id, s.fullName)),
              ),
              const SizedBox(height: Sp.sm),
            ],
        ],
      ),
    );
  }
}

/// رابط تطبيق الفريق: رمز QR يصوّره الفنّي، والرابط بنسخه أو إرساله بالواتساب.
class FieldTeamLinkCard extends StatelessWidget {
  const FieldTeamLinkCard({super.key});

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return FieldCard(
      key: const ValueKey('field-team-link'),
      child: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 440;
        final info = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FieldSectionHead(
            icon: LucideIcons.smartphone300,
            title: tl('تطبيق الفريق'),
            desc:
                tl('يصوّر الفنّي الرمز بكاميرا هاتفه أو يفتح الرابط، ويدخل باسمه، ثمّ «إضافة إلى الشاشة الرئيسية» فيصير تطبيقاً تصله عليه المهامّ.'),
          ),
          const SizedBox(height: Sp.md),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
            decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
            child: SelectableText(
              kFieldTeamAppUrl,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.left,
              style: AppType.label(color: AppColors.brand).copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: Sp.md),
          Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
            FieldOutlineButton(
              key: const ValueKey('field-link-copy'),
              icon: LucideIcons.copy300,
              label: tl('نسخ الرابط'),
              onTap: () => unawaited(copyToClipboard(context, kFieldTeamAppUrl, message: tl('نُسخ الرابط'))),
            ),
            FieldOutlineButton(
              key: const ValueKey('field-link-wa'),
              icon: ChannelIcons.whatsapp,
              tone: AppTone.success,
              label: tl('أرسله بالواتساب'),
              onTap: () => unawaited(fieldWhatsApp(context, null, text: tl('تطبيق فريق الصيانة والمبيعات: {0}', [kFieldTeamAppUrl]))),
            ),
          ]),
        ]);
        if (wide) {
          return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            const FieldTeamQr(data: kFieldTeamAppUrl),
            const SizedBox(width: Sp.lg),
            Expanded(child: info),
          ]);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Center(child: FieldTeamQr(data: kFieldTeamAppUrl)),
          const SizedBox(height: Sp.md),
          info,
        ]);
      }),
    );
  }
}

class _StaffCard extends StatelessWidget {
  const _StaffCard({
    required this.staff,
    required this.now,
    required this.toggling,
    required this.onToggle,
    required this.onEdit,
    required this.onPassword,
    required this.onDelete,
    required this.onMoves,
    this.canAdmin = true,
    this.lockReason,
  });
  final FieldStaff staff;
  final DateTime now;
  final bool toggling;
  final ValueChanged<bool>? onToggle;
  final VoidCallback onEdit;
  final VoidCallback onPassword;
  final VoidCallback onDelete;
  final VoidCallback onMoves;
  final bool canAdmin;

  /// سبب قفل «إدارة الحساب» (الصفحة تستخدم فريق غيرها، أو «للمدير وحده»).
  final String? lockReason;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = staff;
    final live = s.liveAt(now);
    final seen = !s.isActive
        ? tl('موقوف')
        : live
            ? tl('نشِطٌ الآن')
            : s.lastSeenAt != null
                ? fieldAgo(s.lastSeenAt)
                : tl('لم يدخل بعد');
    return FieldCard(
      key: ValueKey('field-staff-${s.id}'),
      dim: !s.isActive,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FieldAvatar(name: s.fullName, size: 48, live: s.isActive ? live : null),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(iso(s.fullName), style: AppType.bodyBold(color: AppColors.textHi)),
              Text('${s.roleLabel} · ${s.isOwn ? 'حساب ميدانيّ' : 'موظّف'}', style: AppType.micro(color: AppColors.textMid)),
            ]),
          ),
          const SizedBox(width: Sp.sm),
          toggling
              ? const Padding(
                  padding: EdgeInsets.all(Sp.sm),
                  child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                )
              : Switch(
                  key: ValueKey('field-staff-switch-${s.id}'),
                  value: s.isActive,
                  onChanged: onToggle,
                ),
        ]),
        const SizedBox(height: Sp.md),
        Row(children: [
          Expanded(
            child: _MiniStat(
              label: tl('مهامّ جارية'),
              value: '${s.activeTasks}',
              color: s.activeTasks > 0 ? AppColors.info : AppColors.textHi,
            ),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(child: _MiniStat(label: tl('آخر ظهور'), value: seen, color: live ? AppColors.success : AppColors.textHi, small: true)),
        ]),
        if (s.doneToday > 0 || s.pausedTasks > 0) ...[
          const SizedBox(height: Sp.sm),
          Wrap(key: ValueKey('field-staff-today-${s.id}'), spacing: Sp.sm, runSpacing: 4, children: [
            if (s.doneToday > 0) FieldPill(label: tl('أنجز اليوم {0}', [s.doneToday]), tone: AppTone.success),
            if (s.pausedTasks > 0) FieldPill(label: tl('معلّقة {0}', [s.pausedTasks]), tone: AppTone.warning),
          ]),
        ],
        if ((s.username ?? '').isNotEmpty || (s.phone ?? '').isNotEmpty || (s.address ?? '').isNotEmpty) ...[
          const SizedBox(height: Sp.md),
          if ((s.username ?? '').isNotEmpty) _InfoRow(icon: LucideIcons.atSign300, text: s.username!, ltr: true),
          if ((s.phone ?? '').isNotEmpty)
            _InfoRow(icon: LucideIcons.phone300, text: s.phone!, ltr: true, onTap: () => unawaited(fieldCall(context, s.phone!))),
          if ((s.address ?? '').isNotEmpty) _InfoRow(icon: LucideIcons.mapPin300, text: s.address!),
        ],
        const SizedBox(height: Sp.md),
        Divider(height: 1, color: AppColors.border),
        const SizedBox(height: Sp.md),
        Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
          FieldOutlineButton(key: ValueKey('field-staff-moves-${s.id}'), icon: LucideIcons.activity300, label: tl('حركاته'), onTap: onMoves),
          if (canAdmin) ...[
            FieldOutlineButton(key: ValueKey('field-staff-edit-${s.id}'), icon: LucideIcons.pencil300, label: tl('تعديل'), onTap: onEdit),
            if (s.isOwn)
              FieldOutlineButton(
                  key: ValueKey('field-staff-pw-${s.id}'), icon: LucideIcons.keyRound300, label: tl('كلمة المرور'), onTap: onPassword),
            FieldOutlineButton(
              key: ValueKey('field-staff-del-${s.id}'),
              icon: LucideIcons.trash2300,
              tone: AppTone.danger,
              label: tl('حذف'),
              onTap: onDelete,
            ),
          ] else
            FieldOutlineButton(
              key: ValueKey('field-staff-admin-locked-${s.id}'),
              icon: LucideIcons.lock300,
              label: tl('إدارة الحساب'),
              onTap: () => fieldLockedTap(context, lockReason ?? kFieldNeedAdmin),
            ),
        ]),
      ]),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.label, required this.value, required this.color, this.small = false});
  final String label;
  final String value;
  final Color color;
  final bool small;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
      decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: AppType.micro(color: AppColors.textMid)),
        const SizedBox(height: 2),
        Text(value, maxLines: 2, style: small ? AppType.bodyBold(color: color) : AppType.statValue(color: color)),
      ]),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.icon, required this.text, this.ltr = false, this.onTap});
  final IconData icon;
  final String text;
  final bool ltr;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 15, color: AppColors.textMid)),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Text(
            ltr ? iso(text) : text,
            style: AppType.label(color: onTap != null ? AppColors.brand : AppColors.textHi).copyWith(height: 1.5),
          ),
        ),
      ]),
    );
    if (onTap == null) return row;
    return InkWell(borderRadius: BorderRadius.circular(R.sm), onTap: onTap, child: row);
  }
}

/// بيانات الدخول بعد إنشاء حسابٍ ميدانيّ أو تغيير كلمة مروره: جاهزةٌ للنسخ أو للواتساب — كلمة المرور لا تظهر مرّةً ثانية.
class FieldCredentialsView extends StatelessWidget {
  const FieldCredentialsView({super.key, required this.name, required this.username, required this.password, this.phone});
  final String name;
  final String username;
  final String password;
  final String? phone;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final msg = fieldCredentialsText(name, username, password);
    final hasPhone = waPhone(phone ?? '').isNotEmpty;
    return Column(key: const ValueKey('field-credentials'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FieldNote(
        icon: LucideIcons.circleCheck300,
        tone: AppTone.success,
        title: tl('حساب {0} جاهز', [name]),
        text: tl('أرسل له بيانات الدخول — كلمة المرور لا تظهر مرّةً ثانية.'),
      ),
      const SizedBox(height: Sp.md),
      Container(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(R.lg), border: Border.all(color: AppColors.border)),
        child: Column(children: [
          for (final (i, row) in [(tl('الرابط'), kFieldTeamAppUrl), (tl('اسم الدخول'), username), (tl('كلمة المرور'), password)].indexed) ...[
            if (i > 0) Divider(height: 1, color: AppColors.border),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm + 2),
              child: Row(children: [
                Text(row.$1, style: AppType.label(color: AppColors.textMid)),
                const SizedBox(width: Sp.md),
                Expanded(
                  child: SelectableText(
                    row.$2,
                    key: ValueKey('field-cred-$i'),
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.right,
                    style: AppType.bodyBold(color: AppColors.textHi),
                  ),
                ),
              ]),
            ),
          ],
        ]),
      ),
      const SizedBox(height: Sp.md),
      Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
        FieldOutlineButton(
          key: const ValueKey('field-cred-copy'),
          icon: LucideIcons.copy300,
          label: tl('نسخ البيانات'),
          onTap: () => unawaited(copyToClipboard(context, msg, message: tl('نُسخت بيانات الدخول'))),
        ),
        FieldOutlineButton(
          key: const ValueKey('field-cred-wa'),
          icon: ChannelIcons.whatsapp,
          tone: AppTone.success,
          label: hasPhone ? tl('أرسلها له بالواتساب') : tl('أرسلها بالواتساب'),
          onTap: () => unawaited(fieldWhatsApp(context, phone, text: msg)),
        ),
      ]),
    ]);
  }
}

/// «إضافة للفريق» / «تعديل»: حسابٌ جديد (الاسم، اسم الدخول، كلمة المرور) أو موظّفٌ موجود — ثمّ نوع العمل والهاتف والعنوان.
/// بعد إنشاء الحساب المستقلّ: بيانات الدخول للنسخ أو الواتساب. تُرجع true إن تغيّر شيء.
class FieldStaffSheet extends StatefulWidget {
  const FieldStaffSheet({super.key, required this.existing, this.edit, this.company});
  final List<FieldStaff> existing;
  final FieldStaff? edit;

  /// شركة القسم في «كل الشركات» (null ⇒ المفتوحة) — تُلتقط لحظة فتح الورقة.
  final String? company;

  @override
  State<FieldStaffSheet> createState() => _FieldStaffSheetState();
}

class _FieldStaffSheetState extends State<FieldStaffSheet> {
  late final _fullName = TextEditingController(text: widget.edit?.fullName ?? '');
  final _username = TextEditingController();
  final _password = TextEditingController();
  late final _phone = TextEditingController(text: widget.edit?.phone ?? '');
  late final _address = TextEditingController(text: widget.edit?.address ?? '');
  late String _role = widget.edit?.role ?? 'tech';

  /// 0 حساب جديد · 1 موظّف موجود.
  int _mode = 0;
  List<({int id, String username, String name})>? _employees;
  String? _employeesError;
  int? _empId;
  bool _busy = false;
  ({String name, String username, String password, String phone})? _created;

  bool get _editing => widget.edit != null;

  @override
  void dispose() {
    for (final c in [_fullName, _username, _password, _phone, _address]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadEmployees() async {
    if (_employees != null) return;
    final r = await FieldTeamApi.employees(company: widget.company);
    if (!mounted) return;
    final linked = {
      for (final s in widget.existing)
        if (s.employeeId != null) s.employeeId
    };
    setState(() {
      _employees = r.items?.where((e) => !linked.contains(e.id)).toList();
      _employeesError = r.items == null ? r.error : null;
    });
  }

  bool get _ok {
    if (_busy) return false;
    if (_editing) return _fullName.text.trim().isNotEmpty;
    if (_mode == 1) return _empId != null;
    return _fullName.text.trim().isNotEmpty && _username.text.trim().length >= 3 && _password.text.length >= 6;
  }

  Future<void> _save() async {
    if (!_ok) return;
    setState(() => _busy = true);
    final phone = _phone.text.trim();
    final address = _address.text.trim();
    if (_editing) {
      final r = await FieldTeamApi.updateStaff(widget.edit!.id, {
        'full_name': _fullName.text.trim(),
        'phone': phone,
        'address': address,
        'role': _role,
      }, company: widget.company);
      if (!mounted) return;
      setState(() => _busy = false);
      if (!r.ok) {
        showSheetSnack(context, r.error ?? tl('تعذّر الحفظ'), isError: true);
        return;
      }
      showSheetSnack(context, tl('حُفظ'));
      Navigator.of(context).pop(true);
      return;
    }
    if (_mode == 1) {
      final r = await FieldTeamApi.linkEmployee(
          employeeId: _empId!, role: _role, phone: phone, address: address, company: widget.company);
      if (!mounted) return;
      setState(() => _busy = false);
      if (r.error != null) {
        showSheetSnack(context, r.error!, isError: true);
        return;
      }
      showSheetSnack(context, tl('أُضيف الموظّف للفريق — يدخل التطبيق باسمه وكلمة مروره نفسيهما'));
      Navigator.of(context).pop(true);
      return;
    }
    final r = await FieldTeamApi.createOwn(
      fullName: _fullName.text.trim(),
      username: _username.text.trim(),
      password: _password.text,
      role: _role,
      phone: phone,
      address: address,
      company: widget.company,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.error != null) {
      showSheetSnack(context, r.error!, isError: true);
      return;
    }
    showSheetSnack(context, tl('أُنشئ الحساب'));
    setState(() => _created = (name: _fullName.text.trim(), username: _username.text.trim(), password: _password.text, phone: phone));
  }

  Future<void> _pickEmployee() async {
    await _loadEmployees();
    if (!mounted) return;
    final list = _employees ?? const <({int id, String username, String name})>[];
    final r = await showFieldPickSheet<int>(
      context,
      title: tl('الموظّف'),
      subtitle: tl('الموظّفون الفعّالون غير المضافين بعد'),
      icon: LucideIcons.users300,
      selected: _empId,
      empty: _employeesError ?? tl('لا موظّف متاح'),
      options: [
        for (final e in list) FieldPickOption<int>(value: e.id, label: e.name, sub: e.username, icon: LucideIcons.userRound300),
      ],
    );
    if (r != null && mounted) setState(() => _empId = r.value);
  }

  Future<void> _pickRole() async {
    final r = await showFieldPickSheet<String>(
      context,
      title: tl('نوع العمل'),
      subtitle: tl('ما يُسند له من المهامّ'),
      icon: LucideIcons.briefcase300,
      selected: _role,
      options: [for (final x in kFieldRoles) FieldPickOption<String>(value: x.key, label: x.label, icon: LucideIcons.hardHat300)],
    );
    if (r?.value != null && mounted) setState(() => _role = r!.value!);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final created = _created;
    if (created != null) {
      return DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.userCheck300,
          tint: AppTone.success.fill,
          tintBg: AppTone.success.softBg,
          title: tl('أُضيف للفريق'),
          subtitle: created.name,
          onClose: () => Navigator.of(context).pop(true),
        ),
        footer: SheetFooterBar(label: tl('تمّ'), icon: LucideIcons.check300, onPressed: () => Navigator.of(context).pop(true)),
        body: FieldCredentialsView(name: created.name, username: created.username, password: created.password, phone: created.phone),
      );
    }
    String? empName;
    for (final e in _employees ?? const <({int id, String username, String name})>[]) {
      if (e.id == _empId) empName = '${e.name} · ${e.username}';
    }
    final e = widget.edit;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: _editing ? LucideIcons.pencil300 : LucideIcons.userPlus300,
        title: _editing ? tl('تعديل: {0}', [e!.fullName]) : tl('إضافة للفريق'),
        subtitle: _editing
            ? e!.roleLabel
            : _mode == 0
                ? tl('حسابٌ يدخل تطبيق الفريق وحده — يُحسب من حدّ الموظّفين في باقتك')
                : tl('موظّفٌ عندك يدخل تطبيق الفريق بحسابه نفسه — بلا مقعدٍ جديد'),
        subtitleMaxLines: 2,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('field-staff-save'),
        label: _editing ? tl('حفظ') : tl('إضافة'),
        icon: _editing ? LucideIcons.check300 : LucideIcons.userPlus300,
        busy: _busy,
        enabled: _ok,
        onPressed: _ok ? _save : null,
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!_editing) ...[
          SheetSegmented(
            key: const ValueKey('field-staff-mode'),
            labels: [tl('حساب جديد'), tl('موظّف موجود')],
            icons: const [LucideIcons.userPlus300, LucideIcons.users300],
            selectedIndex: _mode,
            onSelect: (i) {
              setState(() => _mode = i);
              if (i == 1) unawaited(_loadEmployees());
            },
          ),
          const SizedBox(height: Sp.lg),
        ],
        if (!_editing && _mode == 1)
          SheetSection(
            label: tl('الموظّف'),
            footnote: tl('الموظّفون الفعّالون غير المضافين بعد'),
            child: FieldPickerBox(
              key: const ValueKey('field-staff-employee'),
              icon: LucideIcons.userRound300,
              text: empName,
              placeholder: _employees == null && _employeesError == null ? tl('جارٍ التحميل…') : tl('اختر موظّفاً'),
              onTap: _busy ? null : _pickEmployee,
            ),
          )
        else
          SheetSection(
            label: tl('الاسم الكامل'),
            child: FieldTextBox(
              key: const ValueKey('field-staff-name'),
              controller: _fullName,
              icon: LucideIcons.userRound300,
              hint: tl('مثلاً: أحمد علي'),
              maxLength: 190,
              onChanged: (_) => setState(() {}),
            ),
          ),
        if (!_editing && _mode == 0) ...[
          const SizedBox(height: Sp.md),
          SheetSection(
            label: tl('اسم الدخول'),
            footnote: tl('إنكليزيّ: حروف وأرقام و . _ - @'),
            child: FieldTextBox(
              key: const ValueKey('field-staff-username'),
              controller: _username,
              icon: LucideIcons.atSign300,
              hint: 'ahmed.tech',
              ltr: true,
              lowercase: true,
              maxLength: 100,
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(height: Sp.md),
          SheetSection(
            label: tl('كلمة المرور'),
            footnote: tl('6 أحرف على الأقلّ، أو اقترح واحدةً بالزرّ'),
            child: FieldTextBox(
              key: const ValueKey('field-staff-password'),
              controller: _password,
              icon: LucideIcons.keyRound300,
              hint: '••••••',
              ltr: true,
              maxLength: 128,
              onChanged: (_) => setState(() {}),
              trailing: _SuggestButton(onTap: () => setState(() => _password.text = fieldSuggestPassword())),
            ),
          ),
        ],
        const SizedBox(height: Sp.md),
        SheetSection(
          label: tl('نوع العمل'),
          child: FieldPickerBox(
            key: const ValueKey('field-staff-role'),
            icon: LucideIcons.briefcase300,
            text: fieldRoleLabel(_role),
            placeholder: tl('نوع العمل'),
            onTap: _busy ? null : _pickRole,
          ),
        ),
        const SizedBox(height: Sp.md),
        SheetSection(
          label: tl('الهاتف'),
          child: FieldTextBox(
            key: const ValueKey('field-staff-phone'),
            controller: _phone,
            icon: LucideIcons.phone300,
            hint: '07XX XXX XXXX',
            ltr: true,
            keyboardType: TextInputType.phone,
            maxLength: 24,
          ),
        ),
        const SizedBox(height: Sp.md),
        SheetSection(
          label: tl('العنوان'),
          child: FieldTextBox(
            key: const ValueKey('field-staff-address'),
            controller: _address,
            icon: LucideIcons.mapPin300,
            hint: tl('المنطقة أو الحيّ'),
            maxLength: 255,
          ),
        ),
      ]),
    );
  }
}

/// «اقترح كلمة مرور».
class _SuggestButton extends StatelessWidget {
  const _SuggestButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Tooltip(
      message: tl('اقترح كلمة مرور'),
      child: InkWell(
        key: const ValueKey('field-suggest-password'),
        borderRadius: BorderRadius.circular(R.sm),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(LucideIcons.sparkles300, size: 18, color: AppColors.brand),
        ),
      ),
    );
  }
}

/// كلمة مرور حسابٍ ميدانيّ: يخرج من كلّ أجهزته ويدخل بالجديدة — ثمّ بياناته للنسخ أو الواتساب.
class FieldPasswordSheet extends StatefulWidget {
  const FieldPasswordSheet({super.key, required this.staff, this.company});
  final FieldStaff staff;

  /// شركة القسم في «كل الشركات» (null ⇒ المفتوحة).
  final String? company;

  @override
  State<FieldPasswordSheet> createState() => _FieldPasswordSheetState();
}

class _FieldPasswordSheetState extends State<FieldPasswordSheet> {
  final _password = TextEditingController();
  bool _busy = false;
  bool _saved = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || _password.text.length < 6) return;
    setState(() => _busy = true);
    final r = await FieldTeamApi.updateStaff(widget.staff.id, {'password': _password.text}, company: widget.company);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showSheetSnack(context, r.error ?? tl('تعذّر الحفظ'), isError: true);
      return;
    }
    showSheetSnack(context, tl('تغيّرت كلمة المرور — خرج من أجهزته، ويدخل بالجديدة'));
    setState(() => _saved = true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = widget.staff;
    if (_saved && (s.username ?? '').isNotEmpty) {
      return DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.keyRound300,
          tint: AppTone.success.fill,
          tintBg: AppTone.success.softBg,
          title: tl('كلمة مرور {0}', [s.fullName]),
          subtitle: tl('تغيّرت — أرسلها له'),
          onClose: () => Navigator.of(context).pop(true),
        ),
        footer: SheetFooterBar(label: tl('تمّ'), icon: LucideIcons.check300, onPressed: () => Navigator.of(context).pop(true)),
        body: FieldCredentialsView(name: s.fullName, username: s.username!, password: _password.text, phone: s.phone),
      );
    }
    final ok = !_busy && _password.text.length >= 6;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.keyRound300,
        title: tl('كلمة مرور {0}', [s.fullName]),
        subtitle: tl('يخرج من كلّ أجهزته ويدخل بالجديدة'),
        onClose: () => Navigator.of(context).pop(_saved),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('field-password-save'),
        label: tl('حفظ'),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: ok,
        onPressed: ok ? _save : null,
      ),
      body: SheetSection(
        label: tl('كلمة المرور الجديدة'),
        footnote: tl('6 أحرف على الأقلّ'),
        child: FieldTextBox(
          key: const ValueKey('field-password-new'),
          controller: _password,
          icon: LucideIcons.keyRound300,
          hint: '••••••',
          ltr: true,
          maxLength: 128,
          onChanged: (_) => setState(() {}),
          trailing: _SuggestButton(onTap: () => setState(() => _password.text = fieldSuggestPassword())),
        ),
      ),
    );
  }
}

// ─────────── حركات الفريق والشخص (٢٦ نوفمبر — المالك: «عرض حركات كل موظف ونوعها وعددها») ───────────

AppTone _moveTone(String m) => switch (m) {
      'done' => AppTone.success,
      'failed' => AppTone.danger,
      'paused' => AppTone.warning,
      'working' || 'on_way' => AppTone.info,
      'assigned' => AppTone.brand,
      _ => AppTone.neutral,
    };

/// شارات العدّ بنوع الحركة (غير الصفر، بترتيبٍ ثابت).
class _MovePills extends StatelessWidget {
  const _MovePills({required this.counts});
  final Map<String, int> counts;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final list = [
      for (final m in kFieldMoves)
        if ((counts[m] ?? 0) > 0) m
    ];
    if (list.isEmpty) return Text(tl('لا حركات في هذه الفترة'), style: AppType.micro(color: AppColors.textMid));
    return Wrap(spacing: Sp.x6, runSpacing: 4, children: [
      for (final m in list) FieldPill(label: '${kFieldMoveLabels[m]} ${counts[m]}', tone: _moveTone(m)),
    ]);
  }
}

/// «حركات الفريق»: لكلّ شخصٍ عدد حركاته بنوعها في الفترة (الأكثر أوّلاً) — والنقر يفتح حركاته.
class FieldTeamMovesCard extends StatefulWidget {
  const FieldTeamMovesCard({super.key, required this.onOpen, this.company});
  final void Function(int id, String name) onOpen;

  /// شركة القسم في «كل الشركات» (null ⇒ المفتوحة).
  final String? company;

  @override
  State<FieldTeamMovesCard> createState() => _FieldTeamMovesCardState();
}

class _FieldTeamMovesCardState extends State<FieldTeamMovesCard> {
  FieldPeriod _period = FieldPeriod.today;
  List<FieldTeamMoves>? _items;
  String? _error;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final seq = ++_seq;
    final r = await FieldTeamApi.teamActivity(_period, company: widget.company);
    if (!mounted || seq != _seq) return;
    setState(() {
      _items = r.items ?? _items;
      _error = r.items == null ? r.error : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final items = _items;
    return FieldCard(
      key: const ValueKey('field-team-moves'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FieldSectionHead(
            icon: LucideIcons.activity300, tone: AppTone.info, title: tl('حركات الفريق'), desc: tl('ما فعله كلّ شخصٍ وعدده — اضغط اسمه لتفاصيله')),
        const SizedBox(height: Sp.md),
        SheetSegmented(
          key: const ValueKey('field-moves-period'),
          labels: [for (final p in FieldPeriod.values) p.label],
          selectedIndex: _period.index,
          onSelect: (i) {
            setState(() => _period = FieldPeriod.values[i]);
            unawaited(_load());
          },
        ),
        const SizedBox(height: Sp.md),
        if (items == null && _error == null)
          const Padding(padding: EdgeInsets.all(Sp.md), child: Center(child: CircularProgressIndicator()))
        else if (items == null)
          Text(_error ?? tl('تعذّر جلب الحركات'), style: AppType.muted(color: AppColors.textMid))
        else if (items.isEmpty)
          Text(tl('لا أحد في الفريق بعد'), style: AppType.muted(color: AppColors.textMid))
        else
          for (final (i, r) in items.indexed) ...[
            if (i > 0) Divider(height: Sp.lg, color: AppColors.border),
            InkWell(
              key: ValueKey('field-moves-row-${r.staffId}'),
              borderRadius: BorderRadius.circular(R.md),
              onTap: r.deleted ? null : () => widget.onOpen(r.staffId, r.fullName),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  FieldAvatar(name: r.fullName.isEmpty ? '؟' : r.fullName, size: 32),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Wrap(spacing: Sp.x6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                        Text(iso(r.fullName.isEmpty ? tl('محذوف') : r.fullName), style: AppType.bodyStrong(color: AppColors.textHi)),
                        if (r.deleted) Text(tl('(حُذف)'), style: AppType.micro(color: AppColors.textMid)),
                        if (!r.deleted && !r.isActive) Text(tl('(موقوف)'), style: AppType.micro(color: AppColors.textMid)),
                        Text(tl('{0} حركة', [r.total]), style: AppType.micro(color: AppColors.textMid)),
                      ]),
                      const SizedBox(height: 4),
                      _MovePills(counts: r.counts),
                    ]),
                  ),
                ]),
              ),
            ),
          ],
      ]),
    );
  }
}

/// حركات شخص: بنوع الحركة وبنوع المهمّة، ثمّ القائمة بالوقت (صفحاتٌ من ٣٠).
class FieldActivitySheet extends StatefulWidget {
  const FieldActivitySheet({super.key, required this.staffId, required this.name, this.company});
  final int staffId;
  final String name;

  /// شركة القسم في «كل الشركات» (null ⇒ المفتوحة).
  final String? company;

  @override
  State<FieldActivitySheet> createState() => _FieldActivitySheetState();
}

class _FieldActivitySheetState extends State<FieldActivitySheet> {
  FieldPeriod _period = FieldPeriod.week;
  FieldStaffActivity? _first;
  List<FieldMove> _items = const [];
  bool _hasMore = false;
  int _next = 0;
  bool _loading = true;
  bool _more = false;
  String? _error;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    final r = await FieldTeamApi.staffActivity(widget.staffId, _period, company: widget.company);
    if (!mounted || seq != _seq) return;
    setState(() {
      _loading = false;
      final d = r.data;
      if (d == null) {
        _error = r.error;
        return;
      }
      _first = d;
      _items = d.items;
      _hasMore = d.hasMore;
      _next = d.nextOffset;
    });
  }

  Future<void> _loadMore() async {
    if (_more || !_hasMore) return;
    setState(() => _more = true);
    final seq = _seq;
    final r = await FieldTeamApi.staffActivity(widget.staffId, _period, offset: _next, company: widget.company);
    if (!mounted || seq != _seq) return;
    setState(() {
      _more = false;
      final d = r.data;
      if (d == null) return;
      final seen = {for (final m in _items) m.id};
      _items = [..._items, ...d.items.where((m) => !seen.contains(m.id))];
      _hasMore = d.hasMore;
      _next = d.nextOffset;
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final f = _first;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.activity300,
        title: tl('حركات {0}', [widget.name]),
        subtitle: tl('ما استلمه وما فعله في كلّ مهمّة، بعدده ونوعه'),
        subtitleMaxLines: 2,
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(key: const ValueKey('field-activity'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SheetSegmented(
          key: const ValueKey('field-activity-period'),
          labels: [for (final p in FieldPeriod.values) p.label],
          selectedIndex: _period.index,
          onSelect: (i) {
            setState(() => _period = FieldPeriod.values[i]);
            unawaited(_load());
          },
        ),
        const SizedBox(height: Sp.md),
        if (_loading)
          const Padding(padding: EdgeInsets.all(Sp.xl), child: Center(child: CircularProgressIndicator()))
        else if (_error != null || f == null)
          Text(_error ?? tl('تعذّر جلب الحركات'), style: AppType.muted(color: AppColors.textMid))
        else ...[
          FieldCard(
            key: const ValueKey('field-activity-counts'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(tl('بنوع الحركة ({0})', [f.total ?? 0]), style: AppType.bodyStrong(color: AppColors.textHi)),
              const SizedBox(height: Sp.sm),
              _MovePills(counts: f.counts ?? const {}),
              if ((f.byType ?? const []).isNotEmpty) ...[
                const SizedBox(height: Sp.md),
                Divider(height: 1, color: AppColors.border),
                const SizedBox(height: Sp.md),
                Text(tl('بنوع المهمّة'), style: AppType.bodyStrong(color: AppColors.textHi)),
                const SizedBox(height: Sp.sm),
                for (final ty in f.byType!) ...[
                  Container(
                    padding: const EdgeInsets.all(Sp.sm + 2),
                    decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        Expanded(
                            child: Text(iso(ty.name),
                                maxLines: 3, style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700))),
                        Text(tl('{0} حركة', [ty.total]), style: AppType.micro(color: AppColors.textMid)),
                      ]),
                      const SizedBox(height: 4),
                      _MovePills(counts: ty.counts),
                    ]),
                  ),
                  const SizedBox(height: Sp.x6),
                ],
              ],
            ]),
          ),
          const SizedBox(height: Sp.md),
          FieldCard(
            key: const ValueKey('field-activity-list'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              FieldSectionHead(icon: LucideIcons.clock300, tone: AppTone.neutral, title: tl('الحركات')),
              const SizedBox(height: Sp.sm),
              if (_items.isEmpty)
                Text(tl('لا حركات في هذه الفترة'), style: AppType.muted(color: AppColors.textMid))
              else
                for (final (i, m) in _items.indexed) ...[
                  if (i > 0) Divider(height: Sp.lg, color: AppColors.border),
                  Row(key: ValueKey('field-move-${m.id}'), crossAxisAlignment: CrossAxisAlignment.start, children: [
                    FieldPill(label: m.moveLabel, tone: _moveTone(m.move)),
                    const SizedBox(width: Sp.sm),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(iso(m.taskTitle), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
                        Text(
                          isoJoin([
                            if ((m.subscriberName ?? '').isNotEmpty) m.subscriberName!,
                            if ((m.typeName ?? '').isNotEmpty) m.typeName!,
                            if ((m.by ?? '').isNotEmpty) tl('بيد {0}', [m.by]),
                            fieldAgo(m.createdAt),
                          ], ' · '),
                          style: AppType.micro(color: AppColors.textMid),
                        ),
                        if (m.holdUntil != null)
                          Text(tl('إلى {0}', [fieldAtText(m.holdUntil)]),
                              style: AppType.micro(color: AppColors.warningOnSoft).copyWith(fontWeight: FontWeight.w700)),
                        if ((m.note ?? '').isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(m.note!, style: AppType.label(color: AppColors.textBody).copyWith(height: 1.55)),
                        ],
                      ]),
                    ),
                  ]),
                ],
              if (_hasMore)
                Center(
                  child: TextButton(
                    key: const ValueKey('field-activity-more'),
                    onPressed: _more ? null : _loadMore,
                    child: _more
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(tl('عرض المزيد'), style: AppType.label(color: AppColors.brand)),
                  ),
                ),
            ]),
          ),
        ],
      ]),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/field_team_api.dart';
import '../../core/util/bidi.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../services/merged_mode.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'field_team_widgets.dart';
import '../../services/employee_visibility.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

// ٢٦ نوفمبر: ومعه رقمه (لكلمة مروره) وموقعه المحفوظ (يصل الفنّي زرّ الخريطة) — والرقم الثاني يُكمّله الخادم إن كان محفوظاً
typedef _Picked = FieldSearchHit;

/// «مهمّة جديدة» (الموقع NewTaskSheet): صيانة، تركيب، أو زيارة مشترك — تُسند لشخصٍ الآن أو لاحقاً. المشترك من مشتركيه افتراضاً
/// (المالك ٢٣ نوفمبر: «اختيار المشترك يكدر الوكيل يختار من ضمن مشتركينه مو يكتبه كتابه، الافتراضي من مشتركينه او يعطي تفاصيل اخرى»)،
/// والمختار بلا هاتف ⇒ «هاتفه للتواصل». تُرجع true إن أُنشئت.
class FieldNewTaskSheet extends StatefulWidget {
  const FieldNewTaskSheet({super.key, this.company});

  /// شركة القسم في «كل الشركات» (null ⇒ المفتوحة) — تُلتقط لحظة فتح الورقة. لها: مهمّةٌ عامّة بلا مشترك (البحث في مشتركي
  /// المفتوحة لا يُوجَّه، والخادم يرفض كائن المشترك موجَّهاً) — مهمّة مشتركها من صفحته بـ«أرسل للصيانة».
  final String? company;

  @override
  State<FieldNewTaskSheet> createState() => _FieldNewTaskSheetState();
}

class _FieldNewTaskSheetState extends State<FieldNewTaskSheet> {
  final _title = TextEditingController();
  final _address = TextEditingController();
  final _details = TextEditingController();
  final _term = TextEditingController();
  final _pickedPhone = TextEditingController();
  final _subName = TextEditingController();
  final _subUser = TextEditingController();
  final _subPhone = TextEditingController();
  final _subPhone2 = TextEditingController();

  /// يوزر المشترك المختار وكلمة مروره للفنّي (٢٦ نوفمبر — «امكان عند فتح التكت ارسال معلومات اليوزر والباسورد»).
  bool _sendCreds = false;

  List<FieldType> _types = const [];
  List<FieldStaff> _staff = const [];
  int? _typeId;
  int? _staffId;

  /// 0 من مشتركيك · 1 تفاصيل أخرى.
  int _subMode = 0;
  _Picked? _picked;
  List<_Picked> _hits = const [];
  bool _searching = false;
  String? _searchError;
  Timer? _debounce;
  int _searchSeq = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLists());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final c in [_title, _address, _details, _term, _pickedPhone, _subName, _subUser, _subPhone, _subPhone2]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadLists() async {
    final (types, staff) = await (FieldTeamApi.types(company: widget.company), FieldTeamApi.staff(company: widget.company)).wait;
    if (!mounted) return;
    setState(() {
      _types = (types.items ?? const <FieldType>[]).where((t) => t.isActive).toList();
      _staff = (staff.items ?? const <FieldStaff>[]).where((s) => s.isActive).toList();
    });
  }

  void _onTerm(String v) {
    _debounce?.cancel();
    final t = v.trim();
    if (t.length < 2) {
      _searchSeq++;
      setState(() {
        _hits = const [];
        _searching = false;
        _searchError = null;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 300), () => unawaited(_search(t)));
  }

  Future<void> _search(String t) async {
    final seq = ++_searchSeq;
    final r = await FieldTeamApi.searchSubscribers(t);
    if (!mounted || seq != _searchSeq) return;
    setState(() {
      _searching = false;
      _searchError = r.items == null ? r.error : null;
      _hits = r.items ?? const <FieldSearchHit>[];
    });
  }

  FieldSubscriber? _subscriber() {
    if (_subMode == 0) {
      final p = _picked;
      if (p == null) return null;
      final phone = (p.phone ?? '').trim().isNotEmpty ? p.phone!.trim() : _pickedPhone.text.trim();
      return FieldSubscriber(name: p.name, username: p.username, phone: phone.isEmpty ? null : phone, idx: p.idx);
    }
    final name = _subName.text.trim();
    final user = _subUser.text.trim();
    final phone = _subPhone.text.trim();
    final phone2 = _subPhone2.text.trim();
    if (name.isEmpty && user.isEmpty && phone.isEmpty && phone2.isEmpty) return null;
    return FieldSubscriber(
      name: name.isEmpty ? null : name,
      username: user.isEmpty ? null : user,
      phone: phone.isEmpty ? null : phone,
      phone2: phone2.isEmpty ? null : phone2,
    );
  }

  bool get _ready => !_busy && (_title.text.trim().isNotEmpty || _typeId != null);

  Future<void> _submit() async {
    if (!_ready) return;
    setState(() => _busy = true);
    final staffId = _staffId;
    final routed = widget.company != null;
    final picked = !routed && _subMode == 0 ? _picked : null;
    String? password;
    if (picked != null && _sendCreds && (picked.idx ?? '').isNotEmpty) {
      password = await FieldTeamApi.subscriberPassword(picked.idx!);
      if (!mounted) return;
      if ((password ?? '').isEmpty) {
        setState(() => _busy = false);
        showSheetSnack(context, tl('تعذّرت قراءة كلمة مرور المشترك — أطفئ «أرسل يوزره وكلمة مروره» أو أعد المحاولة'), isError: true);
        return;
      }
    }
    final r = await FieldTeamApi.createTask(
      title: _title.text,
      typeId: _typeId,
      staffId: staffId,
      subscriber: routed ? null : _subscriber(),
      address: _address.text,
      details: _details.text,
      location: picked?.location,
      password: password,
      company: widget.company,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.error != null) {
      showSheetSnack(context, r.error!, isError: true);
      return;
    }
    showSheetSnack(context, staffId != null ? tl('أُنشئت المهمّة وأُسندت — وصل الفنّي إشعارها') : tl('أُنشئت المهمّة — بانتظار إسنادك'));
    Navigator.of(context).pop(true);
  }

  Future<void> _pickType() async {
    final r = await showFieldPickSheet<int>(
      context,
      title: tl('النوع'),
      subtitle: tl('أنواع المهامّ ومن تُسند له تلقائيّاً — من «الأنواع»'),
      icon: LucideIcons.clipboardList300,
      selected: _typeId,
      options: [
        FieldPickOption<int>(value: null, label: tl('بلا نوع'), icon: LucideIcons.minus300),
        for (final t in _types) FieldPickOption<int>(value: t.id, label: t.name, icon: LucideIcons.clipboardList300),
      ],
    );
    if (r != null && mounted) setState(() => _typeId = r.value);
  }

  Future<void> _pickStaff() async {
    final r = await showFieldPickSheet<int>(
      context,
      title: tl('إسناد إلى'),
      subtitle: tl('يصل الفنّي إشعارها فوراً — أو اتركها بانتظار إسنادك'),
      icon: LucideIcons.userCheck300,
      selected: _staffId,
      options: [
        FieldPickOption<int>(value: null, label: tl('لاحقاً (بانتظار الإسناد)'), icon: LucideIcons.hourglass300),
        for (final s in _staff)
          FieldPickOption<int>(
            value: s.id,
            label: s.fullName,
            sub: s.activeTasks > 0 ? tl('{0} · عنده {1} جارية', [s.roleLabel, s.activeTasks]) : s.roleLabel,
            icon: LucideIcons.hardHat300,
          ),
      ],
    );
    if (r != null && mounted) setState(() => _staffId = r.value);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    String? typeName;
    for (final t in _types) {
      if (t.id == _typeId) typeName = t.name;
    }
    String? staffName;
    for (final s in _staff) {
      if (s.id == _staffId) staffName = s.fullName;
    }
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.clipboardPlus300,
        // شركة القسم باسمها في الرأس — لا تُنشأ لشركةٍ وهو يظنّها غيرها
        title: MergedOps.withCompany(tl('مهمّة جديدة'), widget.company),
        subtitle: tl('صيانة، تركيب، أو زيارة مشترك — تُسند لشخصٍ الآن أو لاحقاً'),
        subtitleMaxLines: 2,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('field-new-submit'),
        label: tl('إنشاء'),
        icon: LucideIcons.plus300,
        busy: _busy,
        enabled: _ready,
        onPressed: _ready ? _submit : null,
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SheetSection(
          label: tl('المهمّة باختصار'),
          child: FieldTextBox(
            key: const ValueKey('field-new-title'),
            controller: _title,
            icon: LucideIcons.clipboardList300,
            hint: tl('مثلاً: الخطّ مقطوع — بدّل الكونكتر'),
            maxLength: 160,
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: Sp.md),
        SheetSection(
          label: tl('النوع'),
          child: FieldPickerBox(
            key: const ValueKey('field-new-type'),
            icon: LucideIcons.tag300,
            text: typeName,
            placeholder: _types.isEmpty ? tl('بلا نوع — أضف الأنواع من «الأنواع»') : tl('بلا نوع'),
            onTap: _busy ? null : _pickType,
          ),
        ),
        const SizedBox(height: Sp.md),
        SheetSection(
          label: tl('إسناد إلى'),
          child: FieldPickerBox(
            key: const ValueKey('field-new-staff'),
            icon: LucideIcons.userCheck300,
            text: staffName,
            placeholder: tl('لاحقاً (بانتظار الإسناد)'),
            onTap: _busy ? null : _pickStaff,
          ),
        ),
        const SizedBox(height: Sp.lg),
        if (widget.company == null)
          _subscriberSection()
        else
          FieldNote(
            key: const ValueKey('field-new-routed-sub'),
            icon: LucideIcons.userRound300,
            text: tl('مهمّة المشترك لهذه الشركة من صفحته ← «أرسل للصيانة»'),
          ),
        const SizedBox(height: Sp.lg),
        SheetSection(
          label: tl('العنوان السكنيّ'),
          child: FieldTextBox(
            key: const ValueKey('field-new-address'),
            controller: _address,
            icon: LucideIcons.mapPin300,
            hint: tl('الحيّ، الشارع، أقرب دالّة'),
            maxLength: 255,
          ),
        ),
        const SizedBox(height: Sp.md),
        SheetSection(
          label: tl('التفاصيل'),
          child: FieldTextBox(
            key: const ValueKey('field-new-details'),
            controller: _details,
            icon: LucideIcons.fileText300,
            hint: tl('ما يحتاج الفنّي أن يعرفه قبل أن يصل'),
            minLines: 3,
            maxLines: 6,
            maxLength: 2000,
          ),
        ),
      ]),
    );
  }

  Widget _subscriberSection() {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(LucideIcons.userRound300, size: 16, color: AppColors.brand),
          const SizedBox(width: Sp.x6),
          Text(tl('المشترك'), style: AppType.labelBold(color: AppColors.textHi)),
        ]),
        const SizedBox(height: Sp.sm),
        SheetSegmented(
          key: const ValueKey('field-new-sub-mode'),
          labels: [tl('من مشتركيك'), tl('تفاصيل أخرى')],
          selectedIndex: _subMode,
          onSelect: (i) => setState(() => _subMode = i),
        ),
        const SizedBox(height: Sp.md),
        if (_subMode == 0) ..._pickMode() else ..._otherMode(),
      ]),
    );
  }

  List<Widget> _pickMode() {
    final p = _picked;
    if (p != null) {
      return [
        Container(
          key: const ValueKey('field-new-picked'),
          padding: const EdgeInsets.all(Sp.md),
          decoration: BoxDecoration(
            color: AppColors.brandSoftBg,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.brandSoftBorder),
          ),
          child: Row(children: [
            FieldAvatar(name: p.name, size: 40),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(iso(Sees.nameOf(p.name, p.username)), style: AppType.bodyBold(color: AppColors.textHi)),
                Text(isoJoin([if (Sees.usernames) p.username, if (Sees.phones && (p.phone ?? '').isNotEmpty) p.phone!], ' · '),
                    style: AppType.micro(color: AppColors.textMid)),
              ]),
            ),
            TextButton(
              key: const ValueKey('field-new-picked-change'),
              onPressed: () => setState(() {
                _picked = null;
                _pickedPhone.clear();
                _sendCreds = false;
              }),
              child: Text(tl('تغيير'), style: AppType.label(color: AppColors.brand).copyWith(fontWeight: FontWeight.w700)),
            ),
          ]),
        ),
        const SizedBox(height: Sp.sm),
        Wrap(key: const ValueKey('field-new-picked-extras'), spacing: Sp.md, runSpacing: 4, children: [
          if (p.location != null)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(LucideIcons.mapPin300, size: 14, color: AppColors.success),
              const SizedBox(width: 4),
              Text(tl('موقعه المحفوظ يصل الفنّي'), style: AppType.micro(color: AppColors.success).copyWith(fontWeight: FontWeight.w700)),
            ]),
          Text(tl('رقمه الثاني يُضاف إن كان محفوظاً'), style: AppType.micro(color: AppColors.textMid)),
        ]),
        if ((p.idx ?? '').isNotEmpty) ...[
          const SizedBox(height: Sp.sm),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
            decoration: Look.decor(BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: AppColors.border),
            )),
            child: Row(children: [
              Icon(LucideIcons.keyRound300, size: 18, color: AppColors.brand),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tl('أرسل يوزره وكلمة مروره للفنّي'),
                      style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
                  Text(tl('يراها الفنّي في المهمّة وحدها، وتُمحى حين تُنجز'), style: AppType.micro(color: AppColors.textMid)),
                ]),
              ),
              Switch(key: const ValueKey('field-new-creds'), value: _sendCreds, onChanged: (v) => setState(() => _sendCreds = v)),
            ]),
          ),
        ],
        if ((p.phone ?? '').isEmpty) ...[
          const SizedBox(height: Sp.md),
          SheetSection(
            label: tl('هاتفه للتواصل (اختياريّ)'),
            footnote: tl('لا رقم له في الساس — يصل الفنّي إن كتبته'),
            child: FieldTextBox(
              key: const ValueKey('field-new-picked-phone'),
              controller: _pickedPhone,
              icon: LucideIcons.phone300,
              hint: '07XX XXX XXXX',
              ltr: true,
              keyboardType: TextInputType.phone,
              maxLength: 24,
            ),
          ),
        ],
      ];
    }
    final q = _term.text.trim();
    return [
      FieldTextBox(
        key: const ValueKey('field-new-search'),
        controller: _term,
        icon: LucideIcons.search300,
        hint: tl('الاسم، اسم الدخول، أو الهاتف'),
        onChanged: _onTerm,
      ),
      const SizedBox(height: Sp.sm),
      if (q.length < 2)
        Text(tl('اكتب حرفين أو أكثر لتظهر مشتركيك'), style: AppType.micro(color: AppColors.textMid))
      else if (_searching)
        Text(tl('جارٍ البحث في مشتركيك…'), style: AppType.micro(color: AppColors.textMid))
      else if (_searchError != null)
        Text(_searchError!, style: AppType.micro(color: AppColors.error))
      else if (_hits.isEmpty)
        Text(tl('لا مشترك بهذا البحث — إن لم يكن من مشتركيك اختر «تفاصيل أخرى».'),
            style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.55))
      else
        Container(
          decoration: Look.decor(BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.border),
          )),
          child: Column(children: [
            for (final (i, h) in _hits.indexed) ...[
              if (i > 0) Divider(height: 1, color: AppColors.border),
              InkWell(
                key: ValueKey('field-new-hit-${h.username}'),
                onTap: () => setState(() {
                  _picked = h;
                  _hits = const [];
                  _term.clear();
                }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm + 2),
                  child: Row(children: [
                    FieldAvatar(name: h.name, size: 34),
                    const SizedBox(width: Sp.md),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(iso(Sees.nameOf(h.name, h.username)), style: AppType.bodyStrong(color: AppColors.textHi)),
                        Text(isoJoin([if (Sees.usernames) h.username, if (Sees.phones && (h.phone ?? '').isNotEmpty) h.phone!], ' · '),
                            style: AppType.micro(color: AppColors.textMid)),
                      ]),
                    ),
                  ]),
                ),
              ),
            ],
          ]),
        ),
    ];
  }

  List<Widget> _otherMode() => [
        SheetSection(
          label: tl('الاسم'),
          child: FieldTextBox(
            key: const ValueKey('field-new-sub-name'),
            controller: _subName,
            icon: LucideIcons.userRound300,
            hint: tl('اسم المشترك أو الزبون'),
            maxLength: 190,
          ),
        ),
        const SizedBox(height: Sp.md),
        SheetSection(
          label: tl('الهاتف'),
          child: FieldTextBox(
            key: const ValueKey('field-new-sub-phone'),
            controller: _subPhone,
            icon: LucideIcons.phone300,
            hint: '07XX XXX XXXX',
            ltr: true,
            keyboardType: TextInputType.phone,
            maxLength: 24,
          ),
        ),
        const SizedBox(height: Sp.md),
        SheetSection(
          label: tl('الرقم الثاني (اختياريّ)'),
          child: FieldTextBox(
            key: const ValueKey('field-new-sub-phone2'),
            controller: _subPhone2,
            icon: LucideIcons.phone300,
            hint: '07XX XXX XXXX',
            ltr: true,
            keyboardType: TextInputType.phone,
            maxLength: 24,
          ),
        ),
        const SizedBox(height: Sp.md),
        SheetSection(
          label: tl('اسم الدخول (اختياريّ)'),
          child: FieldTextBox(
            key: const ValueKey('field-new-sub-user'),
            controller: _subUser,
            icon: LucideIcons.atSign300,
            hint: 'user@sas',
            ltr: true,
            maxLength: 190,
          ),
        ),
      ];
}

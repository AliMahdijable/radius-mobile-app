import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/account_api.dart';
import '../api/subscriber_edits_api.dart';
import '../core/util/bidi.dart';
import '../core/util/format.dart';
import '../core/widgets/app_sheet.dart';
import '../core/widgets/design_sheet.dart';
import '../core/widgets/sheet_scaffold.dart';
import '../services/auth_storage.dart';
import '../services/linked_companies.dart';
import '../theme/colors.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «اسمك في السجلات» (المالك ٢٠ نوفمبر: «المدير من يسوي الحركه تظهر باسمه نكدر نخلي اسم مستعار للمدير… بدل admin@»): حين ينفّذ
/// صاحب الصفحة بنفسه تظهر العمليّة بهذا الاسم بدل يوزر الساس (سجلّ العمليّات، آخر العمليّات، كشف المشترك، سجلّ التعديلات)؛
/// الموظّفون بأسمائهم كما كانوا. لصاحب الصفحة وحده (الخادم يردّ الموظّف بـ403، والإعدادات تريه الصفّ مقفلاً). كقسم الموقع
/// (`LogNameSection` في Settings.tsx).
///
/// ١٩ ديسمبر (المالك: «كل صفحه منفصله مو احسن او خيار يعمهه على الكل»): لكلّ صفحةٍ اسمها كما كان، ومعه «طبّقه على كل صفحاتي»
/// لمن بحسابه صفحتان فأكثر يديرها؛ و«يظهر الآن» يقول ما يظهر فعلاً — اسمه في «أصدره» بالوصل حين لا يكتب هنا.
Future<void> showManagerAliasSheet(BuildContext context) {
  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => const ManagerAliasSheet(),
  );
}

class ManagerAliasSheet extends StatefulWidget {
  const ManagerAliasSheet({super.key});

  @override
  State<ManagerAliasSheet> createState() => _ManagerAliasSheetState();
}

class _ManagerAliasSheetState extends State<ManagerAliasSheet> {
  final _ctrl = TextEditingController();
  bool _loading = true;
  String? _loadError;
  String? _current;

  /// ما يظهر الآن حين لا اسم هنا: اسمه في «أصدره» بالوصل (الخادم) — وإلّا يوزر الصفحة.
  String? _shown;
  String _login = '';

  /// «طبّقه على كل صفحاتي»، وكم صفحةً يديرها الحساب (الخيار لاثنتين فأكثر).
  bool _all = false;
  int _ownPages = 0;
  bool _busy = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _load();
    AuthStorage.readAdminUsername().then((u) {
      if (mounted) setState(() => _login = (u ?? '').trim());
    });
    _loadPages();
  }

  /// صفحات الحساب التي يديرها (لا روابط الموظّف) — من قائمة «شركاتي» نفسها؛ تعذّرت ⇒ لا خيار.
  void _loadPages() {
    if (!LinkedCompanies.ownerSession) return;
    int own() => (LinkedCompanies.items.value ?? const <LinkedCompany>[]).where((c) => !c.isEmployee).length;
    _ownPages = own();
    LinkedCompanies.ensureFresh().then((_) {
      if (mounted && own() != _ownPages) setState(() => _ownPages = own());
    });
  }

  bool get _canAll => _ownPages >= 2;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    final r = await ManagerAliasApi.get();
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (r.ok) {
        _current = r.alias;
        _shown = r.shown;
        _ctrl.text = r.alias ?? '';
      } else {
        _loadError = (r.message ?? '').trim().isEmpty ? tl('تعذّرت قراءة الاسم') : r.message!.trim();
      }
    });
  }

  bool get _changed => _ctrl.text.trim() != (_current ?? '');

  /// «كل صفحاتي» يحفظ ولو لم يتغيّر الحقل: الاسم نفسه يُكتب في بقيّة الصفحات.
  bool get _canSave => _changed || (_all && _canAll);

  /// [next] فارغ ⇒ يُمسح الاسم (ترجع العمليّات بيوزر الصفحة).
  Future<void> _save(String next) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _saveError = null;
    });
    final r = await ManagerAliasApi.save(next);
    if (!mounted) return;
    if (!r.ok) {
      setState(() {
        _busy = false;
        _saveError = (r.message ?? '').trim().isEmpty ? tl('تعذّر الحفظ') : r.message!.trim();
      });
      return;
    }
    // هذه الصفحة حُفظت أوّلاً (كما كانت دائماً)، ثمّ بقيّة صفحات الحساب — تعذّرها لا يُرجع ما حُفظ هنا ويُقال صراحةً
    final all = _all && _canAll ? await AccountApi.setManagerAliasAll(next) : null;
    if (!mounted) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    Navigator.of(context).pop();
    if (overlay == null) return;
    if (all == null) {
      showSheetSnackOn(
        overlay,
        r.alias != null ? tl('حُفظ — تظهر عمليّاتك باسم «{0}»', [r.alias]) : tl('رجعت عمليّاتك تظهر بيوزر الصفحة'),
      );
      return;
    }
    if (!all.ok) {
      showSheetSnackOn(overlay, tl('حُفظ لهذه الصفحة — وتعذّر على بقيّة صفحاتك: {0}', [all.message ?? tl('أعد المحاولة')]),
          isError: true, duration: const Duration(seconds: 5));
      return;
    }
    if (all.pages <= 1) {
      showSheetSnackOn(overlay, tl('حُفظ لهذه الصفحة — لا صفحات أخرى مرتبطة بحسابك'));
      return;
    }
    final n = arPages(all.pages);
    final msg = r.alias != null ? tl('حُفظ — تظهر عمليّاتك باسم «{0}» في {1}', [r.alias, n]) : tl('مُسح الاسم من {0} — ترجع عمليّاتك بيوزر كلّ صفحة', [n]);
    showSheetSnackOn(
      overlay,
      all.skipped > 0 ? '$msg${tl(' — وروابط قديمة لم يُكتب فيها: افتح تلك الصفحات مرّةً من «شركاتي» ثمّ أعد')}' : msg,
      duration: Duration(seconds: all.skipped > 0 ? 6 : 3),
    );
  }

  /// «{n} صفحات» بتمييزه (صفحتين · 3 صفحات · 11 صفحةً).
  static String arPages(int n) => arCount(n, one: tl('صفحةٍ واحدة'), two: tl('صفحتين'), few: tl('صفحات'), many: tl('صفحةً'));

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final ready = !_loading && _loadError == null;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.userPen300,
        title: tl('اسمك في السجلات'),
        // قصيرٌ يسعه سطرٌ على ٣٢٠ بخطّ ١٫٢ (كان يُقصّ) — الشرح في الجسم
        subtitle: tl('بدل يوزر الصفحة'),
        onClose: () => Navigator.of(context).maybePop(),
      ),
      body: _body(),
      footer: SheetFooterBar(
        label: _all && _canAll ? (_ctrl.text.trim().isEmpty ? tl('مسح من كل صفحاتي') : tl('حفظ لكل صفحاتي')) : tl('حفظ'),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: ready && _canSave,
        onPressed: () => _save(_ctrl.text),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: Sp.xl),
        child: Center(
          child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
    }
    if (_loadError != null) {
      return Padding(
        key: const ValueKey('alias-load-error'),
        padding: const EdgeInsets.symmetric(vertical: Sp.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_loadError!, style: AppType.subtitle(color: AppColors.error), textAlign: TextAlign.center),
            const SizedBox(height: Sp.md),
            OutlinedButton.icon(
              onPressed: _load,
              icon: const Icon(LucideIcons.refreshCw300, size: 14),
              label: Text(tl('إعادة المحاولة')),
            ),
          ],
        ),
      );
    }
    final fromReceipt = _current == null && _shown != null;
    final shownNow = _current ?? _shown ?? (_login.isEmpty ? '—' : iso(_login));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tl('حين تنفّذ أنت عمليّةً (تفعيل، تسديد، تعديل…) تظهر بهذا الاسم بدل يوزر الصفحة. موظّفوك يبقون بأسمائهم.'),
          style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.6),
        ),
        const SizedBox(height: Sp.lg),
        SheetSection(
          label: tl('الاسم'),
          child: SheetBox(
            focused: _ctrl.text.isNotEmpty,
            child: TextField(
              key: const ValueKey('alias-field'),
              controller: _ctrl,
              enabled: !_busy,
              textInputAction: TextInputAction.done,
              inputFormatters: [LengthLimitingTextInputFormatter(ManagerAliasApi.maxChars)],
              onChanged: (_) => setState(() => _saveError = null),
              onSubmitted: (_) {
                if (_canSave) _save(_ctrl.text);
              },
              style: AppType.input(),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: tl('مثلاً: المكتب أو أبو علي'),
                hintStyle: AppType.input(color: AppColors.textPlaceholder),
              ),
            ),
          ),
        ),
        if (_saveError != null) ...[
          const SizedBox(height: Sp.sm),
          Text(
            _saveError!,
            key: const ValueKey('alias-save-error'),
            style: AppType.muted(color: AppColors.error).copyWith(height: 1.5),
          ),
        ],
        if (_canAll) ...[
          const SizedBox(height: Sp.sm),
          SheetSwitchRow(
            key: const ValueKey('alias-all'),
            icon: LucideIcons.layers300,
            label: tl('طبّقه على كل صفحاتي'),
            footnote: tl('صفحاتك بالحساب: {0} — وتبقى كلّ صفحةٍ تُعدَّل وحدها من نافذتها', [_ownPages]),
            value: _all,
            enabled: !_busy,
            onChanged: (v) => setState(() => _all = v),
          ),
        ],
        const SizedBox(height: Sp.md),
        Text.rich(
          TextSpan(children: [
            TextSpan(text: tl('يظهر الآن: '), style: AppType.muted(color: AppColors.textMid)),
            TextSpan(text: shownNow, style: AppType.bodyStrong(color: AppColors.textHi)),
          ]),
          key: const ValueKey('alias-now'),
        ),
        // بلا اسمٍ هنا والسجلّ يُظهر اسمه في الوصل: يُقال من أين جاء، فلا يحسبه محفوظاً في هذه النافذة
        if (fromReceipt) ...[
          const SizedBox(height: Sp.xxs),
          Text(
            tl('من اسمك في «أصدره» بإعدادات الوصل — اكتب اسماً هنا ليظهر بدله'),
            key: const ValueKey('alias-now-from'),
            style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5),
          ),
        ],
        if (_current != null) ...[
          const SizedBox(height: Sp.xs),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const ValueKey('alias-clear'),
              onPressed: _busy ? null : () => _save(''),
              icon: Icon(LucideIcons.eraser300, size: 16, color: AppColors.textMid),
              label: Text(_all && _canAll ? tl('مسح الاسم من كل صفحاتي') : tl('مسح الاسم — ارجع ليوزر الصفحة'), style: AppType.label(color: AppColors.textMid)),
            ),
          ),
        ],
      ],
    );
  }
}

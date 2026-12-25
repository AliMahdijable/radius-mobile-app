import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/company_route.dart';
import '../models/merged_company.dart';
import '../screens/desktop/desk_widgets.dart';
import '../services/active_company.dart';
import '../services/merged_mode.dart';
import '../theme/colors.dart';
import '../theme/look.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'merged_company_pick.dart';
import 'merged_company_strip.dart';
import '../services/merged_text.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// ما يعرضه قسمٌ من «قوائم أخرى» الآن في «كل الشركات».
class MergedSectionInfo {
  const MergedSectionInfo({
    required this.company,
    required this.open,
    this.readOnly = false,
    this.openOnlyReason,
    this.served = true,
    this.pinned = false,
    this.line,
  });

  /// سطر الشريط لشركةٍ معروضة غير المفتوحة حين يقوله القسم نفسه ([MergedSection.routedLine]) بدل «للعرض هنا» — null = الافتراض.
  final String? line;

  /// مثبَّتٌ للشركة المفتوحة ([MergedSection.openCompany] — «الكلّ» في الجرس وإشعارٌ بلا عنصر): يعرضها أيّاً كانت مختارة
  /// الشريط، بلا شريطٍ يبدّلها (سطرٌ يقول ذلك).
  final bool pinned;

  /// false = القسم لا يخدم الشركة المختارة أصلاً ([MergedSection.serves]) — صفحة «غير متاح» وحدها، والشريط بلا سطرٍ تحته
  /// (كان يقول «للعرض هنا» فوق «غير متاح»).
  final bool served;

  /// القسم قراءةٌ وحدها لغير المفتوحة (كتاباته غير موجَّهة بعد) ⇒ الشريط يقول «للعرض هنا».
  final bool readOnly;

  /// الشركة المختارة في الشريط — null = «الكل» (تُعرض المفتوحة كما كانت).
  final MergedCompany? company;

  /// المعروضة هي الشركة المفتوحة (طلباتٌ عاديّة بلا توجيه).
  final bool open;

  /// قسمٌ للشركة المفتوحة وحدها ([MergedSection.openOnly]) — السبب بكلمات الوكيل؛ null = قسمٌ يُوجَّه.
  final String? openOnlyReason;

  bool get openOnly => openOnlyReason != null;

  /// المختارة في الشريط شركةٌ غير المفتوحة.
  bool get other => company != null && !open;

  /// شركةٌ غير المفتوحة: طلبات القسم موجَّهةٌ لها (قسم «للمفتوحة وحدها» لا يُوجَّه أبداً).
  bool get routed => other && !openOnly;

  /// للعرض وحده (٨ نوفمبر — صور المالك: «تغيير الرمز» ظاهرٌ لشركةٍ «للعرض»): شركةٌ غير المفتوحة في قسمٍ قراءته وحدها
  /// موجَّهة ([MergedSection.readOnly]) ⇒ الشاشة تُخفي كلّ زرّ كتابة (إضافة، تعديل، حذف، إرسال، شراء، تغيير الرمز…) — التعديل
  /// من صفحة الشركة نفسها، والخادم يرفض الكتابة على كلّ حال.
  bool get viewOnly => routed && readOnly;
}

/// «قوائم أخرى» بـ«كل الشركات» (٨ نوفمبر — المالك: «كل الاقسام مال قائمة المزيد لازم تخضع لهذا النظام شركتين بدقة»): يلفّ
/// شاشة القسم. الشركة المختارة في الشريط ([MergedMode.focus]) تُعرض بمكانها — طلبات بادئات القسم ([prefixes]) من أيّ زرٍّ أو
/// شيتٍ فيه موجَّهةٌ لها ما دام مفتوحاً ([CompanyRoute.enterSection]) — و«الكل» ⇒ الشركة المفتوحة كما كانت. الشاشة تُبنى من
/// جديد لكلّ شركة (لا تبقى أرقام شركةٍ تحت اسم أخرى). خارج «كل الشركات» لا أثر له.
class MergedSection extends StatefulWidget {
  const MergedSection({
    super.key,
    required this.prefixes,
    required this.child,
    this.readOnly = false,
    this.serves,
    this.servesNote,
    this.lockTitle,
    this.perms = const [],
    this.openCompany = false,
    this.routedLine,
  })  : openOnlyTitle = null,
        openOnlyReason = null;

  /// قسمٌ للشركة المفتوحة وحدها (مالٌ يُشحن أو يُحوَّل، أو أسعارٌ لكلّ شركةٍ على حدة — لا يُوجَّه أبداً): الشريط يظهر، و«الكل»
  /// أو المفتوحة ⇒ الشاشة نفسها، وشركةٌ غيرها ⇒ صفحةٌ مقفلةٌ بسببها ([reason]) مكان الشاشة و«بدّل إليها» — لا أرقام شركةٍ تحت
  /// اسم أخرى، ولا زرّ يعمل على المفتوحة وهي غير المختارة.
  const MergedSection.openOnly({
    super.key,
    required String title,
    required String reason,
    required this.child,
    this.serves,
    this.servesNote,
  })  : prefixes = const [],
        routedLine = null,
        readOnly = false,
        lockTitle = null,
        perms = const [],
        openCompany = false,
        openOnlyTitle = title,
        openOnlyReason = reason;

  /// بادئات مسارات القسم كلّها (قراءاتٍ وكتابات) — ما لم يُذكر يذهب للشركة المفتوحة، فيُذكر كلّ ما يطلبه القسم وشيتاته.
  final List<String> prefixes;
  final Widget child;

  /// كتابات القسم غير موجَّهة بعد ⇒ غير المفتوحة للعرض وحده (والخادم يرفض كتابتها الموجَّهة أصلاً).
  final bool readOnly;

  /// [MergedSection.openOnly]: عنوان القسم لصفحة القفل، وسببه.
  final String? openOnlyTitle;
  final String? openOnlyReason;

  /// قسمٌ لمزوّدٍ بعينه (٨ نوفمبر — «الكارتات المطلوبة» وتحويل الرصيد لايرث لنك، الكارتات للساس): شركةٌ لا يخدمها ([serves] false)
  /// ⇒ صفحة قفلٍ بـ[servesNote] بلا «بدّل إليها» ولا طلب — لا خطأ رفضٍ من الخادم. null = يخدم كلّ شركة.
  final bool Function(MergedCompany c)? serves;
  final String? servesNote;

  /// عنوان القسم لصفحة القفل (قسمٌ موجَّه لا يخدم الشركة المختارة).
  final String? lockTitle;

  /// سطر الشريط لشركةٍ معروضة غير المفتوحة بدل «للعرض هنا» (٢٥ ديسمبر — «الخصومات»: القسم قراءته موجَّهة، وصفّ الخصم يُعدَّل
  /// بورقة المشترك نفسها الموجَّهة): يقول ما يُفعل من هنا وما يبقى من صفحتها. null (أو يردّ null لشركة) ⇒ السطر الافتراضيّ كما كان.
  final String? Function(MergedCompany company)? routedLine;

  /// «كل الصفحات» للموظّف (٩ نوفمبر): مفاتيح القسم (أيٌّ منها — قفله في «قوائم أخرى» نفسه). صفحةٌ مختارة لا يملك فيها أيّاً منها
  /// بخريطتها ⇒ لا توجيه ولا طلب، وبطاقة «لا صلاحيّة» باسمها. المالك أو خادمٌ بلا خرائط ⇒ كما كان.
  final List<String> perms;

  /// مثبَّتٌ للشركة المفتوحة (٩ نوفمبر — مراجعة 179: «الكلّ» في الجرس، وإشعارٌ بلا عنصرٍ بعينه): يعرض المفتوحة أيّاً كانت مختارة
  /// الشريط **ولا يغيّرها** (كان الجرس يبدّل الشريط فيُعاد توجيه قسمٍ مفتوحٍ تحته وشيت كتابته)، وكلّ طلبٍ تحته — أيّ مسار —
  /// للمفتوحة ([CompanyRoute.enterOpen]) فيغطّي ما تحته من أقسامٍ موجَّهة حتى يُغلق. لا شريط شركاتٍ فيه — سطرٌ يقول لمن هو.
  final bool openCompany;

  /// ما يعرضه أقرب قسم — null خارج قسمٍ أو خارج «كل الشركات».
  static MergedSectionInfo? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_MergedSectionScope>()?.info;

  /// [MergedSectionInfo.viewOnly] لأقرب قسم — false خارج قسمٍ أو خارج «كل الشركات». شيتٌ أو شاشةٌ تُدفع من القسم ليست
  /// تحته في الشجرة: تُمرَّر لها القيمة من شاشته.
  static bool viewOnlyOf(BuildContext context) => of(context)?.viewOnly ?? false;

  /// ما يعرضه أقرب قسمٍ **بلا اعتماد** — يصلح في initState وفي الاستدعاءات (لحظة فتح شيت).
  static MergedSectionInfo? peek(BuildContext context) => context.getInheritedWidgetOfExactType<_MergedSectionScope>()?.info;

  /// الشركة التي يعرضها أقرب قسمٍ موجَّه — null: المفتوحة، أو خارج قسم، أو خارج «كل الشركات». بلا اعتماد ([peek]).
  static MergedCompany? routedCompanyOf(BuildContext context) {
    final i = peek(context);
    return i != null && i.routed ? i.company : null;
  }

  /// مفتاح شركة القسم لنداءٍ صريح ([CompanyRoute.pin]/[CompanyRoute.explicit]) — null = المفتوحة. شيتُ كتابةٍ يأخذه **لحظة
  /// فتحه** من شاشة قسمه، فلا يغيّر وجهته شريطٌ يتبدّل أو قسمٌ يُخفى أو يُغطّى وهو مفتوح (مانعا مراجعة 179).
  static String? routeKeyOf(BuildContext context) => routedCompanyOf(context)?.key;

  /// [viewOnlyOf] بلا اعتماد ([peek]) — لـinitState.
  static bool viewOnlyNow(BuildContext context) => peek(context)?.viewOnly ?? false;

  @override
  State<MergedSection> createState() => _MergedSectionState();
}

class _MergedSectionState extends State<MergedSection> {
  String? _openAdmin;
  bool _ready = false;

  /// ظاهرٌ الآن ([MergedPaneVisibility]) — الهاتف دائماً. مخفيٌّ ⇒ لا يوجِّه.
  bool _visible = true;

  /// موضع صفحة القسم ([CompanyRoute.orderOf]) — صفحةٌ للمفتوحة فوقه تغطّيه، وقسمٌ يُفتح منه فوقه.
  ScopeOrder? _order;

  /// طلبٌ ضمنيّ يطابق بادئاته ذهب لغير شركته وهو مخفيٌّ أو مغطّى ([CompanyRoute.enterSection] onTaint) — شاشته ربّما طلبته فلا
  /// تبقى مركّبةً بما وصلها: تُبنى من جديد لشركتها حين يعود ظاهراً.
  bool _tainted = false;
  int _gen = 0;

  /// الشركة التي بُنيت لها الشاشة المركّبة الآن (null = لا شاشة مركّبة).
  String? _builtFor;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = MergedPaneVisibility.of(context);
    _order = CompanyRoute.orderOf(context);
    // يُركن لحظة الإخفاء لا في البناء التالي: لا يوجِّه، ويبقى معروفاً لما يمسّ بادئاته.
    if (!_visible) _park();
  }

  @override
  void initState() {
    super.initState();
    MergedMode.active.addListener(_changed);
    MergedMode.focus.addListener(_changed);
    CompanyRoute.scopes.addListener(_scopesChanged);
    _ready = !MergedMode.active.value;
    if (!_ready) _readOpen();
  }

  Future<void> _readOpen() async {
    // المالك: معرّف جلسته المحفوظ كما كان؛ الموظّف: صفحته الحاليّة من ردّ صفحاته (MergedMode.openAdminId). لا تُعرف ⇒ null ⇒
    // كلّ شركةٍ مختارة موجَّهة (الكتابة يحكمها الخادم).
    _openAdmin = await MergedMode.openAdminId();
    if (!mounted) return;
    setState(() => _ready = true);
  }

  void _changed() {
    if (!mounted) return;
    if (MergedMode.active.value && !_ready) return;
    if (MergedMode.active.value && _openAdmin == null) {
      setState(() => _ready = false);
      _readOpen();
      return;
    }
    setState(() {});
  }

  /// صفحةٌ للمفتوحة فُتحت فوقه أو أُغلقت — يُعاد حساب «مغطّى».
  void _scopesChanged() {
    if (mounted) setState(() {});
  }

  void _onTaint() {
    if (!mounted || _tainted) return;
    setState(() {
      _tainted = true;
      _gen++;
    });
  }

  void _park() {
    final i = _ready ? _info : null;
    if (!widget.openCompany && i != null && i.routed) {
      CompanyRoute.enterSection(this, i.company!.key, widget.prefixes,
          adminId: i.company!.adminId, order: _order, onTaint: _onTaint, parked: true);
    } else {
      CompanyRoute.leaveSection(this);
    }
  }

  MergedSectionInfo? get _info {
    if (!MergedMode.active.value) return null;
    if (widget.openCompany) {
      MergedCompany? open;
      final a = _openAdmin ?? '';
      if (a.isNotEmpty) {
        for (final c in MergedMode.usable) {
          if (c.adminId == a) {
            open = c;
            break;
          }
        }
      }
      return MergedSectionInfo(company: open, open: true, readOnly: widget.readOnly, pinned: true);
    }
    final f = MergedMode.focused;
    if (f == null) return MergedSectionInfo(company: null, open: true, openOnlyReason: widget.openOnlyReason);
    final open = (_openAdmin ?? '').isNotEmpty && f.adminId == _openAdmin;
    return MergedSectionInfo(
        company: f, open: open, readOnly: widget.readOnly, openOnlyReason: widget.openOnlyReason, line: open ? null : widget.routedLine?.call(f));
  }

  /// وجهة طلبات القسم — تُضبط قبل بناء الشاشة فيبدأ جلبها الأوّل موجَّهاً. قسمٌ مخفيّ لا يوجِّه ([MergedPaneVisibility]):
  /// يُركن. والمثبَّت للمفتوحة نطاقٌ مفتوحٌ فوق ما تحته.
  void _apply(MergedSectionInfo? i) {
    if (widget.openCompany && i != null) {
      if (_visible) {
        CompanyRoute.enterOpen(this, order: _order);
      } else {
        CompanyRoute.leaveSection(this);
      }
      return;
    }
    if (i != null && i.routed) {
      CompanyRoute.enterSection(this, i.company!.key, widget.prefixes,
          adminId: i.company!.adminId, order: _order, onTaint: _onTaint, parked: !_visible);
    } else {
      CompanyRoute.leaveSection(this);
    }
  }

  @override
  void dispose() {
    MergedMode.active.removeListener(_changed);
    MergedMode.focus.removeListener(_changed);
    CompanyRoute.scopes.removeListener(_scopesChanged);
    CompanyRoute.leaveSection(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return Scaffold(
        backgroundColor: AppColors.bg,
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final i = _info;
    final f = i?.company;
    // لا يخدم الشركة المختارة — لغير المفتوحة وحدها: المفتوحة تُعرض كما هي في الوضع العاديّ (صفحتها نفسها، كما تعرضها «الكل»).
    // (كانت «الكارتات» لشركة ايرث لنك المفتوحة تُعرض تحت «الكل» و«غير متاح» تحت زرّها.)
    if (i != null && f != null && !i.open && widget.serves != null && !widget.serves!(f)) {
      CompanyRoute.leaveSection(this);
      _builtFor = null;
      return _MergedSectionScope(
        info: MergedSectionInfo(company: f, open: false, readOnly: widget.readOnly, served: false),
        child: _OpenOnlyPage(
          key: ValueKey('merged-not-served-${f.key}'),
          title: widget.openOnlyTitle ?? widget.lockTitle ?? '',
          reason: widget.servesNote ?? '',
          company: f,
          served: false,
        ),
      );
    }
    if (i != null &&
        f != null &&
        !i.open &&
        widget.perms.isNotEmpty &&
        MergedMode.pagePermAny(f.key, widget.perms) == false) {
      CompanyRoute.leaveSection(this);
      _builtFor = null;
      return _MergedSectionScope(
        info: MergedSectionInfo(company: f, open: false, readOnly: widget.readOnly, served: false),
        child: _OpenOnlyPage(
          key: ValueKey('merged-denied-${f.key}'),
          title: widget.lockTitle ?? '',
          reason: '',
          company: f,
          served: false,
          denied: true,
        ),
      );
    }
    _apply(i);
    if (i != null && i.openOnly && i.other) {
      _builtFor = null;
      return _MergedSectionScope(
        info: i,
        child: _OpenOnlyPage(
          key: ValueKey('merged-open-only-${i.company!.key}'),
          title: widget.openOnlyTitle!,
          reason: widget.openOnlyReason!,
          company: i.company!,
        ),
      );
    }
    // «للمفتوحة وحدها» والمثبَّت لها: الشاشة نفسها للمفتوحة أيّاً كان الاختيار — لا يُعاد جلبها بالتبديل.
    final shownFor = (i?.openOnly ?? false) || (i?.pinned ?? false) ? 'open' : (i?.company?.key ?? 'open');
    if (i != null && i.routed) {
      final active = _visible && !CompanyRoute.shadowed(this);
      if (!active) {
        // مخفيٌّ أو مغطّى (٩ نوفمبر — مراجعة 179): الشاشة تبقى بحالها (الفترة، التمرير) ما دامت لشركتها ولم يذهب طلبٌ ضمنيّ من
        // بادئاتها لغيرها — وإلّا لا تبقى مركّبةً بما وصلها، وتُبنى لشركتها حين تظهر. وشركةٌ اختيرت وهو مخفيّ لا تُبنى له مخفيّاً
        // (طلباته ستذهب للمفتوحة).
        if (_tainted || _builtFor != shownFor) {
          _builtFor = null;
          return const SizedBox.shrink();
        }
      } else if (_tainted) {
        _tainted = false;
      }
    } else {
      _tainted = false;
    }
    _builtFor = shownFor;
    return _MergedSectionScope(
      info: i,
      child: KeyedSubtree(
        key: ValueKey('merged-section-$shownFor-$_gen'),
        child: widget.child,
      ),
    );
  }
}

/// صفحةٌ للشركة المفتوحة صراحةً (٩ نوفمبر — مراجعة 179): ما تحتها من طلباتٍ — أيّ مسار — للمفتوحة، وما تحتها من أقسامٍ موجَّهة
/// مغطّى حتى تُغلق ([CompanyRoute.enterOpen]). لما يخصّ المفتوحة وحدها ويُفتح فوق أيّ شيء: «الصفحات» من شريط الحاسبة، الإشعارات،
/// ومشتركٌ بلا مفتاح (من إشعارٍ أو الجرس أو طلبٍ أو تذكرة) — كانت قراءاته تتبع قسماً ظاهراً لشركةٍ أخرى («تابع إلى» مدراؤها،
/// ورمز وكيلها في رسالة مشترك المفتوحة). خارج «كل الشركات» أو [enabled] false ⇒ الابن نفسه بلا أثر.
class OpenCompanyScope extends StatefulWidget {
  const OpenCompanyScope({super.key, required this.child, this.enabled = true});
  final Widget child;
  final bool enabled;

  @override
  State<OpenCompanyScope> createState() => _OpenCompanyScopeState();
}

class _OpenCompanyScopeState extends State<OpenCompanyScope> {
  ScopeOrder? _order;
  bool _visible = true;

  bool get _on => widget.enabled && MergedMode.active.value;

  @override
  void initState() {
    super.initState();
    MergedMode.active.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = MergedPaneVisibility.of(context);
    _order = CompanyRoute.orderOf(context);
    _sync();
  }

  @override
  void didUpdateWidget(OpenCompanyScope old) {
    super.didUpdateWidget(old);
    if (old.enabled != widget.enabled) _sync();
  }

  void _sync() {
    if (!mounted) return;
    if (_on && _visible) {
      CompanyRoute.enterOpen(this, order: _order);
    } else {
      CompanyRoute.leaveSection(this);
    }
  }

  @override
  void dispose() {
    MergedMode.active.removeListener(_sync);
    CompanyRoute.leaveSection(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// [MergedSection.openOnly] وشركةٌ غير المفتوحة مختارة: الشريط ثمّ بطاقة القفل بسببها و«بدّل إليها» (ورقة «شركاتي» تفتحها بنفسها).
class _OpenOnlyPage extends StatefulWidget {
  const _OpenOnlyPage({
    super.key,
    required this.title,
    required this.reason,
    required this.company,
    this.served = true,
    this.denied = false,
  });
  final String title;
  final String reason;
  final MergedCompany company;

  /// false = القسم لا يخدم هذه الشركة أصلاً ([MergedSection.serves]) — السبب وحده بلا «بدّل إليها».
  final bool served;

  /// «كل الصفحات» للموظّف: لا صلاحيّة له على القسم في هذه الصفحة ([MergedSection.perms]) — بلا «انتقل إليها».
  final bool denied;

  @override
  State<_OpenOnlyPage> createState() => _OpenOnlyPageState();
}

class _OpenOnlyPageState extends State<_OpenOnlyPage> {
  bool _busy = false;

  Future<void> _switch() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await switchToMergedCompany(context, widget.company);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final name = widget.company.name;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          iconTheme: IconThemeData(color: AppColors.textHi),
          title: Text(widget.title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        ),
        title: widget.title,
      ),
      body: Column(
        children: [
          const MergedSectionBar(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.xl, Sp.lg, Sp.huge),
              children: [
                Container(
                  key: const ValueKey('merged-open-only-card'),
                  padding: const EdgeInsets.all(Sp.lg),
                  decoration: Look.decor(BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(R.lg),
                    border: Border.all(color: AppColors.border),
                  )),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(LucideIcons.lock300, size: 26, color: AppColors.textMid),
                      const SizedBox(height: Sp.md),
                      Text(
                        widget.denied
                            ? MergedMode.noAccess(widget.title.isEmpty ? tl('هذا القسم في «{0}»', [name]) : tl('«{0}» في «{1}»', [widget.title, name]))
                            : (widget.served ? 'merged.open_only_title' : 'merged.not_served_title').trm(args: [widget.title, name]),
                        textAlign: TextAlign.center,
                        style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 15, height: 1.5),
                      ),
                      const SizedBox(height: Sp.sm),
                      Text(
                        widget.denied
                            ? tl('صلاحيّاتك في كلّ صفحةٍ يحدّدها مديرها — بقيّة صفحاتك كما هي')
                            : widget.served
                                ? 'merged.open_only_body'.trm(args: [widget.reason])
                                : widget.reason,
                        textAlign: TextAlign.center,
                        style: AppType.body(color: AppColors.textMid).copyWith(fontSize: 13, height: 1.6),
                      ),
                      if (widget.served) ...[
                        const SizedBox(height: Sp.lg),
                        FilledButton.icon(
                          key: const ValueKey('merged-open-only-switch'),
                          onPressed: _busy ? null : _switch,
                          icon: _busy
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(LucideIcons.arrowLeftRight300, size: 18),
                          label: Text('merged.open_only_switch'.trm(args: [name])),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// الحاسبة (٩ نوفمبر — مانع إصدار 179): DesktopShell يُبقي كلّ قسمٍ فُتح مركّباً في IndexedStack، فكان قسمٌ موجَّهٌ لشركةٍ غير
/// المفتوحة يبقى يوجِّه بادئاته وهو مخفيّ — «إضافة صرفية» للمفتوحة من الرئيسيّة (Ctrl/⌘+N) سُجِّلت في مال شركة الشريط. الجزء غير
/// الظاهر [visible] false ⇒ أقسامه ([MergedSection]) لا توجِّه (تُركن)، وتعود لوجهتها حين يظهر — وشاشتها تبقى بحالها ما لم يذهب
/// طلبٌ ضمنيّ من بادئاتها لغير شركتها وهو مخفيّ (حينها تُبنى من جديد لشركتها). خارجه (الهاتف: أقسامه صفحاتٌ تُدفع وتُغلق) ظاهرٌ
/// دائماً كما كان. لا TickerMode: الإطار يطفئها لكلّ صفحةٍ تغطّيها أخرى، فيسقط توجيه ما يُفتح من القسم فوقه.
class MergedPaneVisibility extends InheritedWidget {
  const MergedPaneVisibility({super.key, required this.visible, required super.child});
  final bool visible;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<MergedPaneVisibility>()?.visible ?? true;

  @override
  bool updateShouldNotify(MergedPaneVisibility old) => old.visible != visible;
}

class _MergedSectionScope extends InheritedWidget {
  const _MergedSectionScope({required this.info, required super.child});
  final MergedSectionInfo? info;

  @override
  bool updateShouldNotify(_MergedSectionScope old) =>
      old.info?.company?.key != info?.company?.key || old.info?.open != info?.open || old.info?.pinned != info?.pinned;
}

/// شريط القسم في «كل الشركات» أعلى الشاشة: الشركات (والمختارة تُعرض بمكانها) ثمّ سطرٌ يقول ما يُعرض — المفتوحة («الكل»)،
/// أو شركةٌ للعرض بسببها ([lockedText] من الشاشة: الخادم لم يفتح كتابتها هنا)، أو شركةٌ تُدار من هنا. خارج الوضع لا شيء.
class MergedSectionBar extends StatelessWidget {
  const MergedSectionBar({
    super.key,
    this.lockedText,
    this.padding = const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
  });

  final String? lockedText;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (!MergedMode.active.value) return const SizedBox.shrink();
    Theme.of(context); // theme-dep (dark-mode)
    final info = MergedSection.of(context);
    final String? text;
    final bool warn;
    var strip = true;
    if (info != null && info.pinned) {
      // مثبَّتٌ للمفتوحة (الجرس/الإشعار): لا شريط يبدّلها — سطرٌ يقول لمن هي.
      final open = info.company?.name ?? MergedMode.currentPageName ?? ActiveCompany.current?.label ?? '—';
      text = 'merged.section_pinned'.trm(args: [open]);
      warn = false;
      strip = false;
    } else if (info != null && !info.served) {
      // لا يخدم الشركة المختارة: الشريط وحده — بطاقة «غير متاح» تحته تقول لماذا (لا «للعرض هنا» فوقها).
      text = null;
      warn = false;
    } else if (info != null && info.openOnly) {
      // «للمفتوحة وحدها»: غيرها مختارة ⇒ الشريط وحده (بطاقة القفل تحته تقول لماذا — لا سطرٌ يكرّرها)؛ «الكل» أو هي ⇒ القسم
      // لها وحدها ولماذا.
      if (info.other) {
        text = lockedText;
        warn = lockedText != null;
      } else {
        final open = info.company?.name ?? MergedMode.currentPageName ?? ActiveCompany.current?.label ?? '—';
        text = 'merged.section_open_only'.trm(args: [open, info.openOnlyReason!]);
        warn = false;
      }
    } else if (info == null || info.company == null) {
      final open = ActiveCompany.current;
      text = 'merged.section_open'.trm(args: [MergedMode.currentPageName ?? open?.label ?? '—']);
      warn = false;
    } else if (lockedText != null) {
      text = lockedText;
      warn = true;
    } else if (info.routed && info.line != null) {
      text = info.line;
      warn = false;
    } else if (info.routed && info.readOnly) {
      text = 'merged.section_locked'.trm(args: [info.company!.name]);
      warn = true;
    } else if (info.routed) {
      text = 'merged.section_routed'.trm(args: [info.company!.name]);
      warn = false;
    } else {
      text = null;
      warn = false;
    }
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (strip) const MergedCompanyStrip(),
          if (text != null) ...[
            if (strip) const SizedBox(height: Sp.sm),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
              decoration: BoxDecoration(
                color: warn ? AppColors.warningSoftBg : AppColors.surfaceSunken,
                borderRadius: BorderRadius.circular(R.md),
                border: Border.all(color: warn ? AppTone.warning.fill.withValues(alpha: 0.35) : AppColors.border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(warn ? LucideIcons.eye300 : LucideIcons.layers300,
                        size: 15, color: warn ? AppTone.warning.onSoft : AppColors.textMid),
                  ),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: Text(
                      text,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.body(color: warn ? AppTone.warning.onSoft : AppColors.textMid).copyWith(fontSize: 12.5, height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// جسم شاشة قسمٍ في «كل الشركات»: [MergedSectionBar] فوقه — خارج الوضع أو خارج [MergedSection] الجسمُ نفسه حرفاً.
class MergedSectionBody extends StatelessWidget {
  const MergedSectionBody({super.key, required this.child, this.lockedText});
  final Widget child;
  final String? lockedText;

  @override
  Widget build(BuildContext context) {
    if (!MergedMode.active.value || MergedSection.of(context) == null) return child;
    return Column(
      children: [
        MergedSectionBar(lockedText: lockedText),
        Expanded(child: child),
      ],
    );
  }
}


import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/telegram_api.dart';
import '../../api/tg_account_api.dart';
import '../../services/auth_storage.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'sheets/telegram_bindings_sheet.dart';
import 'sheets/telegram_broadcast_sheet.dart';
import 'sheets/telegram_bulk_links_sheet.dart';
import 'sheets/telegram_link_generator_sheet.dart';
import 'widgets/tg_account_card.dart';
import '../desktop/desk_widgets.dart';
import '../../widgets/merged_section.dart';
import '../../services/merged_text.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// TelegramScreen — 2026-08-26. نقل من client-v2 web للـmobile-app-v2.
///
/// **حالتان**:
/// 1. غير مربوط → SetupCard (steps guide + token entry + connect)
/// 2. مربوط → StatusCard (bot info + stats) + Actions Grid + Disconnect
///
/// **الوظائف الكاملة كما في الويب**:
/// - ربط البوت (bot token من @BotFather)
/// - ربط مشترك (deep link generator + share via WA/copy)
/// - بث جماعي لروابط الربط (send links via WA to all unbound)
/// - المرتبطون (list + search + unbind + pagination)
/// - إرسال عام (test broadcast to all bound)
/// - فصل البوت
///
/// **channel routing تلقائي** بعد الربط — كل عمليّة إرسال (تفعيل، تسديد،
/// تمديد، تذكير) من الموبايل تُوجَّه TG-first للمشتركين المربوطين. لا تعديل
/// في الموبايل — backend يقرّر عبر channelRouter.
class TelegramScreen extends StatefulWidget {
  const TelegramScreen({super.key});

  @override
  State<TelegramScreen> createState() => _TelegramScreenState();
}

class _TelegramScreenState extends State<TelegramScreen> {
  bool _loading = true;
  TelegramStatus? _status;
  /// «تلغرام بحساب الوكيل» (١٤ نوفمبر): على «حسابي» لا يُستعمل البوت ⇒ أقسامه تُخفى بسطرٍ يقول ذلك (كالويب).
  TgAccountStatus? _tgAcc;
  String? _adminId;
  String? _adminUsername;

  static const _tgBlue = AppColors.channelTelegram;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    // «كل الشركات» (٨ نوفمبر): القسم بشركةٍ أخرى ⇒ مديرها (الخادم يطابق :adminId بجلستها)
    _adminId = MergedSection.routedCompanyOf(context)?.adminId ?? await AuthStorage.readAdminId();
    _adminUsername = await AuthStorage.readAdminUsername();
    if (_adminId == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final s = await TelegramApi.getStatus(_adminId!);
    if (!mounted) return;
    setState(() {
      _status = s;
      _loading = false;
    });
  }

  Future<void> _disconnect() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(tl('فصل البوت'),
            style: TextStyle(fontFamily: AppType.family, fontWeight: FontWeight.w700)),
        content: Text(
            tl('سيتوقّف كل إرسال تلغرام. المشتركون المربوطون يبقون في قاعدة البيانات — يمكن إعادة الربط لاحقاً بنفس رمز البوت.'),
            style: TextStyle(fontFamily: AppType.family, height: 1.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tl('إلغاء'), style: TextStyle(fontFamily: AppType.family)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.errorFill),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tl('فصل'),
                style: TextStyle(
                    fontFamily: AppType.family, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final done = await TelegramApi.disconnectBot(_adminId!);
    if (!mounted) return;
    if (done) {
      _snack(tl('تمّ فصل البوت'));
      _load();
    } else {
      _snack(tl('فشل الفصل'), error: true);
    }
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: TextStyle(fontFamily: AppType.family)),
      backgroundColor: error ? AppColors.error : AppColors.brand,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.sm)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            tl('تلغرام'),
            style: TextStyle(
              fontFamily: AppType.family,
              fontSize: 16, height: 1.3,
              fontWeight: FontWeight.w700,
            ),
          ),
          iconTheme: IconThemeData(color: AppColors.textHi),
        ),
      ),
      body: MergedSectionBody(child: SafeArea(
        child: _loading
            ? const LookLoading(child: Center(child: CircularProgressIndicator()))
            : _adminId == null
                ? _authErrorState()
                : RefreshIndicator(
                    onRefresh: _load,
                    color: _tgBlue,
                    child: ListView(
                      padding: EdgeInsets.only(
                          bottom: MediaQuery.paddingOf(context).bottom + 32),
                      children: [
                        // «تلغرام بحساب الوكيل» (١٤ نوفمبر — كالويب): «طريقة الإرسال بتلغرام» (البوت / حسابي) فوق أقسام البوت — لا تظهر
                        // إن لم تُفتح لحسابه، ولا لشركةٍ أخرى في «كل الشركات» (تُربط من صفحتها)
                        if (MergedSection.routedCompanyOf(context) == null)
                          TgAccountCard(
                            adminId: _adminId!,
                            botConnected: _status?.connected,
                            botUsername: _status?.botUsername,
                            onStatus: (s) {
                              if (mounted) setState(() => _tgAcc = s);
                            },
                          ),
                        // على «حسابي» لا أقسام للبوت (الخيار المحدَّد في البطاقة يقولها) — كان سطرٌ إضافيّ هنا.
                        if (_tgAcc?.accountMode == true)
                          const SizedBox.shrink()
                        else if (_status?.connected == true)
                          ..._connectedContent()
                        else
                          ..._setupContent(),
                      ],
                    ),
                  ),
      )),
    );
  }

  // ─── SETUP (not connected) ─────────────────────────────────────

  List<Widget> _setupContent() {
    // «كل الشركات»: شركةٌ غير المفتوحة للعرض — لا ربط بوتٍ لها من هنا (رمز البوت سرّها): البوت غير مربوط ويُربط من صفحتها
    final section = MergedSection.of(context);
    if (section?.viewOnly ?? false) {
      return [
        _compactHeader(
          icon: LucideIcons.send300,
          title: tl('البوت غير مربوط لـ«{0}»', [section!.company!.name]),
          subtitle: mergedWord(tl('يُربط من صفحتها — بدّل الشركة إليها'), tl('يُربط من صفحتها — انتقل إليها من «صفحاتي»')),
          color: _tgBlue,
        ),
      ];
    }
    // ١٧ نوفمبر (المالك: «ابد ربط البوت هاي لازم تلغيها او تحسن من تصميم ويكون اوضح»): لا لافتة «ابدأ بربط البوت» — بطاقة
    // الخطوات نفسها عنوانها «ربط البوت»، وحال البوت (غير مربوط) في خيار «البوت» أعلاه.
    return [
      const SizedBox(height: 12),
      const _StepsCard(tgBlue: _tgBlue),
      const SizedBox(height: 12),
      _TokenEntryCard(
        adminId: _adminId!,
        adminUsername: _adminUsername ?? '',
        onConnected: _load,
        tgBlue: _tgBlue,
      ),
      if (_status?.exists == true && (_status?.lastError ?? '').isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.dangerSoftBg,
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(
                color: AppColors.dangerSoftBorder,
                width: 0.5,
              ),
            ),
            child: Row(
              children: [
                Icon(LucideIcons.circleAlert300, size: 16, color: AppColors.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tl('آخر محاولة فشلت: {0}', [_status!.lastError]),
                    style: AppType.label(color: AppColors.error),
                  ),
                ),
              ],
            ),
          ),
        ),
    ];
  }

  // ─── CONNECTED ────────────────────────────────────────────────

  List<Widget> _connectedContent() {
    final s = _status!;
    // «كل الشركات»: شركةٌ غير المفتوحة للعرض — حال البوت وأرقامه و«المرتبطون» (بأسماء مشتركيها هي) وحدها؛ الربط والبثّ والفصل
    // من صفحتها.
    final section = MergedSection.of(context);
    final viewOnly = section?.viewOnly ?? false;
    return [
      _compactHeader(
        icon: LucideIcons.circleCheck300,
        title: tl('متّصل بـ@{0}', [s.botUsername ?? '?']),
        subtitle: s.botFirstName ?? tl('بوت التلغرام يعمل'),
        color: AppColors.success,
      ),
      _statsRow(s),
      const SizedBox(height: 12),
      _actionsGrid(viewOnly: viewOnly, companyKey: section?.routed == true ? section!.company!.key : null),
      if (!viewOnly) ...[
        const SizedBox(height: 16),
        _disconnectRow(),
      ],
    ];
  }

  Widget _statsRow(TelegramStatus s) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Row(
        children: [
          _statCard(tl('مرتبطون'), s.totalBindings, _tgBlue),
          const SizedBox(width: 8),
          _statCard(tl('نشطون'), s.activeBindings, AppColors.success),
          const SizedBox(width: 8),
          _statCard(tl('حظر'), s.blockedBindings, AppColors.error),
        ],
      ),
    );
  }

  Widget _statCard(String label, int value, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: AppColors.border, width: 0.5),
        )),
        child: Column(
          children: [
            Text(
              '$value',
              style: TextStyle(
                fontFamily: AppType.family,
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
                letterSpacing: -0.4,
                height: 1,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: AppType.pillBold(color: AppColors.textMid),
            ),
          ],
        ),
      ),
    );
  }

  /// يفتح رابط ربط قناة المدير في تلغرام.
  ///
  /// نفتحه مباشرةً لا نعرضه نصّاً: الرابط موقَّع وطويل، ونسخُه يدويّاً
  /// مدعاةٌ لخطأ. وإن كان مربوطاً سلفاً نقول ذلك بدل فتحه بلا داعٍ.
  Future<void> _openAdminLink() async {
    final id = _adminId;
    if (id == null) return;
    final r = await TelegramApi.adminLink(id);
    if (!mounted) return;
    if (r.link == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(r.message ?? tl('تعذّر توليد الرابط')),
        backgroundColor: AppColors.errorFill,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    if (r.linked) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tl('قناتك مربوطة ✅ — ردود المشتركين تصلك هنا')),
        backgroundColor: AppColors.successFill,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    final uri = Uri.parse(r.link!);
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (!mounted) return;
      // تعذّر الفتح (تلغرام غير مثبَّت مثلاً) — ننسخه فلا يضيع.
      await Clipboard.setData(ClipboardData(text: r.link!));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tl('نُسخ الرابط — افتحه بتلغرام')),
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  Widget _actionsGrid({bool viewOnly = false, String? companyKey}) {
    final bindings = _TgAction(
      icon: LucideIcons.users300,
      color: AppColors.success,
      title: tl('المرتبطون'),
      subtitle: tl('قائمة المشتركين المربوطين + بحث'),
      onTap: () => showTelegramBindingsSheet(context,
          adminId: _adminId!, onChanged: _load, readOnly: viewOnly, companyKey: companyKey),
    );
    final actions = viewOnly ? <_TgAction>[bindings] : <_TgAction>[
      // ⚠️ الأولى عمداً: بلا ربط قناة المدير لا يصل ردّ أيّ مشترك.
      // الميزة كلّها معلَّقة على فتح هذا الرابط مرّة واحدة.
      _TgAction(
        icon: LucideIcons.inbox300,
        color: _tgBlue,
        title: tl('استقبال ردود المشتركين'),
        subtitle: tl('اربط حسابك بالبوت لتصلك ردودهم وترد عليهم'),
        onTap: _openAdminLink,
      ),
      _TgAction(
        icon: LucideIcons.link300,
        color: _tgBlue,
        title: tl('ربط مشترك'),
        subtitle: tl('أنشئ رابط ربط وأرسله عبر واتساب'),
        onTap: () => showTelegramLinkGeneratorSheet(context,
            adminId: _adminId!, onDone: _load),
      ),
      _TgAction(
        icon: LucideIcons.megaphone300,
        color: AppColors.warning,
        title: tl('بث روابط جماعي'),
        subtitle: tl('أرسل رابط الربط لكل مشترك عبر واتساب'),
        onTap: () => showTelegramBulkLinksSheet(context,
            adminId: _adminId!, onDone: _load),
      ),
      bindings,
      _TgAction(
        icon: LucideIcons.messageCircle300,
        color: AppColors.brandAccent,
        title: tl('إرسال عام'),
        subtitle: tl('ابعث رسالة لكل المرتبطين'),
        onTap: () => showTelegramBroadcastSheet(context, adminId: _adminId!),
      ),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        children: [
          for (final a in actions) ...[
            _actionTile(a),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Widget _actionTile(_TgAction a) {
    return Look.shadowed(radius: R.md, child: Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Look.radius(R.md)),
      child: InkWell(
        borderRadius: BorderRadius.circular(Look.radius(R.md)),
        onTap: a.onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Look.radius(R.md)),
            border: Border.all(color: AppColors.border, width: 0.5),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: a.color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(R.chip),
                ),
                alignment: Alignment.center,
                child: Icon(a.icon, color: a.color, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a.title,
                      style: TextStyle(
                        fontFamily: AppType.family,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textHi,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      a.subtitle,
                      style: AppType.muted(color: AppColors.textMid),
                    ),
                  ],
                ),
              ),
              Icon(tlChevronFwd, size: 18, color: AppColors.textLow),
            ],
          ),
        ),
      ),
    ));
  }

  Widget _disconnectRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: SizedBox(
        width: double.infinity,
        height: 46,
        child: OutlinedButton.icon(
          onPressed: _disconnect,
          icon: Icon(LucideIcons.powerOff300, size: 16, color: AppColors.error),
          label: Text(
            tl('فصل البوت'),
            style: TextStyle(
              fontFamily: AppType.family,
              fontSize: 13, height: 1.35,
              fontWeight: FontWeight.w700,
            ),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.error,
            side: BorderSide(color: AppColors.dangerSoftBorder, width: 1),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(R.md)),
          ),
        ),
      ),
    );
  }

  Widget _compactHeader({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
  }) {
    // الحاسبة: بطاقةٌ داخل حشوة الصفحة لا شريطٌ ملتصق بالحافّتين.
    return DeskSection(gap: 0, inset: 12, children: [Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(
          bottom: BorderSide(color: AppColors.border, width: 0.5),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(R.md),
            ),
            alignment: Alignment.center,
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontFamily: AppType.family,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textHi,
                    height: 1.15,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                // ⚠️ سطران: الشرح تعليماتٌ لا زينة.
                //
                // 🐛 «أنشئ بوت من @BotFather وربطه هنا خلال دقيقتين»
                // يحتاج ٢٤٥٫٥ نقطة والخانة ٢٣٤ عند ٣٢٠ — فيُقصّ في
                // **أوّل شاشةٍ يراها المدير**، وهي الشاشة التي تشرح له
                // ما يفعل. والترويسة تنمو بحرّيّة فالسطر الثاني آمن.
                Text(
                  subtitle,
                  style: AppType.label(color: AppColors.textMid),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    )]);
  }

  Widget _authErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(tl('تعذّر قراءة هويّة الحساب. سجّل دخول من جديد.'),
            style: TextStyle(
              fontFamily: AppType.family,
              color: AppColors.textMid,
            )),
      ),
    );
  }
}

class _TgAction {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  const _TgAction({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
}

// ─── Setup helpers ────────────────────────────────────────────

class _StepsCard extends StatelessWidget {
  const _StepsCard({required this.tgBlue});
  final Color tgBlue;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.all(16),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.icon),
        border: Border.all(color: AppColors.border, width: 0.5),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tl('ربط البوت — الخطوات (دقيقتان)'),
              style: AppType.label(color: AppColors.textHi)
                  .copyWith(fontSize: 13, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          _step(1, tl('افتح '), botLink: '@BotFather', suffix: tl(' في تلغرام')),
          _step(2, tl('أرسل الأمر '), code: '/newbot', suffix: tl(' واتّبع التعليمات')),
          _step(3, tl('اختر اسم بوت + username ينتهي بـ '), code: 'bot'),
          _step(4, tl('انسخ رمز البوت الذي يبدأ بـ '), code: '123456789:AAE...'),
          _step(5, tl('الصق رمز البوت أدناه واضغط '), codeBold: tl('ربط البوت')),
        ],
      ),
    );
  }

  Widget _step(int n, String prefix,
      {String? code, String? codeBold, String? botLink, String? suffix}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: tgBlue.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text('$n',
                style: TextStyle(
                  fontFamily: AppType.family,
                  fontSize: 11, height: 1.25,
                  fontWeight: FontWeight.w700,
                  color: tgBlue,
                  fontFeatures: const [FontFeature.tabularFigures()],
                )),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(prefix,
                    style: TextStyle(
                      fontFamily: AppType.family,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textMid,
                      height: 1.5,
                    )),
                if (botLink != null)
                  InkWell(
                    onTap: () async {
                      final url = Uri.parse('https://t.me/BotFather');
                      // ignore: unawaited_futures
                      launchUrl(url, mode: LaunchMode.externalApplication);
                    },
                    child: Text(botLink,
                        style: TextStyle(
                          fontFamily: AppType.family,
                          fontSize: 12.5, height: 1.4,
                          fontWeight: FontWeight.w700,
                          color: tgBlue,
                          decoration: TextDecoration.underline,
                        )),
                  ),
                if (code != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceInput,
                      borderRadius: BorderRadius.circular(R.pill),
                    ),
                    child: Text(code,
                        style: AppType.labelBold(color: AppColors.textHi)),
                  ),
                if (codeBold != null)
                  Text('"$codeBold"',
                      style: AppType.bodyBold()),
                if (suffix != null)
                  Text(suffix,
                      style: AppType.body(color: AppColors.textMid)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TokenEntryCard extends StatefulWidget {
  const _TokenEntryCard({
    required this.adminId,
    required this.adminUsername,
    required this.onConnected,
    required this.tgBlue,
  });
  final String adminId;
  final String adminUsername;
  final VoidCallback onConnected;
  final Color tgBlue;

  @override
  State<_TokenEntryCard> createState() => _TokenEntryCardState();
}

class _TokenEntryCardState extends State<_TokenEntryCard> {
  final _ctrl = TextEditingController();
  bool _busy = false;
  String? _err;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData('text/plain');
    if (data?.text?.isNotEmpty == true && mounted) {
      setState(() {
        _ctrl.text = data!.text!.trim();
        _err = null;
      });
    }
  }

  Future<void> _connect() async {
    final token = _ctrl.text.trim();
    if (token.isEmpty) {
      setState(() => _err = tl('أدخل رمز البوت أوّلاً'));
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    final res = await TelegramApi.connectBot(
      adminId: widget.adminId,
      adminUsername: widget.adminUsername,
      botToken: token,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (res.ok) {
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tl('تمّ الربط بـ@{0}', [res.botUsername ?? "?"]),
            style: TextStyle(fontFamily: AppType.family)),
        backgroundColor: AppColors.success,
        behavior: SnackBarBehavior.floating,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.sm)),
      ));
      widget.onConnected();
    } else {
      setState(() => _err = res.message ?? tl('فشل الربط'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.all(14),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.icon),
        border: Border.all(color: AppColors.border, width: 0.5),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tl('رمز البوت'),
              style: TextStyle(
                fontFamily: AppType.family,
                fontSize: 11, height: 1.25,
                fontWeight: FontWeight.w700,
                color: AppColors.textLow,
                letterSpacing: 0.4,
              )),
          const SizedBox(height: 6),
          Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: AppColors.surfaceInput,
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(
                color: _err != null ? AppColors.error : AppColors.border,
                width: _err != null ? 1 : 0.5,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ctrl,
                    obscureText: false,
                    style: TextStyle(
                      fontFamily: AppType.family,
                      fontSize: 12.5, height: 1.4,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      isCollapsed: true,
                      hintText: '123456789:AAE...',
                      hintStyle: AppType.body(color: AppColors.textLow),
                    ),
                    onChanged: (_) {
                      if (_err != null) setState(() => _err = null);
                    },
                  ),
                ),
                IconButton(
                  icon: Icon(LucideIcons.clipboardPaste300,
                      size: 18, color: widget.tgBlue),
                  onPressed: _pasteFromClipboard,
                  tooltip: tl('لصق من الحافظة'),
                  splashRadius: 18,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 32, minHeight: 32),
                ),
              ],
            ),
          ),
          if (_err != null) ...[
            const SizedBox(height: 6),
            Text(_err!,
                style: AppType.pillBold(color: AppColors.error)),
          ],
          const SizedBox(height: 12),
          SizedBox(
            height: 46,
            child: FilledButton.icon(
              onPressed: _busy ? null : _connect,
              icon: _busy
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 1.5, color: AppColors.onBrand))
                  : const Icon(LucideIcons.link300, size: 16),
              label: Text(tl('ربط البوت'),
                  style: TextStyle(
                    fontFamily: AppType.family,
                    fontSize: 13, height: 1.35,
                    fontWeight: FontWeight.w700,
                  )),
              style: FilledButton.styleFrom(
                backgroundColor: widget.tgBlue,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(R.md)),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(LucideIcons.shieldCheck300, size: 12, color: AppColors.textLow),
              const SizedBox(width: 5),
              Text(tl('رمز البوت يُحفظ مشفَّراً — لا يظهر مجدَّداً.'),
                  style: TextStyle(
                    fontFamily: AppType.family,
                    fontSize: 10.5, height: 1.3,
                    color: AppColors.textLow,
                    fontWeight: FontWeight.w600,
                  )),
            ],
          ),
        ],
      ),
    );
  }
}

// keep imports clean
// ignore: unused_element
void _unused() {
  // ignore: unused_local_variable
  const _ = Sp.md;
}

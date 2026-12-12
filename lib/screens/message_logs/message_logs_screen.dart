import 'dart:async';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/broadcast_api.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../core/util/server_time.dart';
import '../desktop/desk_widgets.dart';
import '../../core/widgets/app_sheet.dart';
import '../../api/company_route.dart';
import '../../widgets/merged_section.dart';
import '../../widgets/skeleton.dart';
import 'message_logs_parts.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// شاشة "حالة الرسائل" — نُقلت من v1 mobile-app/message_logs_screen.
///
/// تعرض كل رسائل WhatsApp (queue + send_logs) بغضّ النظر عن نوعها
/// (broadcast, activation, extension, debt_reminder, expiry_warning, …).
/// المدير يستعملها ليتأكد أن رسالة معيّنة أُرسلت فعلاً + يقرأ نصّها
/// كاملاً + يرى سبب الفشل + يعيد المحاولة.
///
/// ١٢ ديسمبر ٢٠٢٦ — التصميم الجديد (قطعه في message_logs_parts.dart): المدّة (اليوم · 7 أيام · الكلّ) وعددها، خانات «وصلت · تنتظر ·
/// فشلت» هي تصفية الحالة، النوع بورقة، البحث برمز، القائمة مجمّعة باليوم، وسبب الفشل بالكلام. المنطق كما كان.
///
/// الفلاتر:
///   - status: all / sent / pending / failed / cancelled
///   - type:   all / broadcast / debt_reminder / expiry_warning /
///             service_end / activation / renewal / payment
///   - search: username | phone | body
///   - نافذة زمنية اختياريّة (dateFrom/dateTo)
///
/// auto-refresh: كل 15 ثانية إذا في رسائل pending — تلقائياً يوقف
/// لمّا الكل يخلص.
class MessageLogsScreen extends StatefulWidget {
  const MessageLogsScreen({super.key});

  /// «كل الشركات»: بغلاف قسمها (للعرض لكلّ شركة) — من «قوائم أخرى» ومن «الإرسال الجماعيّ» معاً.
  static Widget mergedPage() => MergedSection(
      readOnly: true,
      prefixes: const ['/api/whatsapp/message-logs', '/api/whatsapp/broadcasts', '/api/whatsapp/broadcast'],
      perms: const ['whatsapp.broadcast', 'whatsapp.send'],
      lockTitle: 'more.message_logs'.tr(),
      child: const MessageLogsScreen());

  @override
  State<MessageLogsScreen> createState() => _MessageLogsScreenState();
}

class _MessageLogsScreenState extends State<MessageLogsScreen> {
  final _scroll = ScrollController();
  final _searchCtrl = TextEditingController();
  Timer? _autoRefresh;
  Timer? _searchDebounce;

  // ١٢ ديسمبر (التصميم الجديد): المدّة أوّلاً — آخر 7 أيام افتراضاً، وخانات «وصلت · تنتظر · فشلت» هي التصفية، والنوع بورقة.
  MlPeriod _period = MlPeriod.week;
  String _statusFilter = 'all';
  String _typeFilter = 'all';
  String _search = '';
  bool _searching = false;
  bool _loading = false;
  bool _hasMore = false;
  int _page = 1;
  List<MessageLog> _messages = const [];

  /// أعداد المدّة بكلّ حالاتها (ردّ طلب «الكلّ») — الخانات تبقى بأعدادها حين تُصفّى القائمة بحالةٍ واحدة.
  LogsStats? _stats;

  /// التحميل الأحدث يغلب: تغيير التصفية أثناء جلبٍ جارٍ لا يُسقَط، وردّ الأقدم يُهمَل.
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load(refresh: true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _searchCtrl.dispose();
    _autoRefresh?.cancel();
    _searchDebounce?.cancel();
    super.dispose();
  }

  void _onScroll() {
    if (!_hasMore || _loading) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 200) {
      _load();
    }
  }

  Future<void> _load({bool refresh = false}) async {
    if (_loading && !refresh) return;
    final seq = ++_seq;
    // 2026-07-13: عند refresh (تغيير فلتر/بحث) امسح القائمة القديمة فوراً — إبقاؤها يوهم أنّها نتائج الفلتر الجديد.
    setState(() {
      _loading = true;
      if (refresh) {
        _messages = const [];
        _hasMore = false;
      }
    });
    final page = refresh ? 1 : _page;
    final from = mlDateFrom(_period, mlNow());
    // شركة القسم من شجرته صراحةً (مراجعة 179): التحديث الدوريّ (١٥ث) يجري والقسم مخفيٌّ أو مغطّى — لا يأخذ وجهة ما فوقه
    final key = MergedSection.routeKeyOf(context);
    Future<({bool ok, List<MessageLog> messages, LogsStats? stats, int total, bool hasMore})> ask(String status, {int pg = 1, int limit = 50}) =>
        CompanyRoute.pin(
            key,
            () => BroadcastApi.messageLogs(
                  statusFilter: status,
                  typeFilter: _typeFilter,
                  search: _search,
                  dateFrom: from,
                  page: pg,
                  limit: limit,
                ));
    final r = await ask(_statusFilter, pg: page);
    // أعداد الخانات: القائمة مصفّاةٌ بحالة ⇒ طلبٌ بسطرٍ واحد بلا حالة (بالتحديث وحده)
    LogsStats? all = _statusFilter == 'all' ? r.stats : null;
    if (refresh && _statusFilter != 'all') all = (await ask('all', limit: 1)).stats;
    if (!mounted || seq != _seq) return;
    setState(() {
      _messages = refresh ? r.messages : [..._messages, ...r.messages];
      if (all != null) _stats = all;
      _hasMore = r.hasMore;
      _page = page + 1;
      _loading = false;
    });
    // شغّل auto-refresh لو في pending
    if ((_stats?.pending ?? 0) + (_stats?.processing ?? 0) > 0) {
      _startAutoRefresh();
    } else {
      _autoRefresh?.cancel();
    }
  }

  void _startAutoRefresh() {
    _autoRefresh?.cancel();
    _autoRefresh = Timer.periodic(const Duration(seconds: 15), (_) {
      final pending = (_stats?.pending ?? 0) + (_stats?.processing ?? 0);
      if (pending > 0) {
        _load(refresh: true);
      } else {
        _autoRefresh?.cancel();
      }
    });
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      setState(() => _search = value.trim());
      _load(refresh: true);
    });
  }

  void _toggleSearch() {
    setState(() => _searching = !_searching);
    if (!_searching) {
      _searchDebounce?.cancel();
      _searchCtrl.clear();
      if (_search.isNotEmpty) {
        _search = '';
        _load(refresh: true);
      }
    }
  }

  void _setPeriod(MlPeriod p) {
    if (p == _period) return;
    setState(() => _period = p);
    _load(refresh: true);
  }

  /// خانة الحالة: الضغطة تصفّي بها، والثانية تزيل التصفية.
  void _toggleStatus(String s) {
    setState(() => _statusFilter = _statusFilter == s ? 'all' : s);
    _load(refresh: true);
  }

  Future<void> _pickType() async {
    final t = await showMlTypeSheet(context, _typeFilter);
    if (t == null || t == _typeFilter || !mounted) return;
    setState(() => _typeFilter = t);
    _load(refresh: true);
  }

  Future<void> _retry(MessageLog m) async {
    // نستعمل نفس endpoint retry-failed مع sinceHours صغير — لو الـmsg
    // موجودة في الطابور بحالة failed رح تجدَّد لـpending.
    HapticFeedback.selectionClick();
    final r = await BroadcastApi.retryFailed(sinceHours: 1);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
            r.ok ? (r.message ?? tl('أُعيدت المحاولة')) : (r.message ?? tl('فشل'))),
        backgroundColor: r.ok ? AppColors.brand : AppColors.error,
        behavior: SnackBarBehavior.floating,
      ),
    );
    if (r.ok) _load(refresh: true);
  }

  void _showDetail(MessageLog m) {
    showAppSheet(
      barrierColor: AppColors.scrim,
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(R.card)),
      ),
      // «كل الشركات»: رسالة شركةٍ غير المفتوحة للعرض — بلا «إعادة المحاولة» (من صفحتها)
      builder: (_) => _MessageDetailSheet(message: m, onRetry: MergedSection.viewOnlyOf(context) ? null : _retry),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final failed = _stats?.failed ?? 0;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            tl('حالة الرسائل'),
            style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16),
          ),
          iconTheme: IconThemeData(color: AppColors.textHi),
          actions: [
            IconButton(
              key: const ValueKey('ml-search'),
              tooltip: tl('بحث'),
              icon: Icon(_searching ? LucideIcons.x300 : LucideIcons.search300, size: 20, color: AppColors.textMid),
              onPressed: _toggleSearch,
            ),
            IconButton(
              tooltip: tl('تحديث'),
              icon: Icon(LucideIcons.refreshCw300, size: 18, color: AppColors.textMid),
              onPressed: _loading ? null : () => _load(refresh: true),
            ),
          ],
        ),
      ),
      body: MergedSectionBody(
        child: RefreshIndicator(
          color: AppColors.brand,
          onRefresh: () => _load(refresh: true),
          child: ListView(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
            children: [
              if (_searching) ...[
                _searchField(),
                const SizedBox(height: Sp.md),
              ],
              MlSummary(period: _period, stats: _stats, status: _statusFilter, onPeriod: _setPeriod, onStatus: _toggleStatus),
              const SizedBox(height: Sp.md),
              Row(
                children: [
                  MlTypeButton(label: mlTypeFilterLabel(_typeFilter), active: _typeFilter != 'all', onTap: _pickType),
                  const Spacer(),
                  if (_statusFilter != 'all')
                    TextButton.icon(
                      key: const ValueKey('ml-clear'),
                      onPressed: () => _toggleStatus(_statusFilter),
                      icon: Icon(LucideIcons.x300, size: 14, color: AppColors.textMid),
                      label: Text(tl('إزالة التصفية'), style: AppType.label(color: AppColors.textMid)),
                    ),
                ],
              ),
              if (failed > 0 && _statusFilter != 'failed') ...[
                const SizedBox(height: Sp.sm),
                MlFailNotice(count: failed, onOpen: () => _toggleStatus('failed')),
              ],
              const SizedBox(height: Sp.md),
              if (_messages.isEmpty)
                (_loading
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 48),
                        child: LookLoading(child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
                      )
                    : MlEmpty(status: _statusFilter, searching: _search.isNotEmpty))
              else
                ...mlDayGroups(_messages, mlNow(), onTap: _showDetail),
              if (_hasMore)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _searchField() {
    return TextField(
      key: const ValueKey('ml-search-field'),
      controller: _searchCtrl,
      autofocus: true,
      onChanged: _onSearchChanged,
      style: AppType.input(color: AppColors.textHi).copyWith(fontSize: 13),
      decoration: InputDecoration(
        hintText: tl('الاسم أو الهاتف أو نصّ الرسالة'),
        hintStyle: AppType.muted().copyWith(fontSize: 12.5),
        prefixIcon: Icon(LucideIcons.search300, size: 16, color: AppColors.textMid),
        filled: true,
        fillColor: AppColors.surfaceInput,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.brand)),
      ),
    );
  }
}

/// Bottom sheet لعرض الرسالة كاملة + retry + نسخ.
class _MessageDetailSheet extends StatelessWidget {
  const _MessageDetailSheet({required this.message, required this.onRetry});
  final MessageLog message;
  final Future<void> Function(MessageLog)? onRetry;

  @override
  Widget build(BuildContext context) {
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.messageSquare300,
        title: tl('تفاصيل الرسالة'),
        subtitle: '',
        onClose: () => Navigator.of(context).pop(),
      ),
      scrollable: false,
      bodyPadding: EdgeInsets.zero,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.lg, Sp.xl, Sp.xxl),
        children: [
          const SizedBox(height: 12),
          _row(tl('المستلم'),
              message.recipientName ?? message.recipientUsername ?? '—'),
          if ((message.recipientPhone ?? '').isNotEmpty)
            _row(tl('الهاتف'), message.recipientPhone!, mono: true),
          if ((message.recipientUsername ?? '').isNotEmpty &&
              (message.recipientName ?? '').isNotEmpty)
            _row(tl('اسم المستخدم'), message.recipientUsername!, mono: true),
          _row(tl('الحالة'), _statusText(message.status)),
          if ((message.messageType ?? '').isNotEmpty)
            _row(tl('النوع'), _typeLabel(message.messageType!)),
          _row(tl('التاريخ'), _formatFullDateTime(message.createdAt)),
          if (message.isFailed && (message.errorMessage ?? '').isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.dangerSoftBg,
                borderRadius: BorderRadius.circular(R.sm),
                border: Border.all(color: AppColors.dangerSoftBorder),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(LucideIcons.triangleAlert300,
                      size: 14, color: AppColors.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      message.errorMessage!,
                      style: AppType.subtitle(color: AppColors.error)
                          .copyWith(fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Text(
            tl('نصّ الرسالة'),
            style: AppType.label(color: AppColors.textMid)
                .copyWith(fontSize: 12.5),
          ),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.surfaceInput,
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(color: AppColors.border),
            ),
            child: SelectableText(
              (message.messagePreview ?? '').isEmpty
                  ? '—'
                  : message.messagePreview!,
              style: AppType.input(color: AppColors.textHi)
                  .copyWith(fontSize: 13, height: 1.6),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(
                        ClipboardData(text: message.messagePreview ?? ''));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(tl('تمّ نسخ النصّ')),
                        backgroundColor: AppColors.brand,
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  },
                  icon: const Icon(LucideIcons.copy300, size: 14),
                  label: Text(tl('نسخ النصّ')),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textMid,
                    side: BorderSide(color: AppColors.border),
                  ),
                ),
              ),
              if (message.isFailed && onRetry != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      Navigator.of(context).pop();
                      await onRetry!(message);
                    },
                    icon: const Icon(LucideIcons.rotateCw300, size: 14),
                    label: Text(tl('إعادة المحاولة')),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.warning,
                      foregroundColor: AppColors.onBrand,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  Widget _row(String label, String value, {bool mono = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 82,
            child: Text(label, style: AppType.muted().copyWith(fontSize: 11.5)),
          ),
          Expanded(
            child: Text(
              value,
              style: AppType.subtitle(color: AppColors.textHi).copyWith(
                fontSize: 12.5,
                fontFamily: AppType.family,
                fontFeatures:
                    mono ? const [FontFeature.tabularFigures()] : null,
              ),
              textDirection: mono ? TextDirection.ltr : null,
            ),
          ),
        ],
      ),
    );
  }

  String _statusText(String s) {
    switch (s) {
      case 'sent':
        return tl('أُرسلت');
      case 'pending':
        return tl('انتظار');
      case 'processing':
        return tl('يُرسل الآن');
      case 'failed':
        return tl('فشل');
      case 'cancelled':
        return tl('مُلغى');
      default:
        return s;
    }
  }

  // نسخة مطابقة لـ _MessageLogsScreenState._typeLabel — نُكرّرها هنا لأن
  // الأخرى private. تعرض label بدل message_type الخام (payment_confirmation
  // → "تسديد" مثلاً).
  String _typeLabel(String t) {
    switch (t) {
      case 'general':
      case 'broadcast':
      case 'manual':
        return tl('تبليغ');
      case 'debtors':
      case 'debt_reminder':
        return tl('تذكير دين');
      case 'expired':
      case 'service_end':
        return tl('انتهاء الخدمة');
      case 'expiring':
      case 'expiry_warning':
        return tl('قرب انتهاء');
      case 'activation':
      case 'activation_direct':
      case 'activation_notice':
        return tl('تفعيل');
      case 'renewal':
      case 'extension':
        return tl('تمديد');
      case 'payment_receipt':
      case 'payment':
      case 'payment_confirmation':
        return tl('تسديد');
      case 'welcome_message':
        return tl('ترحيب');
      case 'subscriber_info':
        return tl('معلومات');
      case 'connection_alert':
        return tl('تنبيه اتصال');
      default:
        return t;
    }
  }

  /// ISO string → "YYYY/MM/DD HH:mm صباحاً/مساءً" بتوقيت الجهاز.
  /// الـbackend يرسل createdAt بصيغة `2026-07-08T19:08:42.000Z` — العرض
  /// الخام غير مفهوم للمستخدم فنحوّله لتاريخ محلي مع 12h + إشارة ص/م.
  String _formatFullDateTime(String raw) {
    // ⚠️ من `whatsapp_message_queue` و`whatsapp_send_logs` — جدولانا،
    // وقيمُهما UTC (تُحقّق: الخادم وMySQL على UTC).
    //
    // و`.toLocal()` السابق كان بلا أثر: النصّ العاري يُنتج DateTime
    // محلّيّاً أصلاً، فتحويلُه إلى محلّيّ لا يفعل شيئاً. يبدو كأنّه
    // يحرس ولا يحرس.
    final dt = parseServerUtc(raw);
    if (dt == null) return raw;
    String two(int n) => n.toString().padLeft(2, '0');
    final h24 = dt.hour;
    final h12 = h24 == 0 ? 12 : (h24 > 12 ? h24 - 12 : h24);
    final ampm = h24 >= 12 ? tl('مساءً') : tl('صباحاً');
    return '${dt.year}/${two(dt.month)}/${two(dt.day)} '
        '${two(h12)}:${two(dt.minute)} $ampm';
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/company_route.dart';
import '../api/renew_requests_api.dart';
import '../api/tickets_api.dart';
import '../models/merged_company.dart';
import 'inbox_service.dart';
import 'merged_mode.dart';

/// طلبات التجديد المفتوحة لشركةٍ غير المفتوحة — بالجرس.
@immutable
class MergedBellRenew {
  const MergedBellRenew({required this.company, required this.items, required this.pending, required this.canAct, required this.asOf, this.exec = false});
  final MergedCompany company;

  /// خادمها يعلن «تفعيل الآن» / «تسديد الآن» لطلبها الموجَّه (renew-settings.exec بقراءتها الموجَّهة — لصاحب الحساب وخلف مفتاحيه
  /// renew_routed ثمّ rx_routed). false = الأزرار كما كانت (قبول / رفض / «تمّ»).
  final bool exec;

  /// المفتوحة: «بانتظارك» أوّلاً ثمّ المقبولة.
  final List<RenewRequest> items;
  final int pending;

  /// الخادم يقبل قراراتها الموجَّهة الآن (routed_writes ⇐ مفتاحه renew_routed).
  final bool canAct;

  /// متى سُئلت قائمتها — إشعارٌ وصل قبله حالُه فيها ([MergedBell.inboxDuplicates]).
  final DateTime asOf;

  /// للعرض هنا: الخادم لا يقبل قراراتها الموجَّهة الآن، أو صفحةٌ ليست صفحة الموظّف الحاليّة ([MergedOps.writeLockAt]) — قاعدة
  /// قسمها نفسها (`RenewRequestsScreen`).
  bool get viewOnly => !canAct || MergedOps.writeLockAt(company.key) != null;
}

/// تذاكر المشتركين التي تنتظر لشركةٍ غير المفتوحة — بالجرس.
@immutable
class MergedBellTickets {
  const MergedBellTickets({required this.company, required this.access, required this.bell, required this.asOf});
  final MergedCompany company;
  final TicketsAccess access;
  final TicketsBell bell;
  final DateTime asOf;

  TicketCounts get _counts => access.counts ?? const TicketCounts();

  /// ما يعدّه الجرس لها — قاعدة المفتوحة نفسها ([ticketsBadgeCount] بـ[TicketsState.badgeRule]).
  int get badge => ticketsBadgeCount(_counts, outside: bell.outside, rule: TicketsState.badgeRule);

  /// كلّ ما ينتظر فيها (لسطر «و N غيرها…»).
  int get waiting => bell.waitingOf(_counts);

  /// للعرض هنا: الخادم لا يقبل الردّ وتغيير الحالة الموجَّهين الآن (routed_writes ⇐ مفتاحه tickets_routed)، أو صفحةٌ ليست صفحة
  /// الموظّف الحاليّة — قاعدة قسمها نفسها (`TicketsScreen`).
  bool get viewOnly => access.routedWrites != true || MergedOps.writeLockAt(company.key) != null;
}

/// 🔔 الجرس في «كل الشركات» (٢٦ ديسمبر ٢٠٢٦ — المالك: «كلها ب ٢٢٢» بعد أن نزل بالموقع ليلتها؛ قاعدته الدائمة: كلّ ميزةٍ تُسلَّم
/// بـ«كل الشركات» بالموقع والتطبيق). كان جرس التطبيق هناك لطلبات التجديد وتذاكر الشركة **المفتوحة** وحدها — وصاحب أكثر من شركة
/// يعيش في هذا الوضع، فطلبٌ ينتظر بشركةٍ أخرى لا يراه حتى يبدّل إليها.
///
/// هنا ما ينتظر في **الشركات غير المفتوحة**: قراءةٌ موجَّهة لكلّ شركةٍ بمفتاحها ([CompanyRoute.run]) — المفتوحة تبقى بحالها
/// ([RenewRequestsState] · [TicketsState]) كما كانت حرفاً، والجرس يجمع الاثنين. القسمان يخدمهما الخادم موجَّهين للساس وايرث لنك
/// والشركات المُضافة وفايبر اكس (قراءةً). كلّ طلبٍ وتذكرةٍ بشركته، والنقر يفتحه داخل شركته (القرار والردّ حين يعلن الخادم قبوله
/// موجَّهاً، وإلّا للعرض بسببه). لا يتبع مختارة الشريط — طلبٌ ينتظر لا يختفي لأنّ الشريط على شركةٍ أخرى.
///
/// شركةٌ تعذّرت قراءتها تُبقي ما عُرف عنها (لا صفر مزعوم) وتُسمّى ([failedNames]) حتى تنجح؛ وشركةٌ قال خادمها «القسم ليس لك»
/// تخرج. خارج الوضع: لا طلب ولا رقم.
class MergedBell {
  MergedBell._();

  /// يتقدّم مع كلّ تغيّر — الجرس وصندوقه يستمعان له، والاستماع نفسه يقرأ (كحال المفتوحة).
  static final ValueNotifier<int> tick = _tick;
  static final _MergedBellTick _tick = _MergedBellTick();

  static const ttl = Duration(minutes: 2);
  static const _cooldown = Duration(seconds: 20);

  /// من يخدم «طلبات التفعيل» و«تذاكر المشتركين» موجَّهاً (جدول التوجيه بالخادم).
  static bool served(MergedCompany c) =>
      c.provider == MergedProvider.sas4 ||
      c.provider == MergedProvider.earthlink ||
      c.provider == MergedProvider.kit ||
      c.provider == MergedProvider.fiberx;

  static Map<String, MergedBellRenew> _renew = const {};
  static Map<String, MergedBellTickets> _tickets = const {};
  static List<String> _failedNames = const [];
  static int _epoch = 0;
  static DateTime? _fetchedAt;
  static DateTime? _failedAt;
  static Future<void>? _inflight;
  static String? _lastInboxId;
  static bool _watching = false;

  static bool get on => MergedMode.active.value;

  /// طلبات الشركات غير المفتوحة — بترتيب الشركات في الحساب.
  ///
  /// معرّف الطلب (والتذكرة) واحدٌ في الخادم كلّه؛ فطلبٌ ظهر للمفتوحة أو لشركةٍ قبلها يعني الصفحة نفسها برابطٍ آخر (رابطان لصفحةٍ
  /// واحدة، أو مفتوحةٌ لم تُعرف بين شركاتك بمعرّف مديرها) ⇒ لا تُعرض ولا تُعدّ مرّتين.
  static List<MergedBellRenew> get renew {
    if (!on || _renew.isEmpty) return const [];
    final snap = RenewRequestsState.gate.value;
    final seen = <int>{
      if (snap != null && snap.on)
        for (final r in snap.items) r.id,
    };
    final out = <MergedBellRenew>[];
    for (final p in _renew.values) {
      if (p.items.any((r) => seen.contains(r.id))) continue;
      seen.addAll(p.items.map((r) => r.id));
      out.add(p);
    }
    return out;
  }

  /// تذاكر الشركات غير المفتوحة — بالقاعدة نفسها ([renew]).
  static List<MergedBellTickets> get tickets {
    if (!on || _tickets.isEmpty) return const [];
    final seen = <int>{if (TicketsState.inBell) ...TicketsState.bell.value.known.keys};
    final out = <MergedBellTickets>[];
    for (final p in _tickets.values) {
      if (p.bell.known.keys.any(seen.contains)) continue;
      seen.addAll(p.bell.known.keys);
      out.add(p);
    }
    return out;
  }

  /// شركاتٌ تعذّرت قراءة ما ينتظر فيها آخر مرّة (بأسمائها) — ما عُرف عنها قبلها باقٍ كما هو.
  static List<String> get failedNames => on ? _failedNames : const [];

  /// «بانتظارك» من طلبات التجديد في الشركات غير المفتوحة.
  static int get renewPending {
    var n = 0;
    for (final p in renew) {
      n += p.pending;
    }
    return n;
  }

  /// ما يعدّه الجرس من تذاكر الشركات غير المفتوحة.
  static int get ticketsBadge {
    var n = 0;
    for (final p in tickets) {
      n += p.badge;
    }
    return n;
  }

  /// إشعاراتٌ غير مقروءة في الصندوق لطلبٍ أو تذكرةٍ يعدّها هذا الجرس أصلاً لشركتها — تُطرح فلا يُعدّ الشيء مرّتين (قاعدة المفتوحة
  /// نفسها: [RenewRequestsState.inboxDuplicates] · [TicketsState.inboxDuplicates]): معدودٌ الآن، أو وصل قبل آخر سؤالٍ لقائمة شركته.
  static int get inboxDuplicates {
    if (!on || (_renew.isEmpty && _tickets.isEmpty)) return 0;
    final renewOf = {for (final p in renew) p.company.adminId: p};
    final ticketsOf = {for (final p in tickets) p.company.adminId: p};
    var n = 0;
    for (final x in InboxService.all) {
      if (x.isRead) continue;
      final company = (x.data['company_admin_id'] ?? '').trim();
      if (company.isEmpty) continue; // بلا وسم شركة ⇒ للمفتوحة: حالها هي تعدّه
      final type = x.data['type'];
      if (type == 'renew_request') {
        final p = renewOf[company];
        if (p == null) continue;
        final id = int.tryParse(x.data['request_id'] ?? '');
        if ((id != null && p.items.any((r) => r.isPending && r.id == id)) || !x.receivedAt.isAfter(p.asOf)) n++;
      } else if (type == 'portal_ticket') {
        final p = ticketsOf[company];
        if (p == null) continue;
        final id = int.tryParse(x.data['ticket_id'] ?? '');
        if ((id != null && p.bell.isCounted(id, TicketsState.badgeRule)) || !x.receivedAt.isAfter(p.asOf)) n++;
      }
    }
    return n;
  }

  /// يقرأ الشركات غير المفتوحة (بمهلة [ttl] إلّا بـ[force]). خارج الوضع لا شيء. لا يرمي.
  static Future<void> ensureFresh({bool force = false}) {
    if (!on) {
      _drop();
      return Future<void>.value();
    }
    final running = _inflight;
    if (running != null) return running;
    final now = DateTime.now();
    if (!force) {
      final at = _fetchedAt;
      if (at != null && now.difference(at) < ttl) return Future<void>.value();
      final failed = _failedAt;
      if (failed != null && now.difference(failed) < _cooldown) return Future<void>.value();
    }
    final epoch = _epoch;
    late final Future<void> run;
    run = _fetch(epoch).catchError((Object e) {
      if (kDebugMode) debugPrint('⚠️ MergedBell: $e');
    }).whenComplete(() {
      if (identical(_inflight, run)) _inflight = null;
    });
    _inflight = run;
    return run;
  }

  static Future<void> _fetch(int epoch) async {
    final open = (await MergedMode.openAdminId())?.trim() ?? '';
    if (epoch != _epoch || !on) return;
    if (open.isEmpty) {
      // المفتوحة غير معروفة: لا يُسأل أحد — وإلّا عُدّت طلباتها مرّتين (حالها هي + هنا). يُعاد بعد التبريد
      _failedAt = DateTime.now();
      return;
    }
    final targets = [
      for (final c in MergedMode.usable)
        if (c.adminId != open && served(c)) c,
    ];
    final renew = <String, MergedBellRenew>{};
    final tickets = <String, MergedBellTickets>{};
    final failedNames = <String>[];
    // شركتان معاً على الأكثر (كقوائم المشتركين المدموجة)
    for (var i = 0; i < targets.length; i += 2) {
      final part = await Future.wait([for (final c in targets.skip(i).take(2)) _one(c)]);
      if (epoch != _epoch || !on) return;
      for (final r in part) {
        final key = r.company.key;
        if (r.renewFailed) {
          final prev = _renew[key];
          if (prev != null) renew[key] = prev;
        } else if (r.renew != null) {
          renew[key] = r.renew!;
        }
        if (r.ticketsFailed) {
          final prev = _tickets[key];
          if (prev != null) tickets[key] = prev;
        } else if (r.tickets != null) {
          tickets[key] = r.tickets!;
        }
        if (r.renewFailed || r.ticketsFailed) failedNames.add(r.company.name);
      }
    }
    _renew = renew;
    _tickets = tickets;
    _failedNames = List<String>.unmodifiable(failedNames);
    _fetchedAt = DateTime.now();
    _failedAt = failedNames.isEmpty ? null : _fetchedAt;
    tick.value++;
  }

  /// شركةٌ واحدة: قسماها بمفتاحها. `*Failed` = تعذّر السؤال (يبقى ما عُرف)؛ القسم null بلا فشل = ليس له فيها.
  static Future<({MergedCompany company, MergedBellRenew? renew, bool renewFailed, MergedBellTickets? tickets, bool ticketsFailed})> _one(
      MergedCompany c) async {
    MergedBellRenew? renew;
    var renewFailed = false;
    // موظّفٌ بـ«كل الصفحات»: صفحةٌ لا يملك قسمها بخريطتها لا تُسأل
    if (MergedMode.pagePerm(c.key, 'renew_requests.use') != false) {
      try {
        final asked = DateTime.now();
        final r = await CompanyRoute.run(c.key, () async {
          final a = await RenewRequestsApi.access();
          if (a == null) return (failed: true, list: null, exec: false);
          if (!a.available || !a.canUse) return (failed: false, list: null, exec: false);
          final l = await RenewRequestsApi.list();
          return (failed: l == null, list: l, exec: a.exec);
        });
        renewFailed = r.failed;
        final l = r.list;
        if (l != null) {
          renew = MergedBellRenew(
            company: c,
            items: List<RenewRequest>.unmodifiable(sortOpenFirst(l.items)),
            pending: l.pending,
            canAct: l.routedWrites == true,
            asOf: asked,
            exec: r.exec,
          );
        }
      } catch (_) {
        renewFailed = true;
      }
    }
    MergedBellTickets? tickets;
    var ticketsFailed = false;
    if (MergedMode.can(c.key, 'tickets.view')) {
      try {
        final asked = DateTime.now();
        final r = await CompanyRoute.run(c.key, () async {
          final a = await TicketsApi.summary();
          if (a == null) return (failed: true, access: null, bell: null);
          if (!a.on || a.scoped) return (failed: false, access: null, bell: null);
          final b = await TicketsState.readBell(a.counts ?? const TicketCounts());
          return (failed: b == null, access: a, bell: b);
        });
        ticketsFailed = r.failed;
        if (r.access != null && r.bell != null) {
          tickets = MergedBellTickets(company: c, access: r.access!, bell: r.bell!, asOf: asked);
        }
      } catch (_) {
        ticketsFailed = true;
      }
    }
    return (company: c, renew: renew, renewFailed: renewFailed, tickets: tickets, ticketsFailed: ticketsFailed);
  }

  /// العودة للتطبيق: بمهلةٍ قصيرة لا كلّ رجوع.
  static Future<void> onResume() {
    if (!on) return Future<void>.value();
    final at = _fetchedAt;
    if (at != null && DateTime.now().difference(at) < const Duration(seconds: 20)) return Future<void>.value();
    return ensureFresh(force: true);
  }

  /// صندوق الإشعارات تغيّر: إشعار طلبٍ أو تذكرةٍ **لشركةٍ غير المفتوحة** لم نره ⇒ قوائمها من جديد (الجرس يعدّه فوراً).
  static void onInboxChanged() {
    if (!on) return;
    String? id;
    for (final x in InboxService.all) {
      final type = x.data['type'];
      if ((type == 'renew_request' || type == 'portal_ticket') && (x.data['company_admin_id'] ?? '').trim().isNotEmpty) {
        id = x.id;
        break;
      }
    }
    if (id == null || id == _lastInboxId) return;
    final first = _lastInboxId == null;
    _lastInboxId = id;
    // أوّل قراءةٍ للصندوق تعرّفنا بآخر إشعارٍ قائم ولا تعني جديداً — إلّا والحال معروفٌ أصلاً
    if (first && _fetchedAt == null) return;
    unawaited(ensureFresh(force: true));
  }

  /// الوضع فُتح وجرسٌ معروضٌ يستمع ⇒ يُقرأ (بلا مستمعٍ لا طلب: لا قراءة في الخلفيّة لشاشةٍ لا جرس فيها — أوّل مستمعٍ يقرأ)؛
  /// أُغلق ⇒ لا شيء يبقى.
  static void _watchMode() {
    if (_watching) return;
    _watching = true;
    MergedMode.active.addListener(() {
      if (!on) {
        _drop();
      } else if (_tick.watched) {
        unawaited(ensureFresh(force: true));
      }
    });
  }

  static void _drop() {
    if (_renew.isEmpty && _tickets.isEmpty && _failedNames.isEmpty && _fetchedAt == null && _inflight == null) return;
    _epoch++;
    _renew = const {};
    _tickets = const {};
    _failedNames = const [];
    _fetchedAt = null;
    _failedAt = null;
    _inflight = null;
    tick.value++;
  }

  /// تبديل الجلسة أو الخروج ([MergedMode.reset]): لا يرى التالي ما كان ينتظر سابقه.
  static void reset() {
    _epoch++;
    _renew = const {};
    _tickets = const {};
    _failedNames = const [];
    _fetchedAt = null;
    _failedAt = null;
    _inflight = null;
    _lastInboxId = null;
    tick.value++;
  }

  /// للاختبارات: لا قراءة جارية.
  @visibleForTesting
  static bool get debugIdle => _inflight == null;

  @visibleForTesting
  static void debugSet({List<MergedBellRenew> renew = const [], List<MergedBellTickets> tickets = const [], List<String> failed = const []}) {
    _epoch++;
    _inflight = null;
    _renew = {for (final p in renew) p.company.key: p};
    _tickets = {for (final p in tickets) p.company.key: p};
    _failedNames = List<String>.unmodifiable(failed);
    _fetchedAt = DateTime.now();
    _failedAt = null;
    tick.value++;
  }
}

class _MergedBellTick extends ValueNotifier<int> {
  _MergedBellTick() : super(0);

  /// جرسٌ معروضٌ يستمع الآن.
  bool get watched => hasListeners;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    MergedBell._watchMode();
    // بعد البناء لا أثناءه: الجلب يكتب القيمة فيُعيد بناء المستمعين
    scheduleMicrotask(MergedBell.ensureFresh);
  }
}

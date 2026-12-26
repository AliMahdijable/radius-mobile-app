import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/big_subscribers_api.dart';
import '../api/subscriber_contacts_api.dart';
import '../core/util/phone_search.dart';
import '../models/subscriber.dart';
import 'employee_visibility.dart';
import 'merged_mode.dart';
import 'subscriber_address_index.dart';

/// «الرقم الثاني» لكلّ مشتركي الصفحة بطلبٍ واحد — للبحث به وعمود الهاتف بجدول الحاسبة (المالك ١ ديسمبر: «تطبيق الحاسبه
/// والموبايل نريد البحث باوسطه رقم الهاتف او رقم الهاتف الثاني وتطبيق الحاسبة حقل رقم الهاتف خلي يظهر الرقم ان وجد او اي رقم
/// موجود مع تميز هذا رقم ساس لو ثانوي»).
///
/// - الأرقام على خادمنا («أرقام تواصل إضافيّة» — `server/subscriberContacts.js`)، لا في الساس: `GET …/subscriber-contacts/all`.
/// - للصفحة المفتوحة بطلبها، و«كل الشركات» (٢١ ديسمبر — المالك: «كملهن»): أرقام كلّ شركةٍ أخرى ظهرت صفوفها بطلبها الموجَّه
///   ([ensureCompanies] — الخادم subscriber-contacts-all)؛ صفّ شركةٍ لم تُعرف أرقامها بعد (أو خادمٌ أقدم) يبقى خارج فلتر «رقم الهاتف»
///   ([knownFor]) ولا يُبحث برقمه الثاني.
/// - الموظّف الذي لا يرى الهواتف ([Sees.phones]) ⇒ لا شيء (لا جلب ولا بحث ولا عرض).
/// - تُجدَّد بعد [ttl]؛ فشلٌ يبقي آخر ما عُرف ويُعاد بعد ٣٠ ثانية؛ والمحفوظ من كارت المشترك يظهر فوراً ([remember]).
abstract final class SubscriberContactsIndex {
  static const ttl = Duration(minutes: 2);
  static const _retry = Duration(seconds: 30);
  static const _timeout = Duration(seconds: 8);

  /// يزيد كلّما تغيّر ما يُعرض — القائمة (البحث) وخانة الهاتف بالجدول تُعاد معه.
  static final ValueNotifier<int> version = ValueNotifier<int>(0);

  static Map<String, String> _wa2 = const {};

  /// «رقم الإرسال» (١٠ ديسمبر): يوزرات الصفحة المفتوحة التي الرسائل لها للثاني ورقمها بالشركة متجاهَل.
  static Set<String> _primary = const {};
  static String? _openKey;
  static DateTime? _at;
  static bool _ok = false;
  static bool _known = false;
  static bool _busy = false;
  static Future<void>? _running;
  static int _gen = 0;

  /// بديل الجلب بالاختبارات.
  @visibleForTesting
  static Future<Map<String, String>?> Function()? debugFetch;

  /// «كل الشركات»: أرقام كلّ شركةٍ أخرى بمفتاحها ([ensureCompanies]).
  static final Map<String, ({Map<String, String> wa2, Set<String> primary})> _co = {};
  static final Map<String, ({DateTime at, bool ok})> _coAt = {};
  static final Map<String, Future<void>> _coRunning = {};

  /// بديل جلب شركةٍ بالاختبارات.
  @visibleForTesting
  static Future<({Map<String, String> wa2, Set<String> primary})?> Function(String key)? debugFetchCompany;

  /// بديل الجلب بالاختبارات مع «رقم الإرسال» (يغلب [debugFetch]).
  @visibleForTesting
  static Future<({Map<String, String> wa2, Set<String> primary})?> Function()? debugFetchAll;

  /// الأرقام الثانية للصفحة المفتوحة معروفة؟ — جُلبت بنجاحٍ مرّةً بهذه الجلسة (فشلُ تجديدٍ لاحق يُبقي آخر ما عُرف). قبلها «لا رقم
  /// ثانٍ له» ليس حكماً: فلتر «رقم الهاتف» لا يعدّ ولا يُختار حتى تُعرف (PhoneFilters.ready) — وإلّا عُدّ صاحب الرقم الثاني «بلا رقم».
  static bool get known => _known && Sees.phones;

  /// أرقام شركة الصفّ [s] معروفة؟ — المفتوحة ([known])، وصفّ شركةٍ أخرى بـ«كل الشركات» حين جُلبت أرقام شركته مرّةً بنجاح.
  static bool knownFor(Subscriber s) {
    if (!Sees.phones) return false;
    if (_isOpen(s)) return _known;
    final k = s.companyKey;
    return k != null && _co.containsKey(k);
  }

  /// أيّ أرقامٍ معروفة — المفتوحة أو شركةٌ من «كل الشركات» (الفلتر يُتاح بها ويعدّ صفوفها وحدها).
  static bool get anyKnown => Sees.phones && (_known || _co.isNotEmpty);

  /// جلبٌ جارٍ الآن — لسطر «جارٍ الجلب» بدل «تعذّر» حين لم تُعرف بعد.
  static bool get loading => _busy;

  /// صفٌّ من الصفحة المفتوحة؟ خارج «كل الشركات» كلّ صفّ؛ وفيها مفتاح المفتوحة أو صفٌّ بلا مفتاح (للمفتوحة صراحةً — MergedOps.pinned).
  static bool _isOpen(Subscriber s) {
    if (!MergedMode.active.value) return true;
    final k = s.companyKey;
    return k == null || (_openKey != null && k == _openKey);
  }

  static String _u(Subscriber s) => s.username.trim().toLowerCase();

  /// «الرقم الثاني» لـ[s] كما يعيده الخادم (07…) — null: لا رقم، أو لم يُجلب بعد، أو الهواتف مخفيّة. صفّ «كل الشركات» من أرقام شركته.
  static String? wa2Of(Subscriber s) {
    if (!Sees.phones) return null;
    if (_isOpen(s)) return _wa2.isEmpty ? null : _wa2[_u(s)];
    final c = _co[s.companyKey];
    return c == null ? null : c.wa2[_u(s)];
  }

  /// «رقم الإرسال» الثاني لـ[s]؟ — false: لا، أو لم يُجلب بعد، أو الهواتف مخفيّة. صفّ «كل الشركات» من أرقام شركته.
  static bool primaryOf(Subscriber s) {
    if (!Sees.phones) return false;
    final u = _u(s);
    if (_isOpen(s)) return _primary.contains(u) && (_wa2[u] ?? '').isNotEmpty;
    final c = _co[s.companyKey];
    return c != null && c.primary.contains(u) && (c.wa2[u] ?? '').isNotEmpty;
  }

  /// [query] (أرقامٌ من [PhoneSearch.digitsOf]) يطابق رقم [s] بالشركة (الهاتف أو الموبايل) أو رقمه الثاني؟
  static bool phoneMatches(Subscriber s, String query) =>
      PhoneSearch.matches(query, [s.phone, s.mobile, wa2Of(s)]);

  /// يوزرات المفتوحة التي يطابق رقمُها الثاني [query] — للحساب الكبير (بحثه في الساس لا يعرف أرقامنا). [limit] على الأكثر.
  static List<String> usernamesMatching(String query, {int limit = 10}) {
    if (_wa2.isEmpty || !Sees.phones || query.length < PhoneSearch.minDigits) return const [];
    final out = <String>[];
    for (final e in _wa2.entries) {
      if (PhoneSearch.matches(query, [e.value])) {
        out.add(e.key);
        if (out.length >= limit) break;
      }
    }
    return out;
  }

  /// الحساب الكبير (≥ ٥٠٠٠ — البحث في الساس، وهو لا يعرف أرقامنا): صفوف من يطابق رقمُه الثاني [query] ولم يأتِ بهم الساس
  /// ([have])، كلٌّ بيوزره من الساس (الصفحة الأولى وحدها). [limit] على الأكثر؛ لا يرمي.
  static Future<List<Subscriber>> bigExtras(String query, Iterable<Subscriber> have, {int limit = 10}) async {
    final seen = {for (final s in have) _u(s)};
    final users = [
      for (final u in usernamesMatching(query, limit: limit + seen.length))
        if (!seen.contains(u)) u,
    ].take(limit).toList();
    if (users.isEmpty) return const [];
    try {
      final found = await Future.wait([for (final u in users) (debugFindOne ?? _findOne)(u)]);
      return [for (final s in found) if (s != null) s];
    } catch (_) {
      return const [];
    }
  }

  static Future<Subscriber?> _findOne(String username) => BigSubscribersApi.findOne(username: username, deepPages: 0);

  /// بديل جلب صفّ الكبير بالاختبارات.
  @visibleForTesting
  static Future<Subscriber?> Function(String username)? debugFindOne;

  /// يجلب الخريطة إن لم تُجلب أو مضى [ttl] (فشلٌ سابق: ٣٠ ثانية) — [fresh]: الآن (السحب للتحديث). طلبٌ واحدٌ جارٍ على الأكثر؛ لا يرمي.
  static Future<void> ensure({bool fresh = false}) {
    if (!Sees.phones) return Future.value();
    SubscriberAddressIndex.wire(); // «الموقع المكتوب» يأتي بالردّ نفسه
    final at = _at;
    if (!fresh && at != null && DateTime.now().difference(at) < (_ok ? ttl : _retry)) return Future.value();
    final running = _running;
    if (running != null) return running;
    final f = _load();
    _running = f;
    f.whenComplete(() {
      if (identical(_running, f)) _running = null;
    });
    return f;
  }

  static Future<void> _load() async {
    final gen = _gen;
    _busy = true;
    String? open;
    Map<String, String>? m;
    Set<String> primary = const {};
    try {
      if (MergedMode.active.value) open = await MergedMode.openKey();
      final legacy = debugFetch;
      if (debugFetchAll == null && legacy != null) {
        m = await legacy().timeout(_timeout);
      } else {
        final all = await (debugFetchAll ?? SubscriberContactsApi.allContacts)().timeout(_timeout);
        m = all?.wa2;
        primary = all?.primary ?? const {};
      }
    } catch (_) {
      m = null;
    }
    if (gen != _gen) return; // جلسةٌ أخرى بدأت أثناءه
    _busy = false;
    _at = DateTime.now();
    _ok = m != null;
    if (m == null) {
      // يبقى آخر ما عُرف؛ وإن لم يُعرف شيءٌ بعد فالسطر «جارٍ الجلب» يصير «تعذّر» (من يستمع يُعاد بناؤه)
      if (!_known) version.value++;
      return;
    }
    final first = !_known;
    _known = true;
    final changed = open != _openKey || !mapEquals(m, _wa2) || !setEquals(primary, _primary);
    _wa2 = m;
    _primary = primary;
    _openKey = open;
    // [first]: صارت معروفة (ولو كانت فارغة) ⇒ فلتر «رقم الهاتف» يُتاح بعدّه
    if (changed || first) version.value++;
  }

  /// ما حفظته ورقة الأرقام أو جلبته شاشة المشترك — يظهر بالجدول والبحث فوراً (لا ينتظر التجديد).
  static void remember(Subscriber s, String? wa2, {bool primary = false}) {
    final u = _u(s);
    if (u.isEmpty) return;
    final v = wa2?.trim() ?? '';
    final p = v.isNotEmpty && primary;
    if (!_isOpen(s)) {
      // «كل الشركات»: صفّ شركةٍ أخرى — في أرقام شركته إن عُرفت
      final k = s.companyKey;
      final c = k == null ? null : _co[k];
      if (c == null) return;
      if ((c.wa2[u] ?? '') == v && c.primary.contains(u) == p) return;
      final w = Map<String, String>.of(c.wa2);
      final pr = Set<String>.of(c.primary);
      if (v.isEmpty) {
        w.remove(u);
      } else {
        w[u] = v;
      }
      if (p) {
        pr.add(u);
      } else {
        pr.remove(u);
      }
      _co[k!] = (wa2: w, primary: pr);
      version.value++;
      return;
    }
    if (_at == null) return;
    if ((_wa2[u] ?? '') == v && _primary.contains(u) == p) return;
    final next = Map<String, String>.of(_wa2);
    if (v.isEmpty) {
      next.remove(u);
    } else {
      next[u] = v;
    }
    final nextP = Set<String>.of(_primary);
    if (p) {
      nextP.add(u);
    } else {
      nextP.remove(u);
    }
    _wa2 = next;
    _primary = nextP;
    version.value++;
  }

  /// «كل الشركات»: أرقام كلّ شركةٍ ظهرت صفوفها (عدا المفتوحة — بطلبها) بطلبها الموجَّه — كلٌّ بمدّته ([ttl]؛ التعذّر بعد ٣٠ ثانية
  /// ويُبقي المعروف)؛ [fresh] الآن. لا يرمي.
  static Future<void> ensureCompanies(Iterable<String> keys, {bool fresh = false}) {
    if (!Sees.phones) return Future.value();
    SubscriberAddressIndex.wire();
    return Future.wait<void>([
      for (final k in keys.toSet())
        if (!(_openKey != null && k == _openKey)) _ensureCompany(k, fresh: fresh),
    ]);
  }

  static Future<void> _ensureCompany(String key, {bool fresh = false}) {
    final at = _coAt[key];
    if (!fresh && at != null && DateTime.now().difference(at.at) < (at.ok ? ttl : _retry)) return Future.value();
    final running = _coRunning[key];
    if (running != null) return running;
    final gen = _gen;
    late final Future<void> f;
    f = () async {
      ({Map<String, String> wa2, Set<String> primary})? r;
      try {
        r = await (debugFetchCompany != null ? debugFetchCompany!(key) : SubscriberContactsApi.allContacts(companyKey: key)).timeout(_timeout);
      } catch (_) {
        r = null;
      }
      if (gen != _gen) return;
      _coAt[key] = (at: DateTime.now(), ok: r != null);
      if (r == null) return; // يبقى آخر ما عُرف (أو لا شيء: الصفّ خارج الفلتر)
      final cur = _co[key];
      final changed = cur == null || !mapEquals(cur.wa2, r.wa2) || !setEquals(cur.primary, r.primary);
      _co[key] = (wa2: r.wa2, primary: r.primary);
      if (changed) version.value++;
    }();
    _coRunning[key] = f;
    f.whenComplete(() {
      if (identical(_coRunning[key], f)) {
        // إزالةٌ بجسمٍ لا بسهم: remove تُرجع المستقبل نفسه، وإرجاعه من whenComplete يجعله ينتظر نفسه
        _coRunning.remove(key);
      }
    });
    return f;
  }

  /// خروجٌ أو تبديل شركة: لا تبقى أرقام الصفحة السابقة.
  static void reset() {
    _gen++;
    _co.clear();
    _coAt.clear();
    _coRunning.clear();
    _running = null;
    _at = null;
    _ok = false;
    _busy = false;
    _openKey = null;
    _primary = const {};
    final was = _known;
    _known = false;
    if (_wa2.isNotEmpty || was) {
      _wa2 = const {};
      version.value++;
    }
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/big_subscribers_api.dart';
import '../api/subscriber_contacts_api.dart';
import '../core/util/phone_search.dart';
import '../models/subscriber.dart';
import 'employee_visibility.dart';
import 'merged_mode.dart';

/// «الرقم الثاني» لكلّ مشتركي الصفحة بطلبٍ واحد — للبحث به وعمود الهاتف بجدول الحاسبة (المالك ١ ديسمبر: «تطبيق الحاسبه
/// والموبايل نريد البحث باوسطه رقم الهاتف او رقم الهاتف الثاني وتطبيق الحاسبة حقل رقم الهاتف خلي يظهر الرقم ان وجد او اي رقم
/// موجود مع تميز هذا رقم ساس لو ثانوي»).
///
/// - الأرقام على خادمنا («أرقام تواصل إضافيّة» — `server/subscriberContacts.js`)، لا في الساس: `GET …/subscriber-contacts/all`.
/// - للصفحة المفتوحة وحدها: في «كل الشركات» تُطابَق صفوفها (مفتاحها، أو صفٌّ بلا مفتاح) — والخادم لا يوجّه `/all` لغيرها، فصفوف
///   الشركات الأخرى تبقى برقمها كما كانت.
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

  /// بديل الجلب بالاختبارات مع «رقم الإرسال» (يغلب [debugFetch]).
  @visibleForTesting
  static Future<({Map<String, String> wa2, Set<String> primary})?> Function()? debugFetchAll;

  /// الأرقام الثانية للصفحة المفتوحة معروفة؟ — جُلبت بنجاحٍ مرّةً بهذه الجلسة (فشلُ تجديدٍ لاحق يُبقي آخر ما عُرف). قبلها «لا رقم
  /// ثانٍ له» ليس حكماً: فلتر «رقم الهاتف» لا يعدّ ولا يُختار حتى تُعرف (PhoneFilters.ready) — وإلّا عُدّ صاحب الرقم الثاني «بلا رقم».
  static bool get known => _known && Sees.phones;

  /// جلبٌ جارٍ الآن — لسطر «جارٍ الجلب» بدل «تعذّر» حين لم تُعرف بعد.
  static bool get loading => _busy;

  /// صفٌّ من الصفحة المفتوحة؟ خارج «كل الشركات» كلّ صفّ؛ وفيها مفتاح المفتوحة أو صفٌّ بلا مفتاح (للمفتوحة صراحةً — MergedOps.pinned).
  static bool _isOpen(Subscriber s) {
    if (!MergedMode.active.value) return true;
    final k = s.companyKey;
    return k == null || (_openKey != null && k == _openKey);
  }

  static String _u(Subscriber s) => s.username.trim().toLowerCase();

  /// «الرقم الثاني» لـ[s] كما يعيده الخادم (07…) — null: لا رقم، أو لم يُجلب بعد، أو ليس من المفتوحة، أو الهواتف مخفيّة.
  static String? wa2Of(Subscriber s) {
    if (_wa2.isEmpty || !Sees.phones || !_isOpen(s)) return null;
    return _wa2[_u(s)];
  }

  /// «رقم الإرسال» الثاني لـ[s]؟ — false: لا، أو لم يُجلب بعد، أو ليس من المفتوحة، أو الهواتف مخفيّة.
  static bool primaryOf(Subscriber s) {
    if (_primary.isEmpty || !Sees.phones || !_isOpen(s)) return false;
    final u = _u(s);
    return _primary.contains(u) && (_wa2[u] ?? '').isNotEmpty;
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
    if (u.isEmpty || _at == null || !_isOpen(s)) return;
    final v = wa2?.trim() ?? '';
    final p = v.isNotEmpty && primary;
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

  /// خروجٌ أو تبديل شركة: لا تبقى أرقام الصفحة السابقة.
  static void reset() {
    _gen++;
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

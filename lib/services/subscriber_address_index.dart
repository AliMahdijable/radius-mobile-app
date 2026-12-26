import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/subscriber_contacts_api.dart';
import '../models/subscriber.dart';
import 'employee_visibility.dart';
import 'merged_mode.dart';
import 'subscriber_contacts_index.dart';

/// «الموقع المكتوب» لكلّ مشتركي الصفحة — لسطره بكرت المشترك بالقائمة (المالك ٢٦ ديسمبر: «باضافة الموقع نريد كتابه الموقع كتابه
/// ويظهر بورقة المشترك بكارد المشترك»).
///
/// - النصّ على خادمنا (`server/subscriberContacts.js` — العمود address_text) لا الساس، ويأتي في ردّ `GET …/subscriber-contacts/all`
///   نفسه: **طلبٌ واحد لكلّ أرقام الصفحة** — من يرى الهواتف يقرؤه من جلب [SubscriberContactsIndex] ([SubscriberContactsApi.onAddresses])؛
///   وموظّفٌ لا يرى الهواتف (فهرس الأرقام لا يجلب له شيئاً) بطلبه هو — الموقع ليس رقماً فلا يُخفى عنه.
/// - للصفحة المفتوحة، و«كل الشركات»: كلّ شركةٍ ظهرت صفوفها بطلبها الموجَّه ([ensureCompanies]).
/// - تُجدَّد مع فهرس الأرقام (أو بعد [ttl] لطلبه هو)؛ فشلٌ يبقي آخر ما عُرف؛ والمحفوظ من ورقة الموقع يظهر فوراً ([remember]).
abstract final class SubscriberAddressIndex {
  static const ttl = Duration(minutes: 2);
  static const _retry = Duration(seconds: 30);
  static const _timeout = Duration(seconds: 8);

  /// يزيد كلّما تغيّر ما يُعرض — سطر الكرت يُعاد معه.
  static final ValueNotifier<int> version = ValueNotifier<int>(0);

  /// مفتاح الشركة ('' = المفتوحة) ⇒ يوزر بحروفٍ صغيرة ⇒ النصّ.
  static final Map<String, Map<String, String>> _maps = {};
  static final Map<String, ({DateTime at, bool ok})> _at = {};
  static final Map<String, Future<void>> _running = {};
  static String? _openKey;
  static int _gen = 0;

  /// بديل الجلب بالاختبارات (null = المفتوحة) — يجلب بطلبه هو أيّاً كانت رؤية الهواتف.
  @visibleForTesting
  static Future<({bool supported, Map<String, String> addr})?> Function(String? companyKey)? debugFetch;

  /// يربط ردّ `/all` الذي يجلبه فهرس الأرقام بهذا الفهرس — مرّةً، قبل أيّ جلب. يناديه فهرس الأرقام أيضاً: البحث السريع قد يجلبه
  /// قبل أن تُفتح القائمة، وبلا الربط تضيع مواقع ردّه حتى يُجدَّد.
  static void wire() {
    SubscriberContactsApi.onAddresses ??= _ingest;
    SubscriberContactsApi.addressesGen ??= () => _gen;
  }

  /// يقرأ من جلب فهرس الأرقام؟ — من يرى الهواتف وبلا بديلٍ اختباريّ.
  static bool get _shared => debugFetch == null && Sees.phones;

  static String _u(Subscriber s) => s.username.trim().toLowerCase();

  /// مفتاح خريطة صفّ [s]: '' للمفتوحة (خارج «كل الشركات»، أو مفتاح المفتوحة، أو بلا مفتاح)، وإلّا مفتاح شركته.
  static String _keyOf(Subscriber s) {
    if (!MergedMode.active.value) return '';
    final k = s.companyKey;
    if (k == null || (_openKey != null && k == _openKey)) return '';
    return k;
  }

  /// «الموقع المكتوب» لـ[s] — null: لا نصّ، أو لم يُجلب بعد.
  static String? addressOf(Subscriber s) {
    final m = _maps[_keyOf(s)];
    final v = m == null ? null : m[_u(s)];
    return (v == null || v.trim().isEmpty) ? null : v;
  }

  /// المفتوحة — [fresh]: الآن. لا يرمي.
  static Future<void> ensure({bool fresh = false}) {
    wire();
    if (_shared) return SubscriberContactsIndex.ensure(fresh: fresh);
    return _ensure('', fresh: fresh);
  }

  /// «كل الشركات»: كلّ شركةٍ ظهرت صفوفها (عدا المفتوحة) بطلبها الموجَّه. لا يرمي.
  static Future<void> ensureCompanies(Iterable<String> keys, {bool fresh = false}) {
    wire();
    if (_shared) return SubscriberContactsIndex.ensureCompanies(keys, fresh: fresh);
    return Future.wait<void>([
      for (final k in keys.toSet())
        if (!(_openKey != null && k == _openKey)) _ensure(k, fresh: fresh),
    ]);
  }

  /// ردّ `/all` (فهرس الأرقام أو طلب هذا الفهرس): [companyKey] null = المفتوحة. ردٌّ من جلسةٍ سابقة ([gen]) لا يُحفظ.
  static void _ingest(String? companyKey, bool supported, Map<String, String> addr, int gen) {
    if (gen != _gen) return;
    final key = companyKey ?? '';
    _at[key] = (at: DateTime.now(), ok: true);
    if (key.isEmpty && MergedMode.active.value && _openKey == null) {
      unawaited(MergedMode.openKey().then((k) {
        if (gen != _gen || k == null || _openKey == k) return;
        _openKey = k;
        version.value++;
      }));
    }
    final cur = _maps[key];
    if (cur != null && mapEquals(cur, addr)) return;
    _maps[key] = Map<String, String>.of(addr);
    version.value++;
  }

  /// طلب هذا الفهرس (موظّفٌ لا يرى الهواتف، أو البديل الاختباريّ): بمدّته، وطلبٌ واحدٌ جارٍ لكلّ شركة.
  static Future<void> _ensure(String key, {bool fresh = false}) {
    final at = _at[key];
    if (!fresh && at != null && DateTime.now().difference(at.at) < (at.ok ? ttl : _retry)) return Future.value();
    final running = _running[key];
    if (running != null) return running;
    final gen = _gen;
    late final Future<void> f;
    f = () async {
      ({bool supported, Map<String, String> addr})? r;
      try {
        final fetch = debugFetch;
        r = await (fetch != null ? fetch(key.isEmpty ? null : key) : SubscriberContactsApi.allAddresses(companyKey: key.isEmpty ? null : key))
            .timeout(_timeout);
      } catch (_) {
        r = null;
      }
      if (gen != _gen) return; // جلسةٌ أخرى بدأت أثناءه
      if (r == null) {
        _at[key] = (at: DateTime.now(), ok: false); // يبقى آخر ما عُرف
        return;
      }
      _ingest(key.isEmpty ? null : key, r.supported, r.addr, gen);
    }();
    _running[key] = f;
    f.whenComplete(() {
      if (identical(_running[key], f)) {
        // إزالةٌ بجسمٍ لا بسهم: remove تُرجع المستقبل نفسه، وإرجاعه من whenComplete يجعله ينتظر نفسه
        _running.remove(key);
      }
    });
    return f;
  }

  /// ما حفظته ورقة الموقع — يظهر بالكرت فوراً (لا ينتظر التجديد).
  static void remember(Subscriber s, String? text) {
    final u = _u(s);
    if (u.isEmpty) return;
    final key = _keyOf(s);
    final v = text?.trim() ?? '';
    final cur = _maps[key];
    if (cur == null && v.isEmpty) return;
    if ((cur?[u] ?? '') == v) return;
    final next = Map<String, String>.of(cur ?? const {});
    if (v.isEmpty) {
      next.remove(u);
    } else {
      next[u] = v;
    }
    _maps[key] = next;
    version.value++;
  }

  /// خروجٌ أو تبديل شركة: لا تبقى مواقع الصفحة السابقة.
  static void reset() {
    wire(); // طلبٌ يبدأ بعد الخروج يحمل الجيل الجديد
    _gen++;
    _running.clear();
    _at.clear();
    _openKey = null;
    if (_maps.isNotEmpty) {
      _maps.clear();
      version.value++;
    }
  }
}

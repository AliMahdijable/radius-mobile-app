import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'company_route.dart';

/// «أرقام تواصل إضافيّة» للمشترك (المالك ١٤ نوفمبر: «اضافة امكانيه اضافة رقم واتساب ومعرف او رقم تلي كرام للمشترك هذا ماله علاقة
/// بالي موجود بالساس … يستعين بالرقم الثاني … بمعرف تلي»): على خادمنا وحده (`server/subscriberContacts.js`) — لا يُكتب في الساس.
/// يُستعملان حين لا يصل رقم المشترك: الواتساب الثاني، ثمّ تلغرامه (بحساب الوكيل لمن ربط «حسابي»). المفتاح مطفأ ⇒ enabled:false.
class SubscriberContacts {
  const SubscriberContacts({this.waPhone2, this.tgContact, this.sendToSecond = false});

  /// الواتساب الثاني بالصيغة المحلّيّة (07…) كما يعيده الخادم.
  final String? waPhone2;

  /// تلغرام: «@معرّف» أو رقمٌ دوليّ.
  final String? tgContact;

  /// «رقم الإرسال» (١٠ ديسمبر — المالك: «يصير الثانوي هو الاساسي للارسال، يتجاهل الاول النظام»): الرسائل للثاني ورقمه بالشركة
  /// متجاهَل. خادمٌ أقدم (بلا send_to) أو بلا ثانٍ ⇒ false.
  final bool sendToSecond;

  bool get isEmpty => (waPhone2 ?? '').isEmpty && (tgContact ?? '').isEmpty;

  static SubscriberContacts? fromJson(dynamic v) {
    if (v is! Map) return null;
    String? s(dynamic x) {
      final t = x?.toString().trim() ?? '';
      return t.isEmpty ? null : t;
    }

    final wa = s(v['wa_phone2']);
    final c = SubscriberContacts(waPhone2: wa, tgContact: s(v['tg_contact']), sendToSecond: wa != null && v['send_to'] == 'wa2');
    return c.isEmpty ? null : c;
  }
}

class SubscriberContactsApi {
  SubscriberContactsApi._();

  static const String path = '/api/v2/subscriber-contacts';

  static String _msg(Object e, String fallback) {
    if (e is DioException) {
      final b = e.response?.data;
      final m = b is Map ? b['message']?.toString() : null;
      if (m != null && m.trim().isNotEmpty) return m;
    }
    return fallback;
  }

  /// أرقام المشترك — ok:true وcontact:null = لا أرقام؛ enabled:false = الميزة لم تُفتح للحساب (لا قسم ولا زرّ).
  static Future<({bool ok, bool enabled, SubscriberContacts? contact, String? message})> get(String username) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(path, queryParameters: {'username': username});
      final b = r.data ?? const {};
      if (b['success'] != true) return (ok: false, enabled: false, contact: null, message: b['message']?.toString());
      return (ok: true, enabled: b['enabled'] == true, contact: SubscriberContacts.fromJson(b['contact']), message: null);
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 subscriber-contacts GET: $e');
      return (ok: false, enabled: false, contact: null, message: _msg(e, 'تعذّر جلب الأرقام'));
    }
  }

  /// «الواتساب الثاني» لكلّ مشتركي **الصفحة المفتوحة** بطلبٍ واحد (`/all`) — للبحث برقمه وعمود الهاتف بالجدول
  /// (`SubscriberContactsIndex`). يوزرٌ بحروفٍ صغيرة ⇒ الرقم كما يعيده الخادم (07…). المفتاح مطفأ ⇒ خريطةٌ فارغة؛ تعذّر ⇒ null.
  /// المفتوحة صراحةً ([CompanyRoute.explicit]): في «كل الشركات» لا يأخذ وجهة قسمٍ ظاهر — والخادم لا يوجّه `/all` لغيرها.
  static Future<Map<String, String>?> allWa2() async => (await allContacts())?.wa2;

  /// كـ[allWa2] ومعه «رقم الإرسال» (١٠ ديسمبر): يوزرات من الرسائل لهم للثاني ورقمهم بالشركة متجاهَل.
  ///
  /// [companyKey] («كل الشركات»، ٢١ ديسمبر): أرقام شركة صفٍّ بطلبها الموجَّه (الخادم subscriber-contacts-all)؛ null ⇒ المفتوحة صراحةً كما كان.
  static Future<({Map<String, String> wa2, Set<String> primary})?> allContacts({String? companyKey}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('$path/all', options: CompanyRoute.explicit(companyKey));
      final b = r.data ?? const {};
      if (b['success'] != true) return null;
      if (b['enabled'] != true) return (wa2: const <String, String>{}, primary: const <String>{});
      final out = <String, String>{};
      final primary = <String>{};
      final c = b['contacts'];
      if (c is Map) {
        for (final e in c.entries) {
          final u = e.key.toString().trim().toLowerCase();
          final x = SubscriberContacts.fromJson(e.value);
          final wa = x?.waPhone2;
          if (u.isNotEmpty && wa != null) {
            out[u] = wa;
            if (x!.sendToSecond) primary.add(u);
          }
        }
      }
      return (wa2: out, primary: primary);
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 subscriber-contacts ALL: $e');
      return null;
    }
  }

  /// حفظ الرقمين — الفارغان يحذفانهما. خطأ حقلٍ ⇒ field ('wa_phone2' | 'tg_contact' | 'send_to') ورسالته العربيّة من الخادم.
  /// [sendToSecond] «رقم الإرسال» (١٠ ديسمبر): null ⇒ لا يُرسل (الخادم يُبقي ما كان)، true ⇒ 'wa2'، false ⇒ 'sas'.
  static Future<({bool ok, SubscriberContacts? contact, String? field, String? message})> save(
    String username, {
    required String wa,
    required String tg,
    String? phone,
    bool? sendToSecond,
  }) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>(path, data: {
        'username': username,
        'wa_phone2': wa.trim(),
        'tg_contact': tg.trim(),
        'phone': phone ?? '',
        if (sendToSecond != null) 'send_to': sendToSecond && wa.trim().isNotEmpty ? 'wa2' : 'sas',
      });
      final b = r.data ?? const {};
      if (b['success'] != true) {
        return (ok: false, contact: null, field: b['field']?.toString(), message: b['message']?.toString() ?? 'تعذّر الحفظ');
      }
      return (ok: true, contact: SubscriberContacts.fromJson(b['contact']), field: null, message: null);
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 subscriber-contacts PUT: $e');
      String? field;
      if (e is DioException) {
        final b = e.response?.data;
        if (b is Map && b['field'] != null) field = b['field'].toString();
      }
      return (ok: false, contact: null, field: field, message: _msg(e, 'تعذّر الحفظ'));
    }
  }
}

import 'package:flutter/foundation.dart';

import 'api_client.dart';

/// «عرض الشهرين الخاص» (فايبر الجزيرة، ٢ ديسمبر — المالك: «نريد نضيف الموافقة تصير من يمنا، والعرض هم يصير مثلا جزئي آجل بالدين،
/// وتضمنه بالتقارير»): طلبٌ يرفعه المشترك من تطبيق الشركة فيبقى «بالانتظار» ٢٤ ساعة في صفحة «مدفوعات المشتركين» بموقع الشحن حتى
/// يوافق الوكيل، والمبلغ يُخصم من محفظته هناك. الخادم (21f010a) يقرأ المعلّق ويضع لكلّ طلبٍ رقم المشترك واسمه من ساس الصفحة.
/// الموافقة نفسها بشيت التفعيل (`activation-data?offer=` ثمّ activate بـ`offerId`) — نقدي/دين/جزئي عندنا كأيّ تفعيل.
@immutable
class PayOffer {
  const PayOffer({
    required this.id,
    required this.username,
    required this.amount,
    this.idx,
    this.name,
    this.offerName,
    this.months = 2,
    this.expiresAt,
    this.createdAt,
    this.profileName,
    this.expiration,
  });

  /// رقم الطلب في موقع الشحن.
  final String id;

  /// يوزر المشترك في الساس كما في الطلب.
  final String username;

  /// رقم المشترك في ساس الصفحة — null ⇒ لم يُعرف الآن (البحث باليوزر تعذّر) فلا «موافقة».
  final String? idx;
  final String? name;
  final String? offerName;

  /// المبلغ الذي يُخصم من محفظة الوكيل بموقع الشحن (كلفته) — ويبدأ به سعر البيع.
  final int amount;
  final int months;

  /// مهلة الطلب كما يكتبها الموقع («YYYY-MM-DD HH:MM» — ٢٤ ساعة من رفعه)؛ بعدها يسقط عنده.
  final String? expiresAt;
  final String? createdAt;
  final String? profileName;
  final String? expiration;

  String get title => offerName?.trim().isNotEmpty == true ? offerName!.trim() : 'عرض الشهرين الخاص';

  static String? _s(Object? v) {
    final t = v?.toString().trim() ?? '';
    return t.isEmpty || t == 'null' ? null : t;
  }

  static PayOffer? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = _s(raw['id']);
    final username = _s(raw['username']);
    final a = raw['amount'];
    final amount = a is num ? a.toInt() : int.tryParse('${a ?? ''}');
    if (id == null || username == null || amount == null || amount <= 0) return null;
    final m = raw['months'];
    return PayOffer(
      id: id,
      username: username,
      amount: amount,
      idx: _s(raw['idx']),
      name: _s(raw['name']),
      offerName: _s(raw['offer_name']),
      months: m is num && m > 0 ? m.toInt() : 2,
      expiresAt: _s(raw['expires_at']),
      createdAt: _s(raw['created_at']),
      profileName: _s(raw['profile_name']),
      expiration: _s(raw['expiration']),
    );
  }
}

class PayOffersApi {
  PayOffersApi._();

  /// الطلبات المعلّقة لصفحة الجلسة. null ⇒ تعذّرت القراءة (أو بلا صلاحيّة «تفعيل») فلا يُعرض شيء؛ `on:false` ⇒ الميزة غير مفتوحةٍ
  /// للصفحة. [fresh] يتجاوز ذاكرة الخادم القصيرة (٤٥ ث) — لفتح القائمة وبعد موافقة.
  static Future<({bool on, List<PayOffer> items})?> list({bool fresh = false}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/pay-offers',
        queryParameters: fresh ? const {'fresh': '1'} : null,
      );
      final b = r.data ?? const <String, dynamic>{};
      final d = b['data'];
      if (b['success'] != true || d is! Map) return null;
      final on = d['on'] == true;
      final items = on
          ? ((d['items'] as List?) ?? const []).map(PayOffer.fromJson).whereType<PayOffer>().toList()
          : const <PayOffer>[];
      return (on: on, items: items);
    } catch (e) {
      if (kDebugMode) debugPrint('pay-offers: $e');
      return null;
    }
  }
}

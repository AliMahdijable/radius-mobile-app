import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// «عرض المشتركين» — شكل المشترك في قائمة المشتركين (المالك ١٥ ديسمبر ٢٠٢٦: «نمط العرض للكارت المشترك … مختصر، متوسط،
/// والكارت اللي هو الافتراضي»، ثمّ على صور المقترح: «ابدي بالثلاثة مثل ما هي وان امكن ترتب التصميم وبرز المعلومات اكثر»).
///
/// **شكلٌ وحده**: لا عمليّة ولا طلب للخادم يتغيّر. الافتراضي [SubscriberCardMode.card] هو الكرت كما كان بالبكسل. يُحفظ على هذا
/// الجهاز كـ«نمط التصميم» و«حجم العرض»، ويُختار من الإعدادات (المظهر واللغة ← «عرض المشتركين») أو من ورقة الترتيب بالقائمة
/// («شكل القائمة»). جدول الحاسبة (عرضٌ ≥ ٧٠٠) لا يتأثّر.
enum SubscriberCardMode {
  /// الكرت الكامل — كما كان.
  card,

  /// صفّ هويّة الكرت نفسه (الحالة · الاسم · الحالة واليوزر · بلاطة الأيّام) + شارة الدين للمدين وحده — ضعف العدد بالشاشة.
  medium,

  /// سطرٌ لكلّ مشترك داخل لوحةٍ واحدة: الحالة · الاسم · الدين · الأيّام — أربعة أضعاف.
  compact,
}

class SubscriberCardModePref {
  SubscriberCardModePref._();

  static const _storage = FlutterSecureStorage(
    // كخزنة «نمط التصميم» و«حجم العرض»: خطأ قراءةٍ عابر لا يحذف المفتاح.
    aOptions: AndroidOptions(resetOnError: false),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );
  static const storageKey = 'app.subs_card_mode.v1';

  static final ValueNotifier<SubscriberCardMode> mode = ValueNotifier<SubscriberCardMode>(SubscriberCardMode.card);

  /// مرّةً قبل runApp. تعذّر القراءة أو قيمةٌ مجهولة ⇒ الكرت (تفضيلٌ لا أكثر).
  static Future<void> load() async {
    try {
      final v = await _storage.read(key: storageKey);
      mode.value = SubscriberCardMode.values.firstWhere((m) => m.name == v, orElse: () => SubscriberCardMode.card);
    } catch (_) {
      mode.value = SubscriberCardMode.card;
    }
  }

  /// يسري فوراً (القائمة تستمع لـ[mode]) ثمّ يُحفظ؛ الكرت = حذف المفتاح، كأوّل مرّة.
  static Future<void> set(SubscriberCardMode m) async {
    mode.value = m;
    try {
      if (m == SubscriberCardMode.card) {
        await _storage.delete(key: storageKey);
      } else {
        await _storage.write(key: storageKey, value: m.name);
      }
    } catch (_) {/* تفضيلٌ لا أكثر — يبقى للجلسة */}
  }
}

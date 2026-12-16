import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../api/big_subscribers_api.dart';
import '../api/free_users_api.dart';
import '../api/subscribers_api.dart';
import '../models/subscriber.dart';

/// عدّاد الإشعارات "الحيّة" (منتهي اليوم + قربوا الانتهاء) — reactive
/// حتى الجرس فوق الـDashboard يعكس الحالة الفعلية بدون setState يدوي.
///
/// المصدر الوحيد للحقيقة: قائمة المشتركين المُخزّنة في SubscribersApi.
/// عند كل refresh نُعيد الحساب من الـcache ونرفع ValueNotifier.
///
/// ٦ ديسمبر ٢٠٢٦ (المالك: «تعليم الكلّ كمقروء» يصفّر الجرس للإشعارات وتنبيهات المشتركين، وأيّ جديدٍ بعده يرفعه): [fresh] = من
/// دخل القائمتين بعد آخر «قراءة الكلّ» ([setSeenCutoff] من BellSync) — رقم الجرس. [count] كما كان (المجموع: شارة «المشتركون»
/// بالحاسبة). «دخل القائمة»: قربوا الانتهاء = حين بقي له أقلّ من ٢٤ ساعة (الانتهاء − ٢٤ س)، وانتهوا اليوم = لحظة انتهائه.
///
/// «الفري بكل النظام» (١٦ ديسمبر — المالك: «اي سوّي عدّادات الرئيسية والجرس بتاريخ الفري»): يوزر الفري بانتهائه كما يُعرض («مدفوع
/// حتى» — [FreeUsersState.displayOf]) لا بتاريخ الشركة البعيد؛ بانتظار البيع ⇒ لا يدخل القائمتين. الحساب الكبير عدّاه من الخادم بالتاريخ
/// نفسه.
class AlertsService {
  AlertsService._();

  /// عدد المشتركين "حاليّاً في خطر" = قريب الانتهاء + انتهى اليوم.
  /// نُعرِّفه هنا حتى الجرس + InboxScreen يتّفقون على نفس الرقم.
  static final ValueNotifier<int> count = ValueNotifier<int>(0);

  /// منهم من دخل القائمتين بعد آخر «تعليم الكلّ كمقروء» — رقم الجرس (= [count] لمن لم يقرأ قطّ).
  static final ValueNotifier<int> fresh = ValueNotifier<int>(0);

  /// عدد المشتركين متبقّي لهم أقل من 24 ساعة (لم ينتهوا بعد).
  static final ValueNotifier<int> nearExpiryCount = ValueNotifier<int>(0);

  /// عدد المشتركين اللي انتهى اشتراكهم اليوم فعلياً.
  static final ValueNotifier<int> expiredTodayCount = ValueNotifier<int>(0);

  /// آخر «قراءة الكلّ» بساعة الجهاز — null = لم يقرأ قطّ.
  static DateTime? _seenBefore;

  /// آخر ما حُسب منه — لإعادة الحساب حين يتغيّر وقت القراءة بلا طلب شبكة.
  static List<Subscriber>? _last;
  static ({int near, int today})? _lastCounts;

  /// الحسابات الكبيرة (أعدادٌ بلا قائمة): ما كان عند أوّل رؤيةٍ لوقت القراءة — والجديد ما زاد عليه.
  static ({int near, int today, DateTime day, DateTime cutoff})? _bigBase;

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// يُعاد الحساب من قائمة SubscribersApi.loadAll — نستدعيه بعد كل
  /// refresh للـcache. آمن للاستدعاء المتكرر (idempotent).
  static Future<void> refresh() async {
    // الحسابات الكبيرة (≥ ٥٠٠٠): العدّان من الساس بالتعريفين نفسيهما (summary.app) — لا قائمة كاملة.
    if (await BigSubscribersApi.probe() > 0) {
      final c = await BigSubscribersApi.summary();
      final near = c?.expiring24h, today = c?.expiredToday;
      if (near != null && today != null) setCounts(near: near, expiredToday: today);
      return;
    }
    final list = await SubscribersApi.loadAll();
    if (list == null) return;
    _recompute(list);
  }

  /// العدّان جاهزين (الحساب الكبير: من الخادم) — الجرس وصندوق الإشعارات على الرقم نفسه.
  static void setCounts({required int near, required int expiredToday}) {
    _last = null;
    _lastCounts = (near: near, today: expiredToday);
    nearExpiryCount.value = near;
    expiredTodayCount.value = expiredToday;
    count.value = near + expiredToday;
    fresh.value = _freshOfCounts(near, expiredToday);
  }

  /// يُستدعى من كود يمتلك القائمة فعلاً (يتفادى loadAll مرّة ثانية).
  static void updateFrom(List<Subscriber> list) => _recompute(list);

  /// تواريخ اليوزرات الفري وصلت أو تغيّرت ([FreeUsersState.gate]) ⇒ العدّان من آخر قائمةٍ عُدّت، بلا طلب. أعدادٌ بلا قائمة (الحساب
  /// الكبير) تبقى كما هي حتى تحديثها من الخادم.
  static void recount() {
    final l = _last;
    if (l != null) _recompute(l);
  }

  /// وقت «قراءة الكلّ» تغيّر (BellSync: ضغطةٌ هنا، أو من الموقع وجهازٍ آخر) ⇒ رقم الجرس من آخر ما عُرف بلا طلب.
  static void setSeenCutoff(DateTime? at) {
    if (at == _seenBefore) return;
    _seenBefore = at;
    final l = _last, c = _lastCounts;
    if (l != null) {
      _recompute(l);
    } else if (c != null) {
      fresh.value = _freshOfCounts(c.near, c.today);
    } else {
      fresh.value = count.value;
    }
  }

  @visibleForTesting
  static DateTime? get seenCutoff => _seenBefore;

  static void _recompute(List<Subscriber> list) {
    _last = list;
    _lastCounts = null;
    final now = clock();
    final today = DateTime(now.year, now.month, now.day);
    final cut = _seenBefore;
    var near = 0;
    var expToday = 0;
    var newer = 0;
    for (final s in list) {
      final exp = FreeUsersState.displayOf(s).sub.parsedExpiration;
      if (exp == null) continue;
      final expDay = DateTime(exp.year, exp.month, exp.day);
      if (expDay == today && exp.isBefore(now)) {
        expToday++;
        // دخل «انتهوا اليوم» لحظة انتهائه
        if (cut == null || exp.isAfter(cut)) newer++;
        continue;
      }
      // مطلب 2026-07-11: قربوا الانتهاء = متبقّي < 24 ساعة (حتى دقيقة/
      // ثانية) وما زال غير منتهٍ — يظهر لغاية ما ينتهي فيختفي.
      if (exp.isAfter(now) && exp.difference(now).inHours < 24) {
        near++;
        // دخل «قربوا الانتهاء» حين بقي له أقلّ من ٢٤ ساعة
        if (cut == null || exp.subtract(const Duration(hours: 24)).isAfter(cut)) newer++;
      }
    }
    nearExpiryCount.value = near;
    expiredTodayCount.value = expToday;
    count.value = near + expToday;
    fresh.value = newer;
  }

  /// الحساب الكبير: بلا قائمة لا يُعرف متى دخل كلٌّ — الجديد = ما زاد على العدّين عند أوّل رؤيةٍ لوقت القراءة («انتهوا اليوم»
  /// يبدأ من الصفر بيومٍ جديد). قراءةٌ أقدم من ٢٤ ساعة ⇒ كلّ من بالقائمتين دخلها بعدها.
  static int _freshOfCounts(int near, int today) {
    final cut = _seenBefore;
    if (cut == null) return near + today;
    final now = clock();
    if (now.difference(cut) >= const Duration(hours: 24)) return near + today;
    final day = DateTime(now.year, now.month, now.day);
    var base = _bigBase;
    if (base == null || base.cutoff != cut) {
      base = _bigBase = (near: near, today: today, day: day, cutoff: cut);
    }
    final today0 = base.day == day ? base.today : 0;
    return math.max(0, near - base.near) + math.max(0, today - today0);
  }

  /// نُفرغ العدّادات عند logout حتى الـadmin التالي ما يشوف رواسب.
  static void reset() {
    nearExpiryCount.value = 0;
    expiredTodayCount.value = 0;
    count.value = 0;
    fresh.value = 0;
    _seenBefore = null;
    _last = null;
    _lastCounts = null;
    _bigBase = null;
  }
}

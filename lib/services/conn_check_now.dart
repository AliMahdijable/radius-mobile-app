import 'package:flutter/foundation.dart';

import '../api/connection_auto_api.dart';
import 'auth_storage.dart';
import 'connection_readings_uploader.dart';
import 'device_warm_service.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «افحص الآن» في «تنبيهات المشتركين» (٤ نوفمبر — المالك: «زر فحص الان هذا فكرته من هو خارج شبكه او داخله يستدعي داله الفحص
/// وينتظر لحد مايكمل الفحص ويعطي النتيجه وانتبه من تكرار النقر ع الزر»):
///   ١. من شبكة الوكيل (عيّنةٌ تردّ): التطبيق يفحص أجهزة المتّصلين بنفسه ويرفع القراءات الآن ⇒ بلا حِملٍ على خادمنا.
///   ٢. خارجها: جولةٌ واحدة عبر VPN الخادم (POST/GET /api/v2/conn-vpn/check-now) تُنتظر حتى تكتمل.
/// ضغطةٌ والفحص جارٍ ⇒ الفحص نفسه (هنا وفي الخادم). بعده تتحدّث كلّ التبويبات ([ConnectionAutoApi.changes]).
class ConnCheckNow {
  ConnCheckNow._();

  static final ValueNotifier<bool> running = ValueNotifier(false);
  static final ValueNotifier<String?> progress = ValueNotifier(null);

  /// آخر نتيجة (تبقى ظاهرةً إن خرج الوكيل من الشاشة ورجع).
  static final ValueNotifier<ConnCheckResult?> last = ValueNotifier(null);

  /// حساب آخر نتيجة: بعد تبديل الشركة لا تظهر نتيجة حسابٍ آخر (٤ نوفمبر — ظهر «لا مشاكل» لفحص الشركة الجديدة فوق مشاكل سوبرنت).
  static String? _lastAdmin;

  static Future<ConnCheckResult>? _flight;

  static bool _listening = false;
  static bool _selfBump = false;
  static bool _refreshing = false;

  /// بعد إجراء الوكيل (أرسل/وافق/تجاهل…): سطر آخر فحصٍ عبر الـVPN يُعاد من الخادم — أين صار من بمشكلة الآن — بلا فحصٍ جديد
  /// (٦ نوفمبر — المالك: «من فحص ورسلت ارجع افحص يطنطي نفس النتيجة… تربك الوكيل»).
  static void _listen() {
    if (_listening) return;
    _listening = true;
    ConnectionAutoApi.changes.addListener(() {
      if (!_selfBump) _refreshVpn();
    });
  }

  static Future<void> _refreshVpn() async {
    final cur = last.value;
    if (_refreshing || running.value || cur == null || cur.via != 'vpn' || !cur.ok) return;
    _refreshing = true;
    try {
      final r = await ConnectionAutoApi.vpnCheckRefresh();
      if (r != null && r.ok && identical(last.value, cur)) last.value = r;
    } catch (_) {
    } finally {
      _refreshing = false;
    }
  }

  @visibleForTesting
  static void debugReset() {
    _flight = null;
    running.value = false;
    progress.value = null;
    last.value = null;
    _lastAdmin = null;
  }

  /// عند فتح «تنبيهات المشتركين»: نتيجةٌ لحسابٍ غير المفتوح الآن تُمسح.
  static Future<void> forgetOtherAccount() async {
    if (last.value == null) return;
    final cur = await AuthStorage.readAdminId();
    if (cur != _lastAdmin) last.value = null;
  }

  static Future<ConnCheckResult> run() {
    final f = _flight;
    if (f != null) return f;
    late final Future<ConnCheckResult> mine;
    mine = _run().whenComplete(() {
      if (identical(_flight, mine)) _flight = null;
    });
    _flight = mine;
    return mine;
  }

  static Future<ConnCheckResult> _run() async {
    running.value = true;
    progress.value = tl('يتأكّد من شبكتك…');
    ConnCheckResult res;
    String? admin;
    try {
      admin = await AuthStorage.readAdminId();
      final local = await DeviceWarmService.checkNow(
        onProgress: (done, total) => progress.value = tl('يفحص أجهزة مشتركيك من شبكتك… {0}/{1}', [done, total]),
      );
      if (local.onNet) {
        progress.value = tl('يرسل القراءات…');
        final st = await ConnectionReadingsUploader.collectNow(local.subs);
        res = st == null
            ? ConnCheckResult(ok: false, via: 'local', message: tl('فُحصت أجهزتك لكن تعذّر إرسال القراءات — حاول بعد قليل'))
            : ConnCheckResult(ok: true, via: 'local', message: localMessage(st), readable: st.usable, atMs: DateTime.now().millisecondsSinceEpoch);
      } else if (local.reason == 'no_devices') {
        res = ConnCheckResult(ok: false, via: 'none', message: tl('شركتك لا تعطي عناوين أجهزة المشتركين — لا يُفحص منها'));
      } else {
        progress.value = tl('خارج شبكتك — يفحص عبر VPN… (قد يأخذ دقيقة)');
        res = await ConnectionAutoApi.vpnCheckNow();
      }
    } catch (_) {
      res = ConnCheckResult(ok: false, via: 'none', message: tl('تعذّر الفحص الآن — حاول بعد قليل'));
    } finally {
      running.value = false;
      progress.value = null;
    }
    _lastAdmin = admin;
    last.value = res;
    _selfBump = true;
    ConnectionAutoApi.changes.value++;
    _selfBump = false;
    _listen();
    ConnectionAutoApi.unawaitedLoad();
    return res;
  }

  /// نصّ نتيجة الفحص من الشبكة: المقروء، ومن صار «تحت المراقبة»، ومن تأكّد، ومن حُلّ — أو «لا مشاكل جديدة».
  @visibleForTesting
  static String localMessage(({int sent, int usable, int watching, int confirmed, int resolved}) st) {
    final parts = <String>[tl('فُحص من شبكتك ✓ — قُرئ {0} جهازاً', [st.usable])];
    if (st.watching > 0) parts.add(tl('{0} صار تحت المراقبة', [st.watching]));
    if (st.confirmed > 0) parts.add(tl('{0} تأكّدت مشكلته', [st.confirmed]));
    if (st.resolved > 0) parts.add(tl('{0} حُلّت', [st.resolved]));
    if (st.watching == 0 && st.confirmed == 0) parts.add(tl('لا مشاكل جديدة'));
    return parts.join(' — ');
  }
}

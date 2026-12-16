import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// «هل يصل الموبايل شبكةً محلّيّة أصلاً؟» (١٦ ديسمبر ٢٠٢٦ — المالك: «البنك الوهمي… هذا الوكيل خبلني يكلي مكنك 4g وبدون اي اتّصال
/// عكسي يظهر ايبي بي بنك»).
///
/// على بيانات الجوّال وحدها (4G بلا واي فاي ولا VPN على الهاتف) لا طريق إلى عناوين شبكة الوكيل الخاصّة (10/8 · 172.16/12 ·
/// 192.168/16 · 100.64/10): ما «يردّ» منها عندئذٍ شبكةُ المشغّل نفسها (تقبل الاتّصال أو تردّ RST أو ICMP عن أيّ عنوانٍ خاصّ)، لا
/// الجهاز — فكانت قائمة الأجهزة تعرض «متّصل · 14–27ms» لأجهزةٍ لا يصلها الهاتف. و«الشاهد» ([DeviceReach.canaryHost] = 192.0.2.1)
/// لا يكشف ذلك: المشغّل يختلق للعناوين الخاصّة ويسكت عن عنوان الاختبار.
///
/// الحكم من واجهات الهاتف نفسه (لا حزمة جديدة): كلّ واجهةٍ بعنوان IPv4 هي واجهة جوّال (iOS ‏`pdp_ip*`، أندرويد ‏`rmnet*`/`ccmni*`/
/// `seth_lte*`…) ⇒ بيانات جوّال وحدها. واي فاي أو إيثرنت أو VPN على الهاتف (`en*` · `wlan*` · `eth*` · `utun*`/`ipsec*`/`tun*`/
/// `ppp*`) ⇒ يصلها، وكلّ ما يُشكّ فيه (اسمٌ غير معروف، خطأ، لا واجهات، الحاسوب) ⇒ يصلها — يبقى السلوك كما كان حرفاً.
/// «وضع VPN» (ممرّ الخادم) لا يمرّ من هنا أصلاً: [DeviceNet] يقرّره قبله.
class LanPath {
  LanPath._();

  /// كم يُحفظ الحكم — قصير: الهاتف ينتقل بين الواي فاي وبيانات الجوّال.
  static const ttl = Duration(seconds: 8);

  /// أسماء واجهات بيانات الجوّال: iOS ‏`pdp_ip0..` · أندرويد كوالكوم ‏`rmnet*`/`rmnet_data*`/`r_rmnet*`/`rev_rmnet*`/`v4-rmnet*` (CLAT) ·
  /// ميديا تك ‏`ccmni*` · سامسونج/يونيسوك ‏`seth_lte*`/`sipa_eth*` · وأخرى `wwan*`/`clat*`/`qmi*`/`cdma_rmnet*`.
  static final RegExp _cellular =
      RegExp(r'^(pdp_ip|rmnet|r_rmnet|rev_rmnet|v4-rmnet|ccmni|seth_lte|sipa_eth|wwan|clat|qmi|cdma_rmnet)', caseSensitive: false);

  /// الحكم الخالص من أسماء الواجهات التي لها IPv4: true = بيانات جوّال وحدها (لا طريق إلى شبكةٍ محلّيّة).
  /// [ios]: `bridge*` على الآيفون = «نقطة الاتّصال الشخصيّة» (أجهزةٌ تتّصل بالهاتف، لا شبكة الوكيل) فلا تُعدّ طريقاً.
  @visibleForTesting
  static bool cellularOnlyFrom(Iterable<String> ipv4Interfaces, {required bool ios}) {
    var sawCellular = false;
    for (final raw in ipv4Interfaces) {
      final n = raw.trim();
      if (n.isEmpty) continue;
      if (_cellular.hasMatch(n)) {
        sawCellular = true;
        continue;
      }
      if (ios && n.toLowerCase().startsWith('bridge')) continue;
      return false; // واي فاي/إيثرنت/VPN أو اسمٌ غير معروف ⇒ قد يصل — كما كان
    }
    return sawCellular;
  }

  /// للاختبار: أسماء الواجهات بدل النظام، والمنصّة (null = الحقيقيّة)، والساعة.
  @visibleForTesting
  static Future<List<String>> Function()? debugInterfaces;
  @visibleForTesting
  static bool? debugMobile;
  @visibleForTesting
  static bool? debugIos;
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  static ({DateTime at, bool v})? _cache;
  static Future<bool>? _inflight;

  @visibleForTesting
  static void resetForTest() {
    _cache = null;
    _inflight = null;
    debugInterfaces = null;
    debugMobile = null;
    debugIos = null;
    now = DateTime.now;
  }

  static bool get _mobile => debugMobile ?? (!kIsWeb && (Platform.isIOS || Platform.isAndroid));
  static bool get _ios => debugIos ?? (!kIsWeb && Platform.isIOS);

  /// الهاتف على بيانات الجوّال وحدها الآن؟ false عند أيّ شكّ — والحاسوب دائماً false.
  static Future<bool> cellularOnly() {
    if (!_mobile) return Future.value(false);
    final c = _cache;
    final t = now();
    if (c != null && t.difference(c.at) < ttl) return Future.value(c.v);
    final running = _inflight;
    if (running != null) return running;
    final f = _read().then((v) {
      _cache = (at: now(), v: v);
      return v;
    }, onError: (Object _) => false).whenComplete(() => _inflight = null);
    _inflight = f;
    return f;
  }

  static Future<bool> _read() async {
    final names = await (debugInterfaces ??
        () async => [
              for (final i in await NetworkInterface.list(includeLoopback: false, type: InternetAddressType.IPv4))
                if (i.addresses.any((a) => a.type == InternetAddressType.IPv4 && !a.isLinkLocal && !a.isLoopback)) i.name,
            ])();
    return cellularOnlyFrom(names, ios: _ios);
  }

  /// الخطأ الذي يُرمى بدل الاتّصال بعنوانٍ خاصّ على بيانات الجوّال وحدها — «لا طريق» (لا رفض): الفحص يعدّه صمتاً.
  static SocketException noRoute(String host) =>
      SocketException('لا طريق إلى شبكةٍ محلّيّة على بيانات الجوّال (mobile data only)',
          osError: const OSError('Network is unreachable', 51), address: InternetAddress.tryParse(host));
}

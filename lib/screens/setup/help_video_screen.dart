import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../api/api_client.dart';
import '../../api/section_help_api.dart';
import '../../core/platform/app_platform.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// فيديو «شرح الأقسام» (٢٩ نوفمبر): على الهاتف بشاشةٍ كاملة داخل التطبيق بمشغّل الجهاز نفسه (WebView — بلا مكتبةٍ جديدة)، وعلى
/// الحاسبة بالمتصفّح. الملفّ من خادمنا وحده (`/help-media/<بصمة>.mp4` — [HelpVideo.isMediaPath]).
Future<void> openHelpVideo(BuildContext context, HelpEntry entry) async {
  final v = entry.video;
  if (v == null) return;
  if (kIsWeb || AppPlatform.isDesktop) {
    await launchUrl(v.uri, mode: LaunchMode.externalApplication);
    return;
  }
  await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => HelpVideoScreen(entry: entry),
  ));
}

String _attr(String s) => s.replaceAll('&', '&amp;').replaceAll('"', '&quot;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

/// صفحةٌ صغيرة بلا موارد خارجيّة: الفيديو بالشاشة كلّها (عموديّ)، خلفيّةٌ سوداء، وأزرار المشغّل نفسه.
@visibleForTesting
String helpVideoHtml(HelpVideo v) {
  final poster = v.posterUri;
  return '<!doctype html><html><head><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">'
      '<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}'
      'video{display:block;width:100%;height:100%;object-fit:contain;background:#000}</style></head><body>'
      '<video src="${_attr(v.uri.toString())}"${poster == null ? '' : ' poster="${_attr(poster.toString())}"'} '
      'controls autoplay playsinline preload="auto" disablepictureinpicture '
      'controlslist="nodownload nofullscreen noremoteplayback"></video></body></html>';
}

class HelpVideoScreen extends StatefulWidget {
  const HelpVideoScreen({super.key, required this.entry});
  final HelpEntry entry;

  @override
  State<HelpVideoScreen> createState() => _HelpVideoScreenState();
}

class _HelpVideoScreenState extends State<HelpVideoScreen> {
  WebViewController? _c;
  bool _loading = true;
  bool _failed = false;

  HelpVideo get _v => widget.entry.video!;

  @override
  void initState() {
    super.initState();
    // الاختبارات: لا محرّك ويب — الصفحة نفسها بلا مشغّل
    if (AppPlatform.isUnderTest) {
      _loading = false;
      return;
    }
    final c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.disabled)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(NavigationDelegate(
        onPageFinished: (_) {
          if (mounted) setState(() => _loading = false);
        },
        onWebResourceError: (e) {
          if ((e.isForMainFrame ?? true) && mounted) setState(() => _failed = true);
        },
        // الصفحة نفسها وحدها: لا تنقّل لأيّ رابط
        onNavigationRequest: (r) => r.url.startsWith('about:') || r.url.startsWith('data:') || r.url == '${ApiClient.baseUrl}/'
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
      ));
    final p = c.platform;
    if (p is AndroidWebViewController) unawaited(p.setMediaPlaybackRequiresUserGesture(false));
    unawaited(c.loadHtmlString(helpVideoHtml(_v), baseUrl: '${ApiClient.baseUrl}/'));
    _c = c;
  }

  Future<void> _openOutside() => launchUrl(_v.uri, mode: LaunchMode.externalApplication);

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final c = _c;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: _failed
                  ? _Failed(onOpen: _openOutside)
                  : c == null
                      ? const ColoredBox(key: ValueKey('help-video-player'), color: Colors.black)
                      : WebViewWidget(key: const ValueKey('help-video-player'), controller: c),
            ),
            if (_loading && !_failed) const Center(child: CircularProgressIndicator(color: Colors.white)),
            PositionedDirectional(
              top: Sp.sm,
              start: Sp.sm,
              end: Sp.sm,
              child: Row(
                children: [
                  Material(
                    color: Colors.black.withValues(alpha: 0.55),
                    shape: const CircleBorder(),
                    child: IconButton(
                      key: const ValueKey('help-video-close'),
                      tooltip: tl('إغلاق'),
                      icon: const Icon(LucideIcons.x300, color: Colors.white),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                  ),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: Text(
                      widget.entry.videoTitle.isEmpty ? widget.entry.title : widget.entry.videoTitle,
                      maxLines: 2,
                      style: AppType.bodyBold(color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Failed extends StatelessWidget {
  const _Failed({required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Sp.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(LucideIcons.wifiOff300, size: 32, color: Colors.white70),
            const SizedBox(height: Sp.md),
            Text(tl('تعذّر تشغيل الفيديو هنا'), textAlign: TextAlign.center, style: AppType.bodyBold(color: Colors.white)),
            const SizedBox(height: Sp.lg),
            FilledButton.icon(
              key: const ValueKey('help-video-outside'),
              style: FilledButton.styleFrom(backgroundColor: AppColors.brand, foregroundColor: AppColors.onBrand),
              onPressed: onOpen,
              icon: const Icon(LucideIcons.externalLink300, size: 18),
              label: Text(tl('افتحه بالمتصفّح')),
            ),
          ],
        ),
      ),
    );
  }
}

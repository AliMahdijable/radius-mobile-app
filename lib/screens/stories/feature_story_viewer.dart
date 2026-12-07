part of 'feature_stories.dart';

// القصّة بملء الشاشة — سطحٌ داكن ثابت كمشغّل فيديو «شرح الأقسام» (الصورة لا تتبع اللوحة)، فألوانه خامّة عمداً في الوضعين؛
// مستثنًى بالاسم في test/no_raw_colors_test.dart. الصفّ والإعدادات (feature_stories.dart) بألوان اللوحة.

// ═══════════════════════════════ القصّة بملء الشاشة ═══════════════════════════════

Future<void> openFeatureStories(BuildContext context, int index) {
  final list = FeatureStoriesState.visible;
  if (list.isEmpty || index < 0 || index >= list.length) return Future.value();
  return Navigator.of(context).push(PageRouteBuilder<void>(
    opaque: true,
    transitionDuration: const Duration(milliseconds: 240),
    reverseTransitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (_, __, ___) => FeatureStoryViewer(stories: list, start: index),
    transitionsBuilder: (_, a, __, child) => FadeTransition(
      opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
      child: ScaleTransition(
        scale: Tween(begin: 0.96, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
        child: child,
      ),
    ),
  ));
}

enum _HideChoice { one, all }

class FeatureStoryViewer extends StatefulWidget {
  const FeatureStoryViewer({super.key, required this.stories, this.start = 0, this.autoPlay = true});

  final List<FeatureStory> stories;
  final int start;

  /// للاختبار والصور: false ⇒ الشريط ثابت ولا تمشي وحدها.
  final bool autoPlay;

  /// مدّة القصّة الواحدة.
  static Duration perStory = const Duration(seconds: 7);

  /// صورة القصّة من خادمنا — والاختبار يعطي صورةً من الذاكرة بدل الشبكة.
  static ImageProvider Function(Uri uri) imageFor = (u) => NetworkImage(u.toString());

  @override
  State<FeatureStoryViewer> createState() => _FeatureStoryViewerState();
}

class _FeatureStoryViewerState extends State<FeatureStoryViewer> with SingleTickerProviderStateMixin {
  late int _i = widget.start.clamp(0, widget.stories.length - 1);
  late final AnimationController _c = AnimationController(vsync: this, duration: FeatureStoryViewer.perStory)
    ..addStatusListener(_onStatus);

  static const _bg = Color(0xFF0D1412);

  FeatureStory get _s => widget.stories[_i];

  @override
  void initState() {
    super.initState();
    _enter();
    if (widget.autoPlay) _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _enter() {
    // بعد الإطار: الحلقة تتغيّر بالصفّ تحت القصّة (لا بناءٌ أثناء بناء)
    final id = _s.id;
    WidgetsBinding.instance.addPostFrameCallback((_) => FeatureStoriesState.markSeen(id));
    if (_i + 1 < widget.stories.length) {
      final next = widget.stories[_i + 1].imageUri;
      if (next != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(precacheImage(FeatureStoryViewer.imageFor(next), context).catchError((_) {}));
        });
      }
    }
  }

  void _onStatus(AnimationStatus s) {
    if (s == AnimationStatus.completed) _next();
  }

  void _go(int i) {
    setState(() => _i = i);
    _enter();
    if (widget.autoPlay) _c.forward(from: 0);
  }

  void _next() {
    if (_i + 1 < widget.stories.length) {
      _go(_i + 1);
    } else {
      _close();
    }
  }

  void _prev() {
    if (_i > 0) {
      _go(_i - 1);
    } else if (widget.autoPlay) {
      _c.forward(from: 0);
    }
  }

  void _close() {
    if (mounted) Navigator.of(context).maybePop();
  }

  void _pause() => _c.stop();

  void _resume() {
    if (mounted && widget.autoPlay && !_c.isAnimating && _c.value < 1) _c.forward();
  }

  /// النقرة: طرف البداية (يمين العربيّة) يرجع، وطرف النهاية يتقدّم.
  void _onTapUp(TapUpDetails d) {
    final w = MediaQuery.sizeOf(context).width;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final atStart = rtl ? d.localPosition.dx > w * 0.5 : d.localPosition.dx < w * 0.5;
    if (atStart) {
      _prev();
    } else {
      _next();
    }
  }

  Future<void> _try() async {
    final s = _s;
    final target = s.tryTarget;
    if (target == null) return;
    FeatureStoriesState.event(s.id, 'try');
    final nav = Navigator.of(context);
    await nav.maybePop();
    if (!nav.mounted) return;
    await openStoryTarget(nav.context, target);
  }

  Future<void> _explain() async {
    final s = _s;
    final sec = storyHelpSection(s);
    if (sec == null) return;
    FeatureStoriesState.event(s.id, 'explain');
    _pause();
    await showSectionHelpSheet(context, sec, openIndex: s.help?.index ?? 0);
    _resume();
  }

  Future<void> _menu() async {
    _pause();
    final s = _s;
    final choice = await showAppSheet<_HideChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (c) => DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.eyeOff300,
          title: tl('إخفاء'),
          subtitle: tl('ترجّعها من «الإعدادات» › «قصص الميزات»'),
          onClose: () => Navigator.of(c).pop(),
        ),
        body: Column(
          key: const ValueKey('story-menu'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _MenuRow(
              key: const ValueKey('story-hide-one'),
              icon: LucideIcons.eyeOff300,
              label: tl('إخفاء قصّة «{0}»', [s.label]),
              onTap: () => Navigator.of(c).pop(_HideChoice.one),
            ),
            const SizedBox(height: Sp.sm),
            _MenuRow(
              key: const ValueKey('story-hide-all'),
              icon: LucideIcons.eyeOff300,
              label: tl('إخفاء كلّ القصص'),
              onTap: () => Navigator.of(c).pop(_HideChoice.all),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == null) return _resume();
    final nav = Navigator.of(context);
    await nav.maybePop();
    if (!nav.mounted) return;
    final ctx = nav.context;
    if (!ctx.mounted) return;
    if (choice == _HideChoice.one) {
      await _hideOne(ctx, s);
    } else {
      await _hideAll(ctx);
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = _s;
    const white = Colors.white;
    final canTry = storyCanTry(s);
    final help = storyHelpSection(s);
    final img = s.imageUri;
    return Scaffold(
      key: const ValueKey('story-viewer'),
      backgroundColor: _bg,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: _onTapUp,
        onLongPressStart: (_) => _pause(),
        onLongPressEnd: (_) => _resume(),
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 300) _close();
        },
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AnimatedBuilder(
                  animation: _c,
                  builder: (_, __) => Row(
                    children: [
                      for (var k = 0; k < widget.stories.length; k++) ...[
                        if (k > 0) const SizedBox(width: 4),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(R.pill),
                            child: SizedBox(
                              height: 3,
                              child: Stack(children: [
                                Container(color: white.withValues(alpha: 0.22)),
                                FractionallySizedBox(
                                  alignment: AlignmentDirectional.centerStart,
                                  widthFactor: k < _i ? 1 : (k == _i ? _c.value : 0),
                                  child: Container(color: white),
                                ),
                              ]),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: Sp.md),
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: white.withValues(alpha: 0.10)),
                      child: Icon(storyIcon(s.icon), size: 18, color: white),
                    ),
                    const SizedBox(width: Sp.sm),
                    Expanded(
                      child: Text(s.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: white)),
                    ),
                    IconButton(
                      key: const ValueKey('story-more'),
                      onPressed: _menu,
                      icon: const Icon(LucideIcons.ellipsisVertical300, color: white, size: 22),
                      tooltip: tl('خيارات'),
                    ),
                    IconButton(
                      key: const ValueKey('story-close'),
                      onPressed: _close,
                      icon: const Icon(LucideIcons.x300, color: white, size: 22),
                      tooltip: tl('إغلاق'),
                    ),
                  ],
                ),
                const SizedBox(height: Sp.md),
                // الصورة بعرضها كاملاً ثمّ الجملة؛ ما يبقى من الطول فراغٌ فوق الزرّين (لا يُقصّ جانبا الصورة)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (img != null)
                        Flexible(
                          child: LayoutBuilder(
                            builder: (context, c) {
                              final natural = c.maxWidth / (700 / 972);
                              return Container(
                                key: const ValueKey('story-image'),
                                width: c.maxWidth,
                                height: natural < c.maxHeight ? natural : c.maxHeight,
                                clipBehavior: Clip.antiAlias,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(R.card),
                                  color: white.withValues(alpha: 0.06),
                                  border: Border.all(color: white.withValues(alpha: 0.12)),
                                ),
                                child: Image(
                                  image: FeatureStoryViewer.imageFor(img),
                                  fit: BoxFit.cover,
                                  alignment: Alignment.topCenter,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, __, ___) => Center(child: Icon(storyIcon(s.icon), size: 56, color: white.withValues(alpha: 0.5))),
                                ),
                              );
                            },
                          ),
                        )
                      else
                        Container(
                          height: 160,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(R.card),
                            color: white.withValues(alpha: 0.06),
                          ),
                          child: Center(child: Icon(storyIcon(s.icon), size: 64, color: white.withValues(alpha: 0.7))),
                        ),
                      const SizedBox(height: Sp.lg),
                      Text(s.title, key: const ValueKey('story-title'), style: AppType.title(color: white).copyWith(fontSize: 22)),
                      if (s.body.isNotEmpty) ...[
                        const SizedBox(height: Sp.x6),
                        Text(s.body, style: AppType.body(color: white.withValues(alpha: 0.78))),
                      ],
                    ],
                  ),
                ),
                if (canTry || help != null) ...[
                  const SizedBox(height: Sp.lg),
                  Row(
                    children: [
                      if (canTry)
                        Expanded(
                          child: SizedBox(
                            height: H.button,
                            child: FilledButton(
                              key: const ValueKey('story-try'),
                              onPressed: _try,
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.brandAccent,
                                foregroundColor: white,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
                              ),
                              child: Text(tl('جرّبها'), style: AppType.bodyBold(color: white)),
                            ),
                          ),
                        ),
                      if (canTry && help != null) const SizedBox(width: Sp.sm),
                      if (help != null)
                        Expanded(
                          child: SizedBox(
                            height: H.button,
                            child: OutlinedButton(
                              key: const ValueKey('story-explain'),
                              onPressed: _explain,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: white,
                                side: BorderSide(color: white.withValues(alpha: 0.32)),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(LucideIcons.circlePlay300, size: 18, color: white),
                                  const SizedBox(width: Sp.x6),
                                  Flexible(
                                    child: Text(tl('شوف الشرح'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: white)),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({super.key, required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Material(
      color: AppColors.surfaceInput,
      borderRadius: BorderRadius.circular(R.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.lg),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
            child: Row(
              children: [
                Icon(icon, size: 20, color: AppColors.textMid),
                const SizedBox(width: Sp.md),
                Expanded(child: Text(label, style: AppType.bodyBold(color: AppColors.textHi))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

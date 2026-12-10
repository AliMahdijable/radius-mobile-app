import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/feature_stories_api.dart';
import 'package:rad_mysvcs/screens/main_shell.dart';
import 'package:rad_mysvcs/screens/settings_screen.dart';
import 'package:rad_mysvcs/screens/setup/section_help.dart';
import 'package:rad_mysvcs/screens/stories/feature_stories.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/theme/spacing.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «قصص الميزات» بالتطبيق (٧ ديسمبر — server/featureStories.js) على **ردود الخادم الحقيقيّ** (feature_stories/server_contract.json — ولّدتها
/// الوحدة نفسها على قاعدةٍ بالذاكرة): القراءة، والدوائر بالرئيسيّة بعد الرصيد، والقصّة (تُعلَّم مشاهَدة، تمشي وحدها، اللمس، «جرّبها»،
/// «شوف الشرح»)، والإخفاء (الكلّ من آخر الصفّ، وقصّةٌ من «⋯») و«تراجع»، والإعدادات، والتعذّر، وأضيق شاشة. VISUAL_OUT ⇒ صور.
final _c = jsonDecode(File('test/feature_stories/server_contract.json').readAsStringSync()) as Map<String, dynamic>;
Map<String, dynamic> _body(String k) => (_c[k] as Map)['body'] as Map<String, dynamic>;
Map<String, dynamic> _data(String k) => _body(k)['data'] as Map<String, dynamic>;

/// صورة PNG بكسلٌ واحد — بدل الشبكة.
final _png1 = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

/// خادم القصص: يبدأ بقصص العقد، ويطبّق الإخفاء والمشاهدة كالخادم؛ والباقي لخادم العدّة.
class _StoriesServer implements HttpClientAdapter {
  _StoriesServer(this.inner);
  final HttpClientAdapter inner;
  final calls = <(String, String, Object?)>[];
  bool enabled = true;
  bool failPrefs = false;
  bool hiddenAll = false;
  final hiddenIds = <int>{};
  final seen = <int>{};
  late final List<Map<String, dynamic>> base = [
    for (final s in (_data('get')['stories'] as List)) Map<String, dynamic>.from(s as Map),
  ];

  static ResponseBody _json(int status, Object body) =>
      ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

  Map<String, dynamic> _view() {
    if (!enabled) return {'enabled': false};
    if (hiddenAll) return {'enabled': true, 'hidden': true, 'hiddenCount': hiddenIds.length, 'stories': []};
    final list = [
      for (final s in base)
        if (!hiddenIds.contains(s['id'])) {...s, 'seen': s['seen'] == true || seen.contains(s['id'])},
    ]..sort((a, b) => (a['seen'] == true ? 1 : 0) - (b['seen'] == true ? 1 : 0));
    return {'enabled': true, 'hidden': false, 'hiddenCount': hiddenIds.length, 'stories': list};
  }

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final p = o.path;
    if (p.startsWith(FeatureStoriesApi.path)) {
      final m = o.method.toUpperCase();
      calls.add((m, p, o.data));
      if (m == 'GET' && p == FeatureStoriesApi.path) return _json(200, {'success': true, 'data': _view()});
      if (m == 'POST' && p.endsWith('/event')) {
        final id = int.parse(p.split('/')[4]);
        if ((o.data as Map)['event'] == 'seen') seen.add(id);
        return _json(200, {'success': true, 'data': {'ok': true}});
      }
      if (m == 'PUT' && p == '${FeatureStoriesApi.path}/prefs') {
        if (failPrefs) return _json(409, {'success': false, 'code': 'STORIES_ERROR', 'message': 'تعذّر جلب القصص — أعد المحاولة'});
        final b = Map<String, dynamic>.from(o.data as Map);
        if (b.containsKey('hidden')) hiddenAll = b['hidden'] == true;
        if (b.containsKey('hide')) hiddenIds.add(b['hide'] as int);
        if (b.containsKey('unhide')) hiddenIds.remove(b['unhide']);
        if (b['unhideAll'] == true) {
          hiddenAll = false;
          hiddenIds.clear();
        }
        return _json(200, {'success': true, 'data': _view()});
      }
      return _json(404, {'success': false});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  List<(String, String, Object?)> where(String method, String suffix) =>
      [for (final c in calls) if (c.$1 == method && c.$2.endsWith(suffix)) c];

  @override
  void close({bool force = false}) => inner.close(force: force);
}

void main() {
  setUpAll(visualSetUpAll);

  const w480 = VisualDevice('_480', Size(480, 1040), 3);
  const w480dark = VisualDevice('_480_dark', Size(480, 1040), 3, dark: true);
  const narrow = VisualDevice('_320x120', Size(320, 760), 3);
  final out = Platform.environment['VISUAL_OUT'] ?? '';
  final imgPath = Platform.environment['STORY_IMG'] ?? '';
  final storyImage = MemoryImage(imgPath.isEmpty ? _png1 : File(imgPath).readAsBytesSync());

  late _StoriesServer server;
  late VisualServer vs;

  Future<void> up({bool employee = false}) async {
    vs = await visualSetUp(s1bSasOwner);
    FeatureStoriesState.clear();
    server = _StoriesServer(vs);
    ApiClient.dio.httpClientAdapter = server;
    FeatureStoryViewer.imageFor = (_) => storyImage;
    FeatureStoryViewer.perStory = const Duration(seconds: 2);
    debugStoryTargetSink = null;
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 7));
    await visualTearDown();
    FeatureStoriesState.clear();
    FeatureStoryViewer.imageFor = (u) => NetworkImage(u.toString());
    FeatureStoryViewer.perStory = const Duration(seconds: 7);
    debugStoryTargetSink = null;
    t.platformDispatcher.clearTextScaleFactorTestValue();
  }

  Future<void> warm(WidgetTester t) async {
    await t.runAsync(() async {
      final c = Completer<void>();
      final s = storyImage.resolve(ImageConfiguration.empty);
      late ImageStreamListener l;
      l = ImageStreamListener((_, __) {
        if (!c.isCompleted) c.complete();
        s.removeListener(l);
      }, onError: (e, st) {
        if (!c.isCompleted) c.completeError(e, st);
        s.removeListener(l);
      });
      s.addListener(l);
      await c.future;
    });
  }

  Future<void> shot(WidgetTester t, String name, VisualDevice d) async {
    if (out.isEmpty) return;
    await shoot(t, s1bSasOwner, name, d, vs);
  }

  List<String> cut(WidgetTester t, Finder of) => [
        for (final e in find.descendant(of: of, matching: find.byType(RichText)).evaluate())
          if (e.renderObject case final RenderParagraph r when r.didExceedMaxLines) r.text.toPlainText(),
      ];

  /// صفّ القصص وحده بشاشةٍ بسيطة (أسرع من الرئيسيّة كاملة) — الحال من الخادم الوهميّ.
  Future<void> rowOnly(WidgetTester t, VisualDevice d) async {
    await pumpVisual(t, d,
        home: (_) => Scaffold(
              backgroundColor: AppColors.bg,
              body: SafeArea(child: ListView(padding: const EdgeInsets.all(Sp.lg), children: const [FeatureStoriesRow()])),
            ));
    unawaited(FeatureStoriesState.load(fresh: true));
    await settle(t, seconds: 1);
  }

  // ═══════════════ العقد ═══════════════

  test('العقد: قراءة ردود الخادم الحقيقيّ كما هي', () {
    final r = FeatureStoriesReply.fromJson(_data('get'))!;
    final ids = _c['ids'] as Map<String, dynamic>;
    expect([r.enabled, r.hidden, r.hiddenCount, r.stories.length], [true, false, 0, 3]);
    final a = r.stories.first;
    expect([a.id, a.label, a.title, a.feature, a.icon, a.tryTarget], [ids['a'], 'الحوالات', 'جرّبت «حوالات الطريقة»؟', 'tw_list', 'landmark', 'finance_report']);
    expect(a.image, matches(RegExp(r'^/story-media/story-[0-9a-f]{16}\.jpg$')));
    expect(a.imageUri.toString(), endsWith(a.image!));
    expect([a.help!.section, a.help!.index], ['reports', 0]);
    expect(a.seen, isFalse);
    final b = r.stories[1];
    expect([b.help!.section, b.help!.index, b.image], ['subscribers', null, null], reason: 'بلا سؤال = القسم/فيديوه');
    expect(r.stories[2].seen, isTrue, reason: 'المشاهَدة آخر الصفّ');
    expect(storyCanTry(a) && storyCanTry(b) && storyCanTry(r.stories[2]), isTrue, reason: 'كلّ مفاتيح «جرّبها» يعرفها التطبيق');
    expect(storyHelpSection(a), HelpSection.reports);
    expect(FeatureStoriesReply.fromJson(_data('get_after_seen'))!.stories.map((s) => (s.id, s.seen)).toList(),
        [(ids['a'], false), (ids['c'], true), (ids['b'], true)], reason: 'غير المشاهَدة أوّلاً، ثمّ الترتيب، ثمّ الأحدث');
    final h1 = FeatureStoriesReply.fromJson(_data('put_hide_one'))!;
    expect([h1.hiddenCount, h1.stories.any((s) => s.id == ids['a'])], [1, false]);
    final h = FeatureStoriesReply.fromJson(_data('put_hidden'))!;
    expect([h.hidden, h.stories.length], [true, 0]);
    final shown = FeatureStoriesReply.fromJson(_data('put_shown'))!;
    expect([shown.hidden, shown.hiddenCount], [false, 1], reason: '«تظهر في الرئيسيّة» لا يرجّع المخفيّة بعينها');
    final all = FeatureStoriesReply.fromJson(_data('put_unhide_all'))!;
    expect([all.hidden, all.hiddenCount, all.stories.length], [false, 0, 3]);
    expect(FeatureStoriesReply.fromJson(_data('get_off'))!.enabled, isFalse);
    expect((_c['put_bad'] as Map)['status'], 422);
    expect(_body('put_bad')['message'], contains('غير مفهوم'));
    // حمايةٌ من ردٍّ غريب: صورة برابطٍ خارجيّ، مفتاح بحروفٍ غريبة، بلا عنوان
    final odd = FeatureStoriesReply.fromJson({
      'enabled': true,
      'stories': [
        {'id': 9, 'label': 'x', 'title': 't', 'image': 'https://evil.example/a.jpg', 'tryTarget': '../rm', 'icon': 'X!'},
        {'id': 10, 'label': 'y', 'title': ''},
        {'id': 0, 'label': 'z', 'title': 't'},
      ],
    })!;
    expect(odd.stories.length, 1);
    expect([odd.stories.first.image, odd.stories.first.tryTarget, odd.stories.first.icon], [null, null, 'sparkles']);
  });

  // ═══════════════ الرئيسيّة ═══════════════

  testWidgets('الرئيسيّة: الدوائر بعد الرصيد والمدينين — الجديدة أوّلاً ودائرة «إخفاء» آخر الصفّ', (t) async {
    await up();
    try {
      await pumpVisual(t, w480, home: (_) => const MainShell());
      await settle(t);
      expect(server.where('GET', FeatureStoriesApi.path), isNotEmpty);
      final row = find.byKey(const ValueKey('stories-row'));
      expect(row, findsOneWidget);
      for (final s in (_data('get')['stories'] as List)) {
        expect(find.byKey(ValueKey('story-bubble-${(s as Map)['id']}')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('stories-hide')), findsOneWidget);
      expect(cut(t, row), isEmpty);
      // تحت الرصيد لا فوقه
      final wallet = t.getRect(find.text('الرصيد').first);
      expect(t.getRect(row).top, greaterThan(wallet.bottom));
      await shot(t, 'stories_home', w480);
    } finally {
      await down(t);
    }
  });

  testWidgets('الرئيسيّة: مطفأ ⇒ لا صفّ ولا مساحة؛ وأخفاها ⇒ لا صفّ', (t) async {
    await up();
    try {
      server.enabled = false;
      await rowOnly(t, w480);
      expect(find.byKey(const ValueKey('stories-row')), findsNothing);
      server.enabled = true;
      server.hiddenAll = true;
      unawaited(FeatureStoriesState.load(fresh: true));
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('stories-row')), findsNothing);
      server.hiddenAll = false;
      unawaited(FeatureStoriesState.load(fresh: true));
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('stories-row')), findsOneWidget);
    } finally {
      await down(t);
    }
  });

  // ═══════════════ القصّة ═══════════════

  testWidgets('القصّة: تُعلَّم مشاهَدة، وتمشي وحدها للجاية، والأخيرة تغلق — والحلقات رماديّة', (t) async {
    await up();
    try {
      await rowOnly(t, w480);
      await warm(t);
      final ids = (_data('get')['stories'] as List).map((s) => (s as Map)['id'] as int).toList();
      await t.tap(find.byKey(ValueKey('story-bubble-${ids[0]}')));
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('story-viewer')), findsOneWidget);
      expect(find.text('جرّبت «حوالات الطريقة»؟'), findsOneWidget);
      expect(find.byKey(const ValueKey('story-image')), findsOneWidget);
      expect(server.where('POST', '/${ids[0]}/event').map((c) => (c.$3 as Map)['event']), ['seen']);
      await shot(t, 'story_open', w480);
      await t.pump(const Duration(seconds: 2));
      await settle(t, seconds: 1);
      expect(find.text('سجّلت تسديد بيوم قديم؟'), findsOneWidget, reason: 'مشت وحدها للثانية');
      expect(find.byKey(const ValueKey('story-image')), findsNothing, reason: 'بلا صورة: أيقونتها كبيرة');
      await shot(t, 'story_no_image', w480);
      await t.pump(const Duration(seconds: 2));
      await settle(t, seconds: 1);
      expect(find.text('سمعت «أصوات الإشعارات»؟'), findsOneWidget);
      await t.pump(const Duration(seconds: 2));
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('story-viewer')), findsNothing, reason: 'الأخيرة تغلق');
      expect(FeatureStoriesState.visible.every((s) => s.seen), isTrue);
      expect(server.where('POST', '/event').length, 2, reason: 'الثالثة كانت مشاهَدة: لا حدث مكرّر');
    } finally {
      await down(t);
    }
  });

  testWidgets('اللمس: طرف النهاية (يسار العربيّة) يتقدّم، وطرف البداية يرجع؛ والإغلاق ×', (t) async {
    await up();
    try {
      FeatureStoryViewer.perStory = const Duration(minutes: 5);
      await rowOnly(t, w480);
      final ids = (_data('get')['stories'] as List).map((s) => (s as Map)['id'] as int).toList();
      await t.tap(find.byKey(ValueKey('story-bubble-${ids[0]}')));
      await settle(t, seconds: 1);
      await t.tapAt(const Offset(60, 520));
      await settle(t, seconds: 1);
      expect(find.text('سجّلت تسديد بيوم قديم؟'), findsOneWidget);
      await t.tapAt(const Offset(420, 520));
      await settle(t, seconds: 1);
      expect(find.text('جرّبت «حوالات الطريقة»؟'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('story-close')));
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('story-viewer')), findsNothing);
    } finally {
      await down(t);
    }
  });

  testWidgets('«جرّبها»: حدث try ثمّ تغلق القصّة وتفتح الوجهة', (t) async {
    await up();
    try {
      FeatureStoryViewer.perStory = const Duration(minutes: 5);
      final opened = <String>[];
      debugStoryTargetSink = opened.add;
      await rowOnly(t, w480);
      final id = ((_data('get')['stories'] as List).first as Map)['id'] as int;
      await t.tap(find.byKey(ValueKey('story-bubble-$id')));
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('story-try')));
      await settle(t, seconds: 1);
      expect(opened, ['finance_report']);
      expect(find.byKey(const ValueKey('story-viewer')), findsNothing);
      expect(server.where('POST', '/$id/event').map((c) => (c.$3 as Map)['event']), ['seen', 'try']);
    } finally {
      await down(t);
    }
  });

  testWidgets('«شوف الشرح»: حدث explain و«شرح الأقسام» على سؤاله فوق القصّة', (t) async {
    await up();
    try {
      FeatureStoryViewer.perStory = const Duration(minutes: 5);
      await rowOnly(t, w480);
      final id = ((_data('get')['stories'] as List).first as Map)['id'] as int;
      await t.tap(find.byKey(ValueKey('story-bubble-$id')));
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('story-explain')));
      await settle(t, seconds: 2);
      expect(find.byType(SectionHelpSheet), findsOneWidget);
      final sheet = t.widget<SectionHelpSheet>(find.byType(SectionHelpSheet));
      expect([sheet.section, sheet.openIndex], [HelpSection.reports, 0]);
      expect(server.where('POST', '/$id/event').map((c) => (c.$3 as Map)['event']), ['seen', 'explain']);
    } finally {
      await down(t);
    }
  });

  // ═══════════════ الإخفاء ═══════════════

  testWidgets('«إخفاء» آخر الصفّ: سؤال ⇒ PUT {hidden:true} ⇒ يختفي الصفّ ⇒ «تراجع» يرجّعه', (t) async {
    await up();
    try {
      await rowOnly(t, w480);
      await t.tap(find.byKey(const ValueKey('stories-hide')));
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('stories-hide-sheet')), findsOneWidget);
      await shot(t, 'stories_hide_confirm', w480);
      await t.tap(find.text('إخفاء القصص').last);
      await settle(t, seconds: 1);
      expect(server.where('PUT', '/prefs').map((c) => c.$3), [
        {'hidden': true},
      ]);
      expect(find.byKey(const ValueKey('stories-row')), findsNothing);
      expect(find.textContaining('أُخفيت القصص'), findsOneWidget);
      await t.tap(find.text('تراجع'));
      await settle(t, seconds: 1);
      expect(server.where('PUT', '/prefs').last.$3, {'hidden': false});
      expect(find.byKey(const ValueKey('stories-row')), findsOneWidget);
    } finally {
      await down(t);
    }
  });

  testWidgets('«⋯» بالقصّة: إخفاء هذي القصّة ⇒ PUT {hide:id} وتغلق ودائرتها تختفي؛ و«تراجع» PUT {unhide:id}', (t) async {
    await up();
    try {
      FeatureStoryViewer.perStory = const Duration(minutes: 5);
      await rowOnly(t, w480);
      final id = ((_data('get')['stories'] as List).first as Map)['id'] as int;
      await t.tap(find.byKey(ValueKey('story-bubble-$id')));
      await settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('story-more')));
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('story-menu')), findsOneWidget);
      await shot(t, 'story_menu', w480);
      await t.tap(find.byKey(const ValueKey('story-hide-one')));
      await settle(t, seconds: 2);
      expect(find.byKey(const ValueKey('story-viewer')), findsNothing);
      expect(server.where('PUT', '/prefs').map((c) => c.$3), [
        {'hide': id},
      ]);
      expect(find.byKey(ValueKey('story-bubble-$id')), findsNothing);
      expect(find.textContaining('أُخفيت قصّة «الحوالات»'), findsOneWidget);
      await t.tap(find.text('تراجع'));
      await settle(t, seconds: 1);
      expect(server.where('PUT', '/prefs').last.$3, {'unhide': id});
    } finally {
      await down(t);
    }
  });

  testWidgets('تعذّر الإخفاء: الصفّ يرجع كما كان ورسالةٌ بسطر', (t) async {
    await up();
    try {
      await rowOnly(t, w480);
      server.failPrefs = true;
      await t.tap(find.byKey(const ValueKey('stories-hide')));
      await settle(t, seconds: 1);
      await t.tap(find.text('إخفاء القصص').last);
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('stories-row')), findsOneWidget);
      expect(find.textContaining('تعذّر الإخفاء'), findsOneWidget);
    } finally {
      await down(t);
    }
  });

  // ═══════════════ الإعدادات ═══════════════

  testWidgets('الإعدادات › «قصص الميزات»: الحال بالسطر، والمفتاح يخفي ويظهر، و«رجّع القصص» حين خفى بعينها', (t) async {
    await up();
    try {
      server.hiddenIds.add(((_data('get')['stories'] as List).first as Map)['id'] as int);
      await pumpVisual(t, w480, home: (_) => const SettingsScreen());
      unawaited(FeatureStoriesState.load(fresh: true));
      await settle(t, seconds: 2);
      final row = find.byKey(const ValueKey('settings-stories'));
      await t.ensureVisible(row);
      await settle(t, seconds: 1);
      expect(find.descendant(of: row, matching: find.text('خفيت 1')), findsOneWidget);
      await shot(t, 'settings_stories_row', w480);
      await t.tap(row);
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('stories-settings')), findsOneWidget);
      expect(find.byKey(const ValueKey('stories-settings-unhide')), findsOneWidget);
      await shot(t, 'settings_stories_sheet', w480);
      await t.tap(find.byType(Switch));
      await settle(t, seconds: 1);
      expect(server.where('PUT', '/prefs').last.$3, {'hidden': true});
      expect(FeatureStoriesState.reply.value!.hidden, isTrue);
      await t.tap(find.byKey(const ValueKey('stories-settings-unhide')));
      await settle(t, seconds: 1);
      expect(server.where('PUT', '/prefs').last.$3, {'unhideAll': true});
      expect([FeatureStoriesState.reply.value!.hidden, FeatureStoriesState.reply.value!.hiddenCount], [false, 0]);
      expect(find.byKey(const ValueKey('stories-settings-unhide')), findsNothing);
    } finally {
      await down(t);
    }
  });

  // ═══════════════ الأشكال ═══════════════

  testWidgets('أضيق شاشة × خطّ ١٢٠٪ والليليّ: لا نصّ مقصوص بالصفّ ولا بالقصّة', (t) async {
    await up();
    try {
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      FeatureStoryViewer.perStory = const Duration(minutes: 5);
      await rowOnly(t, narrow);
      await warm(t);
      expect(cut(t, find.byKey(const ValueKey('stories-row'))), isEmpty);
      await shot(t, 'stories_row', narrow);
      final id = ((_data('get')['stories'] as List).first as Map)['id'] as int;
      await t.tap(find.byKey(ValueKey('story-bubble-$id')));
      await settle(t, seconds: 1);
      expect(cut(t, find.byKey(const ValueKey('story-viewer'))), isEmpty);
      await shot(t, 'story_open', narrow);
    } finally {
      await down(t);
    }
  });

  testWidgets('الليليّ: الرئيسيّة بالقصص', (t) async {
    await up();
    try {
      await pumpVisual(t, w480dark, home: (_) => const MainShell());
      await settle(t);
      expect(find.byKey(const ValueKey('stories-row')), findsOneWidget);
      await shot(t, 'stories_home', w480dark);
    } finally {
      await down(t);
    }
  });
}

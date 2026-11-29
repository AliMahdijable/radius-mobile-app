import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/ai_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/section_help_api.dart';
import 'package:rad_mysvcs/screens/setup/help_video_screen.dart';
import 'package:rad_mysvcs/screens/setup/section_help.dart';
import 'package:rad_mysvcs/services/ai_assistant_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «شرح الأقسام» بالتطبيق (٢٩ نوفمبر) على **ردود الخادم الحقيقيّ** (setup_guide/server_contract_section_help.json — ولّدها
/// server/sectionHelp.js register() المنشور نفسه): قراءة الردود وحدود الروابط، والحال (التحميل، تبديل الصفحة أثناء الطلب، ما شوهد
/// محفوظٌ بالجهاز)، والعلامة «؟» ونقطة «جديد»، وورقة القسم بفيديو وبلا فيديو، و«اسأل المساعد»، وصفحة المشغّل.
final _c = jsonDecode(File('test/setup_guide/server_contract_section_help.json').readAsStringSync()) as Map<String, dynamic>;
Map<String, dynamic> _body(String k) => (_c[k] as Map)['body'] as Map<String, dynamic>;
Map<String, dynamic> _data(String k) => _body(k)['data'] as Map<String, dynamic>;

/// الخادم الوهميّ للمدير + مسار «شرح الأقسام» بردود العقد (والطلب يُعلَّق إن طُلب ذلك).
class _HelpServer implements HttpClientAdapter {
  _HelpServer(this.inner, {this.key = 'get_with_video'});
  final HttpClientAdapter inner;
  String key;
  int gets = 0;
  Completer<void>? hold;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (o.path == SectionHelpApi.path) {
      gets++;
      final h = hold;
      if (h != null) await h.future;
      final r = _c[key] as Map<String, dynamic>;
      return ResponseBody.fromString(jsonEncode(r['body']), r['status'] as int,
          headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

void main() {
  setUpAll(visualSetUpAll);
  const d = VisualDevice('390', Size(390, 1500), 1);
  Finder k(String key) => find.byKey(ValueKey(key));

  Future<_HelpServer> up({String key = 'get_with_video'}) async {
    final vs = await visualSetUp(s1bSasOwner);
    SectionHelpState.reset();
    // ذاكرة الجهاز بالوقت المزيّف هنا، فلا يلمسها تحميلٌ بالوقت الحقيقيّ (runAsync) بعدها
    await SectionHelpState.restoreSeen();
    AiAssistantState.debugSet(null);
    final s = _HelpServer(vs, key: key);
    ApiClient.dio.httpClientAdapter = s;
    return s;
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 2));
    await visualTearDown();
    SectionHelpState.reset();
    AiAssistantState.debugSet(null);
  }

  group('ردود الخادم', () {
    test('مطفأ ⇒ enabled:false بلا أقسام؛ بلا هويّة ⇒ 401', () {
      final r = SectionHelpReply.fromJson(_data('get_off'))!;
      expect(r.enabled, isFalse);
      expect(r.sections, isEmpty);
      expect((_c['get_noauth'] as Map)['status'], 401);
    });

    test('الافتراضيّ: سبعة أقسام بأسماء التطبيق، ستّة أسئلة، بلا فيديو — ومطابقٌ لنسخة التطبيق', () {
      final r = SectionHelpReply.fromJson(_data('get_defaults'))!;
      expect(r.enabled, isTrue);
      expect(r.version, matches(RegExp(r'^[0-9a-f]{12}$')));
      expect(r.sections.keys.toList(), [for (final s in HelpSection.values) s.name]);
      for (final s in HelpSection.values) {
        final e = r.sections[s.name]!;
        final mine = kHelpSections[s]!;
        expect(e.video, isNull, reason: s.name);
        expect(e.title, mine.title, reason: s.name);
        expect(e.videoTitle, mine.video, reason: s.name);
        expect([for (final x in e.faq) '${x.q}|${x.a}'], [for (final x in mine.faq) '${x.q}|${x.a}'],
            reason: 'نسخة التطبيق الافتراضيّة = نسخة الخادم (${s.name})');
      }
    });

    test('بفيديو: الرابط من الخادم نفسه، والمدّة «1:04»، والصورة؛ والنصوص المعدّلة تغلب', () {
      final r = SectionHelpReply.fromJson(_data('get_with_video'))!;
      final home = r.sections['home']!.video!;
      expect(home.uri.toString(), startsWith('${ApiClient.baseUrl}/help-media/home-'));
      expect(home.uri.path, endsWith('.mp4'));
      expect(home.posterUri.toString(), matches(RegExp(r'/help-media/home-[0-9a-f]{16}\.jpg$')));
      expect(home.duration, '1:04');
      expect([home.width, home.height], [720, 1560]);
      final subs = r.sections['subscribers']!.video!;
      expect(subs.posterUri, isNull);
      expect(subs.duration, '1:18');
      final dev = r.sections['devices']!;
      expect(dev.videoTitle, 'أجهزتك بدقيقة');
      expect(dev.faq.length, 2);
      expect(r.sections['comms']!.video, isNull);
      // والملفّ يُقدَّم بـRange (تشغيل الفيديو وتقديمه) وذاكرة سنة
      final m = _c['media_range'] as Map;
      expect([m['status'], m['contentType']], [206, 'video/mp4']);
      expect('${m['cacheControl']}', contains('immutable'));
    });

    test('الروابط: ملفّات الشرح وحدها — لا رابط خارجيّ ولا مسار ولا فيديو بغير MP4', () {
      HelpVideo? v(Object? url, {Object? poster}) => HelpVideo.fromJson({'url': url, 'poster': poster, 'seconds': 10});
      expect(v('/help-media/home-0123456789abcdef.mp4'), isNotNull);
      expect(v('https://evil.example/help-media/home-0123456789abcdef.mp4'), isNull);
      expect(v('/help-media/../home-0123456789abcdef.mp4'), isNull);
      expect(v('/help-media/home-0123456789abcdef.jpg'), isNull);
      expect(v('/help-media/home-0123456789abcdef.mp4?x=1'), isNull);
      expect(v(null), isNull);
      expect(v('/help-media/home-0123456789abcdef.mp4', poster: '/help-media/home-0123456789abcdef.mp4')!.posterPath, isNull);
      expect(v('/help-media/home-0123456789abcdef.mp4', poster: 'https://x/y.jpg')!.posterPath, isNull);
      expect(HelpVideo.fromJson({'url': '/help-media/home-0123456789abcdef.mp4', 'seconds': -3})!.duration, '');
      expect(HelpVideo.fromJson({'url': '/help-media/home-0123456789abcdef.mp4', 'seconds': 600})!.duration, '10:00');
    });

    test('helpVideoHtml: الفيديو بالشاشة كلّها، playsinline، بلا تنزيل — والقيم مهروبة', () {
      final r = SectionHelpReply.fromJson(_data('get_with_video'))!;
      final html = helpVideoHtml(r.sections['home']!.video!);
      expect(html, contains('src="${ApiClient.baseUrl}/help-media/home-'));
      expect(html, contains('poster="${ApiClient.baseUrl}/help-media/home-'));
      expect(html, contains('playsinline'));
      expect(html, contains('controlslist="nodownload nofullscreen noremoteplayback"'));
      expect(html, isNot(contains('<script')));
      final odd = helpVideoHtml(const HelpVideo(path: '/help-media/a"b<c.mp4'));
      expect(odd, contains('a%22b%3Cc.mp4'));
      expect(odd, isNot(contains('a"b<c')));
    });

    test('سطر القسم وعدد الأسئلة بالعربيّة', () {
      expect(helpQuestionsText(1), 'سؤال واحد');
      expect(helpQuestionsText(2), 'سؤالان');
      expect(helpQuestionsText(6), '6 أسئلة');
      expect(helpQuestionsText(11), '11 سؤالاً');
      final r = SectionHelpReply.fromJson(_data('get_with_video'))!;
      expect(helpSummaryText(r.sections['home']!), 'فيديو 1:04 · 6 أسئلة');
      expect(helpSummaryText(r.sections['comms']!), '6 أسئلة');
      expect(helpSummaryText(r.sections['devices']!), 'سؤالان');
    });
  });

  group('الحال', () {
    testWidgets('التحميل من الخادم، ومرّةً لكلّ عشر دقائق، والمطفأ يُخفي', (t) async {
      final s = await up();
      await t.runAsync(() => SectionHelpState.load());
      expect(SectionHelpState.enabled.value, isTrue);
      expect(SectionHelpState.entry(HelpSection.home).video?.duration, '1:04');
      expect(SectionHelpState.entry(HelpSection.devices).faq.length, 2);
      await t.runAsync(() => SectionHelpState.load());
      expect(s.gets, 1, reason: 'داخل المهلة لا طلب ثانٍ');
      s.key = 'get_off';
      await t.runAsync(() => SectionHelpState.load(force: true));
      expect(SectionHelpState.enabled.value, isFalse);
      expect(SectionHelpState.content.value, isEmpty);
      expect(SectionHelpState.entry(HelpSection.home).title, 'الرئيسية', reason: 'الافتراضيّ حين يغيب القسم');
      await down(t);
    });

    testWidgets('تبديل الصفحة أثناء الطلب ⇒ لا يُكتب ردّ الصفحة السابقة', (t) async {
      final s = await up();
      // كلّه بالوقت الحقيقيّ — والمُكمِل يُنشأ فيه (مُكمِلٌ من الوقت المزيّف لا يُكمَل من الحقيقيّ): الطلب معلَّقٌ بالخادم، ثمّ تبديل
      // الصفحة، ثمّ يصل الردّ
      await t.runAsync(() async {
        s.hold = Completer<void>();
        final f = SectionHelpState.load();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(s.gets, 1);
        SectionHelpState.clear();
        s.hold!.complete();
        await f;
      });
      expect(SectionHelpState.enabled.value, isFalse);
      expect(SectionHelpState.content.value, isEmpty);
      await down(t);
    });

    testWidgets('ما شوهد محفوظٌ بالجهاز ويرجع بعد الإقلاع', (t) async {
      await up();
      // ذاكرة الجهاز الوهميّة تُجاب بقناة المنصّة ⇒ بالوقت المزيّف (runAsync يعلّقها)
      await SectionHelpState.markSeen(HelpSection.reports);
      final p = await SharedPreferences.getInstance();
      expect(p.getStringList(SectionHelpState.seenKey), ['reports']);
      SectionHelpState.reset(); // إقلاعٌ جديد
      expect(SectionHelpState.seen.value, isEmpty);
      await SectionHelpState.restoreSeen();
      expect(SectionHelpState.seen.value, {HelpSection.reports});
      await down(t);
    });
  });

  group('الواجهة', () {
    Widget bar(HelpSection s, String title) => Scaffold(
          appBar: AppBar(title: HelpTitle(title, section: s)),
          body: const SizedBox.shrink(),
        );

    testWidgets('مطفأ ⇒ لا علامة؛ مفتوح ⇒ «؟» بنقطة «جديد» تختفي بعد أوّل فتح', (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => bar(HelpSection.employees, 'الموظفون'));
      await settle(t, seconds: 1);
      expect(find.text('الموظفون'), findsOneWidget);
      expect(k('help-employees'), findsNothing);
      await t.runAsync(() => SectionHelpState.load());
      await settle(t, seconds: 1);
      expect(k('help-employees'), findsOneWidget);
      expect(k('help-new-employees'), findsOneWidget);
      await t.tap(k('help-employees'));
      await settle(t, seconds: 2);
      expect(find.byType(SectionHelpSheet), findsOneWidget);
      expect(find.text('شرح القسم · 6 أسئلة'), findsOneWidget);
      expect(k('help-video'), findsNothing, reason: 'بلا فيديو ⇒ الأسئلة وحدها');
      expect(k('help-ask'), findsNothing, reason: 'المساعد غير ظاهرٍ للحساب ⇒ لا «اسأل المساعد»');
      Navigator.of(t.element(find.byType(SectionHelpSheet))).pop();
      await settle(t, seconds: 1);
      expect(k('help-new-employees'), findsNothing);
      await down(t);
    });

    testWidgets('ورقة القسم بفيديو: الصورة والمدّة والعنوان، والأسئلة تنفتح، و«اسأل المساعد» حين يظهر', (t) async {
      await up();
      await t.runAsync(() => SectionHelpState.load());
      AiAssistantState.debugSet(const AiStatus(enabled: true, canUse: true, ask: true, mode: AiMode.company));
      await pumpVisual(t, d, home: (_) => bar(HelpSection.home, 'الرئيسية'));
      await settle(t, seconds: 1);
      showSectionHelpSheet(t.element(find.byType(Scaffold).first), HelpSection.home);
      await settle(t, seconds: 2);
      expect(find.text('شرح القسم · فيديو 1:04 · 6 أسئلة'), findsOneWidget);
      expect(k('help-video'), findsOneWidget);
      expect(find.text('1:04'), findsOneWidget);
      expect(find.text(kHelpSections[HelpSection.home]!.video), findsOneWidget);
      // السؤال الأوّل مفتوح، والثاني ينفتح بالنقر
      final second = kHelpSections[HelpSection.home]!.faq[1];
      expect(find.text(second.a), findsNothing);
      await t.tap(k('help-q-1'));
      await settle(t, seconds: 1);
      expect(find.text(second.a), findsOneWidget);
      await t.ensureVisible(k('help-ask'));
      expect(k('help-ask-button'), findsOneWidget);
      final shown = t.takeException();
      expect(shown, isNull);
      await down(t);
    });

    testWidgets('صفحة المشغّل: العنوان والإغلاق (بلا محرّك ويب بالاختبار)', (t) async {
      await up();
      final r = SectionHelpReply.fromJson(_data('get_with_video'))!;
      await pumpVisual(t, d, home: (_) => HelpVideoScreen(entry: r.sections['home']!));
      await settle(t, seconds: 1);
      expect(k('help-video-player'), findsOneWidget);
      expect(find.text(r.sections['home']!.videoTitle), findsOneWidget);
      expect(k('help-video-close'), findsOneWidget);
      await down(t);
    });

    testWidgets('«جهّز حسابك وشرح الأقسام»: سطر كلّ قسمٍ بفيديوه وعدد أسئلته', (t) async {
      await up();
      await t.runAsync(() => SectionHelpState.load());
      await pumpVisual(t, d, home: (_) => const Scaffold(body: SizedBox.shrink()));
      await settle(t, seconds: 1);
      showHelpCenterSheet(t.element(find.byType(Scaffold).first));
      await settle(t, seconds: 2);
      expect(find.byType(HelpCenterSheet), findsOneWidget);
      expect(find.text('فيديو 1:04 · 6 أسئلة'), findsOneWidget);
      expect(find.text('فيديو 1:18 · 6 أسئلة'), findsOneWidget);
      expect(find.text('سؤالان'), findsOneWidget);
      for (final s in HelpSection.values) {
        expect(k('help-center-${s.name}'), findsOneWidget, reason: s.name);
      }
      await down(t);
    });
  });
}

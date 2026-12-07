import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/whatsapp_api.dart';
import 'package:rad_mysvcs/screens/whatsapp/template_agent_blocks.dart';
import 'package:rad_mysvcs/screens/whatsapp/template_defaults.dart';
import 'package:rad_mysvcs/screens/whatsapp/whatsapp_templates_screen.dart';

import 'support/lib_source.dart';
import 'visual_perm/visual_perm_harness.dart';

/// «إنشاء القوالب» يسأل عن معلومات الوكيل + «أضف معلوماتي للقوالب» (٧ ديسمبر — المالك: «الوكيل من يفعل بوابه المشترك من يكون
/// القوالب فارغه وينقر توليد النظام يسال هل مفعل بوابه المشترك وطرق الدفع والتواصل ان وجد اي شي منها يضمنها ضمن القوالب» ثمّ
/// «اي ابدي وضمنه الزر الاضافي»). الخادم e60f0fa3 والموقع ecf97e96؛ هذا التطبيق (206).
///
/// العقد:
///  • قاعدة الإلحاق في التطبيق = `withBlocks` الخادم حرفاً — 1440 حالة مولَّدة من ملفّ الخادم نفسه
///    (`test/fixtures/template_agent_blocks_contract.json` ⇐ `~/release_work/tplinfo_206/gen_fixture.js`).
///  • ردود الخادم هنا حقيقيّة: من مسارات server.js الحيّة مقطوعةً بـvm فوق قاعدةٍ مزيّفة
///    (`test/fixtures/template_agent_info_contract.json` ⇐ `~/release_work/tplinfo_206/gen_tpl_contract.js`).
///  • التوليد لا يمسّ الموجود، ويكتب المتغيّرات لا القيم؛ وبلا معلومات (خادمٌ أقدم/لا شيء مضبوط) كما كان حرفاً.
///  • «أضف معلوماتي» معاينةٌ من الخادم ثمّ حفظٌ صريح؛ لا تغيير ⇒ «تمام» بلا حفظ.
Map<String, dynamic> _fixture(String name) =>
    jsonDecode(File('test/fixtures/$name').readAsStringSync()) as Map<String, dynamic>;

final _contract = _fixture('template_agent_info_contract.json');

/// JSON بمفاتيح مرتّبة — ترتيب المفاتيح لا يعني الخادم شيئاً.
String _canon(Object? m) => jsonEncode(m is Map
    ? Map.fromEntries(m.entries.toList()..sort((a, b) => '${a.key}'.compareTo('${b.key}')))
    : m);

class _TplServer implements HttpClientAdapter {
  _TplServer(this.inner, {List<Map<String, dynamic>>? templates, this.agentInfo, Object? preview})
      : templates = templates ?? [],
        preview = preview ?? _contract['addInfoPreview'];
  final HttpClientAdapter inner;
  final List<Map<String, dynamic>> templates;

  /// ردّ GET agent-info؛ null ⇒ 404 (خادمٌ أقدم).
  Object? agentInfo;

  /// ردّ المعاينة: ردٌّ ناجح، أو {status, body} لخطأ.
  Object? preview;
  final calls = <String>[];
  final saved = <Map<String, dynamic>>[];

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  Map<String, dynamic> _body(RequestOptions o) {
    final d = o.data;
    if (d is Map) return Map<String, dynamic>.from(d);
    if (d is String && d.isNotEmpty) return Map<String, dynamic>.from(jsonDecode(d) as Map);
    return const {};
  }

  static ResponseBody _reply(Object? r) {
    if (r is Map && r.containsKey('status') && r.containsKey('body')) {
      return _json(r['status'] as int, r['body'] as Object);
    }
    return _json(200, r ?? const {'success': true});
  }

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (o.method == 'GET' && o.path.startsWith('/api/whatsapp/templates/')) {
      calls.add('templates');
      return _json(200, {'success': true, 'templates': templates});
    }
    if (o.path == '/api/v2/whatsapp/templates/agent-info') {
      calls.add('agent-info');
      return agentInfo == null ? _json(404, {'success': false}) : _json(200, agentInfo!);
    }
    if (o.path == '/api/whatsapp/save-template') {
      final b = _body(o);
      saved.add(b);
      templates.removeWhere((x) => x['template_type'] == b['templateType']);
      templates.add({
        'template_type': b['templateType'],
        'template_name': b['templateName'],
        'message_content': b['messageContent'],
        'is_active': b['isActive'] == true ? 1 : 0,
      });
      return _json(200, {'success': true});
    }
    if (o.path == '/api/v2/whatsapp/templates/add-info') {
      final b = _body(o);
      final isApply = b['apply'] == true;
      calls.add('add-info:${isApply ? 'apply' : 'preview'}:${_canon(b['include'])}');
      return _reply(isApply ? _contract['addInfoApply'] : preview);
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

const _narrow = VisualDevice('_320', Size(320, 760), 3);
const _allOn = {'pay': true, 'portal': true, 'contact': true};

/// القوالب التي تولّدها الشاشة (لكلّ نوعٍ نصّه الجاهز): الثمانية + «إشعار مدير فرعي».
final _seedTypes = TemplateDefaults.types.toList();

void main() {
  group('قاعدة الإلحاق = الخادم حرفاً', () {
    final fx = _fixture('template_agent_blocks_contract.json');

    test('الجداول نفسها: القوالب الثمانية، الترتيب، المتغيّرات، الأخوات، والأنواع', () {
      expect(TemplateAgentBlocks.subscriberTypes, List<String>.from(fx['subscriberTypes'] as List));
      expect(TemplateAgentBlocks.order, List<String>.from(fx['order'] as List));
      final blocks = fx['blocks'] as Map<String, dynamic>;
      expect(blocks.keys.toSet(), TemplateAgentBlocks.order.toSet());
      for (final k in TemplateAgentBlocks.order) {
        final b = blocks[k] as Map<String, dynamic>;
        expect(TemplateAgentBlocks.tokens[k], b['token'], reason: k);
        expect(TemplateAgentBlocks.related[k], List<String>.from(b['related'] as List), reason: k);
        expect(TemplateAgentBlocks.types[k], List<String>.from(b['types'] as List), reason: k);
      }
    });

    test('١٤٤٠ حالة من withBlocks الخادم: النصّ نفسه بايتاً', () {
      final types = List<String>.from(fx['types'] as List);
      final contents = List<String>.from(fx['contents'] as List);
      final includes = (fx['includes'] as List)
          .map((x) => x == null ? null : Map<String, bool>.from(x as Map))
          .toList();
      final cases = fx['cases'] as List;
      expect(cases.length, 1440);
      var changed = 0;
      for (final c in cases) {
        final row = c as List;
        final type = types[row[0] as int];
        final content = contents[row[1] as int];
        final inc = includes[row[2] as int];
        final want = row.length > 3 ? row[3] as String : content;
        if (row.length > 3) changed++;
        expect(TemplateAgentBlocks.withBlocks(type, content, inc), want,
            reason: 'type=$type include=$inc content=${jsonEncode(content)}');
      }
      expect(changed, 495, reason: 'العيّنة تغطّي الإضافة لا عدمها وحده');
    });

    test('نصوص التطبيق الجاهزة: الكتل لقوالبها وحدها، بلا اختيار كما هي، والتكرار لا يضيف', () {
      for (final type in _seedTypes) {
        final body = TemplateDefaults.forType(type)!;
        expect(TemplateAgentBlocks.withBlocks(type, body, null), body, reason: type);
        expect(TemplateAgentBlocks.withBlocks(type, body, const {}), body, reason: type);
        final once = TemplateAgentBlocks.withBlocks(type, body, _allOn);
        expect(TemplateAgentBlocks.withBlocks(type, once, _allOn), once, reason: '$type مرّتين');
        final tail = once == body ? '' : once.substring(body.replaceAll(RegExp(r'\s+$'), '').length);
        final want = switch (type) {
          'debt_reminder' => '\n\n{pay_methods}\n\n{contact}',
          'expiry_warning' => '\n\n{pay_methods}\n\n{portal_info}\n\n{contact}',
          'activation_notice' => '\n\n{portal_info}\n\n{contact}',
          'manager_agent' => '',
          _ => '\n\n{contact}',
        };
        expect(tail, want, reason: type);
      }
    });
  });

  group('العقد: ردود الخادم الحقيقيّة', () {
    test('«ما عندك»: المتاح ونصّ كلّ كتلة كما يصل؛ غير المتاح بلا نصّ', () {
      final full = TemplateAgentInfo.fromJson((_contract['agentInfoFull'] as Map)['data']);
      expect(full.available, {'portal': true, 'pay': true, 'contact': true});
      expect(full.textOf('pay'), contains('زين كاش: 07701234567'));
      expect(full.textOf('portal'), contains('رمز الوكيل: 123456'));
      expect(full.textOf('portal'), contains('https://pro.mysvcs.net/mysub/?code=123456'));
      expect(full.textOf('contact'), contains('wa.me/9647801112233'));
      expect(full.qrOnly, isFalse);
      final none = TemplateAgentInfo.fromJson((_contract['agentInfoNone'] as Map)['data']);
      expect(none.any, isFalse);
      expect(none.texts.values.every((t) => t.isEmpty), isTrue);
      final qr = TemplateAgentInfo.fromJson((_contract['agentInfoQr'] as Map)['data']);
      expect(qr.qrOnly, isTrue);
      expect(qr.textOf('portal'), contains('QR'));
      expect(qr.textOf('portal').contains('http'), isFalse, reason: 'فايبر اكس والكِت: بلا رابط');
      final payOnly = TemplateAgentInfo.fromJson((_contract['agentInfoPayOnly'] as Map)['data']);
      expect(payOnly.available, {'portal': false, 'pay': true, 'contact': false});
      expect(TemplateAgentInfo.fromJson(null).any, isFalse);
      expect(TemplateAgentInfo.fromJson('x').any, isFalse);
    });
  });

  group('شاشة القوالب', () {
    setUpAll(visualSetUpAll);
    tearDown(visualTearDown);

    Future<_TplServer> open(
      WidgetTester t, {
      List<Map<String, dynamic>>? templates,
      Object? agentInfo,
      Object? preview,
      VisualDevice d = phone,
      double? textScale,
    }) async {
      final inner = await visualSetUp(s1bSasOwner);
      final server = _TplServer(inner, templates: templates, agentInfo: agentInfo, preview: preview);
      ApiClient.dio.httpClientAdapter = server;
      if (textScale != null) {
        t.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      }
      await pumpVisual(t, d, home: (_) => const WhatsAppTemplatesScreen());
      await settle(t, seconds: 3);
      return server;
    }

    Future<void> tap(WidgetTester t, Finder f) async {
      await t.ensureVisible(f.first);
      await t.pump();
      await t.tap(f.first);
      await settle(t, seconds: 2);
    }

    Finder switchOf(String key) =>
        find.descendant(of: find.byKey(ValueKey('tpl-info-$key')), matching: find.byType(Switch));

    Map<String, String> savedByType(_TplServer s) => {
          for (final b in s.saved) b['templateType'] as String: b['messageContent'] as String,
        };

    testWidgets('التوليد: «توليد 9» ⇒ معلوماتك بمفاتيحها ⇒ إطفاء الدفع ⇒ كلّ قالبٍ بكتله المختارة وحدها', (t) async {
      final s = await open(t, agentInfo: _contract['agentInfoFull']);
      expect(find.byKey(const ValueKey('tpl-add-info')), findsNothing, reason: 'لا قالب ⇒ لا زرّ إضافة');
      await tap(t, find.text('توليد ${_seedTypes.length}'));
      expect(find.text('إنشاء القوالب'), findsOneWidget);
      expect(find.text('${_seedTypes.length} قالب ناقص — الموجودة لن تتغيّر'), findsOneWidget);
      expect(find.textContaining('زين كاش: 07701234567'), findsOneWidget);
      expect(find.textContaining('رمز الوكيل: 123456'), findsOneWidget);
      expect(find.text('تُضاف لـ: تذكير الدين، تذكير قرب الانتهاء'), findsOneWidget);
      expect(find.text('تُضاف لـ: إشعار التفعيل، تذكير قرب الانتهاء'), findsOneWidget);
      for (final k in ['portal', 'pay', 'contact']) {
        expect(t.widget<Switch>(switchOf(k)).value, isTrue, reason: '$k المتاح مختارٌ افتراضاً');
      }
      await shoot(t, s1bSasOwner, 'tpl_seed_sheet', phone, s.inner as VisualServer);
      await tap(t, switchOf('pay'));
      expect(t.widget<Switch>(switchOf('pay')).value, isFalse);
      await tap(t, find.text('توليد ${_seedTypes.length} قالباً بمعلوماتك'));
      final by = savedByType(s);
      expect(by.keys.toSet(), _seedTypes.toSet());
      for (final type in _seedTypes) {
        final body = TemplateDefaults.forType(type)!;
        expect(by[type]!.startsWith(body.replaceAll(RegExp(r'\s+$'), '')), isTrue, reason: '$type نصّه الجاهز أوّلاً');
        expect(by[type]!.contains('{pay_methods}'), isFalse, reason: '$type: الدفع مطفأ');
      }
      expect(by['debt_reminder']!.endsWith('\n\n{contact}'), isTrue);
      expect(by['expiry_warning']!.endsWith('\n\n{portal_info}\n\n{contact}'), isTrue);
      expect(by['activation_notice']!.endsWith('\n\n{portal_info}\n\n{contact}'), isTrue);
      expect(by['welcome_message']!.endsWith('\n\n{contact}'), isTrue);
      expect(by['manager_agent'], TemplateDefaults.forType('manager_agent'), reason: 'قالب المدير لا يُمسّ');
      expect(by.values.any((v) => v.contains('07701234567') || v.contains('123456')), isFalse,
          reason: 'المتغيّرات لا القيم');
      expect(find.text('تم توليد ${_seedTypes.length} قالباً بمعلوماتك'), findsOneWidget);
      expect(find.byKey(const ValueKey('tpl-add-info')), findsOneWidget, reason: 'بعد التوليد يظهر زرّ الإضافة');
    });

    testWidgets('خادمٌ أقدم (لا «معلومات الوكيل»): التوليد كما كان حرفاً', (t) async {
      final s = await open(t);
      await tap(t, find.text('توليد ${_seedTypes.length}'));
      expect(find.text('تعذّرت قراءة معلوماتك — تُنشأ القوالب بنصوصها الجاهزة وحدها.'), findsOneWidget);
      await tap(t, find.text('توليد ${_seedTypes.length} قالباً'));
      final by = savedByType(s);
      expect(by.length, _seedTypes.length);
      for (final type in _seedTypes) {
        expect(by[type], TemplateDefaults.forType(type), reason: '$type حرفاً');
      }
      expect(find.text('تم توليد ${_seedTypes.length} قالباً'), findsOneWidget);
    });

    testWidgets('لا شيء مضبوط: المفاتيح مقفلة بسببها ومكان ضبطها، والتوليد بلا كتل — وبعرض ٣٢٠ وخطٍّ ×١٫٢ بلا فيض', (t) async {
      final s = await open(t, agentInfo: _contract['agentInfoNone'], d: _narrow, textScale: 1.2);
      await tap(t, find.text('توليد ${_seedTypes.length}'));
      for (final k in ['portal', 'pay', 'contact']) {
        final sw = t.widget<Switch>(switchOf(k));
        expect(sw.value, isFalse, reason: k);
        expect(sw.onChanged, isNull, reason: '$k مقفل');
      }
      expect(find.textContaining('«بوابة المشترك» ← «رمز الوكيل»'), findsOneWidget);
      expect(find.textContaining('«طلب التجديد من التطبيق»'), findsOneWidget);
      expect(find.textContaining('«بوابة المشترك» ← «معلومات الشركة»'), findsOneWidget);
      await shoot(t, s1bSasOwner, 'tpl_seed_none', _narrow, s.inner as VisualServer);
      await tap(t, find.text('توليد ${_seedTypes.length} قالباً'));
      for (final e in savedByType(s).entries) {
        expect(e.value, TemplateDefaults.forType(e.key), reason: e.key);
      }
    });

    testWidgets('النافذة بعرض ٣٢٠ وخطٍّ ×١٫٢: بلا فيض', (t) async {
      final s = await open(t, agentInfo: _contract['agentInfoFull'], d: _narrow, textScale: 1.2);
      await tap(t, find.text('توليد ${_seedTypes.length}'));
      await shoot(t, s1bSasOwner, 'tpl_seed_sheet', _narrow, s.inner as VisualServer);
    });

    testWidgets('النافذة بالداكن', (t) async {
      final s = await open(t, agentInfo: _contract['agentInfoFull'], d: phoneDark);
      await tap(t, find.text('توليد ${_seedTypes.length}'));
      await shoot(t, s1bSasOwner, 'tpl_seed_sheet', phoneDark, s.inner as VisualServer);
    });

    final existing = <Map<String, dynamic>>[
      {'template_type': 'debt_reminder', 'template_name': 'ديوني', 'message_content': 'ادفع دينك {debt_amount}', 'is_active': 0},
      {'template_type': 'expiry_warning', 'template_name': 'تنبيهي', 'message_content': 'ينتهي اشتراكك {expiry_date}', 'is_active': 1},
    ];

    for (final d in [phone, _narrow, phoneDark]) {
      testWidgets('«أضف معلوماتي»: معاينة الخادم ⇒ «أضفها لـ2 قالب» ⇒ حفظٌ والقائمة من جديد (${d.tag.isEmpty ? 'هاتف' : d.tag})', (t) async {
        final s = await open(t,
            templates: [for (final x in existing) {...x}],
            agentInfo: _contract['agentInfoFull'],
            d: d,
            textScale: d == _narrow ? 1.2 : null);
        expect(find.byKey(const ValueKey('tpl-add-info')), findsOneWidget);
        await shoot(t, s1bSasOwner, 'tpl_list_tile', d, s.inner as VisualServer);
        await tap(t, find.text('أضف معلوماتي للقوالب'));
        expect(find.text('اختر ما يُضاف بآخر قوالبك، ثمّ «معاينة» لترى كلّ رسالة قبل الحفظ.'), findsOneWidget);
        await tap(t, find.text('معاينة'));
        expect(s.calls.where((c) => c.startsWith('add-info')), ['add-info:preview:${_canon(_allOn)}']);
        expect(find.byKey(const ValueKey('tpl-info-change-debt_reminder')), findsOneWidget);
        expect(find.byKey(const ValueKey('tpl-info-change-expiry_warning')), findsOneWidget);
        Finder inCard(String type, Finder f) =>
            find.descendant(of: find.byKey(ValueKey('tpl-info-change-$type')), matching: f);
        expect(inCard('debt_reminder', find.text('معطّل')), findsOneWidget, reason: 'تذكير الدين مطفأ');
        expect(inCard('expiry_warning', find.text('معطّل')), findsNothing);
        expect(inCard('debt_reminder', find.text('تذكير الدين')), findsOneWidget, reason: 'اسم التطبيق للنوع');
        expect(find.textContaining('ادفع دينك 10,000'), findsOneWidget);
        await shoot(t, s1bSasOwner, 'tpl_addinfo_preview', d, s.inner as VisualServer);
        final before = s.calls.where((c) => c == 'templates').length;
        await tap(t, find.text('أضفها لـ2 قالب'));
        expect(s.calls.where((c) => c.startsWith('add-info')).last, 'add-info:apply:${_canon(_allOn)}');
        expect(find.text('أُضيفت معلوماتك لـ2 قالب'), findsOneWidget);
        expect(find.byKey(const ValueKey('tpl-info-save')), findsNothing, reason: 'النافذة أُغلقت');
        expect(s.calls.where((c) => c == 'templates').length, before + 1, reason: 'القائمة من جديد');
      });
    }

    testWidgets('«أضف معلوماتي»: لا شيء يُضاف ⇒ «تمام» بلا حفظ؛ و«رجوع» يعيد المفاتيح', (t) async {
      final s = await open(t,
          templates: [for (final x in existing) {...x}],
          agentInfo: _contract['agentInfoFull'],
          preview: _contract['addInfoAgain']);
      await tap(t, find.text('أضف معلوماتي للقوالب'));
      await tap(t, find.text('معاينة'));
      expect(find.text('قوالبك فيها هاي المعلومات من قبل — ما أكو شي يُضاف.'), findsOneWidget);
      await tap(t, find.byKey(const ValueKey('tpl-info-back')));
      expect(find.byKey(const ValueKey('tpl-info-pay')), findsOneWidget, reason: '«رجوع» ⇒ المفاتيح');
      await tap(t, find.text('معاينة'));
      await tap(t, find.text('تمام'));
      expect(s.calls.where((c) => c.startsWith('add-info:apply')), isEmpty);
      expect(find.byKey(const ValueKey('tpl-info-done')), findsNothing);
    });

    testWidgets('«أضف معلوماتي»: إطفاء الكلّ يقفل «معاينة»؛ ورفض الخادم (409) يُعرض بنصّه', (t) async {
      final s = await open(t,
          templates: [for (final x in existing) {...x}],
          agentInfo: _contract['agentInfoFull'],
          preview: _contract['addInfo409']);
      await tap(t, find.text('أضف معلوماتي للقوالب'));
      for (final k in ['portal', 'pay', 'contact']) {
        await tap(t, switchOf(k));
      }
      await tap(t, find.text('معاينة'));
      expect(s.calls.where((c) => c.startsWith('add-info')), isEmpty, reason: 'لا اختيار ⇒ لا طلب');
      await tap(t, switchOf('contact'));
      await tap(t, find.text('معاينة'));
      expect(s.calls.where((c) => c.startsWith('add-info')),
          ['add-info:preview:${_canon({'portal': false, 'pay': false, 'contact': true})}']);
      expect(find.text('تعذّرت قراءة قوالبك — جرّب بعد قليل'), findsOneWidget);
      expect(find.byKey(const ValueKey('tpl-info-contact')), findsOneWidget, reason: 'باقٍ على المفاتيح');
    });

    testWidgets('زرّ الإضافة لقوالب المشترك وحدها', (t) async {
      await open(t, templates: [
        {'template_type': 'manager_agent', 'template_name': 'مدير', 'message_content': 'x', 'is_active': 1},
      ]);
      expect(find.byKey(const ValueKey('tpl-add-info')), findsNothing);
    });
  });

  test('الشرائح التسع في محرّر قوالب المشترك (بأسمائها)', () {
    final editor = libSource('lib/screens/whatsapp/whatsapp_templates_screen.dart');
    final vars = RegExp(r'static const _subscriberVariables = <String>\[(.*?)\];', dotAll: true).firstMatch(editor)!.group(1)!;
    const labels = {
      '{portal_info}': 'بوّابة المشترك',
      '{pay_methods}': 'طرق الدفع',
      '{contact}': 'معلومات التواصل',
      '{portal_link}': 'رابط البوّابة',
      '{pay_zaincash}': 'رقم زين كاش',
      '{pay_master}': 'رقم الماستر',
      '{support_phone}': 'هاتف التواصل',
      '{whatsapp_number}': 'واتساب التواصل',
      '{telegram}': 'تلغرام التواصل',
    };
    for (final e in labels.entries) {
      expect(vars.contains("'${e.key}'"), isTrue, reason: e.key);
      expect(editor.contains("'${e.key}': '${e.value}'"), isTrue, reason: e.key);
    }
    final mgr = RegExp(r'static const _managerVariables = <String>\[(.*?)\];', dotAll: true).firstMatch(editor)!.group(1)!;
    expect(labels.keys.any(mgr.contains), isFalse, reason: 'قالب المدير بلا معلومات المشترك');
  });
}

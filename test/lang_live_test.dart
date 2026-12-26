import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/balance_reports_api.dart';
import 'package:rad_mysvcs/api/receipt_settings_api.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/l10n/iq_material_localizations.dart';
import 'package:rad_mysvcs/core/util/list_orders.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/comms/comms_screen.dart';
import 'package:rad_mysvcs/screens/message_logs/message_logs_parts.dart';
import 'package:rad_mysvcs/screens/national/national_labels.dart';
import 'package:rad_mysvcs/screens/national/national_widgets.dart';
import 'package:rad_mysvcs/screens/notifications_settings_screen.dart';
import 'package:rad_mysvcs/screens/print_templates/designer/controls.dart';
import 'package:rad_mysvcs/screens/print_templates/designer/designer_controller.dart';
import 'package:rad_mysvcs/screens/print_templates/designer/designer_elements.dart';
import 'package:rad_mysvcs/screens/print_templates/designer/paper_tab.dart';
import 'package:rad_mysvcs/screens/reports/v2/activations_view.dart';
import 'package:rad_mysvcs/screens/reports/v2/debt_age.dart';
import 'package:rad_mysvcs/screens/setup/section_help.dart';
import 'package:rad_mysvcs/screens/setup/setup_guide.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/wa_message_picker_sheet.dart';
import 'package:rad_mysvcs/services/connection_alerts.dart';
import 'package:rad_mysvcs/services/employee_visibility.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/notif_sounds.dart';
import 'package:rad_mysvcs/services/pay_kinds.dart';
import 'package:rad_mysvcs/services/receipt_grid.dart';
import 'package:rad_mysvcs/services/receipt_layout.dart';
import 'package:rad_mysvcs/widgets/vpn_problems_sheet.dart';

/// تبديل لغة التطبيق **وهو مفتوح** (٢٦ ديسمبر): `static final x = tl('…')` و`static final _x = [tl('…')]` تُحسب مرّةً واحدة عند
/// أوّل قراءة، فكان ١٨٧ موضعاً يبقى بلغةٍ قديمة وسط واجهةٍ بالجديدة حتى يُغلق التطبيق ويُفتح. صارت getter (نصٌّ) أو [TlMemo]
/// (قائمة/خريطة — تُبنى مرّةً لكلّ لغة، والكائن نفسه ما دامت اللغة نفسها).

/// ما في قيمة أحد هذه الثوابت من نصوصٍ معروضة.
String _fields(Iterable<dynamic> l) => l.map((e) => (e as dynamic).label as String).join('|');

final Map<String, Object Function()> _live = {
  // قوائم وخرائط (TlMemo) — القيمة نفسها لفحص الهويّة
  'empSort': () => empSort,
  'saleSort': () => saleSort,
  'itemSort': () => itemSort,
  'cardStockSort': () => cardStockSort,
  'cardSeriesSort': () => cardSeriesSort,
  'receiptSort': () => receiptSort,
  'ticketSort': () => ticketSort,
  'renewSort': () => renewSort,
  'elMgrSort': () => elMgrSort,
  'balancePeriodOrderFields': () => balancePeriodOrderFields,
  'nationalPeriods': () => nationalPeriods,
  'nationalTxTypes': () => nationalTxTypes,
  'kMlTypes': () => kMlTypes,
  'designerElementNames': () => designerElementNames,
  'designerKindChips': () => designerKindChips,
  'designerAlignLabels': () => designerAlignLabels,
  'kHelpSections': () => kHelpSections,
  'kSetupSteps': () => kSetupSteps,
  'kWaMessageKinds': () => kWaMessageKinds,
  'NetworkDeviceLabels.types': () => NetworkDeviceLabels.types,
  'ConnectionAlertTemplates.labels': () => ConnectionAlertTemplates.labels,
  'PayKinds.labels': () => PayKinds.labels,
  'DebtAge.buckets': () => DebtAge.buckets,
  'kSoundCategories': () => kSoundCategories,
  'kSoundFamilyTitles': () => kSoundFamilyTitles,
  'kTones': () => kTones,
  'gridVariables': () => gridVariables,
  'receiptVariables': () => receiptVariables,
  'receiptFieldDefs': () => receiptFieldDefs,
  'receiptPresets': () => receiptPresets,
  'receiptTemplates': () => receiptTemplates,
  'receiptSaleLabels': () => receiptSaleLabels,
  'vpnCaseWords': () => vpnCaseWords,
  'IqMaterialLocalizationAr.months': () => IqMaterialLocalizationAr.months,
};

String _shown(Object v) => switch (v) {
      final Map<HelpSection, HelpSectionInfo> m => m.values.map((e) => '${e.title}|${e.video}').join('|'),
      final Map<SetupStepId, SetupStepInfo> m => m.values.map((e) => '${e.title}|${e.why}|${e.action}').join('|'),
      final Map<String, ReceiptFieldDef> m => _fields(m.values),
      final Map<String, ReceiptPresetDef> m => _fields(m.values),
      final Map<String, ReceiptTemplateDef> m => _fields(m.values),
      final List<SoundCategory> l => l.map((e) => '${e.title}|${e.desc}|${e.phrase}').join('|'),
      final List<NotifTone> l => l.map((e) => '${e.name}|${e.hint}').join('|'),
      final List<(String, String)> l => l.map((e) => e.$2).join('|'),
      final List<String> l => l.join('|'),
      final List<Object> l => _fields(l),
      final Map<Object, String> m => m.values.join('|'),
      final Map<String, (String, String)> m => m.values.map((e) => '${e.$1}|${e.$2}').join('|'),
      _ => v.toString(),
    };

/// نصوصٌ مفردة (getter).
final Map<String, String Function()> _texts = {
  'kMyAlertsTitle': () => kMyAlertsTitle,
  'kEmployeeOpsLabel': () => kEmployeeOpsLabel,
  'kCommsTitle': () => kCommsTitle,
  'kHiddenWord': () => kHiddenWord,
  'kNoNameWord': () => kNoNameWord,
  'MergedMode.writeLockedText': () => MergedMode.writeLockedText,
  'PayKinds.unsupported': () => PayKinds.unsupported,
  'receiptDueDateLabel': () => receiptDueDateLabel,
  'receiptDefaultFooter': () => receiptDefaultFooter,
  'gridDiscountLabel': () => gridDiscountLabel,
  'ConnectionAlerts.lanUnplugged': () => ConnectionAlerts.lanUnplugged,
  'ActivationsView.noPackage': () => ActivationsView.noPackage,
  'NetworkDeviceLabels.typeLabel': () => NetworkDeviceLabels.typeLabel('switch'),
  'DebtAge.bucketOf': () => DebtAge.bucketOf(null, DateTime(2026)),
  'nationalTxType': () => nationalTxType(nationalTxTypes.keys.first),
};

final _arabicLetter = RegExp('[ء-ي]');

class _Page extends StatelessWidget {
  const _Page();
  @override
  Widget build(BuildContext context) =>
      Scaffold(body: Column(children: [for (final b in DebtAge.buckets) Text(b), Text(kHiddenWord)]));
}

void main() {
  setUp(() => AppLang.code = 'ar');
  tearDown(() => AppLang.code = 'ar');

  group('TlMemo', () {
    test('تُبنى مرّةً لكلّ لغة: الكائن نفسه ما دامت اللغة نفسها، والعودة تعيد الأوّل — ولا تُبنى قبل أوّل قراءة', () {
      var built = 0;
      final m = TlMemo(() {
        built++;
        return [tl('الكلّ')];
      });
      expect(built, 0);
      final ar = m.value;
      expect(identical(m.value, ar), isTrue);
      AppLang.code = 'en';
      final en = m.value;
      expect(en, isNot(ar));
      expect(identical(m.value, en), isTrue);
      expect(built, 2);
      AppLang.code = 'ar';
      expect(identical(m.value, ar), isTrue);
      expect(built, 2);
    });

    test('tlIs: النصّ بأيّ اللغتين كُتب، ومهما كانت لغة التطبيق الآن', () {
      const ar = 'بلا مدراء فرعيّين';
      AppLang.code = 'en';
      final en = tl(ar);
      expect(en, isNot(ar), reason: 'له ترجمة');
      for (final code in ['ar', 'en']) {
        AppLang.code = code;
        expect(tlIs(ar, ar), isTrue);
        expect(tlIs(en, ar), isTrue, reason: 'حُفظ بالإنجليزيّ ثمّ صار التطبيق $code');
        expect(tlIs('شيءٌ آخر', ar), isFalse);
        expect(tlIs(null, ar), isFalse);
      }
      expect(tlIs(null, 'نصٌّ بلا ترجمةٍ في الجدول'), isFalse, reason: 'لا يطابق الغائبُ غيابَ الترجمة');
    });
  });

  group('الثوابت تتبع اللغة والتطبيق مفتوح', () {
    for (final e in _live.entries) {
      test(e.key, () {
        final ar = e.value();
        final arText = _shown(ar);
        expect(_arabicLetter.hasMatch(arText), isTrue);
        expect(identical(e.value(), ar), isTrue, reason: 'الكائن نفسه ما دامت اللغة نفسها (لا يُبنى بكلّ قراءة)');
        AppLang.code = 'en';
        final en = e.value();
        expect(_shown(en), isNot(arText), reason: 'بقي على العربيّ بعد التبديل');
        expect(identical(e.value(), en), isTrue);
        AppLang.code = 'ar';
        expect(identical(e.value(), ar), isTrue, reason: 'العودة إلى العربيّ تعيد القيمة نفسها حرفاً');
      });
    }

    test('النصوص المفردة', () {
      for (final e in _texts.entries) {
        AppLang.code = 'ar';
        final ar = e.value();
        AppLang.code = 'en';
        final en = e.value();
        expect(en, isNot(ar), reason: e.key);
        expect(_arabicLetter.hasMatch(en), isFalse, reason: '${e.key}: «$en»');
        AppLang.code = 'ar';
        expect(e.value(), ar, reason: e.key);
      }
    });

    testWidgets('شاشةٌ مفتوحة: AppLang.sync يبدّل نصوص القائمة الثابتة في مكانها — بلا إغلاقها', (t) async {
      // كجذر التطبيق (main.dart): sync يُستدعى في البناء، والصفحة const لا تُبنى وحدها حين يُبنى الجذر
      late StateSetter root;
      var lang = 'ar';
      await t.pumpWidget(StatefulBuilder(builder: (_, set) {
        root = set;
        AppLang.sync(lang);
        return const MaterialApp(home: _Page());
      }));
      expect(find.text('بلا تاريخ'), findsOneWidget);
      final hidden = kHiddenWord;
      expect(find.text(hidden), findsOneWidget);
      root(() => lang = 'en');
      await t.pump();
      await t.pump();
      expect(find.text('بلا تاريخ'), findsNothing);
      expect(find.text(hidden), findsNothing);
      expect(find.text(DebtAge.buckets.last), findsOneWidget);
      root(() => lang = 'ar');
      await t.pump();
      await t.pump();
      expect(find.text('بلا تاريخ'), findsOneWidget);
      expect(find.text(hidden), findsOneWidget);
    });
  });

  test('ما اختير قبل التبديل يبقى معروفاً بعده: فلتر «بلا باقة» يصل الخادم برمزه بأيّ اللغتين', () {
    final arA = ActivationsView.noPackage, arE = ActivationsView.noPackageExtend;
    AppLang.code = 'en';
    final enA = ActivationsView.noPackage, enE = ActivationsView.noPackageExtend;
    for (final code in ['ar', 'en']) {
      AppLang.code = code;
      expect([arA, enA].map(ActivationsView.serverPackage), [':none:activate', ':none:activate'], reason: code);
      expect([arE, enE].map(ActivationsView.serverPackage), [':none:extend', ':none:extend'], reason: code);
      expect(ActivationsView.serverPackage('VIP 35'), 'VIP 35');
    }
  });

  testWidgets('«العملة» بتصميم الوصل قيمةٌ تُطبع: بالإنجليزيّ أيضاً تُحفظ كما هي، والافتراضيّ مختارٌ ويُرجَع إليه', (t) async {
    final c = ReceiptDesignController(
      fetch: () async => ReceiptDesignLoad.ok(ReceiptSettings.fromJson({
        'shop_name': 'مكتب', 'show_qr': 0, 'paper_size': 'pos', 'auto_print': 0,
        'design': {...receiptV1AllDefaults, 'layout': {'v': 3}},
      })),
      save: (_) async => throw StateError('لا حفظ هنا'),
    );
    await c.load();
    // الجهاز طويلٌ ليُبنى «العملة» مع القائمة كلّها
    t.view.physicalSize = const Size(1200, 6000);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    for (final code in ['ar', 'en']) {
      AppLang.code = code;
      await t.pumpWidget(MaterialApp(
        key: ValueKey(code),
        home: Scaffold(body: ListenableBuilder(listenable: c, builder: (_, __) => PaperTab(controller: c, qrAvailable: true))),
      ));
      Finder chip(String s) => find.widgetWithText(DesignerChip, s);
      bool on(String s) => t.widget<DesignerChip>(chip(s)).selected;
      expect([on('د.ع'), on('دينار'), on('IQD')], [true, false, false], reason: '$code: شريحةٌ واحدة لكلّ عملة، والافتراضيّ مختار');
      await t.tap(chip('دينار'));
      await t.pump();
      expect(c.layout?['currency'], 'دينار', reason: code);
      expect([on('د.ع'), on('دينار')], [false, true], reason: code);
      await t.tap(chip('د.ع'));
      await t.pump();
      expect(c.layout?['currency'], isNull, reason: '$code: الافتراضيّ لا يُحفظ');
      expect(on('د.ع'), isTrue, reason: code);
    }
  });

  group('حارس: لا ثابت جديد يُجمّد نصّاً مترجَماً', () {
    /// بياناتٌ لا نصوص واجهة — تُركت كما هي عمداً.
    const allowed = {
      'lib/core/platform/store_policy.dart:_shadda', // أحرف تشكيلٍ في تعبيرٍ نمطيّ
      'lib/screens/national/national_wallet_topup_sheet.dart:_arDigits', // أرقامٌ تُحوَّل إلى لاتينيّة
      'lib/screens/national/national_wallet_topup_sheet.dart:_faDigits',
      'lib/services/debts_import/debts_match.dart:_weak', // كلماتٌ لا تكفي لمطابقة اسمين
    };

    test('lib كلّه', () {
      final hits = <String>{};
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart') || f.path.endsWith('tl_en.dart')) continue;
        final s = f.readAsStringSync();
        if (!s.contains('tl(')) continue;
        for (final n in frozenTl(s)) {
          hits.add('${f.path}:$n');
        }
      }
      expect(hits.difference(allowed), isEmpty,
          reason: 'هذه تُحسب مرّةً واحدة فتبقى على لغةٍ قديمة بعد تبديلها: اكتب `static String get x => tl(…)` أو `TlMemo(() => …)` '
              '(lib/core/i18n/tl.dart)');
      expect(allowed.difference(hits), isEmpty, reason: 'استثناءٌ لم يعد موجوداً — احذفه من القائمة');
    });

    test('ما يعرفه الحارس وما يتركه', () {
      expect(frozenTl("class A {\n  static final a = tl('x');\n}"), ['a']);
      expect(frozenTl("final b = <String>[tl('x')];"), ['b']);
      expect(frozenTl("final Map<String, (int, String)> c = {\n  'k': (1, tl('x')),\n};"), ['c']);
      expect(frozenTl("class A {\n  static final String d = '<p>\${tl('x')}</p>';\n}"), ['d'], reason: 'داخل نصٍّ مُدرَج');
      expect(frozenTl("class A {\n  static late final e = [1, tl('x')];\n}"), ['e']);
      // داخل دالّةٍ تُنفَّذ وقت الاستدعاء، أو getter، أو متغيّرٌ محلّيّ/حقل كائن، أو نصٌّ/تعليقٌ يذكرها
      expect(frozenTl("class A {\n  static final f = TlMemo(() => [tl('x')]);\n  static String get g => tl('x');\n}"), isEmpty);
      expect(frozenTl("final h = <void Function()>[() { print(tl('x')); }];"), isEmpty);
      expect(frozenTl("final h2 = TlMemo(() => <String, (int, String)>{'a': (1, tl('x')), 'b': (2, tl('y'))});"), isEmpty, reason: 'فاصلة النوع');
      expect(frozenTl("final h3 = TlMemo(() => const <int>[1]);\nfinal h4 = [1 < 2, tl('x')];"), ['h4'], reason: '«<» مقارنةً لا نوعاً');
      expect(frozenTl("final i = [(v) => tl('x', [v]), 3];\nfinal j = [() => 1, tl('y')];"), ['j'], reason: 'بعد نهاية الدالّة يُحسب فوراً');
      expect(frozenTl("void main() {\n  final k = tl('x');\n}\nclass A {\n  final l = tl('x');\n}"), isEmpty);
      expect(frozenTl("final m = 'tl(x)'; // tl('y')\nfinal n = 1; /* tl('z') */"), isEmpty);
      expect(frozenTl("final o = html('x');\nfinal p = _tl('x');"), isEmpty, reason: 'اسمٌ ينتهي بـtl');
    });
  });
}

final _decl = RegExp(r'^(?:(?:late +)?final\b|[ \t]+static +(?:late +)?final\b)', multiLine: true);
final _name = RegExp(r'([A-Za-z_$][\w$]*)\s*$');

/// أسماء ثوابت الملفّ (static final، أو final على مستوى الملفّ) التي تُنفَّذ `tl(` في قيمتها **فوراً** — لا داخل دالّة.
List<String> frozenTl(String s) {
  final out = <String>[];
  for (final m in _decl.allMatches(s)) {
    // حتى «=» على العمق صفر — النوع قد يحوي أقواساً (سجلّات، عموميّات)
    var i = m.end, depth = 0;
    while (i < s.length) {
      final c = s[i];
      if (c == '(' || c == '<' || c == '{' || c == '[') depth++;
      if (c == ')' || c == '>' || c == '}' || c == ']') depth--;
      if (c == ';') break;
      if (c == '=' && depth <= 0) break;
      i++;
    }
    if (i >= s.length || s[i] != '=') continue;
    final name = _name.firstMatch(s.substring(m.end, i))?.group(1);
    if (name != null && _Eager(s, i + 1).run()) out.add(name);
  }
  return out;
}

/// يمشي قيمةً واحدة حتى «;» ويقول: أفيها `tl(` خارج أيّ دالّة؟
class _Eager {
  _Eager(this.s, this.i);
  final String s;
  int i;
  bool hit = false;

  bool run() {
    _expr(end: ';', closure: false);
    return hit;
  }

  static final _ident = RegExp(r'[\w$]');
  static final _inType = RegExp(r'[\w$\s,<>?.(){}\[\]]');

  /// نهاية `<…>` المتوازنة إن كانت وسائط أنواع (ما بعدها `[` أو `{` أو `(`)، وإلّا null (مقارنة «أصغر من»).
  int? _typeArgsEnd(int a) {
    var d = 0;
    for (var j = a; j < s.length && _inType.hasMatch(s[j]); j++) {
      if (s[j] == '<') d++;
      if (s[j] == '>' && --d == 0) {
        var k = j + 1;
        while (k < s.length && s[k].trim().isEmpty) {
          k++;
        }
        return k < s.length && '[{('.contains(s[k]) ? j + 1 : null;
      }
    }
    return null;
  }

  /// حتى [end] على عمق هذا المستوى. [closure]: ما فيه يُنفَّذ لاحقاً.
  void _expr({required String end, required bool closure}) {
    var arrow = false; // بعد «=>» حتى الفاصلة أو نهاية المستوى: جسم دالّة
    while (i < s.length) {
      final c = s[i];
      if (c == end) {
        i++;
        return;
      }
      if (s.startsWith('//', i)) {
        while (i < s.length && s[i] != '\n') {
          i++;
        }
        continue;
      }
      if (s.startsWith('/*', i)) {
        i = s.indexOf('*/', i) + 2;
        continue;
      }
      if (c == "'" || c == '"') {
        _string(closure || arrow);
        continue;
      }
      if (s.startsWith('=>', i)) {
        arrow = true;
        i += 2;
        continue;
      }
      if (c == '<') {
        // وسائط أنواع «<String, (int, String)>[» — فاصلتها ليست نهاية جسم الدالّة
        final e = _typeArgsEnd(i);
        if (e != null) {
          i = e;
          continue;
        }
      }
      if (c == ',') {
        arrow = false;
        i++;
        continue;
      }
      if (c == '(' || c == '[' || c == '{') {
        // «) {» أو «) async {» = جسم دالّة
        final body = c == '{' && RegExp(r'\)\s*(?:async\*?|sync\*)?\s*$').hasMatch(s.substring(i > 24 ? i - 24 : 0, i));
        i++;
        _expr(end: c == '(' ? ')' : (c == '[' ? ']' : '}'), closure: closure || arrow || body);
        continue;
      }
      if (_ident.hasMatch(c)) {
        final a = i;
        while (i < s.length && _ident.hasMatch(s[i])) {
          i++;
        }
        if (s.substring(a, i) == 'tl' && i < s.length && s[i] == '(' && !closure && !arrow) hit = true;
        continue;
      }
      i++;
    }
  }

  void _string(bool closure) {
    final raw = i > 0 && s[i - 1] == 'r' && (i < 2 || !_ident.hasMatch(s[i - 2]));
    final q = s.startsWith(s[i] * 3, i) ? s[i] * 3 : s[i];
    i += q.length;
    while (i < s.length && !s.startsWith(q, i)) {
      if (!raw && s[i] == r'\') {
        i += 2;
      } else if (!raw && s.startsWith(r'${', i)) {
        i += 2;
        _expr(end: '}', closure: closure);
      } else {
        i++;
      }
    }
    i += q.length;
  }
}

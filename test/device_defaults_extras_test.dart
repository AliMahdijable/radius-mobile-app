import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/screens/devices/device_defaults_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:rad_mysvcs/theme/typography.dart';

import 'support/app_fonts.dart';

/// ⑦ (٢٩ أكتوبر — المالك: «نضيف ٣ اختيارات بقسم اعتمادات الأجهزة»): شاشة الاعتمادات أمام خادمٍ وهميّ — الإضافيّ
/// المحفوظ يظهر، الإضافة بحدّ اثنين لكلّ نوع، الحذف يعيد الترقيم، والحفظ يرسل القائمتين كما يفهمهما الخادم. القيم وهميّة.
/// قائمة الصفحة العموديّة (لا مُمرَّر حقول النصّ الأفقيّ).
final _pageScroll = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;

void main() {
  late _Server server;

  setUpAll(() async {
    await loadAppFonts();
    WidgetController.hitTestWarningShouldBeFatal = true;
  });

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    server = _Server();
    final adapter = ApiClient.dio.httpClientAdapter;
    ApiClient.dio.httpClientAdapter = server;
    addTearDown(() => ApiClient.dio.httpClientAdapter = adapter);
  });

  Future<List<Object?>> open(WidgetTester t) async {
    t.view.physicalSize = const Size(360, 1600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final popped = <Object?>[];
    await t.pumpWidget(EasyLocalization(
      supportedLocales: const [Locale('ar'), Locale('en')],
      path: 'assets/translations',
      startLocale: const Locale('ar'),
      fallbackLocale: const Locale('ar'),
      saveLocale: false,
      assetLoader: const _DiskLoader(),
      child: Builder(
        builder: (ctx) => MaterialApp(
          locale: ctx.locale,
          supportedLocales: ctx.supportedLocales,
          localizationsDelegates: ctx.localizationDelegates,
          home: Builder(
            builder: (c) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async {
                    final r = await Navigator.of(c).push<bool>(MaterialPageRoute(builder: (_) => const DeviceDefaultsScreen()));
                    popped.add(r);
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    return popped;
  }

  /// زرّ الحفظ آخر القائمة — قد يكون خارج ما بُني منها (خمسة أقسام منذ ميكروتك): تمريرٌ حتى يظهر.
  Future<void> toSave(WidgetTester t) async {
    await t.scrollUntilVisible(find.text('حفظ بيانات الدخول'), 300, scrollable: _pageScroll);
    await t.pumpAndSettle();
  }

  testWidgets('زرّ «حفظ بيانات الدخول» بخطّ التطبيق ومقاس أزراره — كان بخطّ الهاتف (٢٦ ديسمبر)', (t) async {
    await open(t);
    await toSave(t);
    final label = find.text('حفظ بيانات الدخول');
    final style = t.widget<RichText>(find.descendant(of: label, matching: find.byType(RichText))).text.style!;
    expect(find.ancestor(of: label, matching: find.bySubtype<ElevatedButton>()), findsOneWidget);
    expect((style.fontFamily, style.fontSize, style.fontWeight), (AppType.family, AppType.button().fontSize, AppType.button().fontWeight));
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('المحفوظ يظهر، والإضافة بحدّ اثنين، والحذف يعيد الترقيم، والحفظ يرسل القائمتين', (t) async {
    server.defaults = {
      'ontUsername': 'adm-ont',
      'ontPassword': 'adm-ont-p',
      'ontExtra': [
        {'username': 'x-1', 'password': 'x-1-p'},
      ],
    };
    final popped = await open(t);
    expect(find.text('اعتماد 2'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'x-1'), findsOneWidget);
    expect(find.text('إضافة اعتماد آخر'), findsNWidgets(5), reason: 'ONT فيه واحد من اثنين، وUBNT وTP-Link وراوتر Agile وMikroTik فارغة');

    await t.tap(find.text('إضافة اعتماد آخر').first);
    await t.pumpAndSettle();
    expect(find.text('اعتماد 3'), findsOneWidget);
    expect(find.text('إضافة اعتماد آخر'), findsNWidgets(4), reason: 'ثلاثةٌ لـONT ⇒ لا زرّ إضافة له (تبقى أزرار UBNT وTP-Link وراوتر Agile وMikroTik)');

    // الخانة الجديدة: آخر حقلَي يوزر/باسورد في قسم ONT (قبل قسم UBNT).
    final fields = find.byType(TextField);
    await t.enterText(fields.at(4), 'x-2');
    await t.enterText(fields.at(5), 'x-2-p');
    await t.tap(find.byTooltip('حذف هذا الاعتماد').first);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull, reason: 'حقلا المحذوف يُتخلّص منهما بعد الإطار لا وهما مرسومان');
    expect(find.text('اعتماد 3'), findsNothing);
    expect(find.text('اعتماد 2'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'x-2'), findsOneWidget, reason: 'الباقي صار «اعتماد 2»');
    expect(find.widgetWithText(TextField, 'x-1'), findsNothing);

    await toSave(t);
    await t.tap(find.text('حفظ بيانات الدخول'));
    await t.pumpAndSettle();
    expect(server.saved, hasLength(1));
    final body = server.saved.single;
    expect(body['ontUsername'], 'adm-ont');
    expect(body['ontExtra'], [
      {'username': 'x-2', 'password': 'x-2-p'},
    ]);
    expect(body['ubntExtra'], isEmpty);
    expect(body['tplinkExtra'], isEmpty, reason: 'قائمة TP-Link تُرسل دائماً ولو فارغة');
    expect(body['tplinkUsername'], isNull);
    expect(body['mikrotikExtra'], isEmpty, reason: 'قائمة MikroTik تُرسل دائماً ولو فارغة');
    expect(body['mikrotikUsername'], isNull);
    expect(popped, [true]);
    await t.pump(const Duration(seconds: 4)); // حفظ كاش الفحص المؤجَّل بعد مسحه (اعتماداتٌ جديدة)
  });

  testWidgets('خانةٌ إضافيّة بلا يوزر لا تُرسل', (t) async {
    await open(t);
    await t.tap(find.text('إضافة اعتماد آخر').at(1)); // قسم UBNT
    await t.pumpAndSettle();
    expect(find.text('اعتماد 2'), findsOneWidget);
    await toSave(t);
    await t.tap(find.text('حفظ بيانات الدخول'));
    await t.pumpAndSettle();
    expect(server.saved.single['ubntExtra'], isEmpty);
    expect(server.saved.single['ontExtra'], isEmpty);
    expect(server.saved.single['tplinkExtra'], isEmpty);
    await t.pump(const Duration(seconds: 4));
  });

  // ١٠ نوفمبر — المالك: «صنف جديد من النانوات tplink يحتاج نضيفه ضمن الاعتمادات».
  testWidgets('قسم TP-Link: المحفوظ يظهر، والجديد وإضافيّه يُرسلان، والباقي لا يُمسّ', (t) async {
    server.defaults = {
      'ubntUsername': 'adm-ub',
      'ubntPassword': 'adm-ub-p',
      'tplinkUsername': 'tp-old',
      'tplinkPassword': 'tp-old-p',
    };
    await open(t);
    final section = find.byKey(const ValueKey('creds-tplink'));
    expect(section, findsOneWidget);
    expect(find.descendant(of: section, matching: find.text('TP-Link — يوزر + كلمة مرور (CPE / راوتر قديم)')), findsOneWidget);
    expect(find.descendant(of: section, matching: find.widgetWithText(TextField, 'tp-old')), findsOneWidget);

    final fields = find.descendant(of: section, matching: find.byType(TextField));
    await t.ensureVisible(section);
    await t.enterText(fields.at(0), ' tp-new ');
    await t.enterText(fields.at(1), 'tp-new-p');
    await t.tap(find.descendant(of: section, matching: find.text('إضافة اعتماد آخر')));
    await t.pumpAndSettle();
    final withExtra = find.descendant(of: section, matching: find.byType(TextField));
    expect(withExtra, findsNWidgets(4));
    await t.enterText(withExtra.at(2), 'tp-x');
    await t.enterText(withExtra.at(3), 'tp-x-p');
    expect(t.takeException(), isNull);

    await toSave(t);
    await t.tap(find.text('حفظ بيانات الدخول'));
    await t.pumpAndSettle();
    final body = server.saved.single;
    expect([body['tplinkUsername'], body['tplinkPassword']], ['tp-new', 'tp-new-p']);
    expect(body['tplinkExtra'], [
      {'username': 'tp-x', 'password': 'tp-x-p'},
    ]);
    expect([body['ubntUsername'], body['ubntPassword']], ['adm-ub', 'adm-ub-p'], reason: 'قسم يوبيكويتي كما كان');
    await t.pump(const Duration(seconds: 4));
  });

  // ١١ نوفمبر — المالك: «الرواترات… النوع الي يدور فقط باسورد». راوتر Agile (Archer) يدخل بكلمة سرٍّ محلّيّة بلا يوزر.
  testWidgets('قسم راوتر Agile (كلمة مرور فقط): المحفوظ يظهر بلا خانة يوزر، والجديد وإضافيّه يُرسلان', (t) async {
    server.defaults = {'tprouterPassword': 'r-old'};
    await open(t);
    final section = find.byKey(const ValueKey('creds-tprouter'));
    expect(section, findsOneWidget);
    expect(find.descendant(of: section, matching: find.text('راوتر — كلمة مرور فقط (TP-Link Archer · Tenda)')), findsOneWidget);
    expect(find.descendant(of: section, matching: find.widgetWithText(TextField, 'r-old')), findsOneWidget);
    // باسورد فقط: حقلٌ نصّيٌّ واحد قبل الإضافة (لا خانة يوزر).
    expect(find.descendant(of: section, matching: find.byType(TextField)), findsOneWidget);

    await t.ensureVisible(section);
    await t.tap(find.descendant(of: section, matching: find.text('إضافة اعتماد آخر')));
    await t.pumpAndSettle();
    final fields = find.descendant(of: section, matching: find.byType(TextField));
    expect(fields, findsNWidgets(2), reason: 'كلمة مرور أوّل + إضافيّ، بلا يوزر');
    await t.enterText(fields.at(0), 'r-new');
    await t.enterText(fields.at(1), 'r-extra');

    await toSave(t);
    await t.tap(find.text('حفظ بيانات الدخول'));
    await t.pumpAndSettle();
    final body = server.saved.single;
    expect(body['tprouterPassword'], 'r-new');
    expect(body['tprouterExtra'], ['r-extra']);
    await t.pump(const Duration(seconds: 4));
  });

  // ١٦ نوفمبر — المالك: «اكو مشتركين عدهم نانوات نوع مايكروتك… لازم نضمنها ونضيفلها اعتمادات… وكذلك راوترات مايكروتك».
  testWidgets('قسم MikroTik: المحفوظ يظهر، والجديد وإضافيّه يُرسلان، والأقسام الأخرى لا تُمسّ', (t) async {
    server.defaults = {
      'tplinkUsername': 'tp-keep',
      'tplinkPassword': 'tp-keep-p',
      'mikrotikUsername': 'mt-old',
      'mikrotikPassword': 'mt-old-p',
    };
    await open(t);
    final section = find.byKey(const ValueKey('creds-mikrotik'));
    await t.scrollUntilVisible(section, 300, scrollable: _pageScroll);
    await t.pumpAndSettle();
    expect(find.descendant(of: section, matching: find.text('MikroTik — نانو وراوتر (يوزر + كلمة مرور)')), findsOneWidget);
    expect(find.descendant(of: section, matching: find.widgetWithText(TextField, 'mt-old')), findsOneWidget);
    final fields = find.descendant(of: section, matching: find.byType(TextField));
    await t.enterText(fields.at(0), ' admin ');
    await t.enterText(fields.at(1), 'p w');
    await t.tap(find.descendant(of: section, matching: find.text('إضافة اعتماد آخر')));
    await t.pumpAndSettle();
    final withExtra = find.descendant(of: section, matching: find.byType(TextField));
    expect(withExtra, findsNWidgets(4));
    await t.enterText(withExtra.at(2), 'noc');
    await t.enterText(withExtra.at(3), 'noc-p');
    expect(t.takeException(), isNull);

    await toSave(t);
    await t.tap(find.text('حفظ بيانات الدخول'));
    await t.pumpAndSettle();
    final body = server.saved.single;
    expect([body['mikrotikUsername'], body['mikrotikPassword']], ['admin', 'p w'], reason: 'اليوزر يُقصّ وكلمة المرور كما هي');
    expect(body['mikrotikExtra'], [
      {'username': 'noc', 'password': 'noc-p'},
    ]);
    expect([body['tplinkUsername'], body['tplinkPassword']], ['tp-keep', 'tp-keep-p'], reason: 'قسم TP-Link كما كان');
    await t.pump(const Duration(seconds: 4));
  });

  // ٢١ ديسمبر — المالك: «لاتنسى الجهاز يقره من الادخالات مال اجهزه نضيف قسم الروجي».
  testWidgets('قسم Ruijie: يظهر حين يعلنه الخادم — المحفوظ يظهر بلا يوزر، والجديد وإضافيّه يُرسلان مع الأقسام الأخرى', (t) async {
    server.groups = ['ont', 'ubnt', 'tplink', 'tprouter', 'mikrotik', 'ruijie'];
    server.defaults = {'ruijiePassword': 'rj-old', 'tprouterPassword': 'r-old'};
    await open(t);
    final section = find.byKey(const ValueKey('creds-ruijie'));
    await t.scrollUntilVisible(section, 300, scrollable: _pageScroll);
    await t.pumpAndSettle();
    expect(find.descendant(of: section, matching: find.text('Ruijie — راوتر (كلمة مرور فقط)')), findsOneWidget);
    expect(find.descendant(of: section, matching: find.widgetWithText(TextField, 'rj-old')), findsOneWidget);
    expect(find.descendant(of: section, matching: find.byType(TextField)), findsOneWidget, reason: 'كلمة مرور فقط');
    await t.ensureVisible(find.descendant(of: section, matching: find.text('إضافة اعتماد آخر')));
    await t.tap(find.descendant(of: section, matching: find.text('إضافة اعتماد آخر')));
    await t.pumpAndSettle();
    final fields = find.descendant(of: section, matching: find.byType(TextField));
    expect(fields, findsNWidgets(2));
    await t.enterText(fields.at(0), 'rj-new');
    await t.enterText(fields.at(1), 'rj-extra');
    await toSave(t);
    await t.tap(find.text('حفظ بيانات الدخول'));
    await t.pumpAndSettle();
    final body = server.saved.single;
    expect([body['ruijiePassword'], body['ruijieExtra']], ['rj-new', ['rj-extra']]);
    expect(body['tprouterPassword'], 'r-old', reason: 'قسم الراوتر كما هو');
    expect(body.containsKey('mikrotikExtra'), isTrue, reason: 'المجموعات كلّها تُرسل (هذه النسخة تملكها)');
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('قسم Ruijie: خادمٌ لا يعلنه ⇒ لا قسم ولا مفتاح يُرسل (حفظٌ لا يُخزَّن لا يُعرض)', (t) async {
    server.groups = null;
    server.defaults = {'tprouterPassword': 'r-old'};
    await open(t);
    expect(find.byKey(const ValueKey('creds-ruijie'), skipOffstage: false), findsNothing);
    await toSave(t);
    await t.tap(find.text('حفظ بيانات الدخول'));
    await t.pumpAndSettle();
    final body = server.saved.single;
    expect(body.containsKey('ruijiePassword') || body.containsKey('ruijieExtra'), isFalse);
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('قسم Ruijie: بلا بياناتٍ محفوظة بعد (defaults: null) والخادم يعلنه ⇒ القسم ظاهرٌ فارغاً', (t) async {
    server.groups = ['ont', 'ubnt', 'tplink', 'tprouter', 'mikrotik', 'ruijie'];
    server.defaults = null;
    await open(t);
    final section = find.byKey(const ValueKey('creds-ruijie'));
    await t.scrollUntilVisible(section, 300, scrollable: _pageScroll);
    await t.pumpAndSettle();
    expect(find.descendant(of: section, matching: find.byType(TextField)), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
  });
}

class _DiskLoader extends AssetLoader {
  const _DiskLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) => Future.value(
        jsonDecode(File('assets/translations/${locale.languageCode}.json').readAsStringSync()) as Map<String, dynamic>,
      );
}

/// خادمٌ وهميّ بعقد `/api/admin/device-defaults` (GET يعيد المحفوظ، PUT يحفظ الجسم).
class _Server implements HttpClientAdapter {
  Map<String, Object?>? defaults = {};

  /// ما يعلنه الخادم أنّه يحفظه (`groups` — ٢١ ديسمبر)؛ null ⇒ خادمٌ أقدم لا يعلنها.
  List<String>? groups;
  final saved = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final Object reply;
    if (options.path == '/api/admin/device-defaults' && options.method == 'PUT') {
      saved.add(Map<String, dynamic>.from(options.data as Map));
      reply = {'success': true};
    } else if (options.path == '/api/admin/device-defaults') {
      reply = {'success': true, 'defaults': defaults, if (groups != null) 'groups': groups};
    } else {
      reply = {'success': true};
    }
    return ResponseBody.fromString(jsonEncode(reply), 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

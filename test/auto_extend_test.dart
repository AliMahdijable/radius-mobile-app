import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/auto_activate_api.dart' show AaResult;
import 'package:rad_mysvcs/api/auto_extend_api.dart';
import 'package:rad_mysvcs/core/platform/app_platform.dart';
import 'package:rad_mysvcs/core/widgets/app_sheet.dart' show DeskSheetDialog;
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/auto_extend/auto_extend_screen.dart';
import 'package:rad_mysvcs/screens/auto_extend/auto_extend_section.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/extend_sheet.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_fonts.dart';

/// «التمديد التلقائي» (١٤ ديسمبر ٢٠٢٦ — server/autoExtend.js): العقد (ruleOut/القائمة)، والنصوص، والقسم بنافذة التمديد (المفتاح يحفظ فوراً،
/// والساعة و«حتى» تُحفظ ما دام يعمل، والإيقاف)، والشاشة (المفعّل لهم، الليلة، إيقاف/أعد التشغيل)، والنافذة الحقيقيّة أمام خادمٍ وهميّ
/// (القسم حين باقةٌ بالنقاط والميزة مفتوحة، ولا قسم لصفّ شركةٍ أخرى ولا بلا نقاط).
Map<String, dynamic> _list({bool enabled = true, List<Map<String, dynamic>> rules = const [], int tonight = 0}) => {
      'success': true,
      'enabled': enabled,
      'supported': true,
      'defaults': {'hour': 23, 'times': 3, 'timesChoices': [1, 3, 5], 'untilMaxDays': 30},
      'tonight': tonight,
      'rules': rules,
    };
Map<String, dynamic> _rule({String idx = '77', bool enabled = true, int done = 0, int? times = 3, String? until, String? stop, String? next}) => {
      'idx': idx, 'username': 'u$idx', 'name': 'محمد مرتضى', 'enabled': enabled, 'hour': 23, 'times': times, 'until': until, 'done': done, 'profileId': '61',
      'nextAt': next ?? (enabled ? DateTime.now().toUtc().add(const Duration(hours: 2)).toIso8601String() : null), 'stopReason': stop,
      'lastStatus': enabled ? null : 'stopped', 'lastMessage': null, 'lastRunAt': null,
    };

Widget _host(Widget w) => MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: SingleChildScrollView(child: w))));

void main() {
  setUpAll(() async {
    await loadAppFonts();
  });

  group('١) العقد والنصوص', () {
    test('القائمة: الافتراضات وقواعدها', () {
      final l = AxList.fromJson(_list(rules: [_rule(), _rule(idx: '78', enabled: false, stop: 'renewed', done: 1)], tonight: 2));
      expect((l.enabled, l.supported, l.defaultHour, l.defaultTimes, l.untilMaxDays, l.tonight, l.rules.length), (true, true, 23, 3, 30, 2, 2));
      expect(l.timesChoices, [1, 3, 5]);
      final r = l.rules.first;
      expect((r.idx, r.display, r.enabled, r.hour, r.times, r.done, r.profileId), ('77', 'محمد مرتضى', true, 23, 3, 0, '61'));
    });
    test('الساعة والعدد و«التالي»', () {
      expect([axHourLabel(23), axHourLabel(0), axHourLabel(9), axHourLabel(12)], ['11:00 مساءً', '12:00 صباحاً', '9:00 صباحاً', '12:00 مساءً']);
      expect([axTimesLabel(1), axTimesLabel(3), axTimesLabel(5)], ['مرّة', '3 مرّات', '5 مرّات']);
      final now = DateTime.utc(2026, 12, 14, 10);
      expect(axNextLabel(DateTime.utc(2026, 12, 14, 20), now: now), 'الليلة 11:00 مساءً');
      expect(axNextLabel(DateTime.utc(2026, 12, 15, 20), now: now), 'غداً 11:00 مساءً');
      expect(axNextLabel(DateTime.utc(2026, 12, 20, 20), now: now), '2026/12/20 11:00 مساءً');
    });
    test('سطر الحال بكلّ سبب توقّف', () {
      AxRule r(Map<String, dynamic> j) => AxRule.fromJson(j);
      expect(axHeadline(r(_rule(done: 1))).ok, isTrue);
      expect(axHeadline(r(_rule(done: 1))).text, startsWith('مُدّد 1 من 3 · التالي '));
      expect(axHeadline(r(_rule(enabled: false, stop: 'renewed'))).text, 'توقّف — جدّد اشتراكه');
      expect(axHeadline(r(_rule(enabled: false, stop: 'no_points'))).text, 'توقّف — نفدت النقاط');
      expect(axHeadline(r(_rule(enabled: false, stop: 'done', done: 3))).text, 'انتهت التمديدات (مُدّد 3 من 3)');
      expect(axHeadline(r(_rule(enabled: false, stop: 'unknown'))).text, 'توقّف — التمديد غير مؤكَّد، افحص المشترك');
      expect(axHeadline(r(_rule(enabled: false, stop: 'manual'))).text, 'أوقفته');
    });
  });

  group('٢) القسم بنافذة التمديد', () {
    Future<({List<Map<String, Object?>> saves, List<String> stops})> pump(WidgetTester t, {AxList? list, double width = 390, double scale = 1.0}) async {
      t.view.physicalSize = Size(width, 1400);
      t.view.devicePixelRatio = 1.0;
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final saves = <Map<String, Object?>>[];
      final stops = <String>[];
      await t.pumpWidget(_host(AutoExtendSection(
        idx: '77',
        points: 1,
        profileId: '61',
        load: (idx) async => AaResult(ok: true, data: list ?? AxList.fromJson(_list())),
        save: (idx, {required int hour, int? times, String? until, String? profileId}) async {
          saves.add({'idx': idx, 'hour': hour, 'times': times, 'until': until, 'profileId': profileId});
          return AaResult(ok: true, data: AxRule.fromJson(_rule(times: times, until: until)));
        },
        stop: (idx) async {
          stops.add(idx);
          return AaResult(ok: true, data: AxRule.fromJson(_rule(enabled: false, stop: 'manual')));
        },
      )));
      await t.pumpAndSettle();
      return (saves: saves, stops: stops);
    }

    testWidgets('متوقّف ⇒ التشغيل يحفظ بالساعة و«3 مرّات» والباقة، والسطر يقول ما يحدث', (t) async {
      final io = await pump(t);
      expect(find.byKey(const ValueKey('auto-extend')), findsOneWidget);
      expect(find.text('إذا انتهى اشتراكه ولم يجدّد يُمدَّد 24 ساعة الساعة 11:00 مساءً بنقطةٍ واحدة — حتى 3 مرّات. يتوقّف وحده إذا جدّد أو نفدت النقاط، ويصلك إشعار.'),
          findsOneWidget);
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      expect(io.saves.single, {'idx': '77', 'hour': 23, 'times': 3, 'until': null, 'profileId': '61'});
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
    });

    testWidgets('يعمل ⇒ «5 مرّات» تُحفظ فوراً، والإطفاء يوقفه', (t) async {
      final io = await pump(t, list: AxList.fromJson(_list(rules: [_rule()])));
      await t.tap(find.byKey(const ValueKey('ax-times-5')));
      await t.pumpAndSettle();
      expect(io.saves.single['times'], 5);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      expect(io.stops, ['77']);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
    });

    testWidgets('متوقّف ⇒ تغيير «حتى» لا يحفظ (الحفظ بالتشغيل وحده)', (t) async {
      final io = await pump(t);
      await t.tap(find.byKey(const ValueKey('ax-times-1')));
      await t.pumpAndSettle();
      expect(io.saves, isEmpty);
      expect(find.textContaining('— حتى مرّة.'), findsOneWidget);
    });

    // الساعة (١٤ ديسمبر — d9: حارس design_scales «كلّ شيت يحدّد barrierColor»): showAppSheet — ورقةٌ على الهاتف ونافذةٌ بالوسط على
    // الحاسبة، وخلفيّتها scrim لا أسود Material؛ وهو يعمل ⇒ الساعة المختارة تُحفظ فوراً.
    for (final desk in [false, true]) {
      testWidgets('الساعة ${desk ? 'بنافذةٍ على الحاسبة' : 'بورقةٍ على الهاتف'} بخلفيّة scrim ⇒ «12:00 صباحاً» تُحفظ فوراً', (t) async {
        AppPlatform.debugIsDesktop = desk;
        addTearDown(() => AppPlatform.debugIsDesktop = null);
        final io = await pump(t, list: AxList.fromJson(_list(rules: [_rule()])), width: desk ? 1200 : 390);
        await t.tap(find.byKey(const ValueKey('ax-hour')));
        await t.pumpAndSettle();
        expect(find.byType(DeskSheetDialog), desk ? findsOneWidget : findsNothing);
        expect(find.byType(BottomSheet), desk ? findsNothing : findsOneWidget);
        final barriers = [for (final b in t.widgetList<ModalBarrier>(find.byType(ModalBarrier))) b.color];
        expect(barriers, contains(AppColors.scrim));
        await t.tap(find.byKey(const ValueKey('ax-hour-0')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('ax-hour-0')), findsNothing);
        expect(io.saves.single['hour'], 0);
        expect(find.textContaining('الساعة 12:00 صباحاً بنقطةٍ واحدة'), findsOneWidget);
        await t.pump(const Duration(seconds: 5));
        await t.pumpAndSettle();
      });
    }

    testWidgets('الميزة غير مفتوحة لصفحتك ⇒ لا قسم', (t) async {
      await pump(t, list: AxList.fromJson(_list(enabled: false)));
      expect(find.byKey(const ValueKey('auto-extend')), findsNothing);
    });

    testWidgets('320 × 1.2: لا نصّ يُقصّ', (t) async {
      await pump(t, list: AxList.fromJson(_list(rules: [_rule(done: 1)])), width: 320, scale: 1.2);
      expect(t.takeException(), isNull);
      for (final e in find.descendant(of: find.byKey(const ValueKey('auto-extend')), matching: find.byType(RichText)).evaluate()) {
        final p = e.renderObject! as RenderParagraph;
        expect(p.didExceedMaxLines, isFalse, reason: p.text.toPlainText());
      }
    });
  });

  group('٣) الشاشة', () {
    testWidgets('المفعّل لهم وتمديدات الليلة وحال كلٍّ، والإيقاف ثمّ أعد التشغيل', (t) async {
      t.view.physicalSize = const Size(390, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      var rules = [_rule(done: 1), _rule(idx: '78', enabled: false, stop: 'no_points', done: 2)];
      final stops = <String>[];
      final restarts = <String>[];
      await t.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: AutoExtendScreen(
            load: () async => AaResult(ok: true, data: AxList.fromJson(_list(rules: rules, tonight: 3))),
            stop: (idx) async {
              stops.add(idx);
              rules = [_rule(enabled: false, stop: 'manual', done: 1), rules[1]];
              return AaResult(ok: true, data: AxRule.fromJson(rules[0]));
            },
            restart: (r) async {
              restarts.add(r.idx);
              return AaResult(ok: true, data: AxRule.fromJson(_rule(idx: r.idx)));
            },
          ),
        ),
      ));
      await t.pumpAndSettle();
      expect(find.text('مفعّل لهم'), findsOneWidget);
      expect(find.text('3'), findsOneWidget, reason: 'تمديدات الليلة');
      expect(find.text('توقّف — نفدت النقاط'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('ax-toggle-77')));
      await t.pumpAndSettle();
      expect(stops, ['77']);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('ax-toggle-78')));
      await t.pumpAndSettle();
      expect(restarts, ['78']);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
    });
  });

  group('٤) نافذة التمديد الحقيقيّة', () {
    late _Server server;
    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({'auth.admin_id': '1', 'auth.admin_username': 'agent1'});
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      server = _Server();
      ApiClient.dio.httpClientAdapter = server;
    });

    Future<void> open(WidgetTester t, Subscriber sub) async {
      t.view.physicalSize = const Size(390, 1400);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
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
            home: Scaffold(body: Builder(builder: (c) => Center(child: TextButton(onPressed: () => showExtendSheet(c, sub), child: const Text('open'))))),
          ),
        ),
      ));
      await t.pumpAndSettle();
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
    }

    Subscriber subOf({String? key}) => Subscriber.fromJson({'idx': '77', 'username': 'u77', 'firstname': 'محمد', 'profile_id': 4, 'profile_name': 'Plus'})
        .withCompany(key);

    testWidgets('باقةٌ بالنقاط والميزة مفتوحة ⇒ القسم بنقاطها', (t) async {
      await open(t, subOf());
      expect(find.byKey(const ValueKey('auto-extend')), findsOneWidget);
      expect(server.axGets, 1);
    });
    testWidgets('لا باقة بالنقاط ⇒ لا قسم ولا سؤال', (t) async {
      server.points = 0;
      await open(t, subOf());
      expect(find.byKey(const ValueKey('auto-extend')), findsNothing);
      expect(server.axGets, 0);
    });
    testWidgets('صفّ شركةٍ أخرى («كل الشركات») ⇒ لا قسم ولا سؤال', (t) async {
      await open(t, subOf(key: 'c0000000000a1'));
      expect(find.byKey(const ValueKey('auto-extend')), findsNothing);
      expect(server.axGets, 0);
    });
  });
}

class _DiskLoader extends AssetLoader {
  const _DiskLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) => Future.value(
        jsonDecode(File('assets/translations/${locale.languageCode}.json').readAsStringSync()) as Map<String, dynamic>,
      );
}

class _Server implements HttpClientAdapter {
  int points = 1;
  int axGets = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final (int, Map<String, dynamic>) reply = switch ((options.method, options.path)) {
      (_, '/api/v2/subscribers/77/extension-options') => (
          200,
          {
            'success': true,
            'data': {
              'current_profile_id': 4,
              'current_profile_name': 'Plus',
              'manager_balance': 100000,
              'reward_points_balance': 23,
              'packages': [
                {'id': 61, 'name': '1Day', 'price': 0, 'reward_points_required': points, 'duration': 'يوم'},
              ],
            },
          }
        ),
      ('GET', '/api/v2/auto-extend') => () {
          axGets++;
          return (200, _list());
        }(),
      _ => (404, {'success': false}),
    };
    return ResponseBody.fromString(jsonEncode(reply.$2), reply.$1, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/wa_send_settings_api.dart';
import 'package:rad_mysvcs/screens/whatsapp/wa_send_settings_sheet.dart';
import 'package:rad_mysvcs/screens/whatsapp/widgets/wa_send_settings_card.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'employee_ledger/ledger_fixture.dart' show LedgerDiskLoader;

/// «إعدادات الإرسال» (١٥ ديسمبر — server/waSendPrefs.js): النموذج، البطاقة (تظهر بحدّ اليوم، ولا تظهر والإرسال الذكي مطفأ أو الخادم
/// أقدم)، الورقة («مخصّص» ⇒ معاينةٌ بلا حفظ ⇒ حفظٌ بالحقول المختارة وحدها، «تلقائي» ⇒ {mode:auto}، السقف فوق الآمن ⇒ رسالة الخادم)،
/// الموظّف بلا «ربط الواتساب» مقفلة، الفرامل حمراء، وأضيق شاشة بخطٍّ مكبّر. الخادم الوهميّ بعقد الخادم نفسه.

const _empty = {'cap': null, 'gap': null, 'meal': null, 'start_hour': null, 'stop_hour': null};

class _Server implements HttpClientAdapter {
  bool smart = true;
  bool oldServer = false;
  bool braked = false;
  int safeCap = 60;
  int used = 12;
  Map<String, dynamic> prefs = {..._empty};
  final previews = <Map<String, dynamic>>[];
  final puts = <Map<String, dynamic>>[];

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  Map<String, dynamic> _norm(Map<String, dynamic> b) {
    if (b['mode'] == 'auto') return {..._empty};
    final g = b['gap'];
    return {'cap': b['cap'], 'gap': g == 'normal' ? null : g, 'meal': b['meal'], 'start_hour': b['start_hour'], 'stop_hour': b['stop_hour']};
  }

  Map<String, dynamic> view(Map<String, dynamic> p) {
    final meal = (p['meal'] as int?) ?? 15;
    final start = (p['start_hour'] as int?) ?? 9;
    final stop = (p['stop_hour'] as int?) ?? 21;
    var cap = safeCap;
    if (p['cap'] != null && (p['cap'] as int) < cap) cap = p['cap'] as int;
    final perDay = (stop - start).clamp(1, 12);
    if (meal * perDay < cap) cap = meal * perDay;
    final gap = (p['gap'] as String?) ?? 'normal';
    final reasons = <String>[];
    var level = 'green';
    if (braked) {
      level = 'red';
      reasons.add('نبّه واتساب رقمك، فأوقفنا الرسائل للأرقام الجديدة حتى 14:05 حمايةً له');
    }
    if (gap == 'fast') {
      if (level == 'green') level = 'yellow';
      reasons.add('الفاصل الأسرع (٢٠–٤٠ ثانية) أقرب إلى نمط البرامج، ويرفع خطر التقييد');
    }
    if (reasons.isEmpty) reasons.add('إعداداتك ضمن الحدود الآمنة');
    const seconds = {'calm': [60, 120], 'normal': [30, 60], 'fast': [20, 40]};
    final custom = p.values.any((v) => v != null);
    return {
      'smart': smart,
      'mode': custom ? 'custom' : 'auto',
      'prefs': {...p, 'gap': gap},
      'auto': {'cap': safeCap, 'meal': 15, 'start_hour': 9, 'stop_hour': 21, 'gap': 'normal'},
      'effective': {'cap': cap, 'meal': meal, 'meals_per_day': (cap / meal).ceil().clamp(1, perDay), 'start_hour': start, 'stop_hour': stop, 'gap': gap, 'gap_seconds': seconds[gap]},
      'today': {'safe_cap': safeCap, 'why': 'ladder', 'used': used, 'left': (cap - used).clamp(0, 999), 'brake_until': braked ? '2026-12-16T11:05:00.000Z' : null},
      'bounds': {
        'cap': [10, safeCap], 'meal': [5, 30], 'start_hour': [7, 12], 'stop_hour': [17, 23],
        'gaps': [for (final k in ['calm', 'normal', 'fast']) {'key': k, 'seconds': seconds[k]}],
      },
      'risk': {'level': level, 'reasons': reasons},
    };
  }

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (!o.path.startsWith('/api/whatsapp/send-settings/802')) return _json(404, {'success': false});
    if (oldServer) return _json(404, {'success': false, 'message': 'Not found'});
    if (o.method == 'GET') return _json(200, {'success': true, 'data': view(prefs)});
    final b = Map<String, dynamic>.from(o.data is String ? jsonDecode(o.data as String) as Map : (o.data as Map? ?? const {}));
    if (o.path.endsWith('/preview')) {
      previews.add(b);
      return _json(200, {'success': true, 'data': view(_norm(b))});
    }
    puts.add(b);
    final p = _norm(b);
    if (p['cap'] != null && (p['cap'] as int) > safeCap) {
      return _json(409, {
        'success': false, 'code': 'SEND_CAP_ABOVE_SAFE', 'safe_cap': safeCap,
        'message': 'سقفك الآمن اليوم $safeCap رقماً جديداً — اختر سقفاً أقلّ منه أو اتركه تلقائيّاً',
      });
    }
    prefs = p;
    return _json(200, {'success': true, 'data': view(prefs)});
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _Server server;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({'auth.token': 't', 'auth.admin_id': '802'});
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    server = _Server();
    ApiClient.dio.httpClientAdapter = server;
    PermissionsService.debugReset();
  });

  tearDown(PermissionsService.debugReset);

  Widget app(Widget child, {double scale = 1.0, Size? size}) => EasyLocalization(
        supportedLocales: const [Locale('ar'), Locale('en')],
        path: 'assets/translations',
        startLocale: const Locale('ar'),
        fallbackLocale: const Locale('ar'),
        saveLocale: false,
        assetLoader: const LedgerDiskLoader(),
        child: Builder(
          builder: (c) => MaterialApp(
            locale: c.locale,
            supportedLocales: c.supportedLocales,
            localizationsDelegates: c.localizationDelegates,
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Builder(
                builder: (ctx) => MediaQuery(
                  data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale), size: size),
                  child: Scaffold(body: SingleChildScrollView(child: child)),
                ),
              ),
            ),
          ),
        ),
      );

  Future<void> phone(WidgetTester t, {double width = 430, double height = 1800}) async {
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
  }

  Future<void> settle(WidgetTester t, {int ticks = 12}) async {
    for (var i = 0; i < ticks; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> openSheet(WidgetTester t) async {
    await t.pumpWidget(app(const WaSendSettingsCard()));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('wa-send-card-edit')));
    await settle(t);
  }

  test('النموذج: الحقول والحدود والمؤشّر، وتلقائيّ = {mode:auto}', () {
    final s = WaSendSettings.fromJson(server.view({'cap': 40, 'gap': 'calm', 'meal': 10, 'start_hour': 10, 'stop_hour': 18}))!;
    expect(s.smart, isTrue);
    expect(s.custom, isTrue);
    expect(s.prefs.cap, 40);
    expect(s.prefs.gap, 'calm');
    expect(s.effCap, 40);
    expect(s.effMeal, 10);
    expect(s.cap, (10, 60));
    expect(s.gapSeconds['calm'], (60, 120));
    expect(s.riskLevel, 'green');
    expect(s.braked, isFalse);
    expect(const WaSendPrefs().isAuto, isTrue);
    expect(const WaSendPrefs(gap: 'fast').toJson(), {'cap': null, 'gap': 'fast', 'meal': null, 'start_hour': null, 'stop_hour': null});
    expect(WaSendSettings.fromJson('x'), isNull);
  });

  testWidgets('البطاقة: حدّ اليوم وتلقائي؛ ولا تظهر والإرسال الذكي مطفأ أو الخادم أقدم', (t) async {
    await phone(t);
    await t.pumpWidget(app(const WaSendSettingsCard()));
    await settle(t);
    expect(find.byKey(const ValueKey('wa-send-card-mode-auto')), findsOneWidget);
    expect(find.text('حدّ اليوم للأرقام الجديدة 60 — أُرسل 12 والباقي 48'), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-send-card-dot-green')), findsOneWidget);
    for (final off in [() => server.smart = false, () => server.oldServer = true]) {
      server = _Server();
      ApiClient.dio.httpClientAdapter = server;
      off();
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(app(const WaSendSettingsCard()));
      await settle(t);
      expect(find.byKey(const ValueKey('wa-send-card')), findsNothing);
    }
  });

  testWidgets('الورقة: «مخصّص» ⇒ الأسرع ⇒ معاينةٌ صفراء بلا حفظ ⇒ «حفظ» يرسل الحقل المختار وحده ⇒ البطاقة «مخصّص»', (t) async {
    await phone(t);
    await openSheet(t);
    expect(find.byKey(const ValueKey('wa-send-auto-text')), findsOneWidget);
    await t.tap(find.text('مخصّص').last);
    await settle(t, ticks: 6);
    expect(find.byKey(const ValueKey('wa-send-cap')), findsOneWidget);
    expect(find.text('يتبع حدّك الآمن (60)'), findsOneWidget);
    await t.tap(find.textContaining('أسرع'));
    await settle(t, ticks: 8);
    expect(server.previews.last, {'cap': null, 'gap': 'fast', 'meal': null, 'start_hour': null, 'stop_hour': null});
    expect(server.puts, isEmpty, reason: 'المعاينة لا تحفظ');
    expect(find.byKey(const ValueKey('wa-send-risk-yellow')), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('wa-send-save')));
    await t.tap(find.byKey(const ValueKey('wa-send-save')));
    await settle(t);
    expect(server.puts.single, {'cap': null, 'gap': 'fast', 'meal': null, 'start_hour': null, 'stop_hour': null});
    expect(find.byType(WaSendSettingsSheet), findsNothing, reason: 'الورقة تُغلق بعد الحفظ');
    expect(find.byKey(const ValueKey('wa-send-card-mode-custom')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-send-card-dot-yellow')), findsOneWidget);
  });

  testWidgets('«تلقائي» يحفظ {mode:auto}، وما اختاره قبل يبقى حين لا يمسّه', (t) async {
    await phone(t);
    server.prefs = {..._empty, 'gap': 'calm', 'meal': 10};
    await openSheet(t);
    await t.tap(find.textContaining('أسرع'));
    await settle(t, ticks: 8);
    await t.ensureVisible(find.byKey(const ValueKey('wa-send-save')));
    await t.tap(find.byKey(const ValueKey('wa-send-save')));
    await settle(t);
    expect(server.puts.last, {'cap': null, 'gap': 'fast', 'meal': 10, 'start_hour': null, 'stop_hour': null}, reason: 'الدفعة ١٠ تبقى');
    await t.tap(find.byKey(const ValueKey('wa-send-card-edit')));
    await settle(t);
    await t.tap(find.text('تلقائي (موصى به)'));
    await settle(t, ticks: 6);
    await t.ensureVisible(find.byKey(const ValueKey('wa-send-save')));
    await t.tap(find.byKey(const ValueKey('wa-send-save')));
    await settle(t);
    expect(server.puts.last, {'mode': 'auto'});
    expect(find.byKey(const ValueKey('wa-send-card-mode-auto')), findsOneWidget);
  });

  testWidgets('السقف فوق الآمن (انخفض الآمن والورقة مفتوحة) ⇒ رسالة الخادم ولا حفظ', (t) async {
    await phone(t);
    server.prefs = {..._empty, 'cap': 50};
    await openSheet(t);
    server.safeCap = 40;
    await t.ensureVisible(find.byKey(const ValueKey('wa-send-save')));
    await t.tap(find.byKey(const ValueKey('wa-send-save')));
    await settle(t);
    expect(server.puts.single['cap'], 50);
    expect(find.text('سقفك الآمن اليوم 40 رقماً جديداً — اختر سقفاً أقلّ منه أو اتركه تلقائيّاً'), findsOneWidget);
    expect(find.byType(WaSendSettingsSheet), findsOneWidget, reason: 'الورقة تبقى');
    await settle(t, ticks: 80); // مؤقّت التنبيه السفليّ ينتهي
  });

  testWidgets('الموظّف بلا «ربط الواتساب»: البطاقة «عرض»، والورقة مقفلة لا تحفظ', (t) async {
    await phone(t);
    PermissionsService.debugSet(isEmployee: true, permissions: const {'whatsapp.send': true});
    await openSheet(t);
    expect(find.text('لا صلاحيّة للتعديل'), findsOneWidget);
    await t.tap(find.text('مخصّص').last);
    await settle(t, ticks: 6);
    expect(find.byKey(const ValueKey('wa-send-cap')), findsNothing, reason: 'لا يتغيّر الوضع');
    expect(server.puts, isEmpty);
    expect(server.previews, isEmpty);
  });

  testWidgets('الفرامل: البطاقة تذكرها والمؤشّر أحمر', (t) async {
    await phone(t);
    server.braked = true;
    await openSheet(t);
    expect(find.byKey(const ValueKey('wa-send-brake')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-send-risk-red')), findsOneWidget);
  });

  for (final w in [320.0, 360.0, 480.0]) {
    testWidgets('«مخصّص» بعرض ${w.toInt()} وخطٍّ مكبّر ×1.2: لا فيضان', (t) async {
      await phone(t, width: w, height: 2400);
      server.prefs = {..._empty, 'cap': 40, 'gap': 'fast', 'meal': 28, 'start_hour': 7, 'stop_hour': 23};
      final s = WaSendSettings.fromJson(server.view(server.prefs))!;
      await t.pumpWidget(app(WaSendSettingsSheet(initial: s), scale: 1.2, size: Size(w, 2400)));
      await settle(t);
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('wa-send-summary')), findsOneWidget);
      expect(find.byKey(const ValueKey('wa-send-risk-yellow')), findsOneWidget);
    });
  }
}

import 'dart:convert';
import 'dart:math' as math;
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
///
/// «تحكّمٌ كامل» (١٦ ديسمبر): الفاصل بالثواني للأرقام الجديدة وللقديمة، والدفعات «كلّ ساعة» أو «بالعدد» أو «بالأوقات» بأوقاتها
/// وحجمها من الخادم، والحفظ بالحقول التسعة؛ وخادم ١٥ ديسمبر ([_Server.full] false) ⇒ الورقة كما كانت والحفظ بالخمسة وحدها.

const _empty = {'cap': null, 'gap': null, 'meal': null, 'start_hour': null, 'stop_hour': null};
const _emptyFull = {..._empty, 'meals_per_day': null, 'meal_hours': null, 'gap_cold_s': null, 'gap_warm_s': null};

/// جسم الحفظ/المعاينة من خادمٍ يعرف «التحكّم الكامل»: الحقول التسعة (null = تلقائيّ).
Map<String, dynamic> _body([Map<String, dynamic> over = const {}]) => {..._emptyFull, 'gap': 'normal', ...over};

class _Server implements HttpClientAdapter {
  bool smart = true;
  bool oldServer = false;

  /// يعرف «التحكّم الكامل» (الخادم منذ ١٦ ديسمبر)؛ false = خادم ١٥ ديسمبر (الحقول الخمسة وحدها).
  bool full = true;
  bool braked = false;
  int safeCap = 60;
  int used = 12;
  Map<String, dynamic> prefs = {..._emptyFull};
  final previews = <Map<String, dynamic>>[];
  final puts = <Map<String, dynamic>>[];

  static const _gaps = {
    'calm': {
      'cold': [60, 120],
      'warm': [40, 80]
    },
    'normal': {
      'cold': [30, 60],
      'warm': [20, 40]
    },
    'fast': {
      'cold': [20, 40],
      'warm': [20, 40]
    },
  };

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  /// normalize(body, {base: المحفوظ}) كالخادم: الحقول الجديدة الغائبة من الجسم تبقى على المحفوظ، والأوقات تغلب العدد.
  Map<String, dynamic> _norm(Map<String, dynamic> b) {
    if (b['mode'] == 'auto') return {..._emptyFull};
    final g = b['gap'];
    final out = <String, dynamic>{
      'cap': b['cap'],
      'gap': g == 'normal' ? null : g,
      'meal': b['meal'],
      'start_hour': b['start_hour'],
      'stop_hour': b['stop_hour'],
      for (final k in ['meals_per_day', 'meal_hours', 'gap_cold_s', 'gap_warm_s']) k: full && b.containsKey(k) ? b[k] : prefs[k],
    };
    final hours = out['meal_hours'];
    out['meal_hours'] = hours is List && hours.isNotEmpty ? ([for (final h in hours) h as int]..sort()) : null;
    if (out['meal_hours'] != null) out['meals_per_day'] = null;
    return out;
  }

  static String _hhmm(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

  /// batchTimes كالخادم: أوقاته داخل ساعات الإرسال، أو العدد موزّعاً بالتساوي، أو null (دفعةٌ بالساعة).
  static List<int>? _times(Map<String, dynamic> p, int start, int stop) {
    final hours = [
      for (final h in (p['meal_hours'] as List? ?? const []))
        if ((h as int) >= start && h < stop) h
    ];
    if (hours.isNotEmpty) return [for (final h in hours) h * 60];
    final n = p['meals_per_day'] as int?;
    if (n == null) return null;
    final span = math.max(60, (stop - start) * 60);
    return [for (var i = 0; i < n; i++) start * 60 + (i * span) ~/ n];
  }

  Map<String, dynamic> view(Map<String, dynamic> p) {
    final meal = (p['meal'] as int?) ?? 15;
    final start = (p['start_hour'] as int?) ?? 9;
    final stop = (p['stop_hour'] as int?) ?? 21;
    var cap = safeCap;
    if (p['cap'] != null && (p['cap'] as int) < cap) cap = p['cap'] as int;
    final gap = (p['gap'] as String?) ?? 'normal';
    final coldS = full ? p['gap_cold_s'] as int? : null;
    final warmS = full ? p['gap_warm_s'] as int? : null;
    final cold = coldS != null ? [coldS, (coldS * 1.5).ceil()] : _gaps[gap]!['cold']!;
    final warm = warmS != null ? [warmS, (warmS * 1.5).ceil()] : _gaps[gap]!['warm']!;
    final times = full ? _times(p, start, stop) : null;
    final int effMeal, perDayEff;
    if (times != null) {
      cap = math.min(cap, times.length * 40);
      effMeal = cap > 0 ? math.min(40, (cap / times.length).ceil()) : 0;
      perDayEff = times.length;
    } else {
      final perDay = (stop - start).clamp(1, 12);
      if (meal * perDay < cap) cap = meal * perDay;
      effMeal = meal;
      perDayEff = math.min(perDay, (cap / meal).ceil());
    }
    // المؤشّر — نصوص الخادم حرفاً
    final reasons = <String>[];
    var level = 'green';
    void up(String l) {
      if (l == 'red' || (l == 'yellow' && level == 'green')) level = l;
    }

    if (braked) {
      up('red');
      reasons.add('نبّه واتساب رقمك، فأوقفنا الرسائل للأرقام الجديدة حتى 14:05 حمايةً له');
    }
    if (gap == 'fast' && coldS == null) {
      up('yellow');
      reasons.add('الفاصل الأسرع (٢٠–٤٠ ثانية) أقرب إلى نمط البرامج، ويرفع خطر التقييد');
    }
    if (coldS != null && coldS < 30) {
      up('yellow');
      reasons.add('فاصلٌ أقلّ من 30 ثانيةً للأرقام الجديدة أقرب إلى نمط البرامج، ويرفع خطر التقييد');
    }
    if (warmS != null && warmS < 10) {
      up('yellow');
      reasons.add('فاصلٌ أقلّ من 10 ثوانٍ حتى للأرقام القديمة سريعٌ على واتساب');
    }
    if (times != null && effMeal > 25) {
      up('yellow');
      reasons.add('دفعةٌ من $effMeal رقماً جديداً كبيرة — وزّعها على دفعاتٍ أكثر');
    }
    if (p['meal'] != null && (p['meal'] as int) > 25) {
      up('yellow');
      reasons.add('دفعةٌ أكبر من 25 رقماً جديداً بالساعة ترفع خطر التقييد');
    }
    if (p['stop_hour'] != null && (p['stop_hour'] as int) > 22) {
      up('yellow');
      reasons.add('الرسائل بعد العاشرة ليلاً تزعج المشتركين وتزيد البلاغات');
    }
    if (p['start_hour'] != null && (p['start_hour'] as int) < 8) {
      up('yellow');
      reasons.add('الرسائل قبل الثامنة صباحاً تزعج المشتركين وتزيد البلاغات');
    }
    if (reasons.isEmpty) reasons.add('إعداداتك ضمن الحدود الآمنة');
    const seconds = {
      'calm': [60, 120],
      'normal': [30, 60],
      'fast': [20, 40]
    };
    final keys = full ? _emptyFull.keys : _empty.keys;
    final custom = keys.any((k) => p[k] != null);
    return {
      'smart': smart,
      'mode': custom ? 'custom' : 'auto',
      'prefs': {for (final k in keys) k: p[k], 'gap': gap},
      'auto': {
        'cap': safeCap,
        'meal': 15,
        'start_hour': 9,
        'stop_hour': 21,
        'gap': 'normal',
        if (full) ...{
          'gap_cold_s': [30, 60],
          'gap_warm_s': [20, 40]
        },
      },
      'effective': {
        'cap': cap,
        'meal': effMeal,
        'meals_per_day': perDayEff,
        'start_hour': start,
        'stop_hour': stop,
        'gap': gap,
        'gap_seconds': cold,
        if (full) ...{
          'batch_mode': times != null ? 'batches' : 'hourly',
          'batch_size': effMeal,
          'batch_times': times?.map(_hhmm).toList(),
          'warm_seconds': warm,
        },
      },
      'today': {
        'safe_cap': safeCap,
        'why': 'ladder',
        'used': used,
        'left': (cap - used).clamp(0, 999),
        'brake_until': braked ? '2026-12-16T11:05:00.000Z' : null
      },
      'bounds': {
        'cap': [10, safeCap],
        'meal': [5, 30],
        'start_hour': [7, 12],
        'stop_hour': [17, 23],
        'gaps': [
          for (final k in ['calm', 'normal', 'fast']) {'key': k, 'seconds': seconds[k]}
        ],
        if (full) ...{
          'meals_per_day': [1, 12],
          'meal_hours': [7, 22],
          'batch_max': 40,
          'gap_cold_s': [20, 300],
          'gap_warm_s': [7, 300]
        },
      },
      'risk': {'level': level, 'reasons': reasons},
    };
  }

  /// parse() كالخادم: السقف فوق الآمن ⇒ 409، وأوقاتٌ خارج ساعات الإرسال ⇒ 400 — للمعاينة والحفظ معاً.
  ResponseBody? _refuse(Map<String, dynamic> p) {
    if (p['cap'] != null && (p['cap'] as int) > safeCap) {
      return _json(409, {
        'success': false,
        'code': 'SEND_CAP_ABOVE_SAFE',
        'safe_cap': safeCap,
        'message': 'سقفك الآمن اليوم $safeCap رقماً جديداً — اختر سقفاً أقلّ منه أو اتركه تلقائيّاً',
      });
    }
    final hours = p['meal_hours'] as List?;
    final start = (p['start_hour'] as int?) ?? 9;
    final stop = (p['stop_hour'] as int?) ?? 21;
    if (hours != null && hours.any((h) => (h as int) < start || h >= stop)) {
      return _json(400, {'success': false, 'code': 'BAD_VALUE', 'field': 'meal_hours', 'message': 'أوقات الدفعات داخل ساعات الإرسال'});
    }
    return null;
  }

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (!o.path.startsWith('/api/whatsapp/send-settings/802')) return _json(404, {'success': false});
    if (oldServer) return _json(404, {'success': false, 'message': 'Not found'});
    if (o.method == 'GET') return _json(200, {'success': true, 'data': view(prefs)});
    final b = Map<String, dynamic>.from(o.data is String ? jsonDecode(o.data as String) as Map : (o.data as Map? ?? const {}));
    final p = _norm(b);
    if (o.path.endsWith('/preview')) {
      previews.add(b);
      return _refuse(p) ?? _json(200, {'success': true, 'data': view(p)});
    }
    puts.add(b);
    final refused = _refuse(p);
    if (refused != null) return refused;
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

  Future<void> tapIt(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.tap(f);
    await settle(t, ticks: 8);
  }

  /// منزلقٌ بقيمةٍ بعينها (كما يسحبه الوكيل) ثمّ مهلة المعاينة.
  Future<void> slide(WidgetTester t, String key, int v) async {
    t.widget<Slider>(find.byKey(ValueKey(key))).onChanged!(v.toDouble());
    await settle(t, ticks: 8);
  }

  Future<void> pickHour(WidgetTester t, String key, int h) async {
    t.widget<DropdownButton<int>>(find.byKey(ValueKey(key))).onChanged!(h);
    await settle(t, ticks: 8);
  }

  Future<void> save(WidgetTester t) async {
    await t.ensureVisible(find.byKey(const ValueKey('wa-send-save')));
    await t.tap(find.byKey(const ValueKey('wa-send-save')));
    await settle(t);
  }

  test('النموذج: الحقول والحدود والمؤشّر، وتلقائيّ = {mode:auto}', () {
    server.full = false;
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
    expect(s.fullControl, isFalse, reason: 'خادم ١٥ ديسمبر');
    expect(const WaSendPrefs().isAuto, isTrue);
    expect(const WaSendPrefs(mealHours: []).isAuto, isTrue);
    expect(const WaSendPrefs(gapWarmS: 8).isAuto, isFalse);
    expect(const WaSendPrefs(mealsPerDay: 3).isAuto, isFalse);
    expect(const WaSendPrefs(gap: 'fast').toJson(), {'cap': null, 'gap': 'fast', 'meal': null, 'start_hour': null, 'stop_hour': null},
        reason: 'الافتراض = الخمسة وحدها (لا يُرسل لخادمٍ أقدم ما لا يعرفه)');
    expect(
        const WaSendPrefs(gap: 'fast', mealHours: [9, 13], gapColdS: 45).toJson(full: true),
        _body({
          'gap': 'fast',
          'meal_hours': [9, 13],
          'gap_cold_s': 45
        }));
    expect(const WaSendPrefs(mealHours: []).toJson(full: true)['meal_hours'], isNull);
    expect(WaSendSettings.fromJson('x'), isNull);
  });

  test('«تحكّمٌ كامل»: الحدود والدفعات وأوقاتها والثواني من الخادم', () {
    final s = WaSendSettings.fromJson(server.view({
      ..._emptyFull,
      'meal_hours': [9, 13, 17],
      'gap_cold_s': 45,
      'gap_warm_s': 12
    }))!;
    expect(s.fullControl, isTrue);
    expect(s.custom, isTrue);
    expect(s.prefs.mealHours, [9, 13, 17]);
    expect(s.prefs.mealsPerDay, isNull);
    expect(s.prefs.gapColdS, 45);
    expect(s.prefs.gapWarmS, 12);
    expect(s.mealsPerDayRange, (1, 12));
    expect(s.gapColdRange, (20, 300));
    expect(s.gapWarmRange, (7, 300));
    expect(s.batchMax, 40);
    expect(s.effBatchMode, 'batches');
    expect(s.effBatchSize, 20);
    expect(s.effBatchTimes, ['09:00', '13:00', '17:00']);
    expect(s.effCap, 60);
    expect(s.effMealsPerDay, 3);
    expect(s.effGapSeconds, (45, 68));
    expect(s.effWarmSeconds, (12, 18));
    final h = WaSendSettings.fromJson(server.view({..._emptyFull}))!;
    expect(h.effBatchMode, 'hourly');
    expect(h.effBatchTimes, isEmpty);
    expect(h.effWarmSeconds, (20, 40));
  });

  test('الأعداد بتمييزها (فصحى): الأرقام والدفعات والثواني والأوقات', () {
    expect([
      for (final n in [1, 2, 5, 10, 11, 40, 100, 102]) waSendNumbersLabel(n)
    ], [
      'رقمٌ جديدٌ واحد',
      'رقمان جديدان',
      '5 أرقامٍ جديدة',
      '10 أرقامٍ جديدة',
      '11 رقماً جديداً',
      '40 رقماً جديداً',
      '100 رقمٍ جديد',
      '102 رقمٍ جديد',
    ]);
    expect([
      for (final n in [1, 2, 4, 12]) waSendBatchesLabel(n)
    ], [
      'دفعةٌ واحدة',
      'دفعتان',
      '4 دفعات',
      '12 دفعة'
    ]);
    expect([
      for (final n in [1, 2, 4]) waSendBatchesLabel(n, after: true)
    ], [
      'دفعةٍ واحدة',
      'دفعتين',
      '4 دفعات'
    ]);
    expect([
      for (final n in [1, 2, 8, 25, 100, 300]) waSendSecondsLabel(n)
    ], [
      'ثانيةٌ واحدة',
      'ثانيتان',
      '8 ثوانٍ',
      '25 ثانيةً',
      '100 ثانية',
      '300 ثانية'
    ]);
    expect([
      for (final t in ['09:00', '12:00', '13:00', '11:24', '12:30', '20:40']) waSendClockLabel(t)
    ], [
      '9 صباحاً',
      '12 ظهراً',
      '1 مساءً',
      '11:24 صباحاً',
      '12:30 ظهراً',
      '8:40 مساءً'
    ]);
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

  testWidgets('خادم ١٥ ديسمبر: «مخصّص» ⇒ الأسرع ⇒ معاينةٌ صفراء بلا حفظ ⇒ «حفظ» يرسل الخمسة وحدها ⇒ البطاقة «مخصّص»', (t) async {
    await phone(t);
    server.full = false;
    server.prefs = {..._empty};
    await openSheet(t);
    expect(find.byKey(const ValueKey('wa-send-auto-text')), findsOneWidget);
    await t.tap(find.text('مخصّص').last);
    await settle(t, ticks: 6);
    expect(find.byKey(const ValueKey('wa-send-cap')), findsOneWidget);
    expect(find.text('يتبع حدّك الآمن (60)'), findsOneWidget);
    expect(find.text('لرسائل الأرقام الجديدة — من لم يراسلك قبل'), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-send-batches')), findsNothing, reason: 'لا دفعات ولا ثوانٍ بخادمٍ أقدم');
    expect(find.byKey(const ValueKey('wa-send-gap-cold')), findsNothing);
    expect(find.byKey(const ValueKey('wa-send-meal')), findsOneWidget);
    await t.tap(find.textContaining('أسرع'));
    await settle(t, ticks: 8);
    expect(server.previews.last, {'cap': null, 'gap': 'fast', 'meal': null, 'start_hour': null, 'stop_hour': null});
    expect(server.puts, isEmpty, reason: 'المعاينة لا تحفظ');
    expect(find.byKey(const ValueKey('wa-send-risk-yellow')), findsOneWidget);
    expect(find.text('باليوم: حتى 60 رقماً جديداً على 4 دفعات، من 9 صباحاً إلى 9 مساءً'), findsOneWidget);
    await save(t);
    expect(server.puts.single, {'cap': null, 'gap': 'fast', 'meal': null, 'start_hour': null, 'stop_hour': null});
    expect(find.byType(WaSendSettingsSheet), findsNothing, reason: 'الورقة تُغلق بعد الحفظ');
    expect(find.byKey(const ValueKey('wa-send-card-mode-custom')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-send-card-dot-yellow')), findsOneWidget);
  });

  testWidgets('خادم ١٥ ديسمبر: «تلقائي» يحفظ {mode:auto}، وما اختاره قبل يبقى حين لا يمسّه', (t) async {
    await phone(t);
    server.full = false;
    server.prefs = {..._empty, 'gap': 'calm', 'meal': 10};
    await openSheet(t);
    await t.tap(find.textContaining('أسرع'));
    await settle(t, ticks: 8);
    expect(find.text('10 أرقامٍ جديدة'), findsOneWidget, reason: 'الدفعة بالساعة بتمييزها');
    await save(t);
    expect(server.puts.last, {'cap': null, 'gap': 'fast', 'meal': 10, 'start_hour': null, 'stop_hour': null}, reason: 'الدفعة ١٠ تبقى');
    await t.tap(find.byKey(const ValueKey('wa-send-card-edit')));
    await settle(t);
    await t.tap(find.text('تلقائي (موصى به)'));
    await settle(t, ticks: 6);
    await save(t);
    expect(server.puts.last, {'mode': 'auto'});
    expect(find.byKey(const ValueKey('wa-send-card-mode-auto')), findsOneWidget);
  });

  testWidgets('«مخصّص»: الفاصل بالثواني بدل هادئ/أسرع ⇒ أقلّ من ٣٠ و١٠ أصفر ⇒ الحفظ بالحقول التسعة', (t) async {
    await phone(t);
    await openSheet(t);
    await t.tap(find.text('مخصّص').last);
    await settle(t, ticks: 6);
    expect(find.text('السقف والدفعات للأرقام الجديدة، والفاصل لكلّ الرسائل'), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-send-gap')), findsNothing, reason: 'الثواني بدل الأزرار الثلاثة');
    expect(find.text('تلقائي (30 ثانيةً)'), findsOneWidget);
    expect(find.text('تلقائي (20 ثانيةً)'), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-send-meal')), findsOneWidget, reason: '«كلّ ساعة» افتراضاً');
    expect(find.text('باليوم: حتى 60 رقماً جديداً على 4 دفعات، من 9 صباحاً إلى 9 مساءً'), findsOneWidget);
    await slide(t, 'wa-send-gap-cold', 25);
    expect(find.text('25 ثانيةً'), findsOneWidget);
    expect(server.previews.last, _body({'gap_cold_s': 25}));
    expect(find.byKey(const ValueKey('wa-send-risk-yellow')), findsOneWidget);
    expect(find.text('• فاصلٌ أقلّ من 30 ثانيةً للأرقام الجديدة أقرب إلى نمط البرامج، ويرفع خطر التقييد'), findsOneWidget);
    await slide(t, 'wa-send-gap-warm', 8);
    expect(find.text('8 ثوانٍ'), findsOneWidget);
    expect(find.text('• فاصلٌ أقلّ من 10 ثوانٍ حتى للأرقام القديمة سريعٌ على واتساب'), findsOneWidget);
    expect(server.puts, isEmpty);
    await save(t);
    expect(server.puts.single, _body({'gap_cold_s': 25, 'gap_warm_s': 8}));
    expect(find.byKey(const ValueKey('wa-send-card-mode-custom')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-send-card-dot-yellow')), findsOneWidget);
  });

  testWidgets('«بالعدد»: أوقاتها وحجمها من الخادم، ودفعةٌ كبيرة صفراء ⇒ الحفظ بالعدد ⇒ تُفتح عليه', (t) async {
    await phone(t);
    await openSheet(t);
    await t.tap(find.text('مخصّص').last);
    await settle(t, ticks: 6);
    await tapIt(t, find.text('بالعدد'));
    expect(find.byKey(const ValueKey('wa-send-meal')), findsNothing, reason: 'الدفعة بالساعة لـ«كلّ ساعة» وحدها');
    expect(find.text('4 دفعات'), findsOneWidget, reason: 'يبدأ من عدد اليوم الفعليّ');
    expect(server.previews.last, _body({'meals_per_day': 4}));
    expect(find.byKey(const ValueKey('wa-send-batch-times')), findsOneWidget);
    expect(find.text('4 دفعات — 15 رقماً جديداً بكلّ دفعة'), findsOneWidget);
    expect(find.text('9 صباحاً · 12 ظهراً · 3 مساءً · 6 مساءً'), findsOneWidget);
    expect(find.text('باليوم: حتى 60 رقماً جديداً على 4 دفعات (15 رقماً جديداً بكلّ دفعة)، بين 9 صباحاً و9 مساءً'), findsOneWidget);
    await slide(t, 'wa-send-count', 1);
    expect(find.text('دفعةٌ واحدة'), findsOneWidget);
    expect(find.text('دفعةٌ واحدة — 40 رقماً جديداً بكلّ دفعة'), findsOneWidget, reason: 'الدفعة ≤ ٤٠ ⇒ السقف ٤٠');
    expect(find.text('باليوم: حتى 40 رقماً جديداً على دفعةٍ واحدة (40 رقماً جديداً بكلّ دفعة)، بين 9 صباحاً و9 مساءً'), findsOneWidget);
    expect(find.text('• دفعةٌ من 40 رقماً جديداً كبيرة — وزّعها على دفعاتٍ أكثر'), findsOneWidget);
    await slide(t, 'wa-send-count', 6);
    expect(find.text('6 دفعات — 10 أرقامٍ جديدة بكلّ دفعة'), findsOneWidget);
    expect(find.text('9 صباحاً · 11 صباحاً · 1 مساءً · 3 مساءً · 5 مساءً · 7 مساءً'), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-send-risk-green')), findsOneWidget);
    await save(t);
    expect(server.puts.single, _body({'meals_per_day': 6}));
    expect(server.prefs['meals_per_day'], 6);
    // تُفتح على اختياره: العدد والأوقات، ويبقى حين يغيّر السقف وحده
    await t.tap(find.byKey(const ValueKey('wa-send-card-edit')));
    await settle(t);
    expect(find.text('6 دفعات'), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-send-batch-times')), findsOneWidget);
    await slide(t, 'wa-send-cap', 30);
    expect(find.text('6 دفعات — 5 أرقامٍ جديدة بكلّ دفعة'), findsOneWidget);
    await save(t);
    expect(server.puts.last, _body({'cap': 30, 'meals_per_day': 6}));
  });

  testWidgets('«بالأوقات»: ساعاتٌ داخل الإرسال، وقتٌ واحدٌ على الأقلّ، وتبقى داخلها إذا تغيّرت ⇒ الحفظ بالأوقات', (t) async {
    await phone(t);
    await openSheet(t);
    await t.tap(find.text('مخصّص').last);
    await settle(t, ticks: 6);
    await tapIt(t, find.text('بالأوقات'));
    for (var h = 9; h <= 20; h++) {
      expect(find.byKey(ValueKey('wa-send-hour-$h')), findsOneWidget, reason: 'من 9 حتى قبل 9 مساءً');
    }
    expect(find.byKey(const ValueKey('wa-send-hour-8')), findsNothing);
    expect(find.byKey(const ValueKey('wa-send-hour-21')), findsNothing);
    expect(
        server.previews.last,
        _body({
          'meal_hours': [9, 12, 15, 18]
        }),
        reason: 'تبدأ بكلّ ثلاث ساعات');
    expect(find.text('9 صباحاً · 12 ظهراً · 3 مساءً · 6 مساءً'), findsOneWidget);
    await tapIt(t, find.byKey(const ValueKey('wa-send-hour-18')));
    await tapIt(t, find.byKey(const ValueKey('wa-send-hour-20')));
    expect(server.previews.last['meal_hours'], [9, 12, 15, 20]);
    expect(find.text('9 صباحاً · 12 ظهراً · 3 مساءً · 8 مساءً'), findsOneWidget);
    expect(find.text('4 دفعات — 15 رقماً جديداً بكلّ دفعة'), findsOneWidget);
    // تغيّرت البداية ⇒ ما خرج من الساعات يسقط
    await pickHour(t, 'wa-send-start', 12);
    expect(
        server.previews.last,
        _body({
          'start_hour': 12,
          'meal_hours': [12, 15, 20]
        }));
    expect(find.byKey(const ValueKey('wa-send-hour-9')), findsNothing);
    // وقتٌ واحدٌ على الأقلّ
    await tapIt(t, find.byKey(const ValueKey('wa-send-hour-12')));
    await tapIt(t, find.byKey(const ValueKey('wa-send-hour-15')));
    expect(server.previews.last['meal_hours'], [20]);
    final n = server.previews.length;
    await tapIt(t, find.byKey(const ValueKey('wa-send-hour-20')));
    expect(server.previews.length, n, reason: 'آخر وقتٍ لا يُلغى');
    // النهاية قبل الوقت الوحيد ⇒ كلّ ثلاث ساعاتٍ من الساعات الجديدة
    await pickHour(t, 'wa-send-stop', 17);
    expect(
        server.previews.last,
        _body({
          'start_hour': 12,
          'stop_hour': 17,
          'meal_hours': [12, 15]
        }));
    expect(find.text('دفعتان — 30 رقماً جديداً بكلّ دفعة'), findsOneWidget);
    expect(find.text('• دفعةٌ من 30 رقماً جديداً كبيرة — وزّعها على دفعاتٍ أكثر'), findsOneWidget);
    expect(find.text('باليوم: حتى 60 رقماً جديداً على دفعتين (30 رقماً جديداً بكلّ دفعة)، بين 12 ظهراً و5 مساءً'), findsOneWidget);
    await save(t);
    expect(
        server.puts.single,
        _body({
          'start_hour': 12,
          'stop_hour': 17,
          'meal_hours': [12, 15]
        }));
    await t.tap(find.byKey(const ValueKey('wa-send-card-edit')));
    await settle(t);
    expect(find.byKey(const ValueKey('wa-send-hours')), findsOneWidget, reason: 'تُفتح على أوقاته');
    expect(find.text('12 ظهراً · 3 مساءً'), findsOneWidget);
  });

  testWidgets('«تلقائي» بخادمٍ يعرف التحكّم الكامل يمسح الدفعات والثواني ({mode:auto})', (t) async {
    await phone(t);
    server.prefs = {..._emptyFull, 'meals_per_day': 3, 'gap_cold_s': 45};
    await openSheet(t);
    expect(find.text('45 ثانيةً'), findsOneWidget);
    expect(find.text('3 دفعات'), findsOneWidget);
    await t.tap(find.text('تلقائي (موصى به)'));
    await settle(t, ticks: 8);
    expect(server.previews.last, {'mode': 'auto'});
    await save(t);
    expect(server.puts.single, {'mode': 'auto'});
    expect(server.prefs, _emptyFull);
    expect(find.byKey(const ValueKey('wa-send-card-mode-auto')), findsOneWidget);
  });

  testWidgets('السقف فوق الآمن (انخفض الآمن والورقة مفتوحة) ⇒ رسالة الخادم ولا حفظ', (t) async {
    await phone(t);
    server.prefs = {..._emptyFull, 'cap': 50};
    await openSheet(t);
    server.safeCap = 40;
    await save(t);
    expect(server.puts.single['cap'], 50);
    expect(find.text('سقفك الآمن اليوم 40 رقماً جديداً — اختر سقفاً أقلّ منه أو اتركه تلقائيّاً'), findsOneWidget);
    expect(find.byType(WaSendSettingsSheet), findsOneWidget, reason: 'الورقة تبقى');
    await settle(t, ticks: 80); // مؤقّت التنبيه السفليّ ينتهي
  });

  testWidgets('الموظّف بلا «ربط الواتساب»: البطاقة «عرض»، والورقة مقفلة لا تحفظ', (t) async {
    await phone(t);
    PermissionsService.debugSet(isEmployee: true, permissions: const {'whatsapp.send': true});
    server.prefs = {
      ..._emptyFull,
      'meal_hours': [9, 15]
    };
    await openSheet(t);
    expect(find.text('لا صلاحيّة للتعديل'), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-send-hours')), findsOneWidget, reason: 'يرى أوقات مديره');
    await tapIt(t, find.byKey(const ValueKey('wa-send-hour-12')));
    await tapIt(t, find.text('كلّ ساعة'));
    expect(find.byKey(const ValueKey('wa-send-hours')), findsOneWidget, reason: 'لا يتغيّر شيء');
    await t.tap(find.text('تلقائي (موصى به)'));
    await settle(t, ticks: 6);
    expect(find.byKey(const ValueKey('wa-send-cap')), findsOneWidget, reason: 'لا يتغيّر الوضع');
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

  final layouts = <String, Map<String, dynamic>>{
    'كلّ ساعة': {..._emptyFull, 'cap': 40, 'gap': 'fast', 'meal': 28, 'start_hour': 7, 'stop_hour': 23},
    'بالعدد': {..._emptyFull, 'meals_per_day': 12, 'gap_cold_s': 25, 'gap_warm_s': 8, 'start_hour': 7, 'stop_hour': 23},
    'بالأوقات': {
      ..._emptyFull,
      'meal_hours': [7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18],
      'gap_cold_s': 300,
      'gap_warm_s': 300,
      'start_hour': 7,
      'stop_hour': 23,
    },
  };
  for (final w in [320.0, 360.0, 480.0]) {
    testWidgets('خادم ١٥ ديسمبر بعرض ${w.toInt()} وخطٍّ مكبّر ×1.2: لا فيضان', (t) async {
      await phone(t, width: w, height: 2400);
      server.full = false;
      server.prefs = {..._empty, 'cap': 40, 'gap': 'fast', 'meal': 28, 'start_hour': 7, 'stop_hour': 23};
      final s = WaSendSettings.fromJson(server.view(server.prefs))!;
      await t.pumpWidget(app(WaSendSettingsSheet(initial: s), scale: 1.2, size: Size(w, 2400)));
      await settle(t);
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('wa-send-summary')), findsOneWidget);
      expect(find.byKey(const ValueKey('wa-send-risk-yellow')), findsOneWidget);
    });
    for (final e in layouts.entries) {
      testWidgets('«${e.key}» بعرض ${w.toInt()} وخطٍّ مكبّر ×1.2: لا فيضان', (t) async {
        await phone(t, width: w, height: 3200);
        server.prefs = {...e.value};
        final s = WaSendSettings.fromJson(server.view(server.prefs))!;
        await t.pumpWidget(app(WaSendSettingsSheet(initial: s), scale: 1.2, size: Size(w, 3200)));
        await settle(t);
        expect(t.takeException(), isNull);
        expect(find.byKey(const ValueKey('wa-send-summary')), findsOneWidget);
        expect(find.byKey(const ValueKey('wa-send-risk-yellow')), findsOneWidget);
        expect(find.byKey(const ValueKey('wa-send-gap-cold')), findsOneWidget);
        if (e.key != 'كلّ ساعة') expect(find.byKey(const ValueKey('wa-send-batch-times')), findsOneWidget);
      });
    }
  }
}

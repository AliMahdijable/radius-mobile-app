import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/app_status_api.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';
import 'package:rad_mysvcs/services/known_slow_list.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «حالة تطبيق المشترك» على كرت المشترك (١١ ديسمبر — المالك بلقطة الشريط فوق القائمة: «هاي لو تحقنا بكارت المشترك مو افضل … تخليها
/// بشكل رمز بكل مشترك وتضيفها بالفلاتر» ثمّ «انطيني صور تجربه ع وكيل عنده كل الحالات قبل لا تصمم»). وكيلٌ تجريبيّ بـ١٢ مشتركاً: الحالات
/// الأربع للتطبيق (تعمل ٣ · متوقّفة ٢ · نسخة قديمة ٢ · بلا تطبيق ٥) فوق حالات الاتصال (متّصل، غير متّصل، منتهٍ، منتهٍ متّصل، معطّل، قريب
/// الانتهاء، مدين، اسمٌ طويل). اللقطات: القائمة (أعلاها وأسفلها)، فقاعة الرمز، ورقة «تصفية القائمة» بقسمها، والقائمة مصفّاةً بسطر العدد —
/// بعرض ٣٩٠ فاتحاً وداكناً و٣٢٠ بخطٍّ ١٫٢، والحاسبة ١٤٤٠ بقائمتها المنسدلة. المخرجات: VISUAL_OUT.
const _phones = [
  VisualDevice('390', Size(390, 844), 3),
  VisualDevice('390_dark', Size(390, 844), 3, dark: true),
  VisualDevice('320_x1.2', Size(320, 760), 3),
];
const _desks = [
  VisualDevice('desk', Size(1440, 900), 1),
  VisualDevice('desk_dark', Size(1440, 900), 1, dark: true),
];

String _day(int fromToday) {
  final t = DateTime.now().add(Duration(days: fromToday));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} 23:59:00';
}

/// (idx, الاسم، اليوزر، أيّام الاشتراك (سالب = منتهٍ)، مفعّل، متّصل، دين، حال التطبيق، أندرويد، آيفون، فتحه قبل N يوم)
const _people = <(int, String, String, int, bool, bool, int, String?, int, int, int)>[
  (901, 'علي حسن جبار', 'ali.hasan@demo', 24, true, true, 0, 'on', 1, 0, 0),
  (902, 'زينب كاظم', 'zainab.k@demo', 17, true, false, 0, 'off', 0, 1, 3),
  (903, 'مصطفى جاسم', 'mustafa.j@demo', -4, true, false, 0, 'old', 1, 0, 12),
  (904, 'حسين علي كريم', 'hussein.ak@demo', 28, true, true, 0, null, 0, 0, 0),
  (905, 'نور الهدى صباح', 'noor.s@demo', 2, true, false, 0, 'on', 1, 1, 1),
  (906, 'كرار عباس', 'karrar.a@demo', 11, false, false, 0, null, 0, 0, 0),
  (907, 'سجاد محمد', 'sajjad.m@demo', 9, true, false, 0, 'off', 1, 0, 6),
  (908, 'فاطمة عادل', 'fatima.adel@demo', 20, true, false, 25000, null, 0, 0, 0),
  (909, 'محمد رضا', 'mohammed.r@demo', -1, true, true, 0, 'old', 0, 1, 20),
  (910, 'عباس فاضل', 'abbas.f@demo', -9, true, false, 15000, null, 0, 0, 0),
  (911, 'عبد الرحمن عبد الكريم الموسوي', 'abdulrahman.almusawi@demo', 15, true, false, 0, 'on', 1, 0, 0),
  (912, 'رسل أحمد', 'rusul.a@demo', 30, true, false, 0, null, 0, 0, 0),
];

List<Map<String, Object?>> get _rows => [
      for (final p in _people)
        {
          'idx': p.$1,
          'username': p.$3,
          'firstname': p.$2.split(' ').first,
          'lastname': p.$2.split(' ').skip(1).join(' '),
          'parent_username': 'admin@demo',
          'profile_name': p.$1.isEven ? 'Economy' : 'Standard',
          'profile_id': p.$1.isEven ? 20 : 21,
          'remaining_days': p.$4,
          'expiration': _day(p.$4),
          'enabled': p.$5 ? 1 : 0,
          'notes': p.$7 > 0 ? '-${p.$7}' : '',
          'debt': p.$7,
          'hasDebt': p.$7 > 0,
          'package_price': 35000,
        },
    ];

Map<String, Object?> get _appStatus {
  final now = DateTime.now().millisecondsSinceEpoch;
  final subs = [
    for (final p in _people)
      if (p.$8 != null)
        {'idx': '${p.$1}', 's': p.$8, 'seen': now - p.$11 * 86400000, 'android': p.$9, 'iphone': p.$10},
  ];
  int n(String s) => subs.where((x) => x['s'] == s).length;
  return {
    'success': true,
    'enabled': true,
    'summary': {'on': n('on'), 'off': n('off'), 'old': n('old'), 'total': subs.length},
    'subscribers': subs,
  };
}

class _Sas implements HttpClientAdapter {
  _Sas(this.inner);
  final HttpClientAdapter inner;

  ResponseBody _json(Object body) => ResponseBody.fromString(jsonEncode(body), 200, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    final get = o.method.toUpperCase() == 'GET';
    if (get && o.uri.path == '/api/v2/subscribers' && !o.uri.queryParameters.containsKey('page')) {
      return _json({'success': true, 'data': _rows});
    }
    if (get && o.uri.path == '/api/v2/online-users') {
      return _json({
        'success': true,
        'data': [
          for (final p in _people)
            if (p.$6) {'username': p.$3, 'framedipaddress': '10.0.0.${p.$1 - 900}', 'acctsessiontime': 5400},
        ],
      });
    }
    if (get && o.uri.path == AppStatusStore.path) return _json(_appStatus);
    return inner.fetch(o, s, c);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _shot(WidgetTester t, String name, VisualDevice d) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: d.dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('${visualOutDir()}/appmark_${name}_${d.tag}.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
  final ex = t.takeException();
  expect(ex, isNull, reason: 'استثناء في $name ${d.tag}:\n$ex');
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
}

Future<void> _setUp() async {
  ApiClient.dio.httpClientAdapter = _Sas(await visualSetUp(s1bSasOwner));
  KnownSlowList.adminId = () async => 'supernet:12';
  KnownSlowList.now = DateTime.now;
  SubscribersApi.clearAllCaches();
  BigSubscribersApi.reset();
  await AppStatusStore.load(force: true);
}

void main() {
  setUpAll(visualSetUpAll);

  for (final d in _phones) {
    testWidgets('الهاتف ${d.tag}', (t) async {
      if (d.tag.contains('x1.2')) {
        t.platformDispatcher.textScaleFactorTestValue = 1.2;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      }
      await t.runAsync(_setUp);
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, d, home: (_) => SubscribersScreen(filterCmd: cmd));
      await _settle(t);
      // الشريط فوق القائمة شيل، والرمز على الكروت السبعة بالتطبيق وحدها
      expect(find.byKey(const ValueKey('app-status-filter')), findsNothing);
      expect(find.byKey(const ValueKey('sub-app-mark-on')), findsWidgets);
      await _shot(t, 'list_top', d);
      // أسفل القائمة: المنتهي والمعطّل والاسم الطويل
      await t.drag(find.byType(CustomScrollView).first, const Offset(0, -620));
      await _settle(t);
      await _shot(t, 'list_more', d);
      await t.drag(find.byType(CustomScrollView).first, const Offset(0, 620));
      await _settle(t);
      // فقاعة الرمز: «متوقّفة» (زينب — آيفون، فتحه قبل ٣ أيّام)
      final off = find.byKey(const ValueKey('sub-app-mark-off'));
      await t.scrollUntilVisible(find.text('زينب كاظم'), 250,
          scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first);
      await _settle(t);
      // الكرت لوسط الشاشة (لا تحت الشريط المثبَّت) ثمّ النقر
      await t.drag(find.byType(CustomScrollView).first, const Offset(0, 320));
      await _settle(t);
      await t.tap(off.first);
      await t.pump(const Duration(milliseconds: 50));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('الإشعارات متوقّفة'), findsOneWidget, reason: 'فقاعة الشارة بحالها وآخر فتحٍ وجهازه');
      await _shot(t, 'tip', d);
      await t.pump(const Duration(seconds: 5));
      await _settle(t);
      // ورقة «تصفية القائمة»: قسم «تطبيق MyServices» بأعداده — من أعلى القائمة (الرأس الكامل بزرّه)
      await t.drag(find.byType(CustomScrollView).first, const Offset(0, 3000));
      await _settle(t);
      await t.tap(find.byIcon(Icons.tune_rounded).first);
      await _settle(t);
      final appTitle = find.text('تطبيق MyServices');
      await t.ensureVisible(appTitle.last);
      await _settle(t);
      await _shot(t, 'sheet', d);
      await t.tap(find.byKey(const ValueKey('app-sheet-off')));
      await t.pump(const Duration(milliseconds: 300));
      await _shot(t, 'sheet_picked', d);
      await t.tap(find.text('تطبيق').last);
      await _settle(t);
      // القائمة مصفّاة: «2 نتيجة · تطبيق: متوقّفة ×» بسطر العدد نفسه
      expect(find.byKey(const ValueKey('result-filter-tag')), findsOneWidget);
      await _shot(t, 'filtered', d);
      await t.pumpWidget(const SizedBox());
      await _settle(t);
    });
  }

  for (final d in _desks) {
    testWidgets('الحاسبة ${d.tag}', (t) async {
      await t.runAsync(_setUp);
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, d, home: (_) => DesktopScope(child: SubscribersScreen(filterCmd: cmd)));
      await _settle(t);
      expect(find.byKey(const ValueKey('app-status-filter')), findsNothing);
      await _shot(t, 'desk_list', d);
      await t.tap(find.byKey(const ValueKey('desk-app-filter')));
      await _settle(t);
      await _shot(t, 'desk_menu', d);
      await t.tap(find.textContaining('متوقّفة (').last);
      await _settle(t);
      await _shot(t, 'desk_filtered', d);
      await t.pumpWidget(const SizedBox());
      await _settle(t);
    });
  }
}

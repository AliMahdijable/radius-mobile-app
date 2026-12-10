import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/app_status_api.dart';
import 'package:rad_mysvcs/api/device_config_api.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/api/subscriber_contacts_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// بطاقة الهويّة لا تقصّ رقماً ولا اسماً (المالك ١٠ ديسمبر: «صلحهن» — على ٣٢٠ بخطّ ١٫٢ كانت «الباقة · 45,...» و«تابع إلى admin...»):
/// تسمية البلاطة تصغر ولا تُقصّ؛ والمدير والتاريخ بسطرٍ واحد متى اتّسعا وإلّا سطران — المدير كاملاً ثمّ التاريخ. ٣٢٠–٤٨٠ × ١ و١٫٢.
Subscriber _sub({required String parent, String phone = '9647765670141', String first = 'اثير', String last = 'الركابي', String pkg = '3--Standard'}) =>
    Subscriber.fromJson({
      'idx': '7',
      'username': 'user7',
      'firstname': first,
      'lastname': last,
      'phone': phone,
      'profile_name': pkg,
      'profile_id': 7,
      'expiration': '2026-12-20 14:30:00',
      'online_status': 0,
      'enabled': 1,
      'notes': '-1250000',
      'parent_username': parent,
      'package_price': 45000,
    });

final _hero = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_SubscriberHero');
Finder _inHero(String s) => find.descendant(of: _hero, matching: find.text(s));

void main() {
  late SimServer server;
  setUpAll(simSetUpAll);
  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'myservices'});
    SubscribersApi.clearAllCaches();
    DeviceConfigApi.clearAllCaches();
    await DeviceProbeApi.clearAllCaches();
    AppStatusStore.debugReset();
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    server.reply('GET', SubscriberContactsApi.path, 200, {'success': true, 'enabled': true, 'contact': null});
    server.reply('GET', '/api/v2/portal/app-status', 200, {
      'success': true,
      'enabled': true,
      'fresh_days': 60,
      'summary': {'on': 1, 'off': 0, 'old': 0, 'total': 1, 'android': 1, 'iphone': 0},
      'subscribers': [
        {'co': 'supernet', 'idx': '7', 's': 'on', 'seen': DateTime.now().millisecondsSinceEpoch, 'android': 1, 'iphone': 0, 'label': 'user7'},
      ],
    });
  });
  tearDown(() {
    AppStatusStore.debugReset();
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  Future<void> open(WidgetTester t, SimVariant v, Subscriber sub, {double scale = 1.0}) async {
    await t.runAsync(() => AppStatusStore.load(force: true));
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSim(t, v, home: (_) => SubscriberDetailScreen(sub: sub), settle: false);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  }

  /// نصٌّ كاملٌ مرسوم: لا «…» ولا سطرٌ زائد، داخل [box]، وتصغيره لا ينزل عن [minScale].
  void whole(WidgetTester t, Finder f, Rect box, String what, {double minScale = 0.7}) {
    expect(f, findsOneWidget, reason: what);
    final para = t.renderObject<RenderParagraph>(find.descendant(of: f, matching: find.byType(RichText)));
    expect(para.didExceedMaxLines, isFalse, reason: '$what يُقصّ');
    final r = t.getRect(f);
    expect(r.left >= box.left - 0.5 && r.right <= box.right + 0.5, isTrue, reason: '$what $r خارج $box');
    final shrink = r.width / t.getSize(f).width;
    expect(shrink >= minScale, isTrue, reason: '$what صغر كثيراً: $shrink');
  }

  for (final parent in ['admin@popq', 'admin@najaf650-alkufa-2']) {
    for (final phone in ['9647765670141', '']) {
      for (final w in [320.0, 360.0, 390.0, 480.0]) {
        for (final scale in [1.0, 1.2]) {
          testWidgets('$parent${phone.isEmpty ? ' بلا هاتف' : ''} @ ${w.toInt()} × $scale: لا قصّ', (t) async {
            await open(t, SimVariant(w, dark: scale > 1), _sub(parent: parent, phone: phone), scale: scale);
            expect(t.takeException(), isNull);
            final hero = t.getRect(_hero);
            // بلاطة الباقة: الاسم وتسميته بالسعر كاملين داخل عمودها
            final label = _inHero('الباقة · 45,000');
            final tile = t.getRect(find.ancestor(of: label, matching: find.byType(Expanded)).first);
            whole(t, label, tile, 'تسمية الباقة');
            whole(t, _inHero('3--Standard'), tile, 'اسم الباقة', minScale: 0.5);
            // بلاطة الدين: الرقم كاملاً
            final debt = _inHero('1,250,000');
            whole(t, debt, t.getRect(find.ancestor(of: debt, matching: find.byType(Expanded)).first), 'الدين', minScale: 0.5);
            // التذييل: المدير كاملاً، والتاريخ كاملاً، ولا يتراكبان
            final p = _inHero('تابع إلى $parent');
            whole(t, p, hero, 'المدير', minScale: 1);
            final d = _inHero('2026/12/20 14:30');
            whole(t, d, hero, 'التاريخ', minScale: 1);
            expect(t.getRect(p).overlaps(t.getRect(d)), isFalse, reason: 'المدير والتاريخ متراكبان');
            if (phone.isEmpty) {
              final icon = t.getRect(find.byKey(const ValueKey('sub-app-status')));
              expect(icon.left >= hero.left - 0.5 && icon.right <= hero.right + 0.5, isTrue, reason: 'الرمز $icon خارج $hero');
              expect(icon.overlaps(t.getRect(p)) || icon.overlaps(t.getRect(d)), isFalse, reason: 'الرمز يتراكب');
            }
            await close(t);
          });
        }
      }
    }
  }

  testWidgets('اسمٌ قصير على ٣٩٠: المدير والتاريخ بسطرٍ واحد كما كان (المدير عند البداية والتاريخ عند الطرف)', (t) async {
    await open(t, const SimVariant(390, dark: false), _sub(parent: 'admin@popq'));
    final p = t.getRect(_inHero('تابع إلى admin@popq'));
    final d = t.getRect(_inHero('2026/12/20 14:30'));
    expect((p.center.dy - d.center.dy).abs() < 2, isTrue, reason: 'سطرٌ واحد: $p / $d');
    expect(p.left > d.right, isTrue, reason: 'المدير يميناً والتاريخ يساراً');
    await close(t);
  });

  testWidgets('اسمٌ طويل على ٣٢٠ × ١٫٢: سطران — المدير ثمّ التاريخ تحته', (t) async {
    await open(t, const SimVariant(320, dark: true), _sub(parent: 'admin@najaf650-alkufa-2'), scale: 1.2);
    final p = t.getRect(_inHero('تابع إلى admin@najaf650-alkufa-2'));
    final d = t.getRect(_inHero('2026/12/20 14:30'));
    expect(d.top >= p.bottom - 0.5, isTrue, reason: 'التاريخ تحت المدير: $p / $d');
    await close(t);
  });

  // ── مسح صفحة المشترك (١٠ ديسمبر): الاسم الرباعيّ واسم الباقة الطويل ──
  for (final w in [320.0, 360.0, 390.0, 480.0]) {
    for (final scale in [1.0, 1.2]) {
      testWidgets('اسمٌ رباعيّ وباقةٌ طويلة @ ${w.toInt()} × $scale: الاسم كاملاً، والباقة لا تصغر دون ٠٫٧', (t) async {
        const pkg = '10M-Unlimited-30D-Promo';
        await open(t, SimVariant(w, dark: scale > 1),
            _sub(parent: 'admin@popq', first: 'عبد الرحمن محمد', last: 'الموسوي الحسيني', pkg: pkg), scale: scale);
        expect(t.takeException(), isNull);
        final hero = t.getRect(_hero);
        whole(t, _inHero('عبد الرحمن محمد الموسوي الحسيني'), hero, 'الاسم', minScale: 1);
        whole(t, _inHero(pkg), hero, 'اسم الباقة', minScale: 0.7);
        whole(t, _inHero('الباقة · 45,000'), hero, 'تسمية الباقة');
        final two = find.byKey(const ValueKey('hero-stats-two-rows'));
        if (two.evaluate().isNotEmpty) {
          // الباقة فوق، والرصيد والمتبقّي بصفٍّ تحتها
          final p = t.getRect(_inHero(pkg));
          final debt = t.getRect(_inHero('1,250,000'));
          final days = t.getRect(_inHero('الدين'));
          expect(debt.top > p.bottom && days.top > p.bottom, isTrue, reason: 'الصفّ الثاني تحت الباقة');
        }
        await close(t);
      });
    }
  }

  testWidgets('باقةٌ قصيرة على ٣٩٠: الصفّ الثلاثيّ كما كان', (t) async {
    await open(t, const SimVariant(390, dark: false), _sub(parent: 'admin@popq'));
    expect(find.byKey(const ValueKey('hero-stats-two-rows')), findsNothing);
    final p = t.getRect(_inHero('3--Standard'));
    final d = t.getRect(_inHero('1,250,000'));
    expect((p.center.dy - d.center.dy).abs() < 2, isTrue, reason: 'بصفٍّ واحد: $p / $d');
    await close(t);
  });

  testWidgets('باقةٌ طويلة على ٣٢٠ × ١٫٢: صفّان — الباقة بعرضها كاملاً', (t) async {
    await open(t, const SimVariant(320, dark: true), _sub(parent: 'admin@popq', pkg: '10M-Unlimited-30D-Promo'), scale: 1.2);
    expect(find.byKey(const ValueKey('hero-stats-two-rows')), findsOneWidget);
    await close(t);
  });

  testWidgets('معرّف تلغرام طويل على ٣٢٠ × ١٫٢: تُترك كلمة «تلغرام» فيكبر المعرّف؛ وعلى ٣٩٠ بمعرّفٍ قصير تبقى', (t) async {
    server.reply('GET', SubscriberContactsApi.path, 200,
        {'success': true, 'enabled': true, 'contact': {'wa_phone2': '07801234567', 'tg_contact': '@abdulrahman_almousawi_net'}});
    await open(t, const SimVariant(320, dark: true), _sub(parent: 'admin@popq'), scale: 1.2);
    final hero = t.getRect(_hero);
    // معرّفٌ من ٢٦ حرفاً (أطول من المعتاد): كان ٠٫٤٩ من حجمه والتسمية بجانبه؛ بلاها ٠٫٦٥
    whole(t, _inHero('@abdulrahman_almousawi_net'), hero, 'معرّف تلغرام', minScale: 0.6);
    expect(_inHero('تلغرام'), findsNothing, reason: 'التسمية تُترك حين تضيق — أيقونته تكفي');
    whole(t, _inHero('07801234567'), hero, 'الرقم الثاني', minScale: 0.7);
    await close(t);

    server.reply('GET', SubscriberContactsApi.path, 200,
        {'success': true, 'enabled': true, 'contact': {'wa_phone2': '07801234567', 'tg_contact': '@ali_hasan'}});
    await open(t, const SimVariant(390, dark: false), _sub(parent: 'admin@popq'));
    expect(_inHero('تلغرام'), findsOneWidget);
    expect(_inHero('ثانٍ'), findsOneWidget);
    await close(t);
  });
}

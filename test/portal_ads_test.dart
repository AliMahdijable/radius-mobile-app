import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:rad_mysvcs/api/portal_ads_api.dart';
import 'package:rad_mysvcs/api/portal_services_api.dart' show ServiceImage;
import 'package:rad_mysvcs/core/widgets/permission_locked.dart';
import 'package:rad_mysvcs/screens/portal_settings/portal_settings_screen.dart';
import 'package:rad_mysvcs/screens/portal_settings/widgets/ad_image.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «الإعلانات» ببوّابة المشترك (٩ ديسمبر ٢٠٢٦ — المالك: «يكدر الوكيل يضيف اعلان … يظهر كبوب بالواجهه الصورة تنضغط وتنشر مده
/// الاعلان ثابت محدد بمده» ثمّ «اي دخل الاعلانات بالنسخه»)، أمام خادمٍ وهميّ بعقد server/portalAds.js (53222e95):
///
///   GET  /api/v2/portal/ads → {success, enabled, available, ads:[{id,name,image,w,h,action:{type,value},audience:{type,values},
///        frequency,starts_at,ends_at,status,state,stats:{viewers,tappers,requests}}], limits:{maxLive,durations,maxAheadDays}}
///   POST /api/v2/portal/ads {name, image, action_type, action_value, audience_type, audience_values, frequency, days, start} → 201
///   PUT  /api/v2/portal/ads/:id · POST …/:id/(pause|resume|extend|copy) · DELETE …/:id
const _ads = '/api/v2/portal/ads';
const _settings = '/api/v2/portal/settings';
const _logins = '/api/v2/portal/logins';
const _pkgs = '/api/v2/admin/portal-packages';
const _branding = '/api/v2/admin/branding';

final _now = DateTime.now();
int _ms(Duration d) => _now.add(d).millisecondsSinceEpoch;

Map<String, dynamic> _ad(int id, String name, {String state = 'live', Map<String, dynamic>? action, Map<String, dynamic>? audience,
        Map<String, dynamic>? stats, int startsIn = -1, int endsIn = 3}) =>
    {
      'id': id,
      'name': name,
      'image': '/api/portal/ad-img/$id-0123456789ab.jpg',
      'w': 1080,
      'h': 1350,
      'action': action ?? {'type': 'renew', 'value': '7'},
      'audience': audience ?? {'type': 'all', 'values': <String>[]},
      'frequency': 'daily',
      'starts_at': _ms(Duration(days: startsIn)),
      'ends_at': _ms(Duration(days: endsIn, hours: 2)),
      'status': state == 'paused' ? 'paused' : (state == 'stopped' ? 'stopped' : 'active'),
      'state': state,
      'stats': stats ?? {'viewers': 214, 'tappers': 38, 'requests': 5},
    };

Map<String, dynamic> _list(List<Map<String, dynamic>> ads, {bool enabled = true}) => {
      'success': true,
      'enabled': enabled,
      'available': true,
      'ads': ads,
      'limits': {'maxLive': 3, 'durations': [1, 3, 7, 14, 30], 'maxAheadDays': 60},
    };

PreparedAdImage _prepared() {
  final im = img.Image(width: 1080, height: 1500);
  img.fill(im, color: img.ColorRgb8(31, 75, 55));
  return prepareAdImage(Uint8List.fromList(img.encodePng(im)));
}

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2251'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    server.reply('GET', _settings, 200, {'success': true, 'enabled': true, 'agent_code': '402917'});
    server.reply('GET', _logins, 200, {'success': true, 'data': []});
    server.reply('GET', _pkgs, 200, {
      'success': true,
      'packages': [
        {'profile_id': 7, 'sas_name': 'FIBER 75', 'price': 35000, 'display_name': null, 'display_order': 1},
        {'profile_id': 9, 'sas_name': 'FIBER 50', 'price': 30000, 'display_name': 'فايبر ٥٠', 'display_order': 2},
      ],
    });
    server.reply('GET', _branding, 200, {
      'success': true,
      'branding': {'display_name': 'شبكة النور', 'whatsapp_number': '07801234567'},
    });
  });

  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  void mockPlatform(WidgetTester t) {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  }

  /// الشاشة ثمّ تبويب «الإعلانات» (الخامس) بعرض [w].
  Future<void> openAds(WidgetTester t, {double w = 390, PreparedAdImage? picked}) async {
    mockPlatform(t);
    await pumpSim(t, SimVariant(w, dark: false),
        home: (_) => PortalSettingsScreen(adImagePicker: () async => picked));
    t.view.physicalSize = Size(w, 2400);
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const ValueKey('tab-ads')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('tab-ads')));
    await t.pumpAndSettle();
  }

  group('العقد والضغط', () {
    test('PortalAd: الصورة النسبيّة تُكمَّل بعنوان الخادم، والنسبة والحال والجمهور والإحصاء', () {
      final a = PortalAd.fromJson(_ad(3, 'عرض الشتاء', audience: {'type': 'status', 'values': ['expiring']}))!;
      expect(a.image, startsWith('https://'));
      expect(a.image, endsWith('/api/portal/ad-img/3-0123456789ab.jpg'));
      expect(a.aspect, closeTo(0.8, 0.001));
      expect(a.state, AdState.live);
      expect(a.action, AdActionType.renew);
      expect(a.actionValue, '7');
      expect(a.audience, AdAudienceType.status);
      expect(a.audienceValues, ['expiring']);
      expect(a.stats.viewers, 214);
      expect(a.editable, isTrue);
      expect(PortalAd.fromJson({'id': 'x', 'name': 'A'}), isNull);
      expect(PortalAd.fromJson(_ad(4, 'B', state: 'ended'))!.editable, isFalse);
      expect(PortalAd.fromJson(_ad(5, 'C', state: 'weird'))!.state, AdState.ended, reason: 'حالٌ مجهول ⇒ لا تعديل');
    });

    test('AdDraft كما يقبله الخادم: بلا زرّ ⇒ قيمة null، والكلّ ⇒ قائمةٌ فارغة، والاسم بمسافةٍ واحدة', () {
      expect(
        const AdDraft(name: '  عرض   الشتاء ', action: AdActionType.none, actionValue: 'x', audience: AdAudienceType.all, audienceValues: ['7'])
            .toJson(),
        {'name': 'عرض الشتاء', 'action_type': 'none', 'action_value': null, 'audience_type': 'all', 'audience_values': <String>[], 'frequency': 'daily'},
      );
      expect(
        const AdDraft(name: 'A', action: AdActionType.whatsapp, actionValue: '9647801234567', audience: AdAudienceType.packages,
                audienceValues: ['7'], frequency: 'once')
            .toJson()['audience_values'],
        ['7'],
      );
    });

    test('الهاتف والرابط كالخادم: العراقيّ المحلّيّ ⇒ 964…، والأرقام العربيّة، والرابط بلا بروتوكولٍ ⇒ https', () {
      expect(normalizeAdPhone('07801234567'), '9647801234567');
      expect(normalizeAdPhone('٠٧٨٠١٢٣٤٥٦٧'), '9647801234567');
      expect(normalizeAdPhone('+964 780-123-4567'), '9647801234567');
      expect(normalizeAdPhone('12'), isNull);
      expect(normalizeAdLink('instagram.com/mynet'), 'https://instagram.com/mynet');
      expect(normalizeAdLink('javascript:alert(1)'), isNull);
      expect(normalizeAdLink('https://a .com'), isNull);
    });

    test('ضغط الصورة: الأطول من 4:5 يُقصّ من وسطه، أطول ضلعٍ 1350، JPEG تحت 300 ك.ب؛ والصغيرة مرفوضة', () {
      final r = _prepared();
      expect(r.cropped, isTrue);
      expect(r.width / r.height, closeTo(0.8, 0.01));
      expect(r.height, lessThanOrEqualTo(adImageMaxSide));
      expect(r.image.mime, 'image/jpeg');
      expect(r.bytes, lessThanOrEqualTo(adImageMaxBytes));
      final wide = img.Image(width: 1600, height: 500);
      final w = prepareAdImage(Uint8List.fromList(img.encodeJpg(wide)));
      expect(w.width / w.height, closeTo(1.91, 0.02));
      final square = prepareAdImage(Uint8List.fromList(img.encodeJpg(img.Image(width: 800, height: 800))));
      expect(square.cropped, isFalse);
      expect(() => prepareAdImage(Uint8List.fromList(img.encodeJpg(img.Image(width: 200, height: 200)))),
          throwsA(isA<AdImageError>().having((e) => e.reason, 'reason', 'small')));
      expect(() => prepareAdImage(Uint8List.fromList([1, 2, 3])), throwsA(isA<AdImageError>()));
    });
  });

  group('التبويب', () {
    testWidgets('المفتاح مطفأ ⇒ لا تبويب خامس (الأربعة كما كانت)', (t) async {
      server.reply('GET', _ads, 200, _list(const [], enabled: false));
      mockPlatform(t);
      await pumpSim(t, const SimVariant(390, dark: false), home: (_) => const PortalSettingsScreen());
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('tab-ads')), findsNothing);
      expect(find.text('خدماتنا'), findsWidgets);
      await simDrain(t);
    });

    testWidgets('القائمة: المجموعات بعددها، والإحصاء، والجمهور والزرّ، وزرّ الإضافة مقفلٌ عند الحدّ 3/3', (t) async {
      server.reply('GET', _ads, 200, _list([
        _ad(3, 'راوتر هدية', state: 'scheduled', startsIn: 2, endsIn: 9, action: {'type': 'whatsapp', 'value': '9647801234567'},
            audience: {'type': 'status', 'values': ['expiring', 'expired']}, stats: {'viewers': 0, 'tappers': 0, 'requests': 0}),
        _ad(2, 'فرعنا الثاني', action: {'type': 'none', 'value': null}, audience: {'type': 'packages', 'values': ['7', '9']},
            stats: {'viewers': 162, 'tappers': 21, 'requests': 0}),
        _ad(1, 'عرض الشتاء'),
        _ad(4, 'عرض العيد', state: 'ended', startsIn: -20, endsIn: -6, stats: {'viewers': 498, 'tappers': 77, 'requests': 12}),
      ]));
      await openAds(t);
      expect(find.text('شغّالة الآن (2)'), findsOneWidget);
      expect(find.text('مجدولة (1)'), findsOneWidget);
      expect(find.text('المنتهية (1)'), findsOneWidget);
      expect(find.text('214 شافوه · 38 ضغطوا · 5 طلب'), findsOneWidget);
      expect(find.text('مشتركو 2 باقة · بلا زرّ'), findsOneWidget);
      expect(find.text('قريب الانتهاء ومنتهي · زرّ: واتساب'), findsOneWidget);
      expect(find.text('3 من 3 شغّالة'), findsOneWidget);
      final add = t.widget<FilledButton>(find.byKey(const ValueKey('ad-new')));
      expect(add.onPressed, isNull, reason: 'الحدّ ٣ شغّالة (فعّالة + مجدولة)');
      expect(t.takeException(), isNull);
      await simDrain(t);
    });

    testWidgets('🚨 إعلانٌ جديد: الصورة المضغوطة والاسم و«اطلب الباقة» بباقةٍ و«قريب الانتهاء» ⇒ POST بجسمٍ كما يقبله الخادم', (t) async {
      var listed = <Map<String, dynamic>>[];
      server.on('GET', _ads, (_) => SimReply(200, _list(listed)));
      server.on('POST', _ads, (req) {
        final b = req.data as Map;
        listed = [_ad(9, b['name'] as String)];
        return SimReply(201, {'success': true, 'ad': listed.first});
      });
      await openAds(t, picked: _prepared());
      expect(find.text('ما نشرت إعلاناً بعد'), findsOneWidget);
      await t.tap(find.text('إعلان جديد'));
      await t.pumpAndSettle();
      // التحقّق قبل الإرسال: الصورة أوّلاً
      await t.tap(find.text('نشر الإعلان'));
      await t.pumpAndSettle();
      expect(find.text('اختر صورة الإعلان'), findsOneWidget);
      expect(server.calls('POST', _ads), isEmpty);
      await t.tap(find.byKey(const ValueKey('ad-pick')));
      await t.pumpAndSettle();
      expect(find.textContaining('انضغطت:'), findsOneWidget);
      expect(find.textContaining('قُصّت من وسطها'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('ad-name')), 'عرض الشتاء');
      await t.tap(find.byKey(const ValueKey('ad-action-renew')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('ad-package')));
      await t.pumpAndSettle();
      await t.tap(find.text('FIBER 75 — 35,000').last);
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const ValueKey('ad-aud-status')));
      await t.tap(find.byKey(const ValueKey('ad-aud-status')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const ValueKey('ad-check-expiring')));
      await t.tap(find.byKey(const ValueKey('ad-check-expiring')));
      await t.pumpAndSettle();
      await t.tap(find.text('نشر الإعلان'));
      await t.pumpAndSettle();
      final body = server.bodies('POST', _ads).single;
      expect(body['name'], 'عرض الشتاء');
      expect(body['action_type'], 'renew');
      expect(body['action_value'], '7');
      expect(body['audience_type'], 'status');
      expect(body['audience_values'], ['expiring']);
      expect(body['frequency'], 'daily');
      expect(body['days'], 7);
      expect(body['start'], 'now');
      expect(body['image'] as String, startsWith('data:image/jpeg;base64,'));
      expect(find.text('عرض الشتاء'), findsWidgets);
      expect(t.takeException(), isNull);
      await simDrain(t);
    });

    testWidgets('واتساب برقم «معلومات الشركة» افتراضاً ⇒ يُرسل دوليّاً', (t) async {
      server.reply('GET', _ads, 200, _list(const []));
      server.on('POST', _ads, (req) => SimReply(201, {'success': true, 'ad': _ad(9, 'A')}));
      await openAds(t, picked: _prepared());
      await t.tap(find.text('إعلان جديد'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('ad-pick')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('ad-name')), 'راوتر هدية');
      await t.tap(find.byKey(const ValueKey('ad-action-whatsapp')));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(find.byKey(const ValueKey('ad-phone'))).controller!.text, '07801234567', reason: 'من «معلومات الشركة»');
      await t.tap(find.text('نشر الإعلان'));
      await t.pumpAndSettle();
      final body = server.bodies('POST', _ads).single;
      expect(body['action_type'], 'whatsapp');
      expect(body['action_value'], '9647801234567');
      await simDrain(t);
    });

    testWidgets('القائم: «إيقاف» ⇒ POST pause، والتمديد بأسبوعٍ ⇒ POST extend {days:7}', (t) async {
      server.reply('GET', _ads, 200, _list([_ad(1, 'عرض الشتاء')]));
      server.on('POST', '$_ads/1/pause', (_) => SimReply(200, {'success': true, 'ad': _ad(1, 'عرض الشتاء', state: 'paused')}));
      server.on('POST', '$_ads/1/extend', (_) => SimReply(200, {'success': true, 'ad': _ad(1, 'عرض الشتاء', endsIn: 10)}));
      await openAds(t);
      await t.tap(find.byKey(const ValueKey('ad-row-1')));
      await t.pumpAndSettle();
      expect(find.text('مدّد الإعلان'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('ad-toggle')));
      await t.pumpAndSettle();
      expect(server.calls('POST', '$_ads/1/pause').length, 1);
      await t.tap(find.byKey(const ValueKey('ad-row-1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('ad-extend-7')));
      await t.pumpAndSettle();
      expect(server.bodies('POST', '$_ads/1/extend').single, {'days': 7});
      await simDrain(t);
    });

    for (final w in const [320.0, 480.0]) {
      testWidgets('بلا فيض @ $w: القائمة ونافذة الإعلان الجديد بأسمائها كاملة', (t) async {
        server.reply('GET', _ads, 200, _list([
          _ad(1, 'عرض الشتاء — باقة FIBER 75 لأوّل شهر', audience: {'type': 'status', 'values': ['active', 'expiring', 'expired']}),
        ]));
        await openAds(t, w: w, picked: _prepared());
        expect(t.takeException(), isNull);
        await t.tap(find.byKey(const ValueKey('ad-row-1')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await simDrain(t);
      });
    }
  });

  group('الموظّف', () {
    testWidgets('بلا settings.edit: تبويب الإعلانات بمكانه مقفلاً', (t) async {
      PermissionsService.debugSet(isEmployee: true);
      server.reply('GET', _ads, 200, _list([_ad(1, 'عرض الشتاء')]));
      await openAds(t);
      expect(find.byType(LockedNotice), findsWidgets);
      expect(find.text('عرض الشتاء'), findsNothing);
      await simDrain(t);
    });
  });

  test('ServiceImage تُرسل data URL', () {
    expect(ServiceImage(Uint8List.fromList([1, 2, 3]), 'image/jpeg').dataUrl, 'data:image/jpeg;base64,AQID');
  });
}

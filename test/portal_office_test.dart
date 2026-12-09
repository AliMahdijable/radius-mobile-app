import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:latlong2/latlong.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/portal_office_api.dart';
import 'package:rad_mysvcs/api/portal_services_api.dart' show ServiceImage;
import 'package:rad_mysvcs/screens/portal_settings/portal_settings_screen.dart';
import 'package:rad_mysvcs/screens/portal_settings/widgets/office_image.dart';
import 'package:rad_mysvcs/screens/portal_settings/widgets/office_section.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «موقع المكتب» ببوّابة المشترك (١٠ ديسمبر ٢٠٢٦ — المالك: «… يحدد نقطه ع كوكل ماب او يكتب احداثيات او شي ثاني … وخلي زر تحديد
/// موقعي يعني ان كان هو داخل شركه وضيف ع الاقل ٣ صور للمكتب … ع ان تنضغط لاقل حجم»)، أمام خادمٍ وهميّ بعقد server/portalOffice.js
/// (9b85b805):
///
///   GET    /api/v2/portal/office → {success, enabled, available, office:{lat,lng,address,map:{url,w,h},photos:[…]}, limits}
///   PUT    /api/v2/portal/office {lat,lng,address,map_image?} · DELETE /api/v2/portal/office
///   POST   /api/v2/portal/office/resolve {text} → {success, found, lat, lng, source} | {success, found:false, code, message}
///   POST   /api/v2/portal/office/photos {image, thumb} · DELETE …/photos/:id · PUT …/photos/order {ids}
const _office = '/api/v2/portal/office';
const _settings = '/api/v2/portal/settings';
const _logins = '/api/v2/portal/logins';
const _pkgs = '/api/v2/admin/portal-packages';
const _branding = '/api/v2/admin/branding';
const _ads = '/api/v2/portal/ads';

Map<String, dynamic> _photo(int id) => {
      'id': id,
      'url': '/api/portal/office-img/$id-0123456789ab.jpg',
      'thumb': '/api/portal/office-img/$id-ba9876543210.jpg',
      'w': 1080,
      'h': 810,
    };

Map<String, dynamic> _officeJson({double? lat = 33.3152, double? lng = 44.3661, String? address = 'قرب جامع الرحمن', int photos = 2}) => {
      'lat': lat,
      'lng': lng,
      'address': address,
      'map': lat == null ? null : {'url': '/api/portal/office-img/7-aaaaaaaaaaaa.jpg', 'w': 720, 'h': 320},
      'photos': [for (var i = 0; i < photos; i++) _photo(20 + i)],
      'links': null,
    };

Map<String, dynamic> _load({bool enabled = true, Map<String, dynamic>? office}) => {
      'success': true,
      'enabled': enabled,
      'available': true,
      'office': office ?? _officeJson(),
      'limits': {'photosMax': 6, 'addressMax': 200},
    };

PreparedOfficePhoto _prepared([int seed = 1]) {
  final im = img.Image(width: 1600, height: 1200);
  img.fill(im, color: img.ColorRgb8(30 + seed * 10, 90, 60));
  return prepareOfficePhoto(Uint8List.fromList(img.encodePng(im)));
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
    server.reply('GET', _pkgs, 200, {'success': true, 'packages': []});
    server.reply('GET', _branding, 200, {
      'success': true,
      'branding': {'display_name': 'شبكة النور', 'whatsapp_number': '07801234567'},
    });
    server.reply('GET', _ads, 200, {'success': true, 'enabled': false, 'available': true, 'ads': [], 'limits': {}});
  });

  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  void mockPlatform(WidgetTester t) {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  }

  /// الشاشة ثمّ تبويب «معلومات الشركة» حتى قسم «موقع المكتب».
  Future<void> openInfo(
    WidgetTester t, {
    double w = 390,
    OfficePhotoPicker? picker,
    OfficeMapRenderer? renderer,
    OfficeLocator? locator,
  }) async {
    mockPlatform(t);
    await pumpSim(t, SimVariant(w, dark: false),
        home: (_) => PortalSettingsScreen(
              officePhotoPicker: picker ?? (_) async => const [],
              officeMapRenderer: renderer ?? (_, __) async => ServiceImage(Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]), 'image/jpeg'),
              officeLocator: locator ?? () async => (point: null, accuracy: null, error: 'x'),
              officeLiveMap: false,
            ));
    t.view.physicalSize = Size(w, 3600);
    await t.pumpAndSettle();
    await t.tap(find.text('معلومات الشركة').first);
    await t.pumpAndSettle();
  }

  Future<void> scrollTo(WidgetTester t, Finder f) async {
    await t.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).last);
    await t.pumpAndSettle();
  }

  group('العقد والضغط والخريطة', () {
    test('Office: الصور النسبيّة تُكمَّل بعنوان الخادم، والتالف يُهمَل، والنقطة خارج المدى لا تُقبل', () {
      final o = Office.fromJson(_officeJson());
      expect(o.hasLocation, isTrue);
      expect(o.lat, 33.3152);
      expect(o.address, 'قرب جامع الرحمن');
      expect(o.mapUrl, '${ApiClient.baseUrl}/api/portal/office-img/7-aaaaaaaaaaaa.jpg');
      expect(o.photos.map((p) => p.id), [20, 21]);
      expect(o.photos.first.thumb, endsWith('/api/portal/office-img/20-ba9876543210.jpg'));
      final bad = Office.fromJson({
        'lat': 120, 'lng': 44, 'map': {'url': 'https://evil.example/x.jpg'},
        'photos': [{'id': 'x'}, {'id': 3, 'url': 'https://evil.example/a.jpg'}, _photo(4)],
      });
      expect(bad.hasLocation, isFalse);
      expect(bad.mapUrl, isNull);
      expect(bad.photos.map((p) => p.id), [4]);
      expect(Office.fromJson(null).hasLocation, isFalse);
      expect(OfficeLimits.fromJson({'photosMax': 6, 'addressMax': 200}).photosMax, 6);
      expect(OfficeLimits.fromJson('x').addressMax, 200);
    });

    test('ضغط صورة المكتب: أطول ضلعٍ ≤ 1280، JPEG ≤ 220 ك.ب، ومصغّرةٌ ≤ 320 بكسل و40 ك.ب؛ الصغيرة والتالفة مرفوضتان', () {
      final p = _prepared();
      expect(p.width, 1280);
      expect(p.height, 960);
      expect(p.image.mime, 'image/jpeg');
      expect(p.bytes, lessThanOrEqualTo(officePhotoMaxBytes));
      final th = img.decodeJpg(p.thumb.bytes)!;
      expect(th.width, lessThanOrEqualTo(officeThumbSide));
      expect(p.thumb.bytes.length, lessThanOrEqualTo(officeThumbMaxBytes));
      expect(() => prepareOfficePhoto(Uint8List.fromList(img.encodeJpg(img.Image(width: 120, height: 120)))),
          throwsA(isA<OfficePhotoError>().having((e) => e.reason, 'reason', 'small')));
      expect(() => prepareOfficePhoto(Uint8List.fromList([1, 2, 3])), throwsA(isA<OfficePhotoError>()));
    });

    test('صورة الخريطة: البلاط يغطّي 720×320 ومركزه النقطة، والتركيب JPEG ≤ 120 ك.ب بأبعاده', () {
      final tiles = officeMapTiles(33.3152, 44.3661);
      expect(tiles.length, inInclusiveRange(4, 8));
      for (final (x, y, dx, dy) in tiles) {
        expect(x, greaterThanOrEqualTo(0));
        expect(y, greaterThanOrEqualTo(0));
        expect(dx, inInclusiveRange(-255, officeMapWidth - 1));
        expect(dy, inInclusiveRange(-255, officeMapHeight - 1));
      }
      // البلاطة التي فيها النقطة تقع تحت مركز اللوحة
      final (cx, cy) = officeWorldPx(33.3152, 44.3661, officeMapZoom);
      final under = tiles.where((t) => t.$1 == (cx / 256).floor() && t.$2 == (cy / 256).floor()).single;
      expect(under.$3 + (cx % 256), closeTo(officeMapWidth / 2, 1));
      expect(under.$4 + (cy % 256), closeTo(officeMapHeight / 2, 1));
      final tile = img.Image(width: 256, height: 256);
      img.fill(tile, color: img.ColorRgb8(220, 225, 215));
      final png = Uint8List.fromList(img.encodePng(tile));
      final jpg = composeOfficeMap([for (final t in tiles) (png, t.$3, t.$4)])!;
      final out = img.decodeJpg(jpg)!;
      expect((out.width, out.height), (officeMapWidth, officeMapHeight));
      expect(jpg.length, lessThanOrEqualTo(120 * 1024));
      expect(composeOfficeMap([(Uint8List.fromList([1, 2]), 0, 0)]), isNull, reason: 'بلاطةٌ تالفة ⇒ لا صورة');
    });

    test('officeCoord: ستّ خاناتٍ بلا أصفارٍ زائدة', () {
      expect(officeCoord(33.31520000), '33.3152');
      expect(officeCoord(44.36612345678), '44.366123');
      expect(officeCoord(-12.0), '-12');
    });
  });

  group('القسم', () {
    testWidgets('المفتاح مطفأ ⇒ لا قسم (التبويب كما كان)', (t) async {
      server.reply('GET', _office, 200, _load(enabled: false));
      await openInfo(t);
      expect(find.byKey(const ValueKey('office-section')), findsNothing);
      expect(find.text('موقع المكتب'), findsNothing);
      await simDrain(t);
    });

    testWidgets('المحفوظ: النقطة والوصف والصور + «يظهر لمشتركيك»؛ لصق رابطٍ ⇒ resolve ⇒ «حفظ الموقع» يرسل النقطة الجديدة وصورة الخريطة',
        (t) async {
      server.reply('GET', _office, 200, _load());
      server.reply('POST', '$_office/resolve', 200, {'success': true, 'found': true, 'lat': 33.4, 'lng': 44.4, 'source': 'link'});
      server.on('PUT', _office, (req) {
        final b = req.data as Map;
        return SimReply(200, {'success': true, 'office': _officeJson(lat: (b['lat'] as num).toDouble(), lng: (b['lng'] as num).toDouble(), address: b['address'] as String?)});
      });
      await openInfo(t);
      await scrollTo(t, find.byKey(const ValueKey('office-section')));
      expect(find.text('يظهر لمشتركيك مع كوكل ماب وويز'), findsOneWidget);
      expect(find.text('33.3152, 44.3661'), findsOneWidget);
      expect(find.byKey(const ValueKey('office-photo-20')), findsOneWidget);
      expect(find.byKey(const ValueKey('office-photo-21')), findsOneWidget);
      expect(find.text('الغلاف'), findsOneWidget);
      final save = find.byKey(const ValueKey('office-save'));
      expect(t.widget<FilledButton>(save).onPressed, isNull, reason: 'لا تغيير ⇒ لا حفظ');

      await scrollTo(t, find.byKey(const ValueKey('office-paste')));
      await t.enterText(find.byKey(const ValueKey('office-paste')), 'https://maps.app.goo.gl/AbCd');
      await t.tap(find.byKey(const ValueKey('office-read')));
      await t.pumpAndSettle();
      expect(server.bodies('POST', '$_office/resolve').single, {'text': 'https://maps.app.goo.gl/AbCd'});
      expect(find.text('33.4, 44.4'), findsOneWidget);
      await scrollTo(t, save);
      expect(t.widget<FilledButton>(save).onPressed, isNotNull);
      await t.tap(save);
      await t.pumpAndSettle();
      final put = server.bodies('PUT', _office).single as Map;
      expect(put['lat'], 33.4);
      expect(put['lng'], 44.4);
      expect(put['address'], 'قرب جامع الرحمن');
      expect(put['map_image'], 'data:image/jpeg;base64,/9j/2Q==');
      expect(find.text('تمّ حفظ موقع المكتب'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('«قراءة» نصّاً بلا نقطة ⇒ رسالة الخادم تحت الحقل ولا تغيير', (t) async {
      server.reply('GET', _office, 200, _load(office: _officeJson(lat: null, lng: null, photos: 0)));
      server.reply('POST', '$_office/resolve', 200,
          {'success': true, 'found': false, 'code': 'RESOLVE_NO_COORDS', 'message': 'لم نجد نقطةً بهذا النصّ — الصق رابط كوكل ماب'});
      await openInfo(t);
      await scrollTo(t, find.byKey(const ValueKey('office-paste')));
      expect(find.text('لم يُحدَّد بعد'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('office-paste')), 'مرحبا');
      await t.tap(find.byKey(const ValueKey('office-read')));
      await t.pumpAndSettle();
      expect(find.text('لم نجد نقطةً بهذا النصّ — الصق رابط كوكل ماب'), findsOneWidget);
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('office-save'))).onPressed, isNull);
      await simDrain(t);
    });

    testWidgets('«موقعي الحالي» داخل المكتب ⇒ النقطة بدقّتها ⇒ الحفظ بالنقطة والوصف المكتوب؛ تعذّر الرسم ⇒ يُحفظ بلا صورة', (t) async {
      server.reply('GET', _office, 200, _load(office: _officeJson(lat: null, lng: null, address: null, photos: 0)));
      server.on('PUT', _office, (req) => SimReply(200, {'success': true, 'office': _officeJson(lat: 33.31, lng: 44.36, address: 'مقابل المدرسة', photos: 0)}));
      await openInfo(t,
          locator: () async => (point: const LatLng(33.31, 44.36), accuracy: 12.4, error: null), renderer: (_, __) async => null);
      await scrollTo(t, find.byKey(const ValueKey('office-locate')));
      await t.tap(find.byKey(const ValueKey('office-locate')));
      await t.pumpAndSettle();
      expect(find.text('النقطة · دقّة موقعك ± 12 م'), findsOneWidget);
      await scrollTo(t, find.byKey(const ValueKey('office-address')));
      await t.enterText(find.byKey(const ValueKey('office-address')), '  مقابل المدرسة ');
      await scrollTo(t, find.byKey(const ValueKey('office-save')));
      await t.tap(find.byKey(const ValueKey('office-save')));
      await t.pumpAndSettle();
      final put = server.bodies('PUT', _office).single as Map;
      expect(put, {'lat': 33.31, 'lng': 44.36, 'address': 'مقابل المدرسة'}, reason: 'بلا map_image');
      expect(find.text('تمّ حفظ الموقع (بدون صورة الخريطة — احفظ مرّةً ثانية لاحقاً)'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('الصور: إضافة صورتين ⇒ طلبان بالصورة والمصغّرة؛ الحذف بتأكيد؛ «اجعلها الأولى» ⇒ الترتيب؛ ٦ ⇒ لا خانة إضافة', (t) async {
      server.reply('GET', _office, 200, _load(office: _officeJson(photos: 1)));
      var added = 1;
      server.on('POST', '$_office/photos', (_) {
        added++;
        return SimReply(200, {'success': true, 'office': _officeJson(photos: added)});
      });
      server.reply('DELETE', '$_office/photos/21', 200, {'success': true, 'office': _officeJson(photos: 1)});
      server.reply('PUT', '$_office/photos/order', 200, {
        'success': true,
        'office': {..._officeJson(photos: 0), 'photos': [_photo(21), _photo(20)]},
      });
      final a = _prepared(1);
      final b = _prepared(2);
      await openInfo(t, picker: (max) async {
        expect(max, 5, reason: 'ما بقي من الستّ');
        return [(a, null), (b, null)];
      });
      await scrollTo(t, find.byKey(const ValueKey('office-add-photo')));
      await t.tap(find.byKey(const ValueKey('office-add-photo')));
      await t.pumpAndSettle();
      final posts = server.bodies('POST', '$_office/photos');
      expect(posts.length, 2);
      expect((posts.first as Map)['image'], a.image.dataUrl);
      expect((posts.first as Map)['thumb'], a.thumb.dataUrl);
      expect(find.byKey(const ValueKey('office-photo-22')), findsOneWidget);
      expect(find.text('أُضيفت 2 صور'), findsOneWidget);

      await scrollTo(t, find.byKey(const ValueKey('office-first-21')));
      await t.tap(find.byKey(const ValueKey('office-first-21')));
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '$_office/photos/order').single, {'ids': [21, 20, 22]});

      await scrollTo(t, find.byKey(const ValueKey('office-remove-21')));
      await t.tap(find.byKey(const ValueKey('office-remove-21')));
      await t.pumpAndSettle();
      expect(find.text('حذف الصورة؟'), findsOneWidget);
      await t.tap(find.text('حذف').last);
      await t.pumpAndSettle();
      expect(server.calls('DELETE', '$_office/photos/21').length, 1);
      await simDrain(t);
    });

    testWidgets('ستّ صور ⇒ لا خانة «إضافة صورة»', (t) async {
      server.reply('GET', _office, 200, _load(office: _officeJson(photos: 6)));
      await openInfo(t);
      await scrollTo(t, find.byKey(const ValueKey('office-photo-25')));
      expect(find.byKey(const ValueKey('office-add-photo')), findsNothing);
      expect(find.text('6 من 6 · تُضغط تلقائيّاً · الأولى غلاف'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('حذف الموقع بتأكيد ⇒ DELETE والصور تبقى', (t) async {
      server.reply('GET', _office, 200, _load());
      server.reply('DELETE', _office, 200, {'success': true, 'office': _officeJson(lat: null, lng: null, address: null)});
      await openInfo(t);
      await scrollTo(t, find.byKey(const ValueKey('office-clear')));
      await t.tap(find.byKey(const ValueKey('office-clear')));
      await t.pumpAndSettle();
      expect(find.text('حذف موقع المكتب؟'), findsOneWidget);
      await t.tap(find.text('حذف').last);
      await t.pumpAndSettle();
      expect(server.calls('DELETE', _office).length, 1);
      expect(find.text('لم يُحدَّد بعد'), findsOneWidget);
      expect(find.byKey(const ValueKey('office-photo-20')), findsOneWidget);
      await simDrain(t);
    });

    for (final w in const [320.0, 480.0]) {
      testWidgets('بلا فيض @ $w: القسم بأزراره وصوره وأسمائها كاملة', (t) async {
        server.reply('GET', _office, 200, _load(office: _officeJson(photos: 4)));
        await openInfo(t, w: w);
        await scrollTo(t, find.byKey(const ValueKey('office-add-photo')));
        expect(t.takeException(), isNull);
        await simDrain(t);
      });
    }
  });
}

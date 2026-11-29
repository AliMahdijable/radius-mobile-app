import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/core/util/bidi.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:rad_mysvcs/models/fiber_network.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_columns.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_table_row.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_uplink_cell.dart';
import 'package:rad_mysvcs/services/fiber/fiber_store.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/services/subscriber_uplink.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// «السكتر / PON» بجدول الحاسبة (٢٩ نوفمبر — المالك بصورة الجدول: «اضافة حقل اسم السكتر ssd امتصل عليه المتشرك او البون
/// للجهاز الضوئي في وضع الحاسوب»).
///
/// السكتر = SSID الذي يتّصل به نانو المشترك من لقطة فحصه؛ الـPON = ربط جهازه بـ«شبكة الألياف». لا قراءة أولت من الجدول.

Map<String, Object?> _ubnt({String ssid = '', String mode = 'sta', String vendor = 'ubnt', String host = 'nano'}) => {
      'h': host,
      'ssid': ssid,
      'm': mode,
      'sig': -61,
      'lan': [
        {'n': 'eth0', 's': '100Mbps', 'p': 1},
      ],
      if (vendor != 'ubnt') 'vd': vendor,
    };

Map<String, Object?> _entry(String ip, {Map<String, Object?>? ubnt, Map<String, Object?>? ont}) => {
      'at': DateTime.now().toIso8601String(),
      'snap': {
        'k': ont != null ? 'ont' : 'ubiquiti',
        'ip': ip,
        if (ubnt != null) 'ubnt': ubnt,
        if (ont != null) 'ont': ont,
      },
    };

const _ont = {'tx': '2.1', 'rx': '-19.4', 'v': '3300', 't': '48', 'b': '9', 's': ''};

DeviceHealthSnapshot _snap(Map<String, Object?> ubnt) =>
    DeviceHealthSnapshot.fromJson({'k': 'ubiquiti', 'ip': '1.1.1.1', 'ubnt': ubnt})!;

Subscriber _sub(String user, {String? ip, bool online = true, String? company}) {
  final s = Subscriber.fromJson({'username': user}).withCompany(company);
  return online ? s.copyWithOnline(online: true, ip: ip) : s;
}

FiberOnuRecord _rec(int olt, String key, String? user, {DateTime? at, int? box}) =>
    FiberOnuRecord(oltId: olt, key: key, username: user, linkedAt: at, boxId: box);

FiberLayout _layout(List<FiberOnuRecord> rs) =>
    FiberLayout(onus: {for (final r in rs) FiberLayout.recordKey(r.oltId, r.key): r});

NetworkDevice _olt(int id, String name) =>
    NetworkDevice.fromJson({'id': id, 'admin_id': '2', 'name': name, 'type': 'olt', 'brand': 'vsol', 'ip': '10.0.0.$id'});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({
      'device_probe.cache.v1': jsonEncode({
        '10.2.0.1': _entry('10.2.0.1', ubnt: _ubnt(ssid: 'Sector-North-3')),
        '10.2.0.2': _entry('10.2.0.2', ubnt: _ubnt(ssid: 'سكتر المعامل ٢')),
        '10.2.0.3': _entry('10.2.0.3', ubnt: _ubnt(ssid: 'Home-WiFi', mode: '', vendor: 'tpclassic')),
        '10.2.0.4': _entry('10.2.0.4', ont: _ont),
        '10.2.0.5': _entry('10.2.0.5', ubnt: _ubnt(ssid: 'Tower-B 5GHz Sector With A Very Long Broadcast Name')),
      }),
    });
    await DeviceProbeApi.hydrateFromPrefs();
  });

  setUp(() {
    ProviderService.debugSet('sas4');
    SubscriberUplinks.debugReset();
    SubscriberUplinks.devices = () async => [_olt(5, 'أولت المعامل'), _olt(9, 'أولت الشارع')];
    FiberStore.debugSet(FiberLayout.empty);
  });

  tearDown(() {
    SubscriberUplinks.debugReset();
    FiberStore.reset();
    ProviderService.debugSet(null);
  });

  group('العمود في «الأعمدة»', () {
    test('ظاهرٌ افتراضيّاً بعد «الاستهلاك»، وبلا ترتيبٍ بالرأس، وأضيقه كأعمدة الأجهزة', () {
      final order = SubscriberColumnPrefs.defaults.map((e) => e.$1).toList();
      expect(order.indexOf(SubCol.sector), order.indexOf(SubCol.usage) + 1);
      expect(SubscriberColumnPrefs.defaults.firstWhere((e) => e.$1 == SubCol.sector).$2, isTrue);
      expect(SubCol.sector.sortField, isNull);
      expect(SubCol.sector.minWidth, SubCol.device.minWidth);
      expect(SubCol.sector.label, 'desktop.col_sector'); // بلا ملفّ ترجمة يظهر المفتاح
    });

    test('تخطيطٌ محفوظ قبله (المالك أخفى أعمدة): يُلحق بعد «الاستهلاك» ظاهراً، وما أخفاه يبقى مخفيّاً', () {
      const saved =
          'phone:0,package:1,manager:0,expiration:0,remaining:1,session:1,mac:1,device:0,usage:1,balance:0,debtAge:0';
      final l = SubscriberColumnPrefs.decode(saved);
      final order = l.map((e) => e.$1).toList();
      expect(order.indexOf(SubCol.sector), order.indexOf(SubCol.usage) + 1);
      expect(l.firstWhere((e) => e.$1 == SubCol.sector).$2, isTrue);
      for (final c in [SubCol.phone, SubCol.manager, SubCol.expiration, SubCol.device, SubCol.balance, SubCol.debtAge]) {
        expect(l.firstWhere((e) => e.$1 == c).$2, isFalse, reason: '${c.name} أخفاه المدير');
      }
      // وما أُخفي منه يُحفظ ويُقرأ مخفيّاً
      final again = SubscriberColumnPrefs.decode(SubscriberColumnPrefs.encode(
          [for (final e in l) e.$1 == SubCol.sector ? (e.$1, false) : e]));
      expect(again.firstWhere((e) => e.$1 == SubCol.sector).$2, isFalse);
    });

    test('لا يُعرض للوطنيّ (القديم ftth والحاليّ watani) ولا لفايبر اكس (لا ليف ولا برج لهما)، ولغيرهما يُعرض', () {
      for (final p in ['sas4', 'earthlink', 'nabd', 'cloudsaas']) {
        ProviderService.debugSet(p);
        expect(SubCol.sector.available, isTrue, reason: p);
      }
      for (final p in ['ftth', 'watani', 'fiberx']) {
        ProviderService.debugSet(p);
        expect(SubCol.sector.available, isFalse, reason: p);
        // الجدول لا يضعه بين أعمدته ⇒ الشاشة لا تحمّل له ربط الألياف (`ensureLoaded` مشروطٌ بـ`cols.has(SubCol.sector)`)
        SubscriberColumnPrefs.layout.value = SubscriberColumnPrefs.defaults;
        expect(SubscriberTableColumns.forWidth(2100).has(SubCol.sector), isFalse, reason: p);
      }
      ProviderService.debugSet('sas4');
      expect(SubscriberTableColumns.forWidth(2100).has(SubCol.sector), isTrue);
    });
  });

  group('السكتر من لقطة الفحص', () {
    test('نانو بوضع المحطّة: اسم السكتر كما يبثّه — يوبيكويتي (القديم والجديد)، TP-Link، ميكروتك', () {
      for (final mode in ['sta', 'station', 'sta-ptmp', 'sta-ptp', '']) {
        expect(SubscriberUplinks.sectorOf(_snap(_ubnt(ssid: 'S1', mode: mode)))?.title, 'S1', reason: mode);
      }
      expect(SubscriberUplinks.sectorOf(_snap(_ubnt(ssid: ' Pharos-AP ', vendor: 'tplink')))?.title, 'Pharos-AP');
      final mt = SubscriberUplinks.sectorOf(_snap(_ubnt(ssid: 'MT-Sector', vendor: 'mikrotik')));
      expect(mt?.title, 'MT-Sector');
      expect(mt?.kind, UplinkKind.sector);
      expect(mt?.detail, isNull);
      expect(mt?.tip, contains('MT-Sector'));
    });

    test('ما ليس سكتراً يتّصل به لا يُعرض: الجهاز بوضع AP، الراوتر المنزليّ (اسم شبكته)، اسمٌ فارغ، الـONT', () {
      for (final mode in ['ap', 'ap-ptmp', 'AP-PTP', 'aprepeater']) {
        expect(SubscriberUplinks.sectorOf(_snap(_ubnt(ssid: 'Mine', mode: mode))), isNull, reason: mode);
      }
      for (final r in ['tpclassic', 'tpagile', 'tenda', 'tpcgi', 'tpmer', 'tp845', 'mtrouter']) {
        expect(SubscriberUplinks.sectorOf(_snap(_ubnt(ssid: 'Home', vendor: r, mode: ''))), isNull, reason: r);
      }
      expect(SubscriberUplinks.sectorOf(_snap(_ubnt(ssid: '   '))), isNull);
      expect(SubscriberUplinks.sectorOf(null), isNull);
      final ont = DeviceHealthSnapshot.fromJson({'k': 'ont', 'ip': '1.1.1.2', 'ont': _ont});
      expect(SubscriberUplinks.sectorOf(ont), isNull);
    });

    test('من كاش الفحص بيوزر المشترك أو IP جلسته — والراوتر والـONT بلا سكتر', () {
      expect(SubscriberUplinks.of(_sub('a', ip: '10.2.0.1'))?.title, 'Sector-North-3');
      expect(SubscriberUplinks.of(_sub('b', ip: '10.2.0.2'))?.title, 'سكتر المعامل ٢');
      expect(SubscriberUplinks.of(_sub('c', ip: '10.2.0.3')), isNull);
      expect(SubscriberUplinks.of(_sub('d', ip: '10.2.0.4')), isNull);
      expect(SubscriberUplinks.of(_sub('e', ip: '10.9.9.9')), isNull, reason: 'لا لقطة ⇒ «—»');
    });
  });

  group('الـPON من «شبكة الألياف»', () {
    test('المربوط بيوزره: «PON 3» وتحته «ONU 7»، والبطاقة غير الصفر «PON 1/2»', () async {
      FiberStore.debugSet(_layout([
        _rec(5, 'EPON0/3:7', 'Ali1@najaf'),
        _rec(5, 'GPON1/2:12', 'bob'),
        _rec(5, 'EPON0/4:1', null, box: 3), // في صندوقٍ بلا ربط
        _rec(5, 'bogus', 'carl'), // مفتاحٌ لا يُفهم ⇒ لا يُعرض شيءٌ مكتوبٌ خطأً
      ]));
      await SubscriberUplinks.ensureLoaded();
      await SubscriberUplinks.debugSettle();
      final a = SubscriberUplinks.of(_sub('ali1@NAJAF', online: false))!;
      expect(a.kind, UplinkKind.pon);
      expect(a.title, 'PON 3');
      expect(a.detail, 'ONU 7', reason: 'أولتٌ واحد ⇒ لا اسم أولت بالسطر الثاني');
      expect(a.tip, contains('«أولت المعامل»'));
      expect(SubscriberUplinks.of(_sub('bob'))?.title, 'PON 1/2');
      expect(SubscriberUplinks.of(_sub('bob'))?.detail, 'ONU 12');
      expect(SubscriberUplinks.of(_sub('carl')), isNull);
      expect(SubscriberUplinks.of(_sub('nobody')), isNull);
      expect(SubscriberUplinks.debugParseKey('EPON0/3:07'), (pon: 'PON 3', onu: 'ONU 7'));
    });

    test('أكثر من أولت ⇒ اسم الأولت بالسطر الثاني؛ وأسماء الأجهزة لا تُطلب لحسابٍ بلا ربط', () async {
      var asked = 0;
      SubscriberUplinks.devices = () async {
        asked++;
        return [_olt(5, 'أولت المعامل'), _olt(9, 'أولت الشارع')];
      };
      await SubscriberUplinks.ensureLoaded();
      await SubscriberUplinks.debugSettle();
      expect(asked, 0, reason: 'لا ربط ⇒ لا طلب');
      FiberStore.layout.value = _layout([_rec(5, 'EPON0/3:7', 'a'), _rec(9, 'EPON0/1:4', 'b')]);
      await SubscriberUplinks.debugSettle();
      expect(asked, 1);
      expect(SubscriberUplinks.of(_sub('a'))?.detail, 'ONU 7 · أولت المعامل');
      expect(SubscriberUplinks.of(_sub('b'))?.detail, 'ONU 4 · أولت الشارع');
    });

    test('ربطٌ جديد يظهر فوراً (الخليّة تستمع)، والسكتر من لقطةٍ حيّة يغلب ربطاً قديماً', () async {
      await SubscriberUplinks.ensureLoaded();
      await SubscriberUplinks.debugSettle();
      final v0 = SubscriberUplinks.version.value;
      FiberStore.layout.value = _layout([_rec(5, 'EPON0/2:9', 'x'), _rec(5, 'EPON0/2:3', 'nano-user')]);
      expect(SubscriberUplinks.version.value, greaterThan(v0));
      expect(SubscriberUplinks.of(_sub('x'))?.title, 'PON 2');
      expect(SubscriberUplinks.of(_sub('nano-user', ip: '10.2.0.1'))?.title, 'Sector-North-3');
    });

    test('يوزرٌ بجهازين: الأحدث ربطاً', () async {
      FiberStore.debugSet(_layout([
        _rec(5, 'EPON0/1:1', 'dup', at: DateTime(2026, 11, 1)),
        _rec(5, 'EPON0/6:2', 'dup', at: DateTime(2026, 11, 20)),
      ]));
      await SubscriberUplinks.ensureLoaded();
      await SubscriberUplinks.debugSettle();
      expect(SubscriberUplinks.of(_sub('dup'))?.title, 'PON 6');
    });

    test('«كل الشركات»: صفّ شركةٍ أخرى لا يأخذ ربط المفتوحة (اليوزر نفسه قد يكون بشركتين)', () async {
      FiberStore.debugSet(_layout([_rec(5, 'EPON0/3:7', 'same')]));
      await SubscriberUplinks.ensureLoaded();
      await SubscriberUplinks.debugSettle();
      expect(SubscriberUplinks.of(_sub('same'))?.title, 'PON 3');
      expect(SubscriberUplinks.of(_sub('same', company: 'other:12')), isNull);
    });

    test('تبديل الحساب يفرغ الفهرس', () async {
      FiberStore.debugSet(_layout([_rec(5, 'EPON0/3:7', 'z')]));
      await SubscriberUplinks.ensureLoaded();
      await SubscriberUplinks.debugSettle();
      expect(SubscriberUplinks.of(_sub('z')), isNotNull);
      FiberStore.reset();
      SubscriberUplinks.reset();
      expect(SubscriberUplinks.of(_sub('z')), isNull);
    });
  });

  group('الخليّة', () {
    Future<void> pump(WidgetTester t, List<Subscriber> subs,
        {double width = 140, double scale = 1.0, bool dark = false}) async {
      AppColors.setDarkMode(dark);
      await t.pumpWidget(MaterialApp(
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: Column(children: [
                for (final s in subs) SizedBox(width: width, height: 56, child: SubscriberUplinkCell(sub: s)),
              ]),
            ),
          ),
        ),
      ));
      await t.pump();
    }

    tearDown(() => AppColors.setDarkMode(false));

    testWidgets('السكتر بأيقونة البرج، الـPON بسطرين، والمجهول «—» — والمرور يذكر المصدر', (t) async {
      FiberStore.debugSet(_layout([_rec(5, 'EPON0/3:7', 'fib')]));
      await SubscriberUplinks.ensureLoaded();
      await t.runAsync(SubscriberUplinks.debugSettle);
      await pump(t, [_sub('a', ip: '10.2.0.1'), _sub('fib', online: false), _sub('none', ip: '10.9.9.9')]);
      expect(find.text(iso('Sector-North-3')), findsOneWidget);
      expect(find.text(iso('PON 3')), findsOneWidget);
      expect(find.text(iso('ONU 7')), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
      expect(find.byType(Tooltip), findsNWidgets(2));
      final tips = t.widgetList<Tooltip>(find.byType(Tooltip)).map((w) => w.message).toList();
      expect(tips.any((m) => m!.contains('SSID')), isTrue);
      expect(tips.any((m) => m!.contains('«شبكة الألياف»')), isTrue);
    });

    testWidgets('أكثر من أولت: «ONU 4 · أولت الشارع» كلّ مقطعٍ معزول — لا يُقرأ اسم الأولت قبل الـONU', (t) async {
      FiberStore.debugSet(_layout([_rec(5, 'EPON0/3:7', 'a'), _rec(9, 'EPON0/1:4', 'b')]));
      await SubscriberUplinks.ensureLoaded();
      await t.runAsync(SubscriberUplinks.debugSettle);
      await pump(t, [_sub('b')], width: 220);
      expect(find.text(isoJoin(['ONU 4', 'أولت الشارع'], ' · ')), findsOneWidget);
      expect(find.text(iso('ONU 4 · أولت الشارع')), findsNothing, reason: 'عزل السطر كلّه يقلب ترتيبه');
    });

    testWidgets('ربطٌ يصل والجدول مفتوح ⇒ الخليّة تتحدّث بلا إعادة فتح', (t) async {
      await SubscriberUplinks.ensureLoaded();
      await t.runAsync(SubscriberUplinks.debugSettle);
      await pump(t, [_sub('late')]);
      expect(find.text('—'), findsOneWidget);
      FiberStore.layout.value = _layout([_rec(5, 'EPON0/8:2', 'late')]);
      await t.pump();
      expect(find.text(iso('PON 8')), findsOneWidget);
    });

    testWidgets('لا شيء يفيض: أضيق عرضٍ للعمود (96) وأعرضه، بخطّ 1.0 و1.2، فاتح وداكن — الطويل يُقصّ داخل خليّته', (t) async {
      FiberStore.debugSet(_layout([_rec(5, 'GPON12/16:128', 'fib'), _rec(9, 'EPON0/1:1', 'fib2')]));
      await SubscriberUplinks.ensureLoaded();
      await t.runAsync(SubscriberUplinks.debugSettle);
      final subs = [
        _sub('a', ip: '10.2.0.1'),
        _sub('b', ip: '10.2.0.2'),
        _sub('long', ip: '10.2.0.5'),
        _sub('fib'),
        _sub('fib2', online: false),
      ];
      for (final w in [96.0, 140.0, 220.0]) {
        for (final scale in [1.0, 1.2]) {
          for (final dark in [false, true]) {
            await pump(t, subs, width: w, scale: scale, dark: dark);
            expect(t.takeException(), isNull, reason: 'w=$w s=$scale dark=$dark');
            // كلّ نصّ في سطره، وما لم يتّسع يُقصّ داخل حدود خليّته
            for (final e in find.byType(SubscriberUplinkCell).evaluate()) {
              final cell = (e.renderObject! as RenderBox);
              final cellRect = cell.localToGlobal(Offset.zero) & cell.size;
              for (final p in find
                  .descendant(of: find.byWidget(e.widget), matching: find.byType(RichText))
                  .evaluate()
                  .map((x) => x.renderObject! as RenderParagraph)) {
                final r = p.localToGlobal(Offset.zero) & p.size;
                expect(cellRect.inflate(0.5).contains(r.topLeft) && cellRect.inflate(0.5).contains(r.bottomRight), isTrue,
                    reason: 'w=$w s=$scale: نصٌّ خارج خليّته');
              }
            }
          }
        }
      }
    });
  });
}

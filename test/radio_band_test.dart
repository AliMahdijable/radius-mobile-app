import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/models/radio_band.dart';

/// نطاق الراديو (٢٠ ديسمبر، «تشابك التردّدات»): الحافّتان من صيغ الأجهزة، والحتميّ مقابل المحتمل.
void main() {
  String b(RadioBand? x) => x?.toString() ?? 'null';

  group('ميكروتك — إعداد القناة (frequency + channel-width)', () {
    test('🚨 العرض الكلّيّ لا «2040»: 20/40mhz-Ce ⇒ 40، 20/40/80mhz-eeCe ⇒ 80', () {
      expect(RadioBand.mikrotikWidth('20mhz'), 20);
      expect(RadioBand.mikrotikWidth('20/40mhz-Ce'), 40);
      expect(RadioBand.mikrotikWidth('20/40mhz-eC'), 40);
      expect(RadioBand.mikrotikWidth('20/40/80mhz-Ceee'), 80);
      expect(RadioBand.mikrotikWidth('20/40/80mhz-eeCe'), 80);
      expect(RadioBand.mikrotikWidth('20/40mhz-XX'), 40);
      expect(RadioBand.mikrotikWidth('10mhz'), 10);
      expect(RadioBand.mikrotikWidth('5mhz'), 5);
      expect(RadioBand.mikrotikWidth('40mhz-turbo'), 40);
      expect(RadioBand.mikrotikWidth('20MHz'), 20);
      for (final bad in [null, '', 'auto', '2040', 'mhz', '0mhz']) {
        expect(RadioBand.mikrotikWidth(bad), isNull, reason: '$bad');
      }
    });

    test('التردّد قناة التحكّم: الامتداد لأعلى أو لأسفل يغيّر الحافّتين', () {
      expect(b(RadioBand.fromMikrotikConfig(5180, '20mhz')), '5180/20 [5170–5190]');
      expect(b(RadioBand.fromMikrotikConfig(5180, '20/40mhz-Ce')), '5180/40 [5170–5210]');
      expect(b(RadioBand.fromMikrotikConfig(5180, '20/40mhz-eC')), '5180/40 [5150–5190]');
      expect(b(RadioBand.fromMikrotikConfig(5180, '20/40/80mhz-Ceee')), '5180/80 [5170–5250]');
      expect(b(RadioBand.fromMikrotikConfig(5180, '20/40/80mhz-eCee')), '5180/80 [5150–5230]');
      expect(b(RadioBand.fromMikrotikConfig(5180, '20/40/80mhz-eeCe')), '5180/80 [5130–5210]');
      expect(b(RadioBand.fromMikrotikConfig(5180, '20/40/80mhz-eeeC')), '5180/80 [5110–5190]');
      expect(b(RadioBand.fromMikrotikConfig(5180, '10mhz')), '5180/10 [5175–5185]');
      expect(b(RadioBand.fromMikrotikConfig(5180, '5mhz')), '5180/5 [5177.5–5182.5]');
      expect(b(RadioBand.fromMikrotikConfig(5180, '40mhz-turbo')), '5180/40 [5160–5200]');
    });

    test('الجهاز يختار الاتّجاه (XX) ⇒ الحافّتان أوسع الاحتمال والحتميّ قناة التحكّم وحدها', () {
      final x = RadioBand.fromMikrotikConfig(5180, '20/40mhz-XX')!;
      expect(b(x), '5180/40 [5150–5210]?');
      expect(x.exact, isFalse);
      expect((x.coreLow, x.coreHigh), (5170.0, 5190.0));
    });

    test('بلا تردّدٍ (auto = 0) أو بلا عرضٍ مقروء ⇒ null — لا نطاق مخترع', () {
      expect(RadioBand.fromMikrotikConfig(0, '20mhz'), isNull);
      expect(RadioBand.fromMikrotikConfig(5180, null), isNull);
      expect(RadioBand.fromMikrotikConfig(5180, 'auto'), isNull);
    });
  });

  group('ميكروتك — القناة الفعليّة من monitor (وعمود band بالـSNMP)', () {
    test('الصيغ كما يكتبها الجهاز', () {
      expect(b(RadioBand.fromMikrotikChannel('5180/20-Ce/an(27dBm)')), '5180/40 [5170–5210]');
      expect(b(RadioBand.fromMikrotikChannel('5180/20-eC/an')), '5180/40 [5150–5190]');
      expect(b(RadioBand.fromMikrotikChannel('5180/20-eeCe/ac/DP(24dBm)')), '5180/80 [5130–5210]');
      expect(b(RadioBand.fromMikrotikChannel('5660/20/an')), '5660/20 [5650–5670]');
      expect(b(RadioBand.fromMikrotikChannel('2437/20-eC/gn')), '2437/40 [2407–2447]');
      expect(b(RadioBand.fromMikrotikChannel('5180/10/a')), '5180/10 [5175–5185]');
      expect(b(RadioBand.fromMikrotikChannel(' 5810/20/an ')), '5810/20 [5800–5820]');
    });

    test('اسم نطاقٍ لا قناة («5ghz-a/n») وما لا يُقرأ ⇒ null', () {
      for (final bad in [null, '', '5ghz-a/n', '2ghz-b/g/n', 'auto', '20/40mhz-Ce', '/20/an']) {
        expect(RadioBand.fromMikrotikChannel(bad), isNull, reason: '$bad');
      }
    });
  });

  group('يوبيكويتي', () {
    test('المركز من الجهاز يحسم الحافّتين — كما قيس على PowerBeam M5: freq 5810 · centerFreq 5820 · 40 ⇒ 5800–5840', () {
      final x = RadioBand.fromUbnt(freq: 5810, centerFreq: 5820, chanbw: 40)!;
      expect(b(x), '5810/40 [5800–5840]');
      expect(x.exact, isTrue);
      expect(b(RadioBand.fromUbnt(freq: 5810, centerFreq: 5800, chanbw: 40)), '5810/40 [5780–5820]');
    });

    test('العرض ٢٠ فما دون مؤكَّد بلا مركز؛ والأوسع بلا مركز اتّجاهه مجهول', () {
      expect(b(RadioBand.fromUbnt(freq: 5700, chanbw: 20)), '5700/20 [5690–5710]');
      expect(b(RadioBand.fromUbnt(freq: 5700, chanbw: 10)), '5700/10 [5695–5705]');
      expect(b(RadioBand.fromUbnt(freq: 5700, chanbw: 40)), '5700/40 [5670–5730]?');
    });

    test('مركزٌ غير معقول (أبعد من نصف العرض) يُهمَل؛ وبلا تردّد أو عرض ⇒ null', () {
      expect(b(RadioBand.fromUbnt(freq: 5700, centerFreq: 5900, chanbw: 40)), '5700/40 [5670–5730]?');
      expect(RadioBand.fromUbnt(freq: 0, chanbw: 20), isNull);
      expect(RadioBand.fromUbnt(freq: 5700, chanbw: 0), isNull);
    });
  });

  group('التراكب', () {
    test('قناتان متجاورتان نظيفتان لا تتراكبان — ومن عامل التردّد مركزاً أخطأ بالاتّجاهين', () {
      // 5180 بعرض 40 لأعلى (5170–5210) و5220 بعرض 20 (5210–5230): متلاصقتان بلا تراكب
      final up = RadioBand.fromMikrotikConfig(5180, '20/40mhz-Ce')!;
      final next = RadioBand.fromMikrotikConfig(5220, '20mhz')!;
      expect(up.certainOverlap(next), 0);
      expect(up.gapTo(next), 0);
      // 5180 بعرض 40 لأعلى و5210 بعرض 20 (5200–5220): تراكبٌ 10 — وحساب «المركز» يراهما بعيدتين (30 ≥ 30)
      final near = RadioBand.fromMikrotikConfig(5210, '20mhz')!;
      expect(up.certainOverlap(near), 10);
      // 5180 بعرض 40 لأسفل (5150–5190) و5200 بعرض 20 (5190–5210): لا تراكب — وحساب «المركز» يراهما متشابكتين (20 < 30)
      final down = RadioBand.fromMikrotikConfig(5180, '20/40mhz-eC')!;
      expect(down.certainOverlap(RadioBand.fromMikrotikConfig(5200, '20mhz')!), 0);
    });

    test('ما قيس على شبكة المالك: PowerBeam 5800–5840 فوق سكترَي 5810 و5830 وملاصقٌ لـ5790', () {
      final link = RadioBand.fromUbnt(freq: 5810, centerFreq: 5820, chanbw: 40)!;
      RadioBand s(int f) => RadioBand.fromMikrotikChannel('$f/20/an')!;
      expect(link.certainOverlap(s(5810)), 20);
      expect(link.certainOverlap(s(5830)), 20);
      expect(link.certainOverlap(s(5790)), 0, reason: '5780–5800 تلامس 5800 بلا تراكب');
      expect(link.gapTo(s(5590)), greaterThan(190));
    });

    test('الاتّجاه المجهول: الحتميّ من قناة التحكّم، والباقي «محتمل» لا مؤكَّد', () {
      final unknown = RadioBand.fromUbnt(freq: 5700, chanbw: 40)!; // 5690–5710 حتماً، وقد يبلغ 5670 أو 5730
      final above = RadioBand.fromUbnt(freq: 5720, chanbw: 20)!; // 5710–5730
      expect(unknown.certainOverlap(above), 0);
      expect(unknown.possibleOverlap(above), 20);
      final far = RadioBand.fromUbnt(freq: 5745, chanbw: 20)!; // 5735–5755
      expect(unknown.possibleOverlap(far), lessThanOrEqualTo(0));
      final same = RadioBand.fromUbnt(freq: 5700, chanbw: 20)!;
      expect(unknown.certainOverlap(same), 20);
    });

    test('النقل يحفظ العرض وموضع قناة التحكّم داخل النطاق', () {
      final x = RadioBand.fromMikrotikConfig(5180, '20/40mhz-eC')!; // 5150–5190، التحكّم في القطعة الثانية
      final y = x.movedTo(5600);
      expect(b(y), '5630/40 [5600–5640]');
    });

    test('العائلة: 2.4 · 5 (ومنها 4.9 و6) · 60', () {
      expect(RadioBand.centered(2437, 20).family, RadioFamily.g24);
      expect(RadioBand.centered(4920, 20).family, RadioFamily.g5);
      expect(RadioBand.centered(6100, 20).family, RadioFamily.g5);
      expect(RadioBand.centered(60480, 2160).family, RadioFamily.g60);
      expect(b(RadioBand.centered(60480, 2160)), '60480/2160 [59400–61560]');
    });
  });
}

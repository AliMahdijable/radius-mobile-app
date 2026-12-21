import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/bridge_fdb.dart';

/// ٢١ ديسمبر ٢٠٢٦ — المالك: «اكو تحويلات نستخدمها مود بريج… البداله تقراه كباور… اليوزر البي بي او اي يكنك براوتر ورا. هاي التحويله
/// شلون راح اسندها لهذا المشترك؟».
///
/// قياسٌ حيّ قراءةً على أولتي VSOL V1600D بفيرمويرين (الوكيل 5 عبر نفق الشركة، وسورس سبيد عبر VPN وكيلها بإذن المالك): جدول ربط المنافذ
/// (`dot1dBasePortIfIndex`) فيه منافذ GE/PON وحدها (٢٤ و٨)، ومنفذ صفّ الماك في Q-BRIDGE هو **فهرس واجهة الـONU نفسه** (١٩٦ و٦٩
/// ONU، كلّ صفٍّ على فهرس ONU، صفر ملتبس، وخلف ١٩٢ و٦٩ منها ماكٌ واحد: راوتر التحويلة). القارئ كان يُسقطها كلّها (لا منفذ في الجدول).
void main() {
  group('VSOL: جدول الربط بلا ONU ⇒ منفذ الصفّ فهرس الـONU نفسه', () {
    // منافذ GE وحدها في جدول الربط (فهارسها 1 و2)، والـONU فهارسها 27 و28 و29.
    const base = {1: 1, 2: 2};
    const targets = {27, 28, 29};

    test('🚨 صفٌّ منفذه فهرس ONU ⇒ يُسند إليها (راوتر التحويلة)؛ وصفّ الصعود وغير المعروف لا', () {
      final f = BridgeFdb.build(
        bridgePortToIfIndex: base,
        rows: const [
          FdbRow(fdbId: 1, mac: '50:3e:aa:01:02:03', bridgePort: 27, status: 3),
          FdbRow(fdbId: 1, mac: '50:3e:aa:04:05:06', bridgePort: 28, status: 3),
          FdbRow(fdbId: 1, mac: '02:aa:00:00:00:01', bridgePort: 1, status: 3), // صعود (منفذ في الجدول ⇒ GE، ليس ONU)
          FdbRow(fdbId: 1, mac: '02:aa:00:00:00:02', bridgePort: 77, status: 3), // لا منفذ في الجدول ولا فهرس ONU
        ],
        targets: targets,
        complete: true,
      );
      expect(f.macsByIfIndex, {
        27: ['50:3e:aa:01:02:03'],
        28: ['50:3e:aa:04:05:06'],
      });
      expect(f.complete, isTrue);
      expect(f.supported, isTrue);
    });

    test('القواعد كما هي: الملتبس على ONU‏َين يُسقط، وغير المتعلَّم والجماعيّ والصفريّ لا', () {
      final f = BridgeFdb.build(
        bridgePortToIfIndex: base,
        rows: const [
          FdbRow(fdbId: 1, mac: '50:3e:aa:0a:0b:0c', bridgePort: 27, status: 3),
          FdbRow(fdbId: 2, mac: '50:3e:aa:0a:0b:0c', bridgePort: 28, status: 3), // انتقل/حلقة ⇒ ملتبس
          FdbRow(fdbId: 1, mac: '50:3e:aa:0d:0e:0f', bridgePort: 29, status: 4), // ليس متعلَّماً
          FdbRow(fdbId: 1, mac: '01:00:5e:00:00:01', bridgePort: 29, status: 3), // جماعيّ
          FdbRow(fdbId: 1, mac: '00:00:00:00:00:00', bridgePort: 27, status: 3), // صفريّ
          FdbRow(fdbId: 1, mac: '50:3e:aa:10:11:12', bridgePort: 29, status: 3),
        ],
        targets: targets,
        complete: true,
      );
      expect(f.macsByIfIndex, {
        29: ['50:3e:aa:10:11:12'],
      });
    });
  });

  group('BDCOM وكلّ جدول ربطٍ يضمّ ONU ⇒ الإسناد عبر الجدول وحده كما كان حرفاً', () {
    test('منفذٌ ليس في الجدول يساوي فهرس ONU ⇒ لا إسناد (لا يُفترض bridgePort = ifIndex)', () {
      final f = BridgeFdb.build(
        bridgePortToIfIndex: const {7: 97, 9: 166, 3: 34},
        rows: const [
          FdbRow(fdbId: 12, mac: '02:10:00:00:00:01', bridgePort: 7, status: 3),
          FdbRow(fdbId: 12, mac: '02:10:00:00:00:02', bridgePort: 166, status: 3), // يساوي فهرس ONU لكنّه ليس منفذاً في الجدول
          FdbRow(fdbId: 12, mac: '02:10:00:00:00:03', bridgePort: 97, status: 3),
        ],
        targets: const {97, 166},
        complete: true,
      );
      expect(f.macsByIfIndex, {
        97: ['02:10:00:00:00:01'],
      });
    });

    test('جدولٌ يضمّ ONU واحدةً فقط يكفي لإطفاء الإسناد المباشر', () {
      final f = BridgeFdb.build(
        bridgePortToIfIndex: const {1: 1, 2: 2, 40: 28},
        rows: const [
          FdbRow(fdbId: 1, mac: '50:3e:aa:01:02:03', bridgePort: 27, status: 3),
          FdbRow(fdbId: 1, mac: '50:3e:aa:04:05:06', bridgePort: 40, status: 3),
        ],
        targets: const {27, 28},
        complete: true,
      );
      expect(f.macsByIfIndex, {
        28: ['50:3e:aa:04:05:06'],
      });
    });
  });
}

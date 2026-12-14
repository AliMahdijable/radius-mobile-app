import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/mimosa_api.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/_grade.dart';
import 'package:rad_mysvcs/services/vitals_reporter.dart';

/// ١٤ ديسمبر — «هل اكو هيج اجهزه خطا قراءاتها؟»: 15 جهاز Mimosa C5c من 200 بـ86–107° وبعضها بتنبيه «حرارة» منذ نوفمبر.
/// مدوّنة Mimosa («Mimosa Radios and Internal Temperature»): في B5-Lite/C5 الحرارة المعروضة **حرارة المعالج** وحدّها الطبيعيّ
/// دون 100°م، وفي B5/B5c/B11 حسّاس اللوحة وحدّها 80°م. فالقراءة صحيحة وحكمنا عليها بحدّ اللوحة هو الخطأ.
void main() {
  group('أيّ طرازٍ حرارته من المعالج', () {
    test('C5 وC5c وC5x وB5-Lite — بأيّ كتابة', () {
      for (final m in ['MIMOSA C5c', 'c5c', 'c5c-ptmp-hero', 'airspan-c5c', 'Mimosa C5x', 'C5', 'B5-Lite', 'b5 lite', 'B5_Lite']) {
        expect(MimosaApi.cpuTempModel(m), isTrue, reason: m);
      }
    });
    test('حسّاس اللوحة أو طرازٌ آخر أو مجهول ⇒ لا', () {
      for (final m in ['MIMOSA B5c', 'B5', 'B11', 'A5c', 'A5', 'B24', 'c50', 'xc5c1', '', null]) {
        expect(MimosaApi.cpuTempModel(m), isFalse, reason: '$m');
      }
    });
  });

  group('الحدود', () {
    test('المعالج أعلى بعشرين: 90° تحذيرٌ لا خطر، و95° خطر؛ واللوحة كما كانت', () {
      expect(Grade.temperature(79, cpuSensor: true), AppTone.success);
      expect(Grade.temperature(90, cpuSensor: true), AppTone.warning);
      expect(Grade.temperature(95, cpuSensor: true), AppTone.danger);
      expect(Grade.temperature(90), AppTone.danger);
      expect(Grade.temperature(59), AppTone.success);
      expect(Grade.temperature(null, cpuSensor: true), AppTone.neutral);
    });
  });

  group('القراءة والتنبيه', () {
    NetworkDevice dev(int id) => NetworkDevice(
          id: id,
          adminId: '1',
          name: 'سكتر $id',
          type: 'ap',
          brand: 'mimosa',
          model: 'C5c',
          ip: '10.9.2.$id',
          port: 161,
          hasCredentials: true,
          lastStatus: 'online',
          createdAt: DateTime(2026, 11, 1),
        );

    tearDown(() => MimosaApi.debugFetch = null);

    Future<ProbeResult> read(int id, String sysDescr, double temp) {
      final d = dev(id);
      NetworkDevicesApi.debugSeedCredentials(d.id, {'community': 'public'}, DateTime.now());
      MimosaApi.debugFetch = () async => MimosaStats(sysDescr: sysDescr, temperatureC: temp, totalRxPowerDbm: -58, wirelessMode: 1);
      return DeviceVitals.fetch(d, detailed: false);
    }

    test('C5c بـ90°: «حرارة المعالج» تحذيراً، والخادم يُعلَم أنّها حرارة معالج', () async {
      final r = await read(931, 'MIMOSA C5c', 90);
      final t = r.vitals.singleWhere((v) => v.value == '90');
      expect(t.label, 'حرارة المعالج');
      expect(t.tone, AppTone.warning);
      expect(r.detail.glance.tempIsCpu, isTrue);
      final reading = VitalsReporter.readingOf(931, r.detail.glance)!;
      expect([reading['temp'], reading['temp_cpu']], [90, 1]);
    });

    test('B5c بـ90°: «الحرارة» خطراً كما كانت، ولا مفتاح temp_cpu', () async {
      final r = await read(932, 'MIMOSA B5c', 90);
      final t = r.vitals.singleWhere((v) => v.value == '90');
      expect(t.label, 'الحرارة');
      expect(t.tone, AppTone.danger);
      expect(r.detail.glance.tempIsCpu, isFalse);
      final reading = VitalsReporter.readingOf(932, r.detail.glance)!;
      expect(reading['temp'], 90);
      expect(reading.containsKey('temp_cpu'), isFalse);
    });
  });
}

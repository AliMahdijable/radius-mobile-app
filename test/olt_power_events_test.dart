import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/olt_power_events.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';

/// «انقطاع كهرباء منطقة» — الكشف من سبب آخر سقوطٍ ولحظته لكلّ ONT (١٨ ديسمبر).
void main() {
  final now = DateTime.utc(2026, 12, 18, 16, 40);

  VsolOnu onu(int port, int id, {bool online = false, String? cause = 'power', DateTime? at}) => VsolOnu(
        ifIndex: (4194304000 + port * 256) * 256 + id,
        slot: 0,
        ponPort: port,
        onuId: id,
        online: online,
        technology: VsolPonTechnology.gpon,
        name: 'مشترك $port-$id',
        downCause: cause,
        lastDownAt: at,
      );

  test('الحدث الحيّ: ٢٥ مشتركاً على ستّة منافذ خلال ١٥٨ ثانية ثمّ عادوا كلّهم ⇒ حدثٌ واحد على البدالة كلّها', () {
    final start = DateTime.utc(2026, 12, 18, 15, 38, 19);
    const ports = [1, 2, 2, 2, 2, 2, 2, 3, 3, 3, 3, 3, 3, 3, 5, 6, 6, 6, 6, 6, 7, 7, 7, 7, 7];
    final onus = [
      for (var i = 0; i < ports.length; i++)
        onu(ports[i], i, online: true, at: start.add(Duration(milliseconds: (158000 * i / (ports.length - 1)).round()))),
      // بيوتٌ متفرّقة في اليوم نفسه — لا تنضمّ.
      onu(4, 40, at: DateTime.utc(2026, 12, 18, 6, 12, 48)),
      onu(5, 41, at: DateTime.utc(2026, 12, 18, 16, 15, 56)),
      onu(5, 42, at: DateTime.utc(2026, 12, 18, 16, 16, 35)),
    ];
    final ev = OltPowerEvents.detect(onus, now: now);
    expect(ev, hasLength(1));
    final e = ev.single;
    expect((e.count, e.offlineNow, e.ongoing), (25, 0, false));
    expect(e.start, start);
    expect(e.end.difference(e.start), const Duration(seconds: 158));
    expect(e.byPort, {'GPON0/1': 1, 'GPON0/2': 6, 'GPON0/3': 7, 'GPON0/5': 1, 'GPON0/6': 5, 'GPON0/7': 5});
  });

  test('اثنان معاً مصادفةٌ لا حدث، والمتباعدة لا تتسلسل، وسبب الليف أو غيره لا يُعدّ', () {
    final t = DateTime.utc(2026, 12, 18, 16, 0);
    expect(OltPowerEvents.detect([onu(5, 1, at: t), onu(5, 2, at: t.add(const Duration(seconds: 39)))], now: now), isEmpty);
    // كلّ سقوطٍ بعد سابقه بـ٤ دقائق: فجوةٌ أكبر من ثلاث ⇒ لا حدث.
    expect(OltPowerEvents.detect([for (var i = 0; i < 5; i++) onu(1, i, at: t.add(Duration(minutes: 4 * i)))], now: now),
        isEmpty);
    // الليف معاً = انقطاع ليفٍ رئيسيّ لا كهرباء.
    expect(OltPowerEvents.detect([for (var i = 0; i < 6; i++) onu(1, i, cause: 'fiber', at: t)], now: now), isEmpty);
    expect(OltPowerEvents.detect([for (var i = 0; i < 6; i++) onu(1, i, cause: null, at: t)], now: now), isEmpty);
    expect(OltPowerEvents.detect([for (var i = 0; i < 6; i++) onu(1, i)], now: now), isEmpty, reason: 'بلا لحظة سقوط');
  });

  test('الجاري الآن: نصفهم فأكثر ما زال طافياً (واثنان على الأقلّ) — وإلّا فقد عاد', () {
    final t = DateTime.utc(2026, 12, 18, 16, 20);
    final live = OltPowerEvents.detect([
      onu(3, 1, at: t),
      onu(3, 2, at: t.add(const Duration(seconds: 20))),
      onu(5, 7, at: t.add(const Duration(seconds: 70))),
      onu(5, 8, online: true, at: t.add(const Duration(seconds: 90))),
    ], now: now).single;
    expect((live.count, live.offlineNow, live.ongoing), (4, 3, true));
    final back = OltPowerEvents.detect([
      for (var i = 0; i < 10; i++) onu(2, i, online: i >= 2, at: t.add(Duration(seconds: 5 * i))),
    ], now: now).single;
    expect((back.count, back.offlineNow, back.ongoing), (10, 2, false), reason: 'اثنان من عشرة: بيتان لا منطقة');
  });

  test('المدى: العائد يُعدّ ما سقط خلال ٢٤ ساعة، والطافي الآن مهما قدم؛ والامتداد لا يتجاوز عشر دقائق؛ والأحدث أوّلاً', () {
    final old = now.subtract(const Duration(hours: 30));
    expect(OltPowerEvents.detect([for (var i = 0; i < 4; i++) onu(1, i, online: true, at: old)], now: now), isEmpty);
    expect(OltPowerEvents.detect([for (var i = 0; i < 4; i++) onu(1, i, at: old)], now: now), hasLength(1),
        reason: 'منطقةٌ بلا كهرباء منذ يوم ونصف ما زالت انقطاعاً');
    // سقوطٌ كلّ دقيقتين ونصف لثلاثين دقيقة: يُقطع عند العاشرة ⇒ حدثان فأكثر لا حدثٌ واحد.
    final t = DateTime.utc(2026, 12, 18, 10, 0);
    final chain =
        OltPowerEvents.detect([for (var i = 0; i < 13; i++) onu(1, i, at: t.add(Duration(seconds: 150 * i)))], now: now);
    expect(chain.length, greaterThanOrEqualTo(2));
    expect(chain.every((e) => e.end.difference(e.start) <= OltPowerEvents.maxSpan), isTrue);
    expect(chain.first.start.isAfter(chain.last.start), isTrue, reason: 'الأحدث أوّلاً');
  });
}

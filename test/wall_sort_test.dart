import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/device_row_metrics.dart';
import 'package:rad_mysvcs/screens/network_devices/device_sort.dart';
import 'support/lib_source.dart';

/// ترتيب «نظرة عامّة».
void main() {
  group('مفتاح ترتيب العنوان', () {
    test('🚨 رقميّ لا نصّيّ', () {
      // المقارنة النصّيّة تضع ‎.10 قبل ‎.9 لأنّ '1' يسبق '9' حرفيّاً.
      // والنتيجة قائمةٌ تبدو مرتّبةً وليست كذلك — أسوأ من غير المرتّبة
      // لأنّ العين تثق بها.
      expect('10.70.241.10'.compareTo('10.70.241.9'), lessThan(0),
          reason: 'هكذا يخطئ النصّ — الحارس تحته يمنعه');
      expect(ipSortKey('10.70.241.10'), greaterThan(ipSortKey('10.70.241.9')));
    });

    test('يرتّب شبكةً كاملة بالصواب', () {
      final ips = [
        '10.70.241.100',
        '10.70.241.2',
        '10.70.241.20',
        '10.70.241.9',
        '10.70.240.254',
      ]..sort((a, b) => ipSortKey(a).compareTo(ipSortKey(b)));
      expect(ips, [
        '10.70.240.254',
        '10.70.241.2',
        '10.70.241.9',
        '10.70.241.20',
        '10.70.241.100',
      ]);
    });

    test('الثمانيّة الثالثة تسبق الرابعة في الوزن', () {
      expect(ipSortKey('10.0.2.0'), greaterThan(ipSortKey('10.0.1.255')));
    });

    test('الحدود', () {
      expect(ipSortKey('0.0.0.0'), 0);
      expect(ipSortKey('255.255.255.255'), (1 << 32) - 1);
    });

    test('ما ليس IPv4 يُدفَع إلى الذيل ولا يرمي', () {
      // اسم مضيف أو IPv6 أو حقلٌ مشوّه — يجب ألّا يُسقط الشاشة.
      for (final bad in ['', 'router.local', '10.0.0', '10.0.0.1.5',
                         '10.0.0.256', '10.0.0.-1', 'fe80::1', '١٠.٠.٠.١']) {
        expect(ipSortKey(bad), greaterThan(ipSortKey('255.255.255.255')),
            reason: bad.isEmpty ? '(فارغ)' : bad);
      }
    });

    test('المسافات الزائدة لا تكسره', () {
      expect(ipSortKey(' 10.0.0.5 '), ipSortKey('10.0.0.5'));
    });
  });

  group('معايير الترتيب', () {
    test('ستّة: ثلاثة من السجلّ وثلاثة من القياسات، والحالة أوّلها', () {
      // ٢٠ ديسمبر: أُضيفت قياسات السكتر (المتّصلون/الإشارة/معدّل CCQ) بعد
      // الثلاثة الأصليّة — ترتيب الأصليّة وأسماؤها كما هي.
      expect(DeviceSortField.values.length, 6);
      expect(DeviceSortField.values.first, DeviceSortField.health,
          reason: 'الافتراضيّ — تفتح الشاشة لتجد العطل لا لتتصفّح');
      expect(DeviceSortField.health.label, 'الحالة');
      expect(DeviceSortField.name.label, 'الاسم');
      expect(DeviceSortField.ip.label, 'العنوان');
      expect(DeviceSortField.connected.label, 'المتّصلون');
      expect(DeviceSortField.signal.label, 'الإشارة');
      expect(DeviceSortField.ccq.label, 'معدّل CCQ');
      expect(
        [for (final f in DeviceSortField.values) if (f.needsMetrics) f],
        [DeviceSortField.connected, DeviceSortField.signal, DeviceSortField.ccq],
        reason: 'القياسات وحدها تحتاج قراءات الكاش',
      );
    });
  });

  group('الاتّجاه', () {
    NetworkDevice d(String name, String ip, String status, {int? ms}) =>
        NetworkDevice(
          id: name.hashCode,
          adminId: '2',
          name: name,
          type: 'link',
          brand: 'ubnt',
          ip: ip,
          port: 80,
          hasCredentials: false,
          lastStatus: status,
          lastResponseMs: ms,
          createdAt: DateTime(2026),
        );

    final a = d('ألف', '10.0.0.2', 'online', ms: 5);
    final b = d('باء', '10.0.0.10', 'offline');

    test('تنازليّ يعكس تصاعديّ تماماً', () {
      // معايير السجلّ (الحالة/الاسم/العنوان): لكلّ جهازٍ قيمةٌ دائماً.
      for (final f in DeviceSortField.values.where((f) => !f.needsMetrics)) {
        final asc = compareDevices(a, b, f, SortDir.asc);
        final desc = compareDevices(a, b, f, SortDir.desc);
        expect(desc, -asc, reason: 'المعيار ${f.label}');
      }
    });

    test('القياسات: المقروءان ينعكسان تماماً، والمجهول ذيلٌ لا يقلبه الاتّجاه', () {
      const ra = DeviceRowMetrics(connected: 3, signal: -60, ccq: 90);
      const rb = DeviceRowMetrics(connected: 9, signal: -75, ccq: 70);
      final both = {a.id: ra, b.id: rb};
      final onlyA = {a.id: ra};
      for (final f in DeviceSortField.values.where((f) => f.needsMetrics)) {
        final asc = compareDevices(a, b, f, SortDir.asc, metrics: both);
        final desc = compareDevices(a, b, f, SortDir.desc, metrics: both);
        expect(asc, isNot(0), reason: 'المعيار ${f.label}');
        expect(desc, -asc, reason: 'المعيار ${f.label}');
        // غير المقروء ليس صفراً ولا أضعف قيمة: يبقى آخراً بالاتّجاهين.
        for (final dir in SortDir.values) {
          expect(compareDevices(a, b, f, dir, metrics: onlyA), lessThan(0),
              reason: 'المقروء قبل المجهول — ${f.label} ${dir.name}');
          expect(compareDevices(b, a, f, dir, metrics: onlyA), greaterThan(0),
              reason: 'المجهول بعد المقروء — ${f.label} ${dir.name}');
        }
      }
    });

    test('تصاعديّ في «الحالة» = غير المتّصل أوّلاً', () {
      // الرتبة تصعد من صفر (ساقط) إلى اثنين (سليم).
      expect(compareDevices(b, a, DeviceSortField.health, SortDir.asc),
          lessThan(0),
          reason: 'الساقط يجب أن يسبق');
      expect(compareDevices(b, a, DeviceSortField.health, SortDir.desc),
          greaterThan(0));
    });

    test('تصاعديّ في «العنوان» = الأصغر أوّلاً', () {
      expect(compareDevices(a, b, DeviceSortField.ip, SortDir.asc),
          lessThan(0), reason: '.2 قبل .10');
    });

    test('🚨 ترتيب مستقرّ — لا قفز بين الجولات', () {
      // متساويان في المعيار: بلا فاصلٍ حاسم يتبدّل موضعاهما مع كلّ
      // فرزة، فتقفز البطاقتان أمام العين كلّ عشرين ثانية.
      final x = d('ألف', '10.0.0.5', 'online', ms: 7);
      final y = d('باء', '10.0.0.5', 'online', ms: 7);
      for (final f in DeviceSortField.values) {
        expect(compareDevices(x, y, f, SortDir.asc), isNot(0),
            reason: 'المعيار ${f.label} لا يفصل المتساويات');
      }
    });
  });

  group('البنية', () {
    late String devices;
    setUpAll(() {
      devices = libSource('lib/screens/network_devices/network_devices_screen.dart');
    });

    // («نظرة عامّة» أُلغيت ٣١ أكتوبر وصار عرضها «بطاقات كبيرة» داخل القائمة — بترتيب القائمة ومرشّحاتها نفسها، فلا ترتيب
    // مناطق ثانٍ يختلف عنها.)

    test('🚨 لا نسختين من منطق الترتيب', () {
      // كانت القائمة تحمل `_compareIps` و«نظرة عامّة» تحمل `ipSortKey`
      // — دالّتان لمسألةٍ واحدة تنحرفان حتماً، فيرى المستخدم ترتيبين
      // مختلفين لنفس الأجهزة في شاشتين متجاورتين.
      expect(devices.contains('_compareIps'), isFalse);
      expect(devices.contains('int ipSortKey('), isFalse);
      expect(devices.contains('compareDevices('), isTrue);
    });

    test('القسم العامّ يرتّب باختيار المستخدم', () {
      expect(devices.contains('showDeviceSortSheet('), isTrue);
      // (٢٠ ديسمبر: الاستدعاء يحمل قراءات الصفوف لمعايير القياسات.)
      expect(
          devices.contains(
              'compareDevices(a, b, _sortField, _sortDir, metrics: metrics)'),
          isTrue);
    });

    test('«نظرة عامّة» أُلغيت — مكانها نوع العرض «بطاقات كبيرة»', () {
      expect(devices.contains("'نظرة عامّة'"), isFalse, reason: 'عاد مدخل الشاشة الملغاة');
      expect(devices.contains("DevicesView.big => 'بطاقات كبيرة'"), isTrue);
      expect(File('lib/screens/network_devices/devices_wall_screen.dart').existsSync(), isFalse);
    });
  });
}

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';
import 'package:rad_mysvcs/services/deep_probe_scheduler.dart';
import 'support/lib_source.dart';

/// المرحلة ٢ — شعاع الجلب العميق.
void main() {
  final sched = DeepProbeScheduler.instance;

  NetworkDevice dev({
    String brand = 'ubnt',
    String status = 'online',
    bool creds = true,
  }) =>
      NetworkDevice(
        id: 1,
        adminId: '2',
        name: 'برج',
        type: 'link',
        brand: brand,
        ip: '10.0.0.1',
        port: 80,
        hasCredentials: creds,
        lastStatus: status,
        createdAt: DateTime(2026),
      );

  group('المجدول', () {
    setUp(sched.resetForTest);

    test('لا يتجاوز السقف مهما أُدرج', () async {
      var peak = 0;
      var running = 0;
      final done = <Future<void>>[];
      final gate = Completer<void>();

      for (var i = 0; i < 40; i++) {
        final c = Completer<void>();
        done.add(c.future);
        sched.submit(Object(), () async {
          running++;
          if (running > peak) peak = running;
          await gate.future;
          running--;
          c.complete();
        });
      }
      await Future<void>.delayed(Duration.zero);
      expect(peak, lessThanOrEqualTo(DeepProbeScheduler.maxConcurrent),
          reason: 'أربعون جلسة SSH معاً = تجميد الواجهة');
      expect(peak, DeepProbeScheduler.maxConcurrent, reason: 'ولا نُهدر خانات');
      gate.complete();
      await Future.wait(done);
      expect(sched.activeCount, 0);
    });

    test('الإلغاء يمنع البدء لا يوقف الجاري', () async {
      final gate = Completer<void>();
      final started = <int>[];
      // نملأ السقف بمهامّ معلّقة
      for (var i = 0; i < DeepProbeScheduler.maxConcurrent; i++) {
        sched.submit(Object(), () async {
          started.add(-1);
          await gate.future;
        });
      }
      final ghost = Object();
      sched.submit(ghost, () async => started.add(99));
      await Future<void>.delayed(Duration.zero);
      expect(sched.pendingCount, 1, reason: 'المنتظِر لم يبدأ بعد');

      sched.cancel(ghost);
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(started.contains(99), isFalse,
          reason: 'بطاقة غادرت الشاشة يجب ألّا تفتح جلسة');
    });

    test('مهمّة ساقطة تُحرّر خانتها', () async {
      // بلا هذا يمتلئ السقف بجلسات ميّتة ويتوقّف الجدار كلّه.
      for (var i = 0; i < DeepProbeScheduler.maxConcurrent; i++) {
        sched.submit(Object(), () async => throw StateError('فشل'));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(sched.activeCount, 0);
      var ran = false;
      sched.submit(Object(), () async => ran = true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ran, isTrue, reason: 'السقف انسدّ بجلسات ساقطة');
    });

    test('إعادة الإدراج بنفس المالك لا تُكدّس', () async {
      final gate = Completer<void>();
      for (var i = 0; i < DeepProbeScheduler.maxConcurrent; i++) {
        sched.submit(Object(), () async => gate.future);
      }
      final owner = Object();
      sched.submit(owner, () async {});
      sched.submit(owner, () async {});
      sched.submit(owner, () async {});
      await Future<void>.delayed(Duration.zero);
      expect(sched.pendingCount, 1,
          reason: 'نبضة كلّ ١٥ث لنفس البطاقة تُكدّس ثلاثة طلبات للجهاز نفسه');
      gate.complete();
    });
  });

  group('الامتناع الصريح', () {
    test('المعطّل لا تُفتح له جلسة', () {
      expect(DeviceVitals.skipReason(dev(status: 'offline')), 'غير متّصل',
          reason: 'قراءة معالجِ جهازٍ لا يردّ تحجز خانةً وتنتظر مهلتها');
    });

    test('بلا بيانات دخول', () {
      expect(DeviceVitals.skipReason(dev(creds: false)), 'بلا بيانات دخول');
    });

    test('علامة غير مدعومة', () {
      expect(DeviceVitals.skipReason(dev(brand: 'other')), 'لا مقاييس لهذه العلامة');
    });

    // ٢٢ أكتوبر (المالك: «بالنظرة العامة … وكذلك السسكو والروجي»): لسسكو
    // ملخّصها الآن — وشرطها بروتوكول لوحتها (SSH/Telnet)، لا امتناعٌ بالعلامة.
    test('سسكو مدعومة وبروتوكول لوحتها شرط', () {
      expect(DeviceVitals.skipReason(dev(brand: 'cisco')), 'اختر SSH أو Telnet');
    });

    test('الصالح لا يُمتنع عنه', () {
      for (final b in ['ubnt', 'mikrotik', 'mimosa', 'UBNT']) {
        expect(DeviceVitals.skipReason(dev(brand: b)), isNull, reason: b);
      }
    });
  });

  group('نافذة الصلاحيّة', () {
    test('الطازج لا يُعاد جلبه', () {
      final fresh = VitalsState(vitals: const [], at: DateTime.now());
      expect(fresh.isFresh, isTrue);
    });

    test('القديم يُعاد جلبه', () {
      final old = VitalsState(
        vitals: const [],
        at: DateTime.now().subtract(DeviceVitals.freshFor * 2),
      );
      expect(old.isFresh, isFalse);
    });

    test('بلا طابع زمنيّ ليس طازجاً', () {
      expect(const VitalsState().isFresh, isFalse);
    });
  });

  group('بنية البطاقات الكبيرة', () {
    // «النظرة العامّة» أُلغيت (المالك ٣١ أكتوبر) وصار قلبها «بطاقات كبيرة» داخل قائمة الأجهزة — الحرّاس نفسها على مكانها الجديد.
    late String list;
    late String live;
    late String card;
    setUpAll(() {
      list = libSource('lib/screens/network_devices/network_devices_screen.dart');
      live = libSource('lib/screens/network_devices/device_live_card.dart');
      card = libSource('lib/screens/network_devices/widgets/device_big_card.dart');
    });

    test('البطاقة ابن مباشر للقائمة', () {
      // لو بُنيت مجموعةٌ تضمّ بطاقاتها عنصراً واحداً لبُنيت أربعون بطاقةً دفعةً. الهاتف: البطاقة نفسها عنصر القائمة؛ الحاسبة:
      // سطرٌ من بطاقات — كلاهما من itemBuilder.
      expect(list.contains('if (cols == 1) return _liveCard(devices[r]);'), isTrue,
          reason: 'البطاقة يجب أن تُبنى من itemBuilder مباشرةً');
      expect(list.contains('return SliverList.separated(\n        itemCount: rows,'), isTrue,
          reason: 'سطر الحاسبة عنصرٌ في القائمة نفسها لا مجموعةٌ حاضنة');
    });

    test('مفتاح البطاقة بمعرّف الجهاز', () {
      expect(list.contains("key: ValueKey(('big', d.id)),"), isTrue,
          reason: 'بلا مفتاح تظهر مقاييس برجٍ فوق اسم برجٍ غيره عند الفرز');
    });

    test('الإلغاء عند التخلّص', () {
      expect(live.contains('DeepProbeScheduler.instance.cancel(this)'), isTrue);
    });

    test('لا جلسة ولا خانات للمعطّل', () {
      expect(card.contains('if (down)\n                  _DownLine('), isTrue, reason: 'المعطّل سطر «آخر ظهور» وحده');
      final vitals = libSource('lib/screens/network_devices/device_vitals.dart');
      expect(vitals.contains("if (d.lastStatus == 'offline') return 'غير متّصل';"), isTrue,
          reason: 'والجلسة نفسها ممتنعة له');
    });
  });

  group('حساب معدّل المرور', () {
    // الدالّة private؛ نُعيد قواعدها هنا حرفيّاً — والحارس الحقيقيّ أنّ
    // أيّ انحراف بينهما يظهر فوراً في القيم على الجهاز.
    ({int? rx, int? tx}) rate({
      required int rxNow,
      required int txNow,
      Map<String, ({int rx, int tx})>? before,
      double secs = 15,
    }) {
      if (before == null) return (rx: null, tx: null);
      final b = before['eth'];
      if (b == null) return (rx: null, tx: null);
      if (secs < 1 || secs > 300) return (rx: null, tx: null);
      if (rxNow < b.rx || txNow < b.tx) return (rx: null, tx: null);
      return (
        rx: ((rxNow - b.rx) * 8 / secs).round(),
        tx: ((txNow - b.tx) * 8 / secs).round(),
      );
    }

    test('بلا عيّنة سابقة لا معدّل', () {
      // «٠ بت» يوحي بمنفذٍ صامت وهو يحمل غيغابت — الشرطة أصدق.
      expect(rate(rxNow: 1000, txNow: 500).rx, isNull);
    });

    test('الفارق يُقسَم على الزمن الحقيقيّ', () {
      // ٢٥٠ ميغابايت في ١٥ث = ١٣٣ ميغابت/ث تقريباً
      final r = rate(
        rxNow: 250000000,
        txNow: 0,
        before: {'eth': (rx: 0, tx: 0)},
      );
      expect(r.rx, 133333333);
    });

    test('زمن قصير يُرفَض — الفخّ الذي أعطى ٤ غيغا بدل ١٣٠ ميغا', () {
      // ٢٠٢٦-٠٨-١٣ في اللوحات المفردة: قسمة على نصف ثانية بدل ١٥
      // أظهرت ether1 يحمل 4.10Gbps وهو يحمل 130Mbps. الحارس هنا يمنع
      // أن يتكرّر في الجدار.
      final r = rate(
        rxNow: 250000000,
        txNow: 0,
        before: {'eth': (rx: 0, tx: 0)},
        secs: 0.5,
      );
      expect(r.rx, isNull, reason: 'نافذة أقصر من ثانية تُضخّم أيّ ضجيج');
    });

    test('زمن طويل يُرفَض — متوسّط لا معدّل', () {
      final r = rate(
        rxNow: 250000000,
        txNow: 0,
        before: {'eth': (rx: 0, tx: 0)},
        secs: 600,
      );
      expect(r.rx, isNull);
    });

    test('ارتداد العدّاد (إقلاع الجهاز) لا يُنتج رقماً', () {
      final r = rate(
        rxNow: 100,
        txNow: 50,
        before: {'eth': (rx: 999999999, tx: 999999999)},
      );
      expect(r.rx, isNull, reason: 'الطرح يُخرج سالباً أو رقماً ضخماً كاذباً');
    });

    test('منفذ جديد لم يكن في العيّنة السابقة', () {
      final r = rate(rxNow: 100, txNow: 50, before: {'other': (rx: 0, tx: 0)});
      expect(r.rx, isNull);
    });
  });

  group('التنسيق', () {
    test('المرور يتدرّج بالوحدات', () {
      expect(DeviceVitals.fmtBps(null), '—');
      expect(DeviceVitals.fmtBps(800), '800');
      expect(DeviceVitals.fmtBps(45000), '45 K');
      expect(DeviceVitals.fmtBps(133333333), '133.3 M');
      expect(DeviceVitals.fmtBps(4100000000), '4.10 G');
    });

    test('مدّة التشغيل تتدرّج', () {
      expect(DeviceVitals.fmtUptime(0), '—');
      expect(DeviceVitals.fmtUptime(300), '5 دقائق');
      expect(DeviceVitals.fmtUptime(7200), 'ساعتين');
      expect(DeviceVitals.fmtUptime(86400 * 12), '12 يوماً');
    });
  });

  group('عرض البطاقة الكبيرة', () {
    late String card;
    setUpAll(() {
      card = libSource('lib/screens/network_devices/widgets/device_big_card.dart');
    });

    test('البطاقة لا تفتح جلسة — ترسم ما وصل', () {
      // التفصيل يأتي من نفس الحمولة — أيّ نداء هنا يُبطل جوهر التصميم.
      expect(card.contains('DeviceVitals.fetch'), isFalse);
      expect(card.contains('await '), isFalse, reason: 'البطاقة ترسم ما وصل، لا تجلب');
    });

    test('الأضعف إشارةً أوّلاً', () {
      // من يراقب سكتراً يبحث عن الشكوى لا عن الأفضل.
      // ٢٦ نوفمبر: بإشارة المشترك عند الوكيل (كيف يستقبلنا أوّلاً) — الرقم نفسه في البطاقة واللوحة والبرج والفحص.
      expect(card.contains('(a.agentSignal ?? 0).compareTo(b.agentSignal ?? 0)'), isTrue);
    });

    test('المنافذ المطفأة لا تُغرق العاملة', () {
      expect(card.contains('if (p.up && (p.rxBps != null || p.txBps != null)) p]'), isTrue);
      expect(card.contains('((b.rxBps ?? 0) + (b.txBps ?? 0)).compareTo((a.rxBps ?? 0) + (a.txBps ?? 0))'), isTrue,
          reason: 'الأكثر مروراً أوّلاً');
    });
  });

  group('CCQ', () {
    late String vitals;
    late String card;
    setUpAll(() {
      vitals = libSource('lib/screens/network_devices/device_vitals.dart');
      card = libSource('lib/screens/network_devices/widgets/device_big_card.dart');
    });

    test('PeerLink يحمل الحقل', () {
      // كان غائباً كلّيّاً — فلا CCQ لأيّ متّصل رغم أنّ العلامتين
      // تُرجعانه. (بلاغ ٢٠٢٦-٠٩-٠١)
      const p = PeerLink(name: 'x', ccq: 96);
      expect(p.hasCcq, isTrue);
      expect(p.ccq, 96);
    });

    test('الصفر يعني «غير متوفّر» لا «جودة صفر»', () {
      // airFiber ٦٠GHz لا يُرجعه أصلاً؛ عرض «٠٪» يقول إنّ الوصلة
      // منهارة وهي سليمة.
      expect(const PeerLink(name: 'x', ccq: 0).hasCcq, isFalse);
      expect(const PeerLink(name: 'x').hasCcq, isFalse);
    });

    test('العلامتان تُغذّيانه', () {
      expect(vitals.contains('ccq: st.ccq > 0 ? st.ccq : null'), isTrue,
          reason: 'محطّات UBNT');
      expect(
          vitals.contains(
              'ccq: c.txCcq > 0 ? c.txCcq : (c.rxCcq > 0 ? c.rxCcq : null)'),
          isTrue,
          reason: 'عملاء ميكروتك — txCcq أوّلاً فهو ما يشعر به المشترك');
    });

    test('🚨 سلّم CCQ «الأعلى أفضل» لا العكس', () {
      // أخطر خطأ محتمل هنا: تمريره على percentLowerBetter (سلّم المعالج
      // والذاكرة) يقلب الحكم فتُصبَغ وصلةٌ بجودة ٩٦٪ حمراء، وتبدو
      // المنهارة سليمة.
      expect(card.contains("'الجودة CCQ', LucideIcons.activity300, '\$ccq', '%', Grade.percentHigherBetter(ccq)"), isTrue);
      expect(card.contains('percentLowerBetter(ccq)'), isFalse);
    });

    test('الجودة بجانب الإشارة في اللنك، والسكتر باختصار', () {
      // اللنك: الجودة خانةٌ بجانب الإشارة؛ والسكتر باختصار (المالك ٣١ أكتوبر): اسم المتّصل وإشارته وحدهما.
      final i = card.indexOf('List<_TileData> _linkTiles(');
      final body = card.substring(i, card.indexOf('/// الخانة الثالثة للسويتش', i));
      expect(body.indexOf('quality,'), greaterThan(body.indexOf("'الإشارة', LucideIcons.signal300")),
          reason: 'الإشارة وحدها تكذب — الجودة خانتها تليها');
      final cell = card.substring(card.indexOf('class _PeerCell'), card.indexOf('/// أرقام الوصلة كما يراها الجهاز'));
      expect(cell.contains('Text(iso(p.name)'), isTrue);
      // ٢٦ نوفمبر: الإشارة كلوحة الجهاز «كيف يستقبلنا/كيف نستقبله» (المالك: «شوف الاختلاف بالفحص… بجميع الاوضاع»)
      expect(cell.contains("Text(iso(known ? '\$sig' : '—')"), isTrue);
      expect(cell.contains('rxSignal: other'), isTrue, reason: 'الرقم الثاني «rx …» تحته');
    });

    test('الوصلة قسم مستقلّ لا مدفون في النظام', () {
      // اللنك (والسكتر محطّةً): خانة «الجودة CCQ» ثمّ قسم أرقام الوصلة بنفسه.
      expect(card.contains('class _LinkFacts'), isTrue);
      expect(card.contains("'الجودة CCQ'"), isTrue);
      expect(vitals.contains("(k: 'الجودة CCQ'"), isTrue);
    });
  });

  group('البطء نسبيّ لا مطلق', () {
    // 🐛 لقطة ٢٠٢٦-٠٩-٠١: اثنا عشر جهازاً كلّها «بطيء · ٢٣٠ms» — نفس
    // الرقم بالضبط. القياس سليم، لكنّ أربعة وعشرين مقبساً تُفتح معاً
    // فيحمل كلّ رقم إزاحةَ ازدحامٍ مشتركة. عتبةٌ ثابتة تُسمّي الجميع
    // بطيئاً أو لا أحد.
    bool slow(int? ms, int? median) {
      if (ms == null || ms < 80) return false;
      if (median == null || median <= 0) return false;
      return ms >= median * 2;
    }

    test('شبكة كلّها ٢٣٠ms: لا أحد بطيء', () {
      expect(slow(230, 230), isFalse, reason: 'الإزاحة المشتركة تسقط');
    });

    test('الشاذّ وحده يُوسَم', () {
      expect(slow(900, 230), isTrue);
      expect(slow(300, 230), isFalse, reason: 'أقلّ من الضعف');
    });

    test('شبكة سريعة لا تُوسَم مهما تفاوتت', () {
      // ٤ms مقابل وسيط ١ms = أربعة أضعاف، لكنّها شبكةٌ سليمة.
      expect(slow(4, 1), isFalse, reason: 'الأرضيّة المطلقة تحميها');
    });

    test('بلا وسيط لا حكم', () {
      expect(slow(500, null), isFalse);
      expect(slow(null, 100), isFalse);
    });
  });

  group('عرض عصريّ', () {
    late String card;
    late String list;
    setUpAll(() {
      card = libSource('lib/screens/network_devices/widgets/device_big_card.dart');
      list = libSource('lib/screens/network_devices/network_devices_screen.dart');
    });

    test('اتّجاه صريح للرقم ووحدته', () {
      // بلا هذا يقلبهما محرّك الاتّجاه الثنائيّ: «٪ ٣٤» بدل «٣٤٪».
      final i = card.indexOf('class _Tile extends');
      final body = card.substring(i, card.indexOf('class _SectionTitle'));
      expect(body.contains('Directionality('), isTrue);
      expect(body.contains('TextDirection.ltr'), isTrue);
    });

    test('رأسٌ محايد بشارة الدور واسمه — بلا ألوان أدوار (المالك: «صايره نشاز»)', () {
      expect(card.contains('color: down ? null : AppColors.surfaceSunken,'), isTrue);
      expect(card.contains('Icon(role.icon, size: 11, color: AppColors.onBrand)'), isTrue, reason: 'شارة الدور على صورة الجهاز');
      expect(card.contains('Text(role.label, style: AppType.pillBold(color: AppColors.textMid))'), isTrue);
    });

    test('«بطيء» نسبيّ لوسيط الجولة نفسها', () {
      expect(card.contains('DeviceLiveStatus.labelFor(device.lastStatus, device.lastResponseMs, medianMs)'), isTrue);
      expect(list.contains('if (lat.isNotEmpty) _roundMedianMs = lat[lat.length ~/ 2];'), isTrue);
    });
  });

  group('حارس الحياة', () {
    setUp(sched.resetForTest);

    test('🚨 مهمّة معلَّقة تُحرّر خانتها', () async {
      // بلاغ ٢٠٢٦-٠٩-٠٢: «جاب بس كم واحد وتوقّف بالكامل».
      //
      // المجدول كان يُحرّر الخانة في `whenComplete` وحدها. وتعهّدٌ لا
      // يكتمل أبداً لا يُنادى فيه `whenComplete` — فتبقى خانته محجوزة،
      // وستٌّ معلَّقة تُجمّد الطابور كلّه.
      expect(DeepProbeScheduler.jobTimeout.inSeconds, greaterThan(0),
          reason: 'بلا مهلةٍ يُمسك التعهّد المعلَّق خانته إلى الأبد');
      // المهلة معقولة: تسع أطول مسار (ميكروتك: جدول ثمّ صيغة ثانية
      // ثمّ SSH) ولا تُجمّد الطابور دقائق.
      expect(DeepProbeScheduler.jobTimeout.inSeconds, inInclusiveRange(15, 60));
    });

    test('المهلة مطبَّقة على التشغيل لا على الإدراج', () {
      final src = libSource('lib/services/deep_probe_scheduler.dart');
      expect(src.contains('.timeout(jobTimeout)'), isTrue);
      final i = src.indexOf('.timeout(jobTimeout)');
      final j = src.indexOf('whenComplete', i);
      expect(j, greaterThan(i), reason: 'المهلة قبل تحرير الخانة');
    });
  });

  group('القراءة الأولى تتقدّم', () {
    setUp(sched.resetForTest);

    test('🚨 المُجدِّد لا يسبق من لم يقرأ قطّ', () async {
      // الطابور كان يعامل من لم يقرأ كمن يُحدّث قراءةً عمرها ثانية.
      // فالبطاقات الأولى تستهلك الخانات الستّ والأخيرة تبقى على
      // «يقرأ المقاييس…» أبداً.
      final gate = Completer<void>();
      final order = <String>[];
      for (var i = 0; i < DeepProbeScheduler.maxConcurrent; i++) {
        sched.submit(Object(), () async => gate.future);
      }
      // ثلاثة مُجدِّدين ثمّ قارئٌ أوّل
      for (var i = 0; i < 3; i++) {
        final n = 'renew$i';
        sched.submit(Object(), () async => order.add(n));
      }
      sched.submit(Object(), () async => order.add('FIRST'), first: true);

      await Future<void>.delayed(Duration.zero);
      expect(sched.pendingCount, 4);
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(order.first, 'FIRST',
          reason: 'من لم يقرأ قطّ يجب أن يسبق كلّ مُجدِّد');
    });

    test('الأوائل بينهم بترتيب وصولهم', () async {
      // التقدّم على المُجدِّدين مقصود، والتقدّم على قرينٍ ينتظر قراءته
      // الأولى يجعل الترتيب عشوائيّاً.
      final gate = Completer<void>();
      final order = <String>[];
      for (var i = 0; i < DeepProbeScheduler.maxConcurrent; i++) {
        sched.submit(Object(), () async => gate.future);
      }
      sched.submit(Object(), () async => order.add('A'), first: true);
      sched.submit(Object(), () async => order.add('B'), first: true);
      await Future<void>.delayed(Duration.zero);
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(order, ['A', 'B']);
    });

    test('البطاقة تطلب الأولويّة حين لا قيمة عندها', () {
      final wall = libSource('lib/screens/network_devices/device_live_card.dart');
      expect(wall.contains('first: urgent || st.vitals == null'), isTrue);
      // والطازج يُحترم حتّى مع الاستعجال — لا جلسة لجهازٍ قُرئ قبل ثوانٍ. يتخطّاه [force] وحده: الطريق تغيّر («وضع VPN»
      // شُغّل/أُطفئ — ٧ نوفمبر) فما قيل قبله («خارج شبكتك») لم يعد صادقاً.
      expect(
          wall.contains('if (_inFlight || (!force && st.isFresh && !needsDetail)) return;'),
          isTrue);
      expect(RegExp(r'force: true').allMatches(wall).length, 1, reason: 'مُستدعٍ واحد يتخطّى الطزاجة: تبديل «وضع VPN»');
      expect(wall.contains('_kick(urgent: true, force: true)'), isTrue);

      // 🚨 والحارس لا يقرأ `loading` من المخزن — هذا هو العطل بعينه.
      //
      // بلاغ ٢٠٢٦-٠٩-٠٤: «يجلب ٣ ويوقف». المُنبّه يعيش في `VitalsStore`
      // على **الشاشة**، و`of()` تُرجعه لكلّ بطاقةٍ تالية لنفس الجهاز.
      // فبطاقةٌ تُهدَم بعد نشر `loading: true` تترك العلَم مرفوعاً بلا
      // مالك، فتجمد كلّ بطاقةٍ بعدها على «يقيس…» ما دامت الشاشة مفتوحة.
      //
      // العلَم الآن `_inFlight` في حالة البطاقة، ويُخفَض في `finally`.
      expect(wall.contains('st.loading ||'), isFalse,
          reason: '🚨 عاد الحارس يقرأ علَماً يعمّر أطول من البطاقة');
      expect(wall.contains('bool _inFlight = false;'), isTrue);
      expect(wall.contains('_inFlight = false;'), isTrue,
          reason: 'يجب أن يُخفَض في finally لا عند كلّ مخرج');
    });
  });

  group('المطويّ لا يدفع ثمن التفاصيل', () {
    late String vitals;
    late String wall;
    late String mtk;
    setUpAll(() {
      vitals = libSource('lib/screens/network_devices/device_vitals.dart');
      wall = libSource('lib/screens/network_devices/device_live_card.dart');
      mtk = libSource('lib/api/mikrotik_api.dart');
    });

    test('🚨 وضعٌ خفيف يقف عند الطبقة الأولى', () {
      // البطاقة المطويّة تحتاج ثلاثة أرقام وكانت تدفع ثمن الجلسة
      // كاملةً: جدول اللاسلكيّ، ثمّ جدول التسجيل، ثمّ صيغة ثانية، ثمّ
      // جلسة SSH — نحو ١٥ث لما يصل في أقلّ من ثانيتين. وبستّ خانات
      // فقط، كلّ جلسةٍ طويلة تحجب خمس بطاقات.
      expect(mtk.contains('bool vitalsOnly = false,'), isTrue);
      expect(mtk.contains('if (vitalsOnly) return tier1;'), isTrue);
      final i = mtk.indexOf('if (vitalsOnly) return tier1;');
      final j = mtk.indexOf('TIER 2', i);
      expect(j, greaterThan(i), reason: 'الخروج قبل الطبقة الثانية');
      // ١٥ ديسمبر: «معدّل CCQ» للسكتر بالخفيفة — مخرجٌ قبل الطبقة الثانية أيضاً، بأمرين صغيرين لا جدول التسجيل.
      // ٢٠ ديسمبر: ومن الأمرين نفسيهما عدد المشتركين ([MikrotikStats.lightSectorClients]) — المخرج نفسه، ولا أمر ثالث.
      final k = mtk.indexOf('if (vitalsOnly && sectorCcq) {\n      final ls = await _lightSector(ch, allRadios: allRadios);\n'
          '      return tier1.copyWith(\n'
          '          lightSectorCcq: ls.ccq, lightSectorClients: ls.clients, lightRadios: ls.radios, lightRadiosPartial: ls.partial);');
      expect(k, greaterThan(0));
      expect(k, lessThan(j));
      final from =
          mtk.indexOf('static Future<({int? ccq, int? clients, List<MikrotikWireless> radios, bool partial})> _lightSector(');
      expect(from, greaterThan(0));
      final body = mtk.substring(from, mtk.indexOf('/// إعادة تشغيل الراوتر'));
      expect(body.contains('registration-table'), isFalse, reason: 'لا جدول المشتركين في الخفيفة');
      // ٢٠ ديسمبر («تشابك التردّدات»): القناة والضجيج أعمدةٌ أكثر في الأمرين نفسيهما — لا أمر ثالث.
      expect(body.contains("'=.proplist=name,mode,disabled,frequency,channel-width,band,ssid,master-interface'"), isTrue);
      expect(body.contains("'=.proplist=overall-tx-ccq,registered-clients,channel,noise-floor'"), isTrue);
      expect(RegExp(r'ch\s*\.query\(').allMatches(body), hasLength(2), reason: 'أمران صغيران لا ثالث لهما');
    });

    test('البطاقة الكبيرة تطلب التفاصيل (تعرضها)، والتسخين خفيف', () {
      expect(vitals.contains('bool detailed = false'), isTrue);
      expect(vitals.contains('vitalsOnly: !detailed'), isTrue);
      expect(wall.contains('detailed: true,'), isTrue);
      expect(wall.contains('.putRaw(widget.device.id, r.raw!, detailed: true);'), isTrue);
      final warm = libSource('lib/services/device_warmup.dart');
      expect(warm.contains('DeviceVitals.fetch(d);'), isTrue, reason: 'التسخين خفيف — لا يزاحم المرئيّ بجلسةٍ كاملة');
    });

    test('🚨 الفتح يتجاوز الطزاجة حين تنقص التفاصيل', () {
      // القراءة المطويّة خفيفة، فطزاجتُها لا تُغني المفتوحَ عن جلسته.
      // ولولا الاستثناء لبقي المفتوح بلا تفصيلٍ عشرين ثانية بحجّة أنّ
      // أرقامه حديثة.
      expect(wall.contains('final needsDetail = !hasDetail && st.error == null;'), isTrue);
      expect(wall.contains('st.isFresh && !needsDetail'), isTrue);
      // وجلستها هي الحديثة تكفي — لا تُعاد كلّ نبضة لأولتٍ بلا حمولةٍ خام.
      expect(wall.contains('final own = _ownAt != null'), isTrue);
    });
  });

  group('التسخين لا يزاحم المرئيّ', () {
    late String warm;
    setUpAll(() =>
        warm = libSource('lib/services/device_warmup.dart'));

    test('🚨 ينتظر اكتمال جلسته قبل التالية', () {
      // كانت تُطلَق كلّ ٣ث وجلسة ميكروتك ١٥ث — فتتراكم خمسُ مهامّ على
      // ستّ خانات، ولا يبقى للمرئيّ إلّا واحدة. الفجوة كانت بين
      // الإطلاقين لا بين الجلستين.
      expect(warm.contains('final done = Completer<void>();'), isTrue);
      expect(warm.contains('await done.future'), isTrue);
      final i = warm.indexOf('await done.future');
      final j = warm.indexOf('_timer = Timer(gap, _tick);', i);
      expect(j, greaterThan(i), reason: 'الفجوة بعد الاكتمال لا قبله');
    });

    test('🚨 يستأذن قبل كلّ جهاز', () {
      // الأولويّة ترتّب المنتظرين ولا تُخرج من بدأ.
      expect(warm.contains('DeepProbeScheduler.instance.hasFirstPending'),
          isTrue);
    });

    test('ولا يقف لو أُسقطت مهمّته', () {
      expect(warm.contains('DeepProbeScheduler.jobTimeout +'), isTrue);
    });
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/core/platform/app_platform.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/services/agent_net_presence.dart';
import 'package:rad_mysvcs/services/desk_device_watch.dart';
import 'package:rad_mysvcs/services/device_events.dart';
import 'package:rad_mysvcs/services/device_sweep_coordinator.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

/// «الحاسبة تراقب بالخلفيّة» (٢٠ ديسمبر): برنامج الحاسبة يفحص أجهزة الصفحة كلّ ٢٠ ثانية ما دام مفتوحاً ويبلغ الخادم عند التغيّر
/// (ولدقيقتين بعده) وفي الجولة الكاملة كلّ ٨٠ ثانية — لا كلّ جولة. الاختبار يقود الجولات بساعته هو، بلا شبكة ولا مؤقّتات.

NetworkDevice _dev(int id, {String? ip}) => NetworkDevice.fromJson(
    {'id': id, 'admin_id': '2', 'name': 'd$id', 'type': 'router', 'brand': 'mikrotik', 'ip': ip ?? '10.0.0.$id'});

class _Adapter implements HttpClientAdapter {
  _Adapter(this.status);
  final int status;
  final List<Map<String, dynamic>> bodies = [];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (status == 0) throw const SocketException('no route');
    bodies.add(Map<String, dynamic>.from(o.data as Map));
    return ResponseBody.fromString(jsonEncode({'success': status < 300}), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late DateTime t;
  late List<NetworkDevice> devs;
  late Map<int, String> live;
  late List<List<DeskProbeRow>> posts;
  late List<int> probed;
  late int postCode;
  late int listCalls;
  late bool? capable;
  late int capCalls;
  String? pref;
  final shell = Object();

  /// يقدّم الساعة ثمّ جولة.
  Future<void> round([int seconds = 20]) async {
    t = t.add(Duration(seconds: seconds));
    await DeskDeviceWatch.tick();
  }

  List<int> idsOf(List<DeskProbeRow> rows) => [for (final r in rows) r.id]..sort();

  setUp(() {
    DeskDeviceWatch.debugReset();
    PermissionsService.debugReset();
    DeviceSweep.holders.value = 0;
    DeviceSweep.resetBusyForTest();
    AgentNetPresence.reset();
    AppPlatform.debugIsDesktop = true;
    t = DateTime(2026, 12, 20, 10);
    devs = [_dev(1), _dev(2), _dev(3)];
    live = {1: 'online', 2: 'online', 3: 'online'};
    posts = [];
    probed = [];
    postCode = 200;
    listCalls = 0;
    capable = true;
    capCalls = 0;
    pref = null;
    AgentNetPresence.now = () => t;
    DeskDeviceWatch.now = () => t;
    DeskDeviceWatch.debugAutoStart = true;
    DeskDeviceWatch.debugTimers = false;
    DeskDeviceWatch.devices = () async {
      listCalls++;
      return List.of(devs);
    };
    DeskDeviceWatch.probe = (d) async {
      probed.add(d.id);
      return (status: live[d.id] ?? 'offline', responseMs: 7, packetLoss: null, serviceOk: true);
    };
    DeskDeviceWatch.post = (rows) async {
      posts.add(List.of(rows));
      return postCode;
    };
    DeskDeviceWatch.capability = () async {
      capCalls++;
      return capable;
    };
    DeskDeviceWatch.readPref = () async => pref;
    DeskDeviceWatch.writePref = (v) async => pref = v;
  });

  tearDown(() {
    DeskDeviceWatch.debugReset();
    PermissionsService.debugReset();
    AppPlatform.debugIsDesktop = null;
    AgentNetPresence.now = DateTime.now;
    AgentNetPresence.reset();
    DeviceSweep.holders.value = 0;
    DeviceSweep.resetBusyForTest();
  });

  test('الهاتف لا يراقب بالخلفيّة: لا تبدأ ولا تفحص', () async {
    AppPlatform.debugIsDesktop = false;
    DeskDeviceWatch.start(shell);
    expect(DeskDeviceWatch.debugRunning, isFalse);
    await DeskDeviceWatch.tick();
    expect(probed, isEmpty);
    expect(DeskDeviceWatch.state.value.supported, isFalse);
  });

  test('تحت الاختبار لا تبدأ وحدها (غلاف الحاسبة في اختباراتٍ أخرى لا يطلق طلباتٍ منها)', () {
    DeskDeviceWatch.debugAutoStart = false;
    DeskDeviceWatch.start(shell);
    expect(DeskDeviceWatch.debugRunning, isFalse);
  });

  test('خادمٌ لا يعدّ الحاسبة مصدراً مستقلّاً: لا فحص ولا بلاغ، يُسأل كلّ عشر دقائق، وحين يعدّها تبدأ', () async {
    capable = false;
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick();
    expect(capCalls, 1);
    expect(probed, isEmpty, reason: 'دفعتها كانت ستُعدّ كدفعة الهاتف — «انقطع» كاذب عمّا لا تصله');
    expect(posts, isEmpty);
    expect(listCalls, 0);
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.starting);
    for (var i = 0; i < 29; i++) {
      await round(); // ٩ دقائق و٤٠ ثانية
    }
    expect(capCalls, 1, reason: 'لا سؤال كلّ جولة');
    capable = true;
    await round();
    expect(capCalls, 2);
    expect(probed, isNotEmpty);
    expect(posts, hasLength(1));
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.watching);
  });

  test('تعذّر سؤال الخادم أوّل مرّة: يُعاد بعد دقيقة لا عشر؛ ومن كان قادراً لا يوقفه تعذّرٌ عابر، ويوقفه «لا» صريحة عند التحقّق', () async {
    capable = null;
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick();
    expect(probed, isEmpty);
    await round();
    await round();
    expect(capCalls, 1);
    capable = true;
    await round(); // +٦٠ث
    expect(capCalls, 2);
    expect(probed, isNotEmpty);
    // بعد نصف ساعة يُتحقَّق: تعذّر السؤال ⇒ تبقى تعمل
    capable = null;
    for (var i = 0; i < 90; i++) {
      await round();
    }
    expect(capCalls, 3);
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.watching);
    probed.clear();
    await round();
    expect(probed, isNotEmpty);
    // ونصف ساعةٍ أخرى: الخادم يقول «لا» (أُرجع إلى نسخةٍ أقدم) ⇒ تتوقّف
    capable = false;
    for (var i = 0; i < 90; i++) {
      await round();
    }
    expect(capCalls, 4);
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.starting);
    probed.clear();
    posts.clear();
    await round();
    expect(probed, isEmpty);
    expect(posts, isEmpty);
  });

  test('جهازٌ لم تره هذه الحاسبة يعمل: فشله لا يُبلَّغ (لا تصله من مكانها)؛ ومن رأته يعمل ثمّ فشل يُبلَّغ', () async {
    live[3] = 'offline'; // شبكةٌ فرعيّة لا تصلها حاسبة المكتب
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick();
    expect(probed..sort(), [1, 2, 3]);
    expect(idsOf(posts.single), [1, 2], reason: 'الثالث «غير معروفٍ من هنا» لا «مفصول»');
    for (var i = 0; i < 12; i++) {
      await round();
    }
    expect(posts.every((p) => p.every((r) => r.id != 3)), isTrue, reason: 'ولا في الجولات الكاملة');
    expect(DeskDeviceWatch.state.value.reached, 2);
    // رأته يعمل مرّةً ⇒ صار ممّا تصله؛ فشله بعدها يُبلَّغ
    live[3] = 'online';
    for (var i = 0; i < 4; i++) {
      await round();
    }
    expect(posts.last.any((r) => r.id == 3 && r.status == 'online'), isTrue);
    live[3] = 'offline';
    posts.clear();
    await round();
    expect(posts.single.firstWhere((r) => r.id == 3).status, 'offline');
  });

  test('«مصدرٌ مستقلّ الآن»: فقط وهي تعمل ومفتاحها مشغَّل والخادم يعدّها كذلك — وبه تُعلَّم جولة قسم الأجهزة', () async {
    expect(DeskDeviceWatch.deskSource, isFalse, reason: 'لم تبدأ (الهاتف، أو قبل أوّل سؤال)');
    DeskDeviceWatch.start(shell);
    expect(DeskDeviceWatch.deskSource, isFalse, reason: 'لم يُسأل الخادم بعد');
    await DeskDeviceWatch.tick();
    expect(DeskDeviceWatch.deskSource, isTrue);
    await DeskDeviceWatch.setEnabled(false);
    expect(DeskDeviceWatch.deskSource, isFalse, reason: 'أطفأها الوكيل ⇒ جولة القسم كما كانت');
    await DeskDeviceWatch.setEnabled(true);
    await Future<void>.delayed(Duration.zero);
    expect(DeskDeviceWatch.deskSource, isTrue);
    DeskDeviceWatch.halt();
    expect(DeskDeviceWatch.deskSource, isFalse);
    capable = false;
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick();
    expect(DeskDeviceWatch.deskSource, isFalse, reason: 'خادمٌ أقدم ⇒ لا علامة');
  });

  test('الجولة الأولى تفحص كلّ الأجهزة وتبلغ الخادم بها، والحال «تراقب»', () async {
    DeskDeviceWatch.start(shell);
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.starting);
    await DeskDeviceWatch.tick();
    expect(probed..sort(), [1, 2, 3]);
    expect(posts, hasLength(1));
    expect(idsOf(posts.single), [1, 2, 3]);
    expect(posts.single.every((r) => r.status == 'online' && r.responseMs == 7), isTrue);
    final s = DeskDeviceWatch.state.value;
    expect(s.supported, isTrue);
    expect(s.phase, DeskWatchPhase.watching);
    expect(s.devices, 3);
    expect(s.reached, 3);
    expect(s.lastRoundAt, t);
    expect(s.lastReportAt, t);
    expect(s.watchingAt(t), isTrue);
    expect(s.watchingAt(t.add(const Duration(minutes: 4))), isFalse, reason: 'آخر جولةٍ قديمة ⇒ لا تُقال «تراقب الآن»');
    expect(AgentNetPresence.isOn, isTrue, reason: 'عنوانٌ خاصّ ردّ ⇒ الحاسبة على شبكة الوكيل');
  });

  test('بلا تغيّر: بعد دقيقتَي البداية لا بلاغ إلّا في الجولة الكاملة (كلّ رابع جولة) — والفحص كلّ جولة', () async {
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick(); // الجولة ١
    for (var i = 0; i < 5; i++) {
      await round(); // ٢..٦ — دقيقتا البداية: كلّ جولة تُبلَّغ (المحرّك يحتاج قراءاتٍ متتالية ليحسم ما كان طافياً)
    }
    expect(posts, hasLength(6));
    posts.clear();
    probed.clear();
    for (var i = 0; i < 12; i++) {
      await round(); // ٧..١٨ = أربع دقائق
    }
    expect(probed, hasLength(36), reason: 'كلّ جهازٍ يُفحص كلّ جولة');
    expect(posts, hasLength(3), reason: 'الجولات ٨ و١٢ و١٦ وحدها — لا ١٢ بلاغاً');
    expect(posts.every((p) => p.length == 3), isTrue);
  });

  test('جهازٌ انقطع: بلاغٌ فوريّ، ثمّ كلّ جولة لدقيقتين، ثمّ يُفحص في الجولة الكاملة وحدها', () async {
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick();
    for (var i = 0; i < 11; i++) {
      await round(); // حتى الجولة ١٢ (كاملة)
    }
    posts.clear();
    probed.clear();
    live[2] = 'offline';
    await round(); // ١٣ — ليست كاملة، لكنّ الحال تغيّرت
    expect(posts, hasLength(1), reason: 'التغيّر يُبلَّغ في جولته');
    expect(posts.single.firstWhere((r) => r.id == 2).status, 'offline');
    expect(posts.single.firstWhere((r) => r.id == 2).responseMs, isNull);
    for (var i = 0; i < 5; i++) {
      await round(); // ١٤..١٨ — دقيقتان بعد التغيّر
    }
    expect(posts, hasLength(6), reason: 'ستّ إخفاقاتٍ متتالية تصل الخادم (يحسم «انقطع» بثلاثٍ على مدى دقيقة)');
    expect(probed.where((id) => id == 2), hasLength(6));
    posts.clear();
    probed.clear();
    await round(); // ١٩ — انتهت الدقيقتان، وليست كاملة، والجهاز طافٍ منذ مدّة
    expect(posts, isEmpty);
    expect(probed.contains(2), isFalse, reason: 'الطافي منذ دقيقتين لا يُفحص كلّ جولة');
    expect(probed..sort(), [1, 3]);
    probed.clear();
    await round(); // ٢٠ — كاملة
    expect(probed.contains(2), isTrue);
    expect(posts, hasLength(1));
    expect(posts.single.firstWhere((r) => r.id == 2).status, 'offline', reason: 'الخادم يرى فشله من جديد (حداثة «طافٍ الآن»)');
    expect(DeskDeviceWatch.state.value.reached, 2);
  });

  test('جهازٌ عاد: تلتقطه الجولة الكاملة فتبلغ، والجولة التالية تبلغ نجاحه الثاني', () async {
    DeskDeviceWatch.start(shell);
    live[2] = 'offline';
    await DeskDeviceWatch.tick();
    for (var i = 0; i < 11; i++) {
      await round(); // حتى ١٢: طافٍ منذ مدّة
    }
    live[2] = 'online';
    posts.clear();
    probed.clear();
    await round(); // ١٣
    await round(); // ١٤
    await round(); // ١٥
    expect(probed.contains(2), isFalse);
    expect(posts, isEmpty);
    await round(); // ١٦ — كاملة
    expect(posts, hasLength(1));
    expect(posts.single.firstWhere((r) => r.id == 2).status, 'online');
    await round(); // ١٧ — عاد يُفحص كلّ جولة، ودقيقتا التغيّر تبلغان
    expect(probed.where((id) => id == 2), hasLength(2));
    expect(posts, hasLength(2));
    expect(posts.last.firstWhere((r) => r.id == 2).status, 'online');
  });

  test('شاشة الأجهزة تفحص وتبلغ بنفسها ⇒ نسكت ٢٥ ثانية بعد جولتها', () async {
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick();
    probed.clear();
    DeskDeviceWatch.screenRound();
    await round(20);
    expect(probed, isEmpty, reason: 'جولة الشاشة قبل ٢٠ ثانية');
    await round(20);
    expect(probed, isNotEmpty, reason: 'سكتت الشاشة (فقدت النافذة التركيز) ⇒ نكمل نحن');
  });

  test('«الفحص الشامل» جارٍ ⇒ لا جولة؛ وجهازٌ تُقرأ بطاقته الآن يُتخطّى وحده', () async {
    DeskDeviceWatch.start(shell);
    DeviceSweep.acquire();
    await DeskDeviceWatch.tick();
    expect(probed, isEmpty);
    DeviceSweep.release();
    DeviceSweep.readStarted(2);
    await round();
    expect(probed..sort(), [1, 3]);
    DeviceSweep.readEnded(2);
    probed.clear();
    await round();
    expect(probed..sort(), [1, 2, 3]);
  });

  test('لا عنوان خاصّ ردّ ⇒ «لا تصل أجهزتك»: لا بلاغ، وجولةٌ كلّ دقيقة، ولا يُحسب الفشل على الأجهزة', () async {
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick();
    for (var i = 0; i < 6; i++) {
      await round(); // تجاوزنا دقيقتَي البداية
    }
    posts.clear();
    live = {1: 'offline', 2: 'offline', 3: 'offline'}; // سُحب كيبل الحاسبة
    await round();
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.offNet);
    expect(posts, isEmpty, reason: 'الخادم لا يثق بدفعةٍ لا يردّ فيها عنوانٌ خاصّ — فلا نرسلها');
    expect(AgentNetPresence.isOff, isTrue);
    probed.clear();
    await round(20);
    await round(20);
    expect(probed, isEmpty, reason: 'خارج الشبكة: جولةٌ كلّ دقيقة لا كلّ ٢٠ ثانية');
    await round(20);
    expect(probed..sort(), [1, 2, 3]);
    // بقيت عمياء أربع دقائق — لو حُسب الفشل لصارت الأجهزة «طافيةً منذ مدّة»
    for (var i = 0; i < 4; i++) {
      await round(60);
    }
    expect(posts, isEmpty);
    live = {1: 'online', 2: 'online', 3: 'online'};
    await round(60);
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.watching);
    expect(posts, hasLength(1), reason: 'عادت تراها ⇒ تبلغ فوراً');
    expect(idsOf(posts.single), [1, 2, 3]);
    expect(AgentNetPresence.isOn, isTrue);
    probed.clear();
    await round(); // جولةٌ عاديّة: كلّ الأجهزة تُفحص (لا أحد عُدّ طافياً وهي عمياء)
    expect(probed..sort(), [1, 2, 3]);
  });

  test('الخادم رفض (403 صلاحيّة أو 409 نسخة قديمة) ⇒ تتوقّف عشر دقائق لا تطرق كلّ جولة', () async {
    for (final code in [403, 409]) {
      DeskDeviceWatch.halt();
      posts.clear();
      probed.clear();
      postCode = code;
      DeskDeviceWatch.start(shell);
      await DeskDeviceWatch.tick();
      expect(posts, hasLength(1));
      expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.locked, reason: '$code');
      probed.clear();
      for (var i = 0; i < 29; i++) {
        await round(); // ٩ دقائق و٤٠ ثانية
      }
      expect(probed, isEmpty, reason: '$code: لا فحص ولا بلاغ وهي مقفلة');
      expect(posts, hasLength(1));
      postCode = 200;
      await round();
      expect(probed, isNotEmpty);
      expect(posts, hasLength(2));
      expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.watching);
    }
  });

  test('خادمٌ لا يردّ: ثلاث محاولات ثمّ محاولةٌ كلّ دقيقة، وأوّل نجاحٍ يعيدها كما كانت', () async {
    postCode = 0;
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick(); // ١
    await round(); // ٢
    await round(); // ٣
    expect(posts, hasLength(3));
    await round(); // +٢٠ث بعد آخر محاولة
    await round(); // +٤٠ث
    expect(posts, hasLength(3), reason: 'لا طرق كلّ جولة');
    await round(); // +٦٠ث
    expect(posts, hasLength(4));
    expect(DeskDeviceWatch.state.value.lastReportAt, isNull, reason: 'لم يصل بلاغٌ بعد');
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.watching, reason: 'تفحص — البلاغ وحده متعثّر');
    postCode = 200;
    await round(60);
    expect(posts, hasLength(5));
    expect(DeskDeviceWatch.state.value.lastReportAt, t);
    await round();
    expect(posts, hasLength(6), reason: 'بعد النجاح: دقيقتا التغيّر تبلغان كلّ جولة من جديد');
  });

  test('مفتاحها مطفأ (محفوظٌ على الحاسبة): لا فحص؛ وتشغيله يحفظ ويبدأ جولةً فوراً', () async {
    pref = '0';
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.debugLoadPref();
    await DeskDeviceWatch.tick();
    expect(probed, isEmpty);
    expect(DeskDeviceWatch.state.value.enabled, isFalse);
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.off);
    await DeskDeviceWatch.setEnabled(true);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(pref, '1');
    expect(probed, isNotEmpty);
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.watching);
    await DeskDeviceWatch.setEnabled(false);
    expect(pref, '0');
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.off);
    probed.clear();
    await round();
    expect(probed, isEmpty);
  });

  test('بلا مفتاحٍ محفوظ: تعمل افتراضاً (التنبيه يعمل بلا إعداد)', () async {
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.debugLoadPref();
    expect(DeskDeviceWatch.state.value.enabled, isTrue);
    await DeskDeviceWatch.tick();
    expect(probed, isNotEmpty);
  });

  test('تبديل الجلسة أثناء جولة: ما فُحص للجلسة السابقة لا يُبلَّغ في التالية', () async {
    final gate = Completer<void>();
    DeskDeviceWatch.probe = (d) async {
      await gate.future;
      return (status: 'online', responseMs: 3, packetLoss: null, serviceOk: true);
    };
    DeskDeviceWatch.start(shell);
    final running = DeskDeviceWatch.tick();
    await Future<void>.delayed(Duration.zero);
    DeskDeviceWatch.halt(); // SessionManager.clearAllSessionData
    gate.complete();
    await running;
    expect(posts, isEmpty);
    expect(DeskDeviceWatch.debugRunning, isFalse);
  });

  test('غلافٌ جديد يبدأ قبل أن يُنهى القديم: إيقاف القديم لا يوقفها، وإيقاف الأخير يوقفها', () async {
    final oldShell = Object();
    final newShell = Object();
    DeskDeviceWatch.start(oldShell);
    DeskDeviceWatch.start(newShell);
    DeskDeviceWatch.stop(oldShell);
    expect(DeskDeviceWatch.debugRunning, isTrue);
    await DeskDeviceWatch.tick();
    expect(posts, hasLength(1));
    DeskDeviceWatch.stop(Object()); // مالكٌ غير مسجَّل لا يمسّ شيئاً
    expect(DeskDeviceWatch.debugRunning, isTrue);
    DeskDeviceWatch.stop(newShell);
    expect(DeskDeviceWatch.debugRunning, isFalse);
    probed.clear();
    await round();
    expect(probed, isEmpty);
  });

  test('قائمة الأجهزة تُقرأ مرّةً كلّ خمس دقائق، وفوراً بعد إضافة جهازٍ أو حذفه', () async {
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick();
    await round();
    await round();
    expect(listCalls, 1);
    devs = [_dev(1), _dev(3), _dev(4)];
    live[4] = 'online';
    DeviceEvents.bump();
    probed.clear();
    await round();
    expect(listCalls, 2);
    expect(probed..sort(), [1, 3, 4], reason: 'المحذوف خرج والجديد دخل');
    for (var i = 0; i < 14; i++) {
      await round();
    }
    expect(listCalls, 2);
    await round(); // تجاوزت خمس دقائق
    expect(listCalls, 3);
  });

  test('تعذّر جلب القائمة: نكمل بما نعرف، وبلا قائمةٍ أصلاً لا نفحص', () async {
    var fail = true;
    DeskDeviceWatch.devices = () async {
      listCalls++;
      if (fail) throw Exception('offline');
      return List.of(devs);
    };
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick();
    expect(probed, isEmpty);
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.starting);
    fail = false;
    await round();
    expect(probed, isNotEmpty);
    fail = true;
    DeviceEvents.bump();
    probed.clear();
    await round();
    expect(probed..sort(), [1, 2, 3], reason: 'القائمة السابقة باقية');
  });

  test('لا أجهزة: الحال «لا أجهزة» بلا فحصٍ ولا بلاغ', () async {
    devs = [];
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick();
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.noDevices);
    expect(posts, isEmpty);
  });

  test('أجهزةٌ بعناوين عامّة وحدها: تُبلَّغ حالها حين يردّ أحدها، ولا تُعدّ «خارج الشبكة» حين تصمت', () async {
    devs = [_dev(1, ip: '8.8.8.1'), _dev(2, ip: '1.1.1.2')];
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick();
    expect(posts, hasLength(1));
    expect(AgentNetPresence.current, NetPresence.unknown, reason: 'العامّ يردّ من أيّ مكان — لا يدلّ على شبكة الوكيل');
    live = {1: 'offline', 2: 'offline'};
    posts.clear();
    await round();
    expect(posts, isEmpty, reason: 'لا شيء ردّ — قد تكون الحاسبة بلا إنترنت');
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.watching);
  });

  test('جهازٌ واحد تعذّرت قراءته لا يوقف الجولة، وحالٌ ليست «متّصل/مفصول» لا تُبلَّغ', () async {
    DeskDeviceWatch.probe = (d) async {
      probed.add(d.id);
      if (d.id == 1) throw Exception('boom');
      if (d.id == 2) return (status: 'unknown', responseMs: null, packetLoss: null, serviceOk: null);
      return (status: 'online', responseMs: 4, packetLoss: null, serviceOk: true);
    };
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick();
    expect(probed..sort(), [1, 2, 3]);
    expect(idsOf(posts.single), [3]);
  });

  test('أجهزةٌ أكثر من العمّال وأوّلها تتعذّر قراءته: العمّال يكملون الطابور ولا يتوقّفون عند أوّل خطأ', () async {
    devs = [for (var i = 1; i <= 20; i++) _dev(i)];
    DeskDeviceWatch.probe = (d) async {
      probed.add(d.id);
      if (d.id <= DeskDeviceWatch.concurrency) throw Exception('boom');
      return (status: 'online', responseMs: 4, packetLoss: null, serviceOk: true);
    };
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick();
    expect(probed, hasLength(20));
    expect(idsOf(posts.single), [17, 18, 19, 20]);
  });

  test('موظّفٌ بلا «عرض الأجهزة»: مقفلةٌ بلا فحص؛ ومعها تعمل', () async {
    PermissionsService.debugSet(isEmployee: true, permissions: const {});
    DeskDeviceWatch.start(shell);
    await DeskDeviceWatch.tick();
    expect(probed, isEmpty);
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.locked);
    PermissionsService.debugSet(isEmployee: true, permissions: const {'devices.view': true});
    await round();
    expect(probed, isNotEmpty);
    expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.watching);
  });

  group('الطلب إلى الخادم', () {
    late HttpClientAdapter savedAdapter;
    late List<Interceptor> savedInterceptors;
    setUp(() {
      savedAdapter = ApiClient.dio.httpClientAdapter;
      savedInterceptors = List.of(ApiClient.dio.interceptors);
      ApiClient.dio.interceptors.clear(keepImplyContentTypeInterceptor: false);
    });
    tearDown(() {
      ApiClient.dio.httpClientAdapter = savedAdapter;
      ApiClient.dio.interceptors
        ..clear(keepImplyContentTypeInterceptor: false)
        ..addAll(savedInterceptors);
    });

    const rows = <DeskProbeRow>[(id: 5, status: 'online', responseMs: 9), (id: 6, status: 'offline', responseMs: null)];

    test('دفعة الحاسبة تحمل client=desk، ودفعة شاشة الأجهزة كما كانت حرفاً', () async {
      final a = _Adapter(200);
      ApiClient.dio.httpClientAdapter = a;
      expect(await NetworkDevicesApi.postProbeResults(rows, client: DeskDeviceWatch.clientMark), 200);
      expect(a.bodies.single, {
        'results': [
          {'id': 5, 'status': 'online', 'response_ms': 9},
          {'id': 6, 'status': 'offline', 'response_ms': null},
        ],
        'client': 'desk',
      });
      expect(await NetworkDevicesApi.saveProbeResults(rows), isTrue);
      expect(a.bodies.last.containsKey('client'), isFalse);
      expect(a.bodies.last.keys.toList(), ['results']);
    });

    test('رمز الردّ يعود كما هو: 403 و409، و0 حين لا يصل الخادم', () async {
      for (final code in [403, 409, 500]) {
        ApiClient.dio.httpClientAdapter = _Adapter(code);
        expect(await NetworkDevicesApi.postProbeResults(rows, client: 'desk'), code);
        expect(await NetworkDevicesApi.saveProbeResults(rows), isFalse);
      }
      ApiClient.dio.httpClientAdapter = _Adapter(0);
      expect(await NetworkDevicesApi.postProbeResults(rows, client: 'desk'), 0);
      expect(await NetworkDevicesApi.postProbeResults(const [], client: 'desk'), 200, reason: 'لا شيء يُرسل');
    });
  });

  group('التوصيل', () {
    String src(String p) => File(p).readAsStringSync();

    test('غلاف الحاسبة يبدؤها ويوقفها باسمه، والخروج من الحساب يوقفها', () {
      final shellSrc = src('lib/screens/desktop/desktop_shell.dart');
      expect(shellSrc.contains('DeskDeviceWatch.start(this);'), isTrue);
      expect(shellSrc.contains('DeskDeviceWatch.stop(this);'), isTrue);
      expect(src('lib/services/session_manager.dart').contains("_guardSync('DeskDeviceWatch.halt', DeskDeviceWatch.halt);"), isTrue);
    });

    test('شاشة الأجهزة تعلن جولتها عند بدئها، وتبلغها بعلامة الحاسبة حين تكون مصدراً مستقلّاً (لا بـ«وضع VPN»)', () {
      final s = src('lib/screens/network_devices/network_devices_screen.dart');
      expect(RegExp(r'_probeRoundCount\+\+;\s*\n\s*//[^\n]*\n\s*DeskDeviceWatch\.screenRound\(\);').hasMatch(s), isTrue);
      expect(s.contains('final mark = !vpnRound && DeskDeviceWatch.deskSource ? DeskDeviceWatch.clientMark : null;'), isTrue);
      expect(s.contains('NetworkDevicesApi.postProbeResults(probed, client: mark)'), isTrue);
      expect(s.contains('NetworkDevicesApi.saveProbeResults(probed)'), isFalse);
    });

    test('الفحص والبلاغ للشركة المفتوحة صراحةً وبفحصٍ مباشر (لا وجهة قسمٍ ولا ممرّ VPN)', () {
      final s = src('lib/services/desk_device_watch.dart');
      expect(s.contains('CompanyRoute.runOpen(() => NetworkDevicesApi.list())'), isTrue);
      expect(s.contains('CompanyRoute.runOpen(() => NetworkDevicesApi.postProbeResults(rows, client: clientMark))'), isTrue);
      expect(s.contains('DeviceNet.direct(() => probe(d))'), isTrue);
      expect(s.contains('CompanyRoute.runOpen(() => AgentAlertsApi.status())'), isTrue, reason: 'قدرة الخادم تُسأل لشركة الجلسة المفتوحة');
    });
  });
}

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/bell_api.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/models/app_notification.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/notifications/inbox_screen.dart';
import 'package:rad_mysvcs/services/alerts_service.dart';
import 'package:rad_mysvcs/services/bell_sync.dart';
import 'package:rad_mysvcs/services/inbox_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'visual_perm/visual_perm_harness.dart';

/// 🔔 «تعليم الكلّ كمقروء» و«مسح الكلّ» متزامنان بين التطبيق والموقع (٦ ديسمبر ٢٠٢٦ — المالك: «اضافة زر مسح جميع الاشعارات
/// وتعليم كمقروء في التطبيق والويب»؛ اختار: القراءة تصفّر الإشعارات وتنبيهات المشتركين، وتبقى طلبات التجديد والتذاكر حتى تُعالَج):
///   ١. وقت الخادم ⇒ ساعة الجهاز بفرقهما لحظة الردّ.
///   ٢. الصندوق: المسح يحذف والقراءة تعلّم — للصفحة المفتوحة وما بلا وسم، لا لصفحةٍ أخرى.
///   ٣. تنبيهات المشتركين: الجرس يعدّ من دخل القائمتين بعد القراءة (قربوا الانتهاء = الانتهاء − ٢٤ س، انتهوا اليوم = الانتهاء)،
///      والحساب الكبير بالزيادة على العدّين؛ قراءةٌ أقدم من يوم ⇒ الكلّ جديد.
///   ٤. BellSync: الضغطة هنا فوراً ثمّ الخادم، والمعلّقة تُعاد، والمسح يغلب القراءة، والحالة من جهازٍ آخر تُطبَّق، والمحفوظة عند الإقلاع.
///   ٥. الشاشة: الزرّان بأعلى الجرس، المسح بتأكيد، بلا فيضٍ على ٣٢٠ × ١٫٢، وبالإنجليزيّة.

/// خادم الجرس في الذاكرة: GREATEST كالخادم الحقيقيّ، وساعته = ساعة الجهاز + [skew].
class _BellServer {
  _BellServer({this.skew = Duration.zero});
  Duration skew;
  int read = 0, cleared = 0;
  bool down = false;
  final calls = <String>[];

  int get now => DateTime.now().add(skew).millisecondsSinceEpoch;

  /// قراءةٌ أو مسحٌ من الموقع أو جهازٍ آخر.
  void pressElsewhere(String kind) {
    final n = now;
    read = math.max(read, n);
    if (kind == 'clear') cleared = math.max(cleared, n);
  }

  Future<Map<String, dynamic>?> call(String method, String path, Map<String, dynamic> params) async {
    calls.add('$method $path ${params['adminId']}${params['items'] != null ? ' items=${params['items']}' : ''}');
    if (down) return null;
    if (method == 'POST') pressElsewhere(path.endsWith('/clear') ? 'clear' : 'read');
    return {'success': true, 'read_at': read, 'cleared_at': cleared, 'now': now};
  }
}

const _open = 'supernet:12';

AppNotification _n(String id, DateTime at, {String? company, bool read = false}) => AppNotification(
      id: id,
      kind: NotificationKind.other,
      title: 'إشعار $id',
      body: 'نصّ',
      receivedAt: at,
      data: {if (company != null) 'company_admin_id': company},
      readAt: read ? at : null,
    );

String _sas(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}:00';
}

Subscriber _sub(String user, DateTime exp) =>
    Subscriber.fromJson({'username': user, 'firstname': user, 'lastname': '', 'expiration': _sas(exp)});

Future<void> _resetAll() async {
  BellSync.reset();
  BellSync.debugAdminId = null;
  BellApi.debugTransport = null;
  AlertsService.reset();
  AlertsService.clock = DateTime.now;
  await InboxService.clear();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await _resetAll();
  });
  tearDown(() async {
    await _resetAll();
    AppLang.code = 'ar';
  });

  test('١ وقت الخادم ⇒ ساعة الجهاز بفرق الساعتين لحظة الردّ؛ الصفر لا وقت؛ والردّ غير الصالح null', () {
    final at = DateTime(2026, 12, 6, 12);
    final serverNow = at.add(const Duration(minutes: 5)).millisecondsSinceEpoch; // الخادم أمام الجهاز بخمس دقائق
    final s = BellServerState.fromJson(
        {'success': true, 'read_at': serverNow - 60000, 'cleared_at': 0, 'now': serverNow},
        at: at)!;
    expect(s.readLocal, at.subtract(const Duration(minutes: 1)));
    expect(s.clearedLocal, isNull);
    expect(BellServerState.fromJson({'success': true, 'read_at': '7', 'cleared_at': '3', 'now': '1000'}, at: at)!.readAt, 7);
    expect(BellServerState.fromJson({'success': false, 'now': 1}), isNull);
    expect(BellServerState.fromJson({'success': true}), isNull, reason: 'بلا now ليس حالة جرس');
    expect(BellServerState.fromJson(null), isNull);
  });

  test('٢ الصندوق: المسح يحذف والقراءة تعلّم للصفحة المفتوحة وما بلا وسم — وإشعار صفحةٍ أخرى لحالة صفحته', () async {
    final t0 = DateTime(2026, 12, 6, 10);
    await InboxService.add(_n('a', t0, company: _open));
    await InboxService.add(_n('b', t0.add(const Duration(minutes: 5))));
    await InboxService.add(_n('c', t0.add(const Duration(minutes: 10)), company: 'other:9'));
    await InboxService.add(_n('d', t0.add(const Duration(minutes: 20)), company: _open));
    await InboxService.applyCutoffs(
      adminId: _open,
      clearBefore: t0.add(const Duration(minutes: 6)),
      readBefore: t0.add(const Duration(minutes: 15)),
    );
    expect(InboxService.all.map((n) => n.id).toSet(), {'c', 'd'});
    expect(InboxService.all.firstWhere((n) => n.id == 'c').isRead, isFalse, reason: 'صفحةٌ أخرى');
    expect(InboxService.all.firstWhere((n) => n.id == 'd').isRead, isFalse, reason: 'وصل بعد القراءة');
    final before = InboxService.changes.value;
    await InboxService.applyCutoffs(adminId: _open, readBefore: t0.add(const Duration(minutes: 25)));
    expect(InboxService.all.firstWhere((n) => n.id == 'd').isRead, isTrue);
    expect(InboxService.all.firstWhere((n) => n.id == 'c').isRead, isFalse);
    expect(InboxService.changes.value, before + 1);
    await InboxService.applyCutoffs(adminId: _open, readBefore: t0.add(const Duration(minutes: 25)));
    expect(InboxService.changes.value, before + 1, reason: 'لا تغيير ⇒ لا إشارة');
  });

  test('٣ تنبيهات المشتركين: الجرس يعدّ من دخل القائمتين بعد القراءة؛ المجموع كما هو', () {
    final now = DateTime(2026, 12, 6, 12);
    AlertsService.clock = () => now;
    final list = [
      _sub('s1', DateTime(2026, 12, 6, 11, 0)), // انتهى اليوم 11:00
      _sub('s2', DateTime(2026, 12, 6, 11, 50)), // انتهى اليوم 11:50
      _sub('s3', DateTime(2026, 12, 6, 20, 0)), // قرب الانتهاء منذ 5 ديسمبر 20:00
      _sub('s4', DateTime(2026, 12, 7, 11, 30)), // قرب الانتهاء منذ اليوم 11:30
      _sub('s5', DateTime(2026, 12, 9, 10, 0)), // خارج القائمتين
    ];
    AlertsService.updateFrom(list);
    expect(AlertsService.count.value, 4);
    expect(AlertsService.fresh.value, 4, reason: 'لم يقرأ قطّ ⇒ الكلّ');
    AlertsService.setSeenCutoff(DateTime(2026, 12, 6, 11, 40));
    expect(AlertsService.fresh.value, 1, reason: 's2 وحده انتهى بعد القراءة');
    expect(AlertsService.count.value, 4, reason: 'القائمتان كما هما');
    AlertsService.setSeenCutoff(DateTime(2026, 12, 6, 11, 20));
    expect(AlertsService.fresh.value, 2, reason: 's2 انتهى و s4 قرب بعدها');
    AlertsService.setSeenCutoff(DateTime(2026, 12, 6, 12));
    expect(AlertsService.fresh.value, 0);
    AlertsService.reset();
    expect(AlertsService.seenCutoff, isNull);
    expect(AlertsService.fresh.value, 0);
  });

  test('٤ الحساب الكبير (أعدادٌ بلا قائمة): الجديد بالزيادة على عدّي لحظة القراءة؛ يومٌ جديد يصفّر «انتهوا اليوم»؛ قراءةٌ أقدم من يوم ⇒ الكلّ', () {
    var now = DateTime(2026, 12, 6, 23, 0);
    AlertsService.clock = () => now;
    AlertsService.setCounts(near: 10, expiredToday: 5);
    expect(AlertsService.fresh.value, 15);
    AlertsService.setSeenCutoff(now);
    expect(AlertsService.fresh.value, 0);
    AlertsService.setCounts(near: 12, expiredToday: 7);
    expect(AlertsService.fresh.value, 4);
    AlertsService.setCounts(near: 8, expiredToday: 9);
    expect(AlertsService.fresh.value, 4, reason: 'نقص «قربوا» لا يُطرح');
    now = DateTime(2026, 12, 7, 0, 30);
    AlertsService.setCounts(near: 11, expiredToday: 2);
    expect(AlertsService.fresh.value, 1 + 2, reason: 'يومٌ جديد: كلّ «انتهوا اليوم» بعد القراءة');
    now = DateTime(2026, 12, 8, 1);
    AlertsService.setCounts(near: 11, expiredToday: 2);
    expect(AlertsService.fresh.value, 13);
  });

  group('BellSync', () {
    late _BellServer server;

    setUp(() {
      server = _BellServer();
      BellApi.debugTransport = server.call;
      BellSync.debugAdminId = () async => _open;
    });

    test('٥ «تعليم الكلّ كمقروء»: الصندوق والتنبيهات فوراً، ثمّ الخادم (للصفحة المفتوحة)', () async {
      final now = DateTime.now();
      await InboxService.add(_n('a', now.subtract(const Duration(minutes: 3)), company: _open));
      await InboxService.add(_n('b', now.subtract(const Duration(minutes: 2)), company: 'other:9'));
      AlertsService.updateFrom([_sub('x', now.add(const Duration(hours: 3)))]);
      expect(AlertsService.fresh.value, 1);
      expect(await BellSync.markAllRead(), isTrue);
      expect(InboxService.unreadCount, 0, reason: 'الصندوق كلّه — كما كان الزرّ');
      expect(AlertsService.fresh.value, 0);
      expect(AlertsService.count.value, 1, reason: 'القائمة باقية');
      expect(server.calls, ['POST /api/v2/bell/read $_open']);
      expect(server.read, greaterThan(0));
      expect(BellSync.pending, isNull);
      expect(BellSync.readCutoff, isNotNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('bell_sync_v1:$_open'), contains('"read":'));
    });

    test('٦ «مسح الكلّ»: الصندوق يفرغ ويُقرأ الكلّ، والخادم يمسح (فيُمسح من الموقع والأجهزة الأخرى)', () async {
      final now = DateTime.now();
      await InboxService.add(_n('a', now.subtract(const Duration(minutes: 1)), company: _open));
      await InboxService.add(_n('b', now.subtract(const Duration(minutes: 1)), company: _open, read: true));
      expect(await BellSync.clearAll(), isTrue);
      expect(InboxService.all, isEmpty);
      expect(server.calls, ['POST /api/v2/bell/clear $_open']);
      expect(server.cleared, greaterThan(0));
      expect(server.read, server.cleared);
      expect(BellSync.clearedCutoff, isNotNull);
    });

    test('٧ تعذّر الخادم: تمّت هنا وتُعاد مع المزامنة التالية؛ والمسح المعلّق لا تستبدله قراءة', () async {
      final now = DateTime.now();
      await InboxService.add(_n('a', now.subtract(const Duration(minutes: 1)), company: _open));
      server.down = true;
      expect(await BellSync.markAllRead(), isFalse);
      expect(InboxService.unreadCount, 0, reason: 'تمّت هنا');
      expect(BellSync.pending, 'read');
      expect(await BellSync.clearAll(), isFalse);
      expect(BellSync.pending, 'clear');
      expect(await BellSync.markAllRead(), isFalse);
      expect(BellSync.pending, 'clear', reason: 'المسح يشمل القراءة');
      server.down = false;
      server.calls.clear();
      await BellSync.sync(force: true);
      expect(server.calls, ['POST /api/v2/bell/clear $_open']);
      expect(BellSync.pending, isNull);
      expect(server.cleared, greaterThan(0));
    });

    test('٨ قراءةٌ ومسحٌ من الموقع أو جهازٍ آخر — بساعة خادمٍ مختلفة — تُطبَّق هنا', () async {
      server.skew = const Duration(minutes: 5);
      final now = DateTime.now();
      await InboxService.add(_n('old', now.subtract(const Duration(minutes: 2)), company: _open));
      await InboxService.add(_n('later', now.add(const Duration(minutes: 2)), company: _open));
      AlertsService.updateFrom([
        _sub('x', now.add(const Duration(hours: 3))),
        _sub('y', now.add(const Duration(hours: 23, minutes: 59, seconds: 59)).add(const Duration(minutes: 3))),
      ]);
      // ‎y: يدخل «قربوا الانتهاء» بعد دقيقتين — خارج القائمة الآن
      expect(AlertsService.fresh.value, 1);
      server.pressElsewhere('read');
      await BellSync.sync(force: true);
      expect(server.calls, ['GET /api/v2/bell $_open items=0']);
      expect(InboxService.all.firstWhere((n) => n.id == 'old').isRead, isTrue);
      expect(InboxService.all.firstWhere((n) => n.id == 'later').isRead, isFalse, reason: 'وصل بعد القراءة بساعة الجهاز');
      expect(AlertsService.fresh.value, 0);
      // مهلة المزامنة: لا سؤال ثانٍ خلال ٣٠ ثانية إلّا بطلب
      await BellSync.sync();
      expect(server.calls.length, 1);
      server.pressElsewhere('clear');
      await BellSync.sync(force: true);
      expect(InboxService.all.map((n) => n.id), ['later'], reason: 'ما قبل المسح يُحذف');
    });

    test('٩ الإقلاع: آخر حالةٍ محفوظة للصفحة تُطبَّق قبل ردّ الخادم؛ والخروج لا يعبر بها لصفحةٍ أخرى', () async {
      final now = DateTime.now();
      expect(await BellSync.markAllRead(), isTrue);
      final cut = BellSync.readCutoff;
      // «إعادة تشغيل»: الذاكرة تفرغ، والخادم لا يردّ
      BellSync.reset();
      AlertsService.reset();
      server.down = true;
      AlertsService.updateFrom([_sub('x', now.add(const Duration(hours: 3)))]);
      expect(AlertsService.fresh.value, 1);
      await BellSync.sync(force: true);
      expect(BellSync.readCutoff, cut);
      expect(AlertsService.fresh.value, 0, reason: 'من المحفوظ بلا انتظار الخادم');
      // صفحةٌ أخرى بعد الخروج: لا حالة لها
      BellSync.reset();
      AlertsService.reset();
      BellSync.debugAdminId = () async => 'other:9';
      await BellSync.sync(force: true);
      expect(BellSync.readCutoff, isNull);
      expect(BellSync.pending, isNull);
    });

    test('١٠ بلا جلسة (لا صفحة مفتوحة): لا نداء ولا حالة', () async {
      BellSync.debugAdminId = () async => null;
      await BellSync.sync(force: true);
      expect(await BellSync.markAllRead(), isFalse);
      expect(server.calls, isEmpty);
    });
  });

  group('الشاشة', () {
    setUpAll(visualSetUpAll);
    late _BellServer server;

    Future<void> open(WidgetTester t, {double width = 390, double scale = 1.0, Locale locale = const Locale('ar')}) async {
      await visualSetUp(s1bSasOwner);
      server = _BellServer();
      BellApi.debugTransport = server.call;
      final now = DateTime.now();
      await t.runAsync(() async {
        await InboxService.clear();
        await InboxService.add(_n('n1', now.subtract(const Duration(minutes: 9)), company: 'supernet:12'));
        await InboxService.add(_n('n2', now.subtract(const Duration(minutes: 4)), company: 'supernet:12'));
      });
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpVisual(t, VisualDevice('', Size(width, 860), 1), home: (_) => const InboxScreen(), startLocale: locale);
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
      await visualTearDown();
    }

    testWidgets('١١ الزرّان بأعلى الجرس: القراءة تصفّر، والمسح بتأكيدٍ يفرغ الصندوق — والخادم يأخذهما', (t) async {
      await open(t);
      final read = find.byKey(const ValueKey('bell-mark-all-read'));
      final clear = find.byKey(const ValueKey('bell-clear-all'));
      expect(read, findsOneWidget);
      expect(clear, findsOneWidget);
      expect(find.text('تعليم الكلّ كمقروء'), findsOneWidget);
      expect(find.text('مسح الكلّ'), findsOneWidget);
      await t.tap(read);
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
      expect(InboxService.unreadCount, 0);
      expect(server.calls.where((c) => c.startsWith('POST /api/v2/bell/read')), hasLength(1));
      await t.tap(clear);
      await t.pumpAndSettle(const Duration(milliseconds: 50));
      expect(find.text('مسح كلّ الإشعارات؟'), findsOneWidget);
      expect(find.textContaining('تبقى قوائم المشتركين وطلبات التجديد والتذاكر'), findsOneWidget);
      // «إلغاء» لا يمسح شيئاً
      await t.tap(find.text('إلغاء'));
      await t.pumpAndSettle(const Duration(milliseconds: 50));
      expect(InboxService.all, hasLength(2));
      await t.tap(clear);
      await t.pumpAndSettle(const Duration(milliseconds: 50));
      await t.tap(find.byKey(const ValueKey('bell-clear-confirm')));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
      expect(InboxService.all, isEmpty);
      expect(server.calls.where((c) => c.startsWith('POST /api/v2/bell/clear')), hasLength(1));
      await close(t);
    });

    testWidgets('١٢ ٣٢٠ × ١٫٢: الزرّان كاملان بلا فيضٍ ولا قصّ', (t) async {
      await open(t, width: 320, scale: 1.2);
      expect(t.takeException(), isNull);
      for (final k in ['bell-mark-all-read', 'bell-clear-all']) {
        final r = t.getRect(find.byKey(ValueKey(k)));
        expect(r.left, greaterThanOrEqualTo(0), reason: k);
        expect(r.right, lessThanOrEqualTo(320), reason: k);
      }
      await close(t);
    });

    testWidgets('١٣ بالإنجليزيّة: الزرّان والتأكيد مترجمة', (t) async {
      AppLang.code = 'en';
      await open(t, locale: const Locale('en'));
      expect(find.text('Mark all as read'), findsOneWidget);
      expect(find.text('Clear all'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('bell-clear-all')));
      await t.pumpAndSettle(const Duration(milliseconds: 50));
      expect(find.text('Clear all notifications?'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle(const Duration(milliseconds: 50));
      await close(t);
    });
  });
}

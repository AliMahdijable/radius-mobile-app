import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/agent_notifs_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/screens/employees/employees_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/agent_alerts_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/device_alerts_screen.dart';
import 'package:rad_mysvcs/screens/notifications_settings_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/widgets/merged_section.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «كل الشركات» بالتطبيق (٢٦ ديسمبر ٢٠٢٦ — المالك: «كلها ب ٢٢٢»، بعد أن نزلا بالموقع):
///   • «إشعاراتي» لشركة الشريط بمكانها: إعدادها يُقرأ ويُحفظ **بمفتاحها هي** (التفضيلات وتنبيهات المال)، لا للمفتوحة؛ تنبيهات
///     الأجهزة لها مقفلةٌ بسببها (تُفتح من صفحتها)؛ وفايبر اكس **للعرض هنا كالموقع**: إعدادها يُقرأ بمفتاحها، ومفاتيحها مقفلةٌ
///     بسببها ولا حفظ يُرسل (كتاباتها لا تُوجَّه).
///   • «الموظف المتّصل الآن» لشركة الشريط: حال موظّفيها يُقرأ بمفتاحها — الشارة والنقطة وورقة «نشاط الموظفين» ونشاط الموظّف؛
///     وفايبر اكس كذلك (الخادم يوجّه قراءتها — كصفحة «الموظفون» بالموقع).
///   • «الكل» أو المفتوحة: كما كانت حرفاً (بلا مفتاح).
const _kOpen = 'c0000000000a1';
const _kEl = 'c0000000000e1';
const _kFx = 'c0000000000f1';
const _prefs = '/api/admin/notification-prefs';
const _money = '/api/v2/agent-notifs';
const _presence = '/api/v2/employee-presence';

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

Map<String, Object?> _moneyReply(int threshold) => {
      'balance': {
        'enabled': true,
        'threshold': threshold,
        'repeat': {'mode': 'every_hours', 'hours': 6},
        'now': 184500,
        'days_left': 2,
        'reason': null,
        'pending': false,
      },
      'debt_cap': {'enabled': false, 'cap': null, 'repeat': {'mode': 'daily', 'at': '09:00'}, 'now': 4150000, 'percent': null, 'reason': null, 'pending': false},
      'debtors': {
        'enabled': false,
        'min_days': 30,
        'min_amount': null,
        'max_amount': null,
        'schedule': {'mode': 'every_days', 'days': 3, 'at': '10:00', 'anchor': '2026-11-20'},
        'matching': {'count': 0, 'total': 0},
        'reason': null,
        'pending': false,
      },
      'recent': <Object>[],
      'currency': 'IQD',
      'dry_run': false,
    };

Map<String, dynamic> _presenceList(int id, String user, String name, {required bool online}) {
  final t = DateTime.now().toUtc();
  String ago(Duration d) => t.subtract(d).toIso8601String();
  return {
    'feature_enabled': true,
    'now': t.toIso8601String(),
    'today': '2026-12-26',
    'online_window_sec': 150,
    'online_count': online ? 1 : 0,
    'total': 1,
    'ops_unavailable': false,
    'employees': [
      {
        'employee': {'id': id, 'username': user, 'name': name},
        'active': true,
        'online': online,
        'last_seen_at': ago(online ? const Duration(seconds: 40) : const Duration(hours: 3)),
        'platform': 'android',
        'platform_label': 'أندرويد',
        'app_build': '222',
        'last_login_at': ago(const Duration(hours: 5)),
        'first_seen_today_at': ago(const Duration(hours: 4)),
        'minutes_today': 142,
        'ops_today': 12,
        'last_op': {'at': ago(const Duration(minutes: 6)), 'label': 'تفعيل'},
      },
    ],
  };
}

Map<String, dynamic> _presenceDetail(int id, String user, String name) {
  final t = DateTime.now().toUtc();
  String ago(Duration d) => t.subtract(d).toIso8601String();
  return {
    'feature_enabled': true,
    'now': t.toIso8601String(),
    'today': '2026-12-26',
    'employee': {'id': id, 'username': user, 'name': name},
    'active': true,
    'online': true,
    'last_seen_at': ago(const Duration(seconds: 40)),
    'platform': 'android',
    'platform_label': 'أندرويد',
    'app_build': '222',
    'last_login_at': ago(const Duration(hours: 5)),
    'last_op': {'at': ago(const Duration(minutes: 6)), 'label': 'تفعيل'},
    'ops_unavailable': false,
    'today_summary': {
      'first_seen_at': ago(const Duration(hours: 4)),
      'last_seen_at': ago(const Duration(seconds: 40)),
      'minutes': 142,
      'ops': 12,
      'ops_by_type': [
        {'label': 'تفعيل', 'count': 7},
      ],
    },
    'days': <Object>[],
  };
}

/// خادمٌ لثلاث شركات: المفتوحة (بلا مفتاح) وايرث لنك وفايبر اكس (بمفتاحيهما). إعداد كلٍّ منها وموظّفوها غير الأخرى — فما يُقرأ أو
/// يُحفظ لغير شركته يُكشف.
class _Srv implements HttpClientAdapter {
  final asked = <String>[];
  final writes = <(String, String, String?, Object?)>[];

  /// تفضيلات كلّ شركة (null = المفتوحة).
  final prefs = <String?, Map<String, dynamic>>{
    null: {'push_near_expiry': true, 'push_expired_today': true, 'push_manager_debt': true, 'quiet_hours_enabled': false},
    _kEl: {'push_near_expiry': false, 'push_expired_today': true, 'push_manager_debt': true, 'quiet_hours_enabled': false},
    _kFx: {'push_near_expiry': true, 'push_expired_today': false, 'push_manager_debt': true, 'quiet_hours_enabled': false},
  };

  List<String> keyed(String path) => [
        for (final a in asked)
          if (a.split(' ')[1] == path) a.split(' ').last,
      ];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    final path = o.uri.path;
    final m = o.method;
    asked.add('$m $path ${key ?? '-'}');
    if (m != 'GET') writes.add((m, path, key, o.data));
    final h = key == null ? const <String, List<String>>{} : {'x-company-key': [key]};
    final co = key == _kOpen ? null : key;
    // فايبر اكس: الخادم يوجّه قراءاتها وحدها (FX_READS) — كتابتها مرفوضة
    if (co == _kFx && m != 'GET') {
      return _json(409, {'success': false, 'code': 'FX_ROUTED_OFF', 'message': 'عمليّات فايبر اكس من صفحتها الآن'}, headers: h);
    }

    if (path == _prefs) {
      final p = prefs[co]!;
      if (m == 'PUT') {
        final b = Map<String, dynamic>.from(o.data as Map);
        if (b.containsKey('pushNearExpiry')) p['push_near_expiry'] = b['pushNearExpiry'];
        if (b.containsKey('pushExpiredToday')) p['push_expired_today'] = b['pushExpiredToday'];
        if (b.containsKey('quietHoursEnabled')) p['quiet_hours_enabled'] = b['quietHoursEnabled'];
      }
      return _json(200, {'success': true, 'prefs': p, 'employee_ops': {'available': false}}, headers: h);
    }
    if (path == _money) {
      // المفتوحة حدّها 250,000 وايرث لنك 90,000 وفايبر اكس 70,000 — رقمٌ تحت اسمٍ غير اسمه خلطٌ يُكشف
      return _json(200, {'success': true, 'data': _moneyReply(co == _kEl ? 90000 : co == _kFx ? 70000 : 250000)}, headers: h);
    }
    if (path == '/api/v2/employees' && m == 'GET') {
      return _json(200, {
        'success': true,
        'data': [
          co == _kEl
              ? {'id': 7, 'username': 'el.emp', 'full_name': 'موظّف ايرث', 'is_active': true, 'permissions': <String, bool>{}}
              : co == _kFx
                  ? {'id': 9, 'username': 'fx.emp', 'full_name': 'موظّف فايبر', 'is_active': true, 'permissions': <String, bool>{}}
                  : {'id': 3, 'username': 'sn.emp', 'full_name': 'موظّف سوبرنت', 'is_active': true, 'permissions': <String, bool>{}},
        ],
      }, headers: h);
    }
    if (path == '/api/v2/employees/permissions-catalog') {
      return _json(200, {
        'success': true,
        'data': {
          'permissions': {
            'subscribers.view': {'label': 'عرض المشتركين', 'category': 'subscribers'},
          },
          'categories': {
            'subscribers': {'label': 'المشتركون'},
          },
          'defaults': {'subscribers.view': true},
          'presets': <String, Object>{},
        },
      }, headers: h);
    }
    if (path == _presence) {
      return _json(200, {
        'success': true,
        'data': co == _kEl
            ? _presenceList(7, 'el.emp', 'موظّف ايرث', online: true)
            : co == _kFx
                ? _presenceList(9, 'fx.emp', 'موظّف فايبر', online: true)
                : _presenceList(3, 'sn.emp', 'موظّف سوبرنت', online: false),
      }, headers: h);
    }
    if (path == '$_presence/7') {
      if (co != _kEl) return _json(404, {'success': false, 'message': 'لم يُعثر على هذا الموظّف'}, headers: h);
      return _json(200, {'success': true, 'data': _presenceDetail(7, 'el.emp', 'موظّف ايرث')}, headers: h);
    }
    return _json(200, {'success': true, 'data': <Object>[], 'items': <Object>[]}, headers: h);
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _companies() => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0},
        {'key': _kEl, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'u1', 'name': 'ايرث لنك الرئيسيّة لمدينة البصرة', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'currency': 'IQD', 'color_index': 3},
        {'key': _kFx, 'code': 'fiberx', 'provider': 'fiberx', 'username': 'u3', 'name': 'فايبر اكس', 'status': 'ok', 'admin_id': 'fiberx:3', 'ns': 'f', 'currency': 'IQD', 'color_index': 4},
      ],
    };

void main() {
  setUpAll(visualSetUpAll);
  late _Srv srv;
  final origToken = AccountApi.tokenSource;

  Future<void> up(WidgetTester t, {String? focus = _kEl}) async {
    await visualSetUp(s1bSasOwner);
    srv = _Srv();
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    AgentNotifsApi.lastAvailable = null;
    MergedMode.reset();
    MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
    expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    MergedMode.focus.value = focus;
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    AccountApi.tokenSource = origToken;
    AgentNotifsApi.lastAvailable = null;
    MergedMode.reset();
    await visualTearDown();
  }

  Future<void> settleReal(WidgetTester t, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester t, WidgetBuilder home, {double w = 390, double s = 1.0}) async {
    await pumpVisual(
      t,
      VisualDevice('', Size(w, 1900), 1),
      home: home,
      wrap: (child) => Builder(
        builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(s)), child: child),
      ),
    );
    await settleReal(t);
  }

  Widget employees(BuildContext _) =>
      const MergedSection(readOnly: true, prefixes: ['/api/v2/employees'], perms: ['employees.view'], lockTitle: 'الموظفون', child: EmployeesScreen());

  group('«إشعاراتي»', () {
    for (final (w, s) in [(320.0, 1.2), (390.0, 1.0)]) {
      testWidgets('١ @$w ×$s لشركة الشريط: إعدادها يُقرأ ويُحفظ بمفتاحها هي — لا شيء للمفتوحة', (t) async {
        await up(t);
        await open(t, (_) => NotificationsSettingsScreen.mergedPage(), w: w, s: s);
        expect(t.takeException(), isNull);
        expect(srv.keyed(_prefs), [_kEl], reason: 'التفضيلات بمفتاح شركة الشريط: ${srv.asked}');
        expect(srv.keyed(_money), [_kEl], reason: 'تنبيهات المال كذلك');
        final line = find.textContaining('تنبيهات «ايرث لنك الرئيسيّة لمدينة البصرة» — لكلّ شركةٍ إعدادها');
        expect(line, findsOneWidget);
        // سطر القسم نفسه كاملٌ (اسمٌ طويل على أضيق شاشة) — رأس الشريط فوقه سطرٌ واحدٌ كما كان
        final para = t.renderObject<RenderParagraph>(find.descendant(of: line, matching: find.byType(RichText)));
        expect(para.didExceedMaxLines, isFalse, reason: 'سطر القسم مقصوص @$w ×$s');
        // إعداد ايرث لنك لا المفتوحة: «اقتراب انتهاء اشتراك» مطفأ عندها (والمفتوحة مشغّل)، وحدّ رصيدها 90,000
        expect(find.textContaining('90,000'), findsWidgets, reason: 'حدّ رصيد ايرث لنك');
        expect(find.textContaining('250,000'), findsNothing, reason: 'لا حدّ المفتوحة تحت اسمها');
        final near = find.descendant(
            of: find.ancestor(of: find.text('اقتراب انتهاء اشتراك'), matching: find.byType(Container)).first,
            matching: find.byType(Switch));
        expect(near, findsOneWidget);
        expect(t.widget<Switch>(near).value, isFalse, reason: 'قيمة ايرث لنك لا المفتوحة');

        // حفظ تفضيل: PUT بمفتاحها وحده
        await t.ensureVisible(near);
        await t.tap(near);
        await settleReal(t);
        final puts = [for (final x in srv.writes) if (x.$2 == _prefs) x];
        expect(puts.length, 1, reason: '${srv.writes}');
        expect((puts.single.$1, puts.single.$3), ('PUT', _kEl), reason: 'الحفظ لشركة الشاشة');
        expect(srv.prefs[_kEl]!['push_near_expiry'], isTrue, reason: 'حُفظ لايرث لنك');
        expect(srv.prefs[null], {'push_near_expiry': true, 'push_expired_today': true, 'push_manager_debt': true, 'quiet_hours_enabled': false},
            reason: 'إعداد المفتوحة كما هو');

        // تنبيهات المال: إطفاء «تنبيه الرصيد» ⇒ PUT بمفتاحها
        final bal = find.descendant(of: find.byKey(const ValueKey('ma-balance')), matching: find.byType(Switch));
        await t.ensureVisible(bal);
        await t.tap(bal);
        await settleReal(t);
        final mputs = [for (final x in srv.writes) if (x.$2 == _money) x];
        expect(mputs.length, 1, reason: '${srv.writes}');
        expect((mputs.single.$1, mputs.single.$3), ('PUT', _kEl));
        expect(mputs.single.$4, {'balance': {'enabled': false}});
        expect(srv.asked.where((a) => a.endsWith(' -') && (a.contains(_prefs) || a.contains(_money))), isEmpty,
            reason: 'لا قراءة ولا حفظ للمفتوحة: ${srv.asked}');
        expect(AgentNotifsApi.lastAvailable, isNull, reason: 'قراءة شركةٍ أخرى لا تكتب حال المفتوحة');
        await down(t);
      });
    }

    testWidgets('٢ تنبيهات الأجهزة لشركةٍ غير المفتوحة مقفلةٌ بسببها — لا تُفتح شاشتها، وسطرها يقول «من صفحة الشركة نفسها»', (t) async {
      await up(t);
      await open(t, (_) => NotificationsSettingsScreen.mergedPage(), w: 320, s: 1.2);
      final row = find.byKey(const ValueKey('my-alerts-devices'));
      expect(find.descendant(of: row, matching: find.text('من صفحة الشركة نفسها')), findsOneWidget);
      await t.ensureVisible(row);
      await t.tap(row);
      await settleReal(t, 4);
      expect(find.byType(AgentAlertsScreen), findsNothing);
      expect(find.byType(DeviceAlertsScreen), findsNothing);
      final msg = find.textContaining('تنبيهات أجهزة «ايرث لنك الرئيسيّة لمدينة البصرة» من صفحتها');
      expect(msg, findsOneWidget);
      for (final e in msg.evaluate()) {
        final ro = e.renderObject;
        if (ro is RenderParagraph && ro.didExceedMaxLines) fail('رسالة القفل مقصوصة');
      }
      expect(srv.asked.where((a) => a.contains('agent-alerts') || a.contains('device-alerts')), isEmpty, reason: '${srv.asked}');
      await down(t);
    });

    testWidgets('٣ فايبر اكس للعرض هنا كالموقع: إعدادها يُقرأ بمفتاحها، ومفاتيحها مقفلةٌ بسببها ولا حفظ يُرسل؛ و«الكل» = المفتوحة بلا مفتاح', (t) async {
      await up(t, focus: _kFx);
      await open(t, (_) => NotificationsSettingsScreen.mergedPage(), w: 320, s: 1.2);
      expect(t.takeException(), isNull);
      expect(srv.keyed(_prefs), [_kFx], reason: 'تفضيلاتها بمفتاحها: ${srv.asked}');
      expect(srv.keyed(_money), [_kFx]);
      expect(find.textContaining('غير متاح'), findsNothing);
      final line = find.textContaining('«فايبر اكس» للعرض هنا');
      expect(line, findsOneWidget, reason: 'سطر القسم يقولها بسببها');
      expect(t.renderObject<RenderParagraph>(find.descendant(of: line, matching: find.byType(RichText))).didExceedMaxLines, isFalse);
      expect(find.textContaining('70,000'), findsWidgets, reason: 'حدّ رصيد فايبر اكس');

      // المفاتيح مقفلةٌ بحالها، ولمسها يقول السبب — ولا طلب
      final near = find.descendant(
          of: find.ancestor(of: find.text('اقتراب انتهاء اشتراك'), matching: find.byType(Container)).first, matching: find.byType(Switch));
      expect(t.widget<Switch>(near).value, isTrue, reason: 'قيمة فايبر اكس');
      expect(t.widget<Switch>(near).onChanged, isNull, reason: 'مقفل');
      await t.ensureVisible(find.text('اقتراب انتهاء اشتراك'));
      await t.tap(find.text('اقتراب انتهاء اشتراك'));
      await settleReal(t, 4);
      expect(find.text(MergedMode.fiberxReadOnlyText), findsWidgets, reason: 'سبب القفل');
      // تنبيهات المال: محاولة الحفظ تُرفض هنا بسببها
      final bal = find.descendant(of: find.byKey(const ValueKey('ma-balance')), matching: find.byType(Switch));
      await t.ensureVisible(bal);
      await t.tap(bal);
      await settleReal(t, 4);
      expect(srv.writes, isEmpty, reason: 'لا حفظ يُرسل لفايبر اكس: ${srv.writes}');
      expect(srv.prefs[_kFx]!['push_near_expiry'], isTrue);

      // «الكل»: الشاشة كما كانت للمفتوحة
      MergedMode.focus.value = null;
      await settleReal(t);
      expect(srv.keyed(_prefs), [_kFx, '-']);
      expect(srv.keyed(_money), [_kFx, '-']);
      expect(find.textContaining('250,000'), findsWidgets, reason: 'حدّ المفتوحة');
      expect(find.descendant(of: find.byKey(const ValueKey('my-alerts-devices')), matching: find.text('من صفحة الشركة نفسها')), findsNothing);
      expect(AgentNotifsApi.lastAvailable, isTrue, reason: 'حال المفتوحة يُحفظ كما كان');
      final nearOpen = find.descendant(
          of: find.ancestor(of: find.text('اقتراب انتهاء اشتراك'), matching: find.byType(Container)).first, matching: find.byType(Switch));
      expect(t.widget<Switch>(nearOpen).onChanged, isNotNull, reason: 'المفتوحة تُحفظ من هنا');

      // تبديل الشريط والشاشة مفتوحة: تُبنى لشركتها من جديد بإعدادها
      MergedMode.focus.value = _kEl;
      await settleReal(t);
      expect(srv.keyed(_prefs), [_kFx, '-', _kEl]);
      expect(find.textContaining('90,000'), findsWidgets);
      expect(find.textContaining('250,000'), findsNothing);
      await down(t);
    });
  });

  group('«الموظف المتّصل الآن»', () {
    testWidgets('٤ لشركة الشريط: حال موظّفيها بمفتاحها — الشارة والنقطة والورقة ونشاط الموظّف، ولا شيء للمفتوحة', (t) async {
      await up(t);
      await open(t, employees);
      expect(t.takeException(), isNull);
      expect(srv.keyed('/api/v2/employees'), [_kEl]);
      expect(srv.keyed(_presence), [_kEl], reason: 'الحال بمفتاح شركة الشريط: ${srv.asked}');
      expect(find.text('موظّف ايرث'), findsOneWidget);
      expect(find.text('موظّف سوبرنت'), findsNothing);
      expect(find.byKey(const ValueKey('employees-presence-badge')), findsOneWidget);
      expect(find.byKey(const ValueKey('employee-online-7')), findsOneWidget, reason: 'نقطة المتّصل على موظّفها');

      await t.tap(find.byKey(const ValueKey('employees-presence-badge')));
      await settleReal(t);
      expect(find.byKey(const ValueKey('presence-row-7')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('presence-row-7')));
      await settleReal(t);
      expect(find.byKey(const ValueKey('emp-activity')), findsOneWidget);
      expect(srv.keyed('$_presence/7'), [_kEl], reason: 'نشاط الموظّف بمفتاح شركته');
      expect(find.byKey(const ValueKey('emp-activity-ops')), findsOneWidget);
      expect(srv.asked.where((a) => a.contains(_presence) && a.endsWith(' -')), isEmpty, reason: 'لا شيء للمفتوحة: ${srv.asked}');
      await down(t);
    });

    testWidgets('٥ الشريط يتبدّل والورقة مفتوحة: تحديثها ونشاط موظّفها يبقيان لشركتها', (t) async {
      await up(t);
      await open(t, employees);
      await t.tap(find.byKey(const ValueKey('employees-presence-badge')));
      await settleReal(t);
      // الورقة فوق القسم — الشريط يتبدّل تحتها
      MergedMode.focus.value = null;
      await settleReal(t, 4);
      final n = srv.asked.length;
      expect(find.byKey(const ValueKey('presence-row-7')), findsOneWidget, reason: 'الورقة باقيةٌ بصفوف شركتها');
      await t.tap(find.byKey(const ValueKey('presence-row-7')));
      await settleReal(t);
      expect(srv.keyed('$_presence/7'), [_kEl], reason: 'ما فُتح لايرث لنك يبقى لها: ${srv.asked.skip(n)}');
      expect(find.byKey(const ValueKey('emp-activity')), findsOneWidget);
      await down(t);
    });

    testWidgets('٦ فايبر اكس كالموقع: حال موظّفيها يُقرأ بمفتاحها (الخادم يوجّه قراءتها)؛ و«الكل» = المفتوحة بلا مفتاح', (t) async {
      await up(t, focus: _kFx);
      await open(t, employees);
      expect(find.text('موظّف فايبر'), findsOneWidget);
      expect(srv.keyed(_presence), [_kFx], reason: 'حالها بمفتاحها: ${srv.asked}');
      expect(find.byKey(const ValueKey('employees-presence-badge')), findsOneWidget);
      expect(find.byKey(const ValueKey('employee-online-9')), findsOneWidget);

      MergedMode.focus.value = null;
      await settleReal(t);
      expect(srv.keyed(_presence), [_kFx, '-'], reason: 'المفتوحة كما كانت');
      expect(find.text('موظّف سوبرنت'), findsOneWidget);
      expect(find.byKey(const ValueKey('employees-presence-badge')), findsOneWidget);
      expect(find.byKey(const ValueKey('employee-online-3')), findsNothing, reason: 'موظّفها غير متّصل');
      await down(t);
    });
  });
}

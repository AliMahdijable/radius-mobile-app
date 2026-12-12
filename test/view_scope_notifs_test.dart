// «إخفاء إشعاراته» في «نطاق العرض» (١٣ ديسمبر ٢٠٢٦ — المالك اختار «ب» لاقتراح وكيل: «الاشعارات تجين مال كل الافليتات ماتجي فقط
// الي محددهن»). الخادم: admin_view_scope.hide_notifications + المفتاح view_scope_notifs؛ التطبيق: المفتاح الثالث لكلّ مدير يُرسم
// حين يقول الخادم notifHide:true، ويُرسل hideNotifications وحده حينها (غيابه = «يبقى المحفوظ» — التطبيقات الأقدم لا تمحوه).
//
// العقد test/fixtures/view_scope_contract.json = ردود مسارات server.js الحقيقيّة فوق db.js الحقيقيّ (الجديد والقديم قبل الميزة)
// — مولَّدٌ بـ~/vsn_kit/gen_contract.js على الخادم، لا يُحرَّر باليد.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/view_scope_api.dart';
import 'package:rad_mysvcs/screens/view_scope_screen.dart';
import 'package:rad_mysvcs/services/view_scope_events.dart';

final Map<String, dynamic> _contract =
    jsonDecode(File('test/fixtures/view_scope_contract.json').readAsStringSync()) as Map<String, dynamic>;
Map<String, dynamic> _body(String k) => Map<String, dynamic>.from((_contract[k] as Map)['body'] as Map);

/// خادمٌ وهميّ بحالة المدراء: GET يعيد الحالة، PUT يطبّق ما أُرسل كالخادم (الغائب يبقى) ويعيد الحالة. [notifHide] كالمفتاح.
class _Server implements HttpClientAdapter {
  _Server({required this.notifHide, this.oldServer = false});
  bool notifHide;
  final bool oldServer;
  final state = <String, Map<String, bool>>{
    'm.a': {'hideDebts': false, 'hideSubscribers': false, 'hideNotifications': false},
    'M.B': {'hideDebts': false, 'hideSubscribers': false, 'hideNotifications': true},
    'm.c': {'hideDebts': false, 'hideSubscribers': true, 'hideNotifications': false},
  };
  final puts = <Map<String, dynamic>>[];

  Map<String, dynamic> _reply() => {
        'success': true,
        'managers': [
          for (final e in state.entries)
            {
              'username': e.key,
              'hideDebts': e.value['hideDebts'],
              'hideSubscribers': e.value['hideSubscribers'],
              if (!oldServer) 'hideNotifications': e.value['hideNotifications'],
            },
        ],
        'hiddenCount': state.values.where((v) => v['hideDebts']! || v['hideSubscribers']!).length,
        if (!oldServer) 'notifHide': notifHide,
        'sections': const [],
      };

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (o.method == 'PUT') {
      final b = Map<String, dynamic>.from(o.data as Map);
      puts.add(b);
      final s = state[b['managerUsername']]!;
      s['hideDebts'] = b['hideDebts'] == true;
      s['hideSubscribers'] = b['hideSubscribers'] == true;
      if (!oldServer && notifHide && b.containsKey('hideNotifications')) s['hideNotifications'] = b['hideNotifications'] == true;
    }
    return ResponseBody.fromString(jsonEncode(_reply()), 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

/// يعيد ردّاً ثابتاً من العقد ويسجّل الطلب.
class _Fixed implements HttpClientAdapter {
  _Fixed(this.reply);
  Map<String, dynamic> reply;
  RequestOptions? last;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    last = o;
    return ResponseBody.fromString(jsonEncode(reply), 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _pump(WidgetTester t) async {
  t.view.physicalSize = const Size(390 * 3, 844 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(const MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: ViewScopeScreen())));
  await t.pumpAndSettle();
}

Finder _switchIn(Finder row) => find.descendant(of: row, matching: find.byType(Switch));

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('العقد (ردود الخادم الحقيقيّة)', () {
    test('الخادم الجديد والمفتاح مفتوح: notifHide وhideNotifications لكلّ مدير؛ isHidden لا تعدّ الإشعارات (كـhiddenCount)', () async {
      final a = _Fixed(_body('get_on'));
      ApiClient.dio.httpClientAdapter = a;
      final r = await ViewScopeApi.load();
      expect(r.notifHide, isTrue);
      final byName = {for (final m in r.managers!) m.username: m};
      expect(byName['M.B']!.hideNotifications, isTrue);
      expect(byName['M.B']!.isHidden, isFalse, reason: 'الإشعارات وحدها لا تُخفي من الشاشات');
      expect(byName['M.B']!.anyHidden, isTrue);
      expect(byName['m.c']!.hideSubscribers, isTrue);
      expect(r.managers!.where((m) => m.isHidden).length, _body('get_on')['hiddenCount']);
    });

    test('المفتاح مطفأ ⇒ notifHide:false (المحفوظ يُقرأ ولا يُرسم)؛ والخادم القديم ⇒ false بلا حقول', () async {
      ApiClient.dio.httpClientAdapter = _Fixed(_body('get_off'));
      final off = await ViewScopeApi.load();
      expect(off.notifHide, isFalse);
      ApiClient.dio.httpClientAdapter = _Fixed(_body('get_old_server'));
      final old = await ViewScopeApi.load();
      expect(old.notifHide, isFalse);
      expect(old.managers!.every((m) => !m.hideNotifications), isTrue);
      expect(old.managers!.firstWhere((m) => m.username == 'm.c').hideDebts, isTrue);
    });

    test('الحفظ: hideNotifications يُرسل حين يُعطى وحده؛ notifHide من الردّ، والخادم القديم ⇒ null', () async {
      final a = _Fixed(_body('put_notif_on'));
      ApiClient.dio.httpClientAdapter = a;
      final r = await ViewScopeApi.save(managerUsername: 'M.B', hideDebts: false, hideSubscribers: false, hideNotifications: true);
      expect(Map<String, dynamic>.from(a.last!.data as Map),
          {'managerUsername': 'M.B', 'hideDebts': false, 'hideSubscribers': false, 'hideNotifications': true});
      expect(r.ok, isTrue);
      expect(r.notifHide, isTrue);
      expect(r.managers!.firstWhere((m) => m.username == 'M.B').hideNotifications, isTrue);
      a.reply = _body('put_old_server');
      final o = await ViewScopeApi.save(managerUsername: 'm.c', hideDebts: true, hideSubscribers: false);
      expect((a.last!.data as Map).containsKey('hideNotifications'), isFalse, reason: 'غيابه = يبقى المحفوظ');
      expect(o.notifHide, isNull);
    });

    test('العقد نفسه يثبت القاعدة: تطبيقٌ قديم يُظهر المدير ⇒ «إشعاراته» تبقى؛ والمفتاح مطفأ ⇒ الحقل يُهمل', () {
      final b = _body('put_visible_old_client');
      expect(((b['managers'] as List).firstWhere((m) => m['username'] == 'M.B') as Map)['hideNotifications'], isTrue);
      final off = _body('put_off_ignored');
      expect(((off['managers'] as List).firstWhere((m) => m['username'] == 'm.a') as Map)['hideNotifications'], isFalse);
      expect(off['notifHide'], isFalse);
    });
  });

  group('الشاشة', () {
    testWidgets('المفتاح مفتوح: «إخفاء إشعاراته» لكلّ مدير؛ تبديله يرسل الحقل ولا يعيد جلب القوائم والرئيسيّة', (t) async {
      final s = _Server(notifHide: true);
      ApiClient.dio.httpClientAdapter = s;
      await _pump(t);
      expect(find.text('إخفاء إشعاراته'), findsNWidgets(3));
      expect(find.textContaining('«إخفاء إشعاراته»: لا تصلك إشعارات انتهاء مشتركيه'), findsOneWidget);
      final before = ViewScopeEvents.changed.value;
      final row = find.byKey(const ValueKey('vs-notif-m.a'));
      await t.tap(_switchIn(row));
      await t.pumpAndSettle();
      expect(s.puts.single, {'managerUsername': 'm.a', 'hideDebts': false, 'hideSubscribers': false, 'hideNotifications': true});
      expect(t.widget<Switch>(_switchIn(row)).value, isTrue, reason: 'حقيقة الخادم بعد الحفظ');
      expect(ViewScopeEvents.changed.value, before, reason: '«إشعاراته» وحدها لا تمسّ الشاشات');
      // مفتاح «مشتركيه» يحمل «إشعاراته» كما هي (لا يمحوها) ويُبلّغ الشاشات
      await t.tap(_switchIn(find.ancestor(of: find.text('إخفاء مشتركيه').first, matching: find.byType(Row)).first));
      await t.pumpAndSettle();
      expect(s.puts.last['hideNotifications'], isTrue);
      expect(s.puts.last['hideSubscribers'], isTrue);
      expect(ViewScopeEvents.changed.value, before + 1);
    });

    testWidgets('المفتاح مطفأ للصفحة أو خادمٌ أقدم: مفتاحان كما كانا، والحفظ بلا الحقل', (t) async {
      for (final s in [_Server(notifHide: false), _Server(notifHide: false, oldServer: true)]) {
        ApiClient.dio.httpClientAdapter = s;
        await _pump(t);
        expect(find.text('إخفاء إشعاراته'), findsNothing);
        expect(find.textContaining('«إخفاء إشعاراته»'), findsNothing);
        await t.tap(_switchIn(find.ancestor(of: find.text('إخفاء ديونه').first, matching: find.byType(Row)).first));
        await t.pumpAndSettle();
        expect(s.puts.single.containsKey('hideNotifications'), isFalse);
        expect(s.state['M.B']!['hideNotifications'], isTrue, reason: 'ما اختاره الوكيل من جهازٍ أحدث يبقى');
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('بطاقة مديرٍ إشعاراته وحدها مخفيّة: جرسٌ مشطوب برأسها لا عينٌ مشطوبة (مشتركوه ظاهرون)؛ والمفتاح مطفأ ⇒ كما كانت', (t) async {
      ApiClient.dio.httpClientAdapter = _Server(notifHide: true);
      await _pump(t);
      // الجرس المشطوب: رأس بطاقة M.B + مفتاح «إخفاء إشعاراته» في البطاقات الثلاث
      expect(find.byIcon(LucideIcons.bellOff300), findsNWidgets(4));
      // العين المشطوبة: أيقونة الشرح أعلى الشاشة + رأس m.c (مخفيّ المشتركين) وحده
      expect(find.byIcon(LucideIcons.eyeOff300), findsNWidgets(2));
      await t.pumpWidget(const SizedBox());
      ApiClient.dio.httpClientAdapter = _Server(notifHide: false);
      await _pump(t);
      expect(find.byIcon(LucideIcons.bellOff300), findsNothing, reason: 'المفتاح مطفأ ⇒ رأس M.B كما كان');
      expect(find.byIcon(LucideIcons.eyeOff300), findsNWidgets(2));
    });
  });
}

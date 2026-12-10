// شاشة المشتركين الحقيقيّة أمام خادمٍ وهميّ (١ ديسمبر — المالك: «تطبيق الحاسبه والموبايل نريد البحث باوسطه رقم الهاتف او رقم الهاتف
// الثاني وتطبيق الحاسبة حقل رقم الهاتف خلي يظهر الرقم ان وجد او اي رقم موجود مع تميز هذا رقم ساس لو ثانوي»):
// - جدول الحاسبة: رقمه بالساس وتحته «ساس»؛ بلا رقمٍ بالساس ⇒ «الرقم الثاني» وتحته «ثانوي»؛ بلا هذا ولا ذاك ⇒ «—».
// - البحث (الحاسبة والهاتف): برقمه الثاني، وبرقمه بالساس كما يُكتب محلّيّاً (07…) وهو مخزَّنٌ دوليّاً (9647…)، وبأرقامٍ عربيّة.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';
import 'package:rad_mysvcs/services/known_slow_list.dart';
import 'package:rad_mysvcs/services/subscriber_contacts_index.dart';

import 'visual_perm/visual_perm_harness.dart';

const _desk = VisualDevice('desk', Size(1440, 900), 2);

Map<String, Object?> _row(int i, String user, {String? phone, String? mobile}) => {
      'idx': 900 + i,
      'username': user,
      'firstname': 'مشترك$i',
      'lastname': 'تجربة',
      if (phone != null) 'phone': phone,
      if (mobile != null) 'mobile': mobile,
      'profile_name': 'FTTH 35',
      'profile_id': 9,
      'remaining_days': 10,
      'expiration': '2026-12-20 00:00:00',
      'enabled': 1,
      'notes': '',
      'debt': 0,
      'hasDebt': false,
    };

final _rows = [
  _row(1, 'sas1.j', phone: '9647801234567'),
  _row(2, 'jaz2.j'),
  _row(3, 'none3.j'),
  _row(4, 'mob4.j', mobile: '9647722223333'),
];

/// «رقم الإرسال» (١٠ ديسمبر): sas1.j رقمه بالساس وثانيه رقم الإرسال.
bool _primarySas1 = false;

class _Srv implements HttpClientAdapter {
  _Srv(this.inner);
  final HttpClientAdapter inner;
  int contactsAll = 0;

  static ResponseBody _json(Object body) => ResponseBody.fromString(jsonEncode(body), 200, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    final m = o.method.toUpperCase();
    if (m == 'GET' && o.uri.path == '/api/v2/subscribers') {
      if (o.uri.queryParameters.containsKey('page')) {
        return _json({'success': true, 'paged': true, 'data': _rows.take(1).toList(), 'total': _rows.length, 'last_page': _rows.length});
      }
      return _json({'success': true, 'data': _rows});
    }
    if (m == 'GET' && o.uri.path == '/api/v2/subscriber-contacts/all') {
      contactsAll++;
      return _json({
        'success': true,
        'enabled': true,
        'contacts': {
          'JAZ2.j': {'wa_phone2': '07901112233', 'tg_contact': null},
          'tgonly.j': {'wa_phone2': null, 'tg_contact': '@someone'},
          if (_primarySas1) 'sas1.j': {'wa_phone2': '07905556666', 'tg_contact': null, 'send_to': 'wa2'},
        },
      });
    }
    return inner.fetch(o, s, c);
  }

  @override
  void close({bool force = false}) {}
}

late _Srv _srv;

Future<void> _setUp() async {
  _srv = _Srv(await visualSetUp(s1bSasOwner));
  KnownSlowList.adminId = () async => 'ftth:1460';
  KnownSlowList.now = DateTime.now;
  ApiClient.dio.httpClientAdapter = _srv;
  SubscribersApi.clearAllCaches();
  BigSubscribersApi.reset();
  SubscriberContactsIndex.reset();
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 14; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
}

Future<void> _search(WidgetTester t, String q) async {
  await t.enterText(find.byType(TextField).first, q);
  await t.pump(const Duration(milliseconds: 450)); // تخميد البحث ٤٠٠مث
  await _settle(t);
}

const _deskDark = VisualDevice('desk_dark', Size(1440, 900), 2, dark: true);

/// لقطات المراجعة (`--dart-define=VISUAL_OUT=<dir>` وحده): الجدول فاتحاً وغامقاً وبخطٍّ مكبَّر ١٫٢، وعمود الهاتف بأضيق عرضه.
const _shots = String.fromEnvironment('VISUAL_OUT');

void main() {
  setUpAll(visualSetUpAll);
  tearDown(SubscriberContactsIndex.reset);

  if (_shots.isNotEmpty) {
    for (final (d, scale) in [(_desk, 1.0), (_deskDark, 1.0), (_desk, 1.2)]) {
      testWidgets('لقطة: جدول الحاسبة ${d.tag} ×$scale', (t) async {
        await _setUp();
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
        await pumpVisual(t, d, home: (_) => DesktopScope(child: SubscribersScreen(filterCmd: cmd)));
        await _settle(t);
        await shoot(t, s1bSasOwner, 'phone2_table_x${scale == 1 ? '10' : '12'}', d, _srv.inner as VisualServer);
        await t.pumpWidget(const SizedBox());
        await _settle(t);
      });
    }
  }

  testWidgets('جدول الحاسبة: رقم الساس «ساس»، والرقم الثاني «ثانوي»، وبلا رقم «—»', (t) async {
    await _setUp();
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await pumpVisual(t, _desk, home: (_) => DesktopScope(child: SubscribersScreen(filterCmd: cmd)));
    await _settle(t);

    expect(_srv.contactsAll, 1, reason: 'طلبٌ واحد لكلّ أرقام الصفحة');
    expect(find.text('07801234567'), findsOneWidget, reason: 'رقم الساس بصيغته المحلّيّة');
    expect(find.text('07722223333'), findsOneWidget, reason: 'الموبايل حين لا هاتف');
    expect(find.text('07901112233'), findsOneWidget, reason: 'الرقم الثاني لمن لا رقم له بالساس');
    expect(find.text('ساس'), findsNWidgets(2));
    expect(find.text('ثانوي'), findsOneWidget);
    expect(find.byKey(const ValueKey('sub-phone-tag-second')), findsOneWidget);
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox());
    await _settle(t);
  });

  testWidgets('البحث بالحاسبة: بالرقم الثاني، وبرقم الساس محلّيّاً، وبأرقامٍ عربيّة', (t) async {
    await _setUp();
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await pumpVisual(t, _desk, home: (_) => DesktopScope(child: SubscribersScreen(filterCmd: cmd)));
    await _settle(t);

    await _search(t, '0790111');
    expect(find.textContaining('jaz2.j'), findsWidgets, reason: 'برقمه الثاني');
    expect(find.textContaining('sas1.j'), findsNothing);
    expect(find.textContaining('mob4.j'), findsNothing);

    await _search(t, '07801234567');
    expect(find.textContaining('sas1.j'), findsWidgets, reason: '🐛 07… يجد 9647… (كان لا يجده)');
    expect(find.textContaining('jaz2.j'), findsNothing);

    await _search(t, '٠٧٧٢٢٢');
    expect(find.textContaining('mob4.j'), findsWidgets, reason: 'أرقامٌ عربيّة، والموبايل');
    expect(find.textContaining('sas1.j'), findsNothing);

    await _search(t, 'none3');
    expect(find.textContaining('none3.j'), findsWidgets, reason: 'اليوزر كما كان');
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox());
    await _settle(t);
  });

  testWidgets('البحث بالهاتف (الموبايل): بالرقم الثاني وبرقم الساس محلّيّاً', (t) async {
    await _setUp();
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await pumpVisual(t, phone, home: (_) => SubscribersScreen(filterCmd: cmd));
    await _settle(t);
    expect(find.textContaining('sas1.j'), findsWidgets);

    await _search(t, '07901112233');
    expect(find.textContaining('jaz2.j'), findsWidgets, reason: 'برقمه الثاني');
    expect(find.textContaining('sas1.j'), findsNothing);

    await _search(t, '0780 123');
    expect(find.textContaining('sas1.j'), findsWidgets);
    expect(find.textContaining('jaz2.j'), findsNothing);
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox());
    await _settle(t);
  });

  testWidgets('«رقم الإرسال» (١٠ ديسمبر): الجدول يعرض الثاني بوسمه «رقم الإرسال» بدل رقم الساس، وغيره كما كان', (t) async {
    _primarySas1 = true;
    addTearDown(() => _primarySas1 = false);
    await _setUp();
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await pumpVisual(t, _desk, home: (_) => DesktopScope(child: SubscribersScreen(filterCmd: cmd)));
    await _settle(t);
    expect(find.text('07905556666'), findsOneWidget, reason: 'رقم الإرسال الثاني معروضاً');
    expect(find.text('07801234567'), findsNothing, reason: 'رقمه بالساس متجاهَل لا يُعرض بالخلية');
    expect(find.byKey(const ValueKey('send-tag-send')), findsOneWidget);
    expect(find.text('ثانوي'), findsOneWidget, reason: 'jaz2.j كما كان');
    expect(find.text('ساس'), findsOneWidget, reason: 'mob4.j كما كان');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await _settle(t);
  });

  testWidgets('«رقم الإرسال» (١٠ ديسمبر): بقائمة الهاتف أيقونةٌ رفيعة بجانب اسم من الرسائل له للثاني — وحده', (t) async {
    _primarySas1 = true;
    addTearDown(() => _primarySas1 = false);
    await _setUp();
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await pumpVisual(t, phone, home: (_) => SubscribersScreen(filterCmd: cmd));
    await _settle(t);
    expect(find.byKey(const ValueKey('sub-send-second')), findsOneWidget, reason: 'sas1.j وحده');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await _settle(t);
  });
}

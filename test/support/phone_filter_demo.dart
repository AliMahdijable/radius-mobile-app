import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/app_status_api.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/services/known_slow_list.dart';
import 'package:rad_mysvcs/services/subscriber_contacts_index.dart';

import '../visual_perm/visual_perm_harness.dart';

/// وكيلٌ تجريبيّ لفلتر «رقم الهاتف» (١٢ ديسمبر): ١٢ مشتركاً — ثمانيةٌ لهم رقم (واحدةٌ برقمها الثاني وحده)، أربعةٌ بلا أيّ رقم (فارغ أو
/// «0»)، وثلاثةٌ لهم رقمٌ ثانٍ (أحدهم «رقم الإرسال»). يستعمله اختبار الميزة ولقطاتها.
///
/// (idx, الاسم، اليوزر، أيّام الاشتراك، مفعّل، متّصل، دين، حال التطبيق، أندرويد، آيفون، فتحه قبل N يوم، رقم الشركة، الرقم الثاني)
const pfPeople = <(int, String, String, int, bool, bool, int, String?, int, int, int, String, String?)>[
  (901, 'علي حسن جبار', 'ali.hasan@demo', 24, true, true, 0, 'on', 1, 0, 0, '07801234501', null),
  (902, 'زينب كاظم', 'zainab.k@demo', 17, true, false, 0, 'off', 0, 1, 3, '07701234502', '07501112233'),
  (903, 'مصطفى جاسم', 'mustafa.j@demo', -4, true, false, 0, 'old', 1, 0, 12, '', null),
  (904, 'حسين علي كريم', 'hussein.ak@demo', 28, true, true, 0, null, 0, 0, 0, '07901234504', null),
  (905, 'نور الهدى صباح', 'noor.s@demo', 2, true, false, 0, 'on', 1, 1, 1, '', '07712223344'),
  (906, 'كرار عباس', 'karrar.a@demo', 11, false, false, 0, null, 0, 0, 0, '0', null),
  (907, 'سجاد محمد', 'sajjad.m@demo', 9, true, false, 0, 'off', 1, 0, 6, '07801234507', null),
  (908, 'فاطمة عادل', 'fatima.adel@demo', 20, true, false, 25000, null, 0, 0, 0, '', null),
  (909, 'محمد رضا', 'mohammed.r@demo', -1, true, true, 0, 'old', 0, 1, 20, '07701234509', '07809998877'),
  (910, 'عباس فاضل', 'abbas.f@demo', -9, true, false, 15000, null, 0, 0, 0, '07501234510', null),
  (911, 'عبد الرحمن عبد الكريم الموسوي', 'abdulrahman.almusawi@demo', 15, true, false, 0, 'on', 1, 0, 0, '', null),
  (912, 'رسل أحمد', 'rusul.a@demo', 30, true, false, 0, null, 0, 0, 0, '07811234512', null),
];

/// من لا رقم له بالشركة ولا رقم ثانٍ («بلا رقم»).
const pfNone = ['mustafa.j@demo', 'karrar.a@demo', 'fatima.adel@demo', 'abdulrahman.almusawi@demo'];

/// من له رقمٌ ثانٍ («لديه رقم ثانٍ») — نور الهدى برقمها الثاني وحده.
const pfSecond = ['zainab.k@demo', 'noor.s@demo', 'mohammed.r@demo'];

String _day(int fromToday) {
  final t = DateTime.now().add(Duration(days: fromToday));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} 23:59:00';
}

List<Map<String, Object?>> pfRows() => [
      for (final p in pfPeople)
        {
          'idx': p.$1,
          'username': p.$3,
          'firstname': p.$2.split(' ').first,
          'lastname': p.$2.split(' ').skip(1).join(' '),
          'phone': p.$12,
          'parent_username': p.$1 % 3 == 0 ? 'branch@demo' : 'admin@demo',
          'profile_name': p.$1.isEven ? 'Economy' : 'Standard',
          'profile_id': p.$1.isEven ? 20 : 21,
          'remaining_days': p.$4,
          'expiration': _day(p.$4),
          'enabled': p.$5 ? 1 : 0,
          'notes': p.$7 > 0 ? '-${p.$7}' : '',
          'debt': p.$7,
          'hasDebt': p.$7 > 0,
          'package_price': 35000,
        },
    ];

/// الأرقام الثانية كما يعيدها الخادم (`…/subscriber-contacts/all`).
({Map<String, String> wa2, Set<String> primary}) pfContacts() => (
      wa2: {
        for (final p in pfPeople)
          if (p.$13 != null) p.$3.toLowerCase(): p.$13!,
      },
      primary: {'mohammed.r@demo'},
    );

Map<String, Object?> _appStatus() {
  final now = DateTime.now().millisecondsSinceEpoch;
  final subs = [
    for (final p in pfPeople)
      if (p.$8 != null) {'idx': '${p.$1}', 's': p.$8, 'seen': now - p.$11 * 86400000, 'android': p.$9, 'iphone': p.$10},
  ];
  int n(String s) => subs.where((x) => x['s'] == s).length;
  return {
    'success': true,
    'enabled': true,
    'summary': {'on': n('on'), 'off': n('off'), 'old': n('old'), 'total': subs.length},
    'subscribers': subs,
  };
}

class PfServer implements HttpClientAdapter {
  PfServer(this.inner);
  final HttpClientAdapter inner;

  /// الحساب الكبير: القائمة صفحاتٌ من الساس ([bigTotal] مجموعها) — الصفوف نفسها بصفحةٍ واحدة.
  static int bigTotal = 0;

  /// صفوفٌ بديلة للقائمة (null ⇒ [pfRows])، و«حالة تطبيق المشترك» مفعّلة؟
  static List<Map<String, Object?>>? rows;
  static bool appEnabled = true;

  /// الحساب الكبير — فلتر «رقم الهاتف» (٢٥ ديسمبر): ما يضعه الخادم في `summary.phone` لطلبٍ يحمل `phone_tab` (دالّةٌ من استعلامه)؛
  /// null ⇒ خادمٌ أقدم (ملخّصٌ بلا phone). والصفحة بـ`?phone=` تُرشَّح بتعريف الوكيل التجريبيّ ([pfNone]/[pfSecond]).
  static Map<String, Object?> Function(Map<String, String> q)? bigPhone;

  /// رمزٌ يُرفض به طلب الصفحة الحامل `phone` (409) — العدّادات سليمة والصفحة ترفض.
  static String? bigPhoneRefuse;

  /// الملخّص يتعذّر (500) حين يُطلب بـ`phone_tab`.
  static bool bigPhoneFail = false;

  /// عدد صفحات الكبير (الثانية تعيد صفّاً إضافيّاً لـ«تحميل المزيد»).
  static int bigPages = 1;

  /// يوزراتٌ لا تعيدها صفحة الكبير (بحث الساس لا يعرف «الرقم الثاني» — صاحبه يُجلب بيوزره ويُقدَّم).
  static Set<String> bigOmit = const {};

  /// تأخير جواب العدّادات (طلب `phone_tab`) — لحالة «لم تصل بعد».
  static Duration bigPhoneDelay = Duration.zero;

  /// طلبات القائمة والملخّص بترتيبها (للتحقّق ممّا أُرسل).
  static final List<Uri> log = [];

  static List<Uri> get pageRequests => [for (final u in log) if (u.path == '/api/v2/subscribers' && u.queryParameters['size'] != '1') u];
  static List<Uri> get phoneCountRequests => [for (final u in log) if (u.path == '/api/v2/subscribers-summary' && u.queryParameters.containsKey('phone_tab')) u];

  ResponseBody _json(Object body) => ResponseBody.fromString(jsonEncode(body), 200, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    final get = o.method.toUpperCase() == 'GET';
    if (get && (o.uri.path == '/api/v2/subscribers' || o.uri.path == '/api/v2/subscribers-summary')) log.add(o.uri);
    if (get && o.uri.path == '/api/v2/subscribers-summary' && bigTotal > 0) {
      final q = o.uri.queryParameters;
      final asked = q.containsKey('phone_tab');
      if (asked && bigPhoneFail) return ResponseBody.fromString('{"success":false}', 500, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});
      if (asked && bigPhoneDelay > Duration.zero) await Future<void>.delayed(bigPhoneDelay);
      final ph = asked ? bigPhone?.call(q) : null;
      return _json({
        'success': true,
        'summary': {
          'app': {'all': bigTotal, 'active': bigTotal - 2, 'expired': 2, 'online': 3, 'offline': 5, 'disabled': 1, 'nearExpiry': 1, 'onlineNoPlan': 0},
          if (ph != null) 'phone': ph,
        },
      });
    }
    if (get && o.uri.path == '/api/v2/subscribers' && o.uri.queryParameters.containsKey('page') && bigTotal > 0) {
      final q = o.uri.queryParameters;
      final first = (q['page'] ?? '1') == '1';
      final phone = q['phone'];
      if (phone != null && bigPhoneRefuse != null) {
        return ResponseBody.fromString(jsonEncode({'success': false, 'code': bigPhoneRefuse, 'message': 'تعذّر الآن ترشيح القائمة برقم الهاتف — أزل فلتر «رقم الهاتف» أو حاول بعد قليل'}), 409,
            headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});
      }
      // الصفحة بالفلتر: صفوف الوكيل التجريبيّ بتعريف الخادم (بلا رقم / لديه رقم ثانٍ / البقيّة)
      bool keep(Map<String, Object?> r) => switch (phone) {
            'none' => pfNone.contains(r['username']),
            'second' => pfSecond.contains(r['username']),
            'has' => !pfNone.contains(r['username']),
            _ => true,
          };
      final data = first
          ? [for (final r in pfRows()) if (keep(r) && !bigOmit.contains(r['username'])) r]
          : [if (bigPages > 1 && q['page'] == '2') {...pfRows().first, 'idx': 990, 'username': 'page2.user@demo', 'firstname': 'صفحة', 'lastname': 'ثانية'}];
      return _json({
        'success': true,
        'paged': true,
        'data': data,
        'total': phone == null ? bigTotal : data.length + (bigPages > 1 ? 1 : 0),
        'last_page': bigPages,
        if (phone != null) 'phone': phone,
      });
    }
    if (get && o.uri.path == '/api/v2/subscribers' && !o.uri.queryParameters.containsKey('page')) {
      return _json({'success': true, 'data': rows ?? pfRows()});
    }
    if (get && o.uri.path == '/api/v2/online-users') {
      return _json({
        'success': true,
        'data': [
          for (final p in pfPeople)
            if (p.$6) {'username': p.$3, 'framedipaddress': '10.0.0.${p.$1 - 900}', 'acctsessiontime': 5400},
        ],
      });
    }
    if (get && o.uri.path == AppStatusStore.path) {
      return _json(appEnabled ? _appStatus() : {'success': true, 'enabled': false, 'summary': <String, Object?>{}, 'subscribers': <Object>[]});
    }
    return inner.fetch(o, s, c);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> pfSettle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
}

/// يهيّئ الخادم الوهميّ والجلسة. [contacts]: بديل جلب الأرقام الثانية (الافتراضيّ: [pfContacts])؛ [ensure] = false ⇒ لا تُجلب قبل
/// الشاشة (لحالتَي «جارٍ الجلب» و«تعذّر»). يُستدعى داخل `t.runAsync`.
Future<void> pfSetUp({
  Future<({Map<String, String> wa2, Set<String> primary})?> Function()? contacts,
  bool ensure = true,
}) async {
  ApiClient.dio.httpClientAdapter = PfServer(await visualSetUp(s1bSasOwner));
  KnownSlowList.adminId = () async => 'supernet:12';
  KnownSlowList.now = DateTime.now;
  SubscribersApi.clearAllCaches();
  BigSubscribersApi.reset();
  SubscriberContactsIndex.reset();
  SubscriberContactsIndex.debugFetchAll = contacts ?? () async => pfContacts();
  if (ensure) await SubscriberContactsIndex.ensure(fresh: true);
  await AppStatusStore.load(force: true);
}

void pfTearDown() {
  PfServer.bigTotal = 0;
  PfServer.rows = null;
  PfServer.appEnabled = true;
  PfServer.bigPhone = null;
  PfServer.bigPhoneRefuse = null;
  PfServer.bigPhoneFail = false;
  PfServer.bigPages = 1;
  PfServer.bigPhoneDelay = Duration.zero;
  PfServer.bigOmit = const {};
  PfServer.log.clear();
  BigSubscribersApi.reset();
  SubscriberContactsIndex.debugFetchAll = null;
  SubscriberContactsIndex.reset();
}

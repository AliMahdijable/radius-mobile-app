import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/phone_filter.dart';
import 'package:rad_mysvcs/services/subscriber_contacts_index.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// «كل الشركات» — «الأرقام الثانية» لكلّ شركة (٢١ ديسمبر — المالك: «كملهن»): فلتر «رقم الهاتف» والبحث بالرقم الثاني وخانة الهاتف
/// كانت للمفتوحة وحدها (الخادم لم يوجّه /subscriber-contacts/all — 1222dcex يوجّهه). كلّ صفٍّ بأرقام شركته، والرقم واليوزر نفسهما في
/// شركتين لا يلتبسان، وصفّ شركةٍ لم تُعرف أرقامها خارج العدّ والتصفية (لا «بلا رقم» كاذبة).
const _kA = 'c0000000000a1';
const _kB = 'c0000000000b1';

Subscriber _sub(String user, {String? company, String phone = ''}) {
  final s = Subscriber.fromJson({'idx': '1', 'username': user, 'firstname': 'علي', 'lastname': 'حسن', 'phone': phone});
  return company == null ? s : s.withCompany(company);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final asked = <String>[];
  ({Map<String, String> wa2, Set<String> primary})? Function(String)? reply;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    SubscriberContactsIndex.reset();
    asked.clear();
    reply = (k) => k == _kA ? (wa2: {'ali': '07701112222'}, primary: {'ali'}) : (k == _kB ? (wa2: <String, String>{}, primary: <String>{}) : null);
    SubscriberContactsIndex.debugFetchCompany = (k) async {
      asked.add(k);
      return reply!(k);
    };
    MergedMode.active.value = true;
  });
  tearDown(() {
    SubscriberContactsIndex.debugFetchCompany = null;
    SubscriberContactsIndex.reset();
    MergedMode.active.value = false;
  });

  test('كلّ صفٍّ بأرقام شركته — اليوزر نفسه بشركتين لا يلتبس، و«رقم الإرسال» من شركته', () async {
    await SubscriberContactsIndex.ensureCompanies([_kA, _kB]);
    expect(asked, unorderedEquals([_kA, _kB]));
    expect(SubscriberContactsIndex.wa2Of(_sub('ali', company: _kA)), '07701112222');
    expect(SubscriberContactsIndex.wa2Of(_sub('ali', company: _kB)), isNull);
    expect(SubscriberContactsIndex.primaryOf(_sub('ali', company: _kA)), isTrue);
    expect(SubscriberContactsIndex.primaryOf(_sub('ali', company: _kB)), isFalse);
    expect(SubscriberContactsIndex.phoneMatches(_sub('ali', company: _kA), '7701112222'), isTrue);
    expect(SubscriberContactsIndex.phoneMatches(_sub('ali', company: _kB), '7701112222'), isFalse);
  });

  test('الفلتر: يظهر بـ«كل الشركات»، ويعدّ ويصفّي صفوف الشركات المعروفة وحدها — شركةٌ لم تُعرف أرقامها خارجه', () async {
    reply = (k) => k == _kA ? (wa2: {'ali': '07701112222'}, primary: <String>{}) : null; // «باء» تعذّرت
    expect(PhoneFilters.shownFor(big: false, table: false, phoneColumn: true), isTrue);
    expect(PhoneFilters.ready, isFalse, reason: 'لا أرقام معروفة بعد');
    await SubscriberContactsIndex.ensureCompanies([_kA, _kB]);
    expect(PhoneFilters.ready, isTrue);
    final rows = [
      _sub('ali', company: _kA), // رقمٌ ثانٍ
      _sub('bob', company: _kA), // بلا رقم
      _sub('cat', company: _kA, phone: '07801234567'), // رقم الشركة
      _sub('ali', company: _kB), // شركته لم تُعرف
    ];
    expect(PhoneFilters.counts(rows), {PhoneFilter.has: 2, PhoneFilter.none: 1, PhoneFilter.second: 1});
    expect(rows.where((s) => PhoneFilters.matches(PhoneFilter.none, s)).map((s) => s.username), ['bob']);
    expect(PhoneFilters.matches(PhoneFilter.has, rows[3]), isFalse, reason: 'لا حكم على صفّ شركةٍ لم تُعرف أرقامها');
    expect(SubscriberContactsIndex.knownFor(rows[3]), isFalse);
  });

  test('المدّة والتعذّر: ضمن مدّتها لا طلب، والتعذّر لا يُعاد قبل ٣٠ ثانية، وfresh الآن', () async {
    reply = (k) => k == _kA ? (wa2: <String, String>{}, primary: <String>{}) : null;
    await SubscriberContactsIndex.ensureCompanies([_kA, _kB]);
    asked.clear();
    await SubscriberContactsIndex.ensureCompanies([_kA, _kB]);
    expect(asked, isEmpty);
    await SubscriberContactsIndex.ensureCompanies([_kA, _kB], fresh: true);
    expect(asked, unorderedEquals([_kA, _kB]));
  });

  test('ما حفظته ورقة الأرقام لصفّ شركةٍ يظهر فوراً بأرقام شركته — وشركةٌ لم تُعرف لا شيء', () async {
    reply = (k) => k == _kA ? (wa2: <String, String>{}, primary: <String>{}) : null;
    await SubscriberContactsIndex.ensureCompanies([_kA, _kB]);
    var bumps = 0;
    void on() => bumps++;
    SubscriberContactsIndex.version.addListener(on);
    addTearDown(() => SubscriberContactsIndex.version.removeListener(on));
    SubscriberContactsIndex.remember(_sub('dan', company: _kA), '07709998888', primary: true);
    expect(SubscriberContactsIndex.wa2Of(_sub('dan', company: _kA)), '07709998888');
    expect(SubscriberContactsIndex.primaryOf(_sub('dan', company: _kA)), isTrue);
    SubscriberContactsIndex.remember(_sub('dan', company: _kB), '07709998888');
    expect(SubscriberContactsIndex.wa2Of(_sub('dan', company: _kB)), isNull);
    expect(bumps, 1);
  });

  test('خروجٌ أو تبديل شركة يمسح أرقام الشركات', () async {
    await SubscriberContactsIndex.ensureCompanies([_kA, _kB]);
    expect(SubscriberContactsIndex.knownFor(_sub('ali', company: _kA)), isTrue);
    SubscriberContactsIndex.reset();
    expect(SubscriberContactsIndex.knownFor(_sub('ali', company: _kA)), isFalse);
    expect(SubscriberContactsIndex.wa2Of(_sub('ali', company: _kA)), isNull);
  });

  test('الربط بالشاشة: القائمة المدموجة تجلب أرقام كلّ شركةٍ ظهرت صفوفها', () {
    final src = File('lib/screens/subscribers/subscribers_screen.dart').readAsStringSync();
    final start = src.indexOf('Future<void> _loadMerged(');
    final end = src.indexOf('Future<void> _loadMergedSide(', start);
    expect(src.substring(start, end), contains('SubscriberContactsIndex.ensureCompanies('));
  });
}

// البحث برقم الهاتف والرقم الثاني (١ ديسمبر — المالك: «تطبيق الحاسبه والموبايل نريد البحث باوسطه رقم الهاتف او رقم الهاتف الثاني
// … حقل رقم الهاتف خلي يظهر الرقم ان وجد او اي رقم موجود مع تميز هذا رقم ساس لو ثانوي»).
// ١) PhoneSearch: قلب الرقم من الطرفين (07… يجد 9647…، والأرقام العربيّة)، والمطابقة الحرفيّة القديمة باقية، والاستعلام بحرفٍ ليس رقماً.
// ٢) SubscriberContactsIndex: خريطة «الرقم الثاني» للصفحة — الجلب ومدّته، الفشل، المحفوظ فوراً، الموظّف بلا هواتف، «كل الشركات»،
//    والحساب الكبير (صفوفٌ يطابقها رقمها الثاني ولم يأتِ بها الساس).
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/util/phone_search.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/subscriber_contacts_index.dart';

Subscriber _sub(String u, {String? phone, String? mobile, String? key}) => Subscriber(
      username: u,
      firstname: 'م',
      lastname: u,
      phone: phone,
      mobile: mobile,
      companyKey: key,
    );

void main() {
  group('PhoneSearch.digitsOf — متى يكون الاستعلام رقماً', () {
    test('أرقامٌ وزينة الكتابة ⇒ أرقامه اللاتينيّة', () {
      expect(PhoneSearch.digitsOf('0780 123 4567'), '07801234567');
      expect(PhoneSearch.digitsOf('+964 (780) 123-4567'), '9647801234567');
      expect(PhoneSearch.digitsOf('  07801  '), '07801');
    });
    test('أرقامٌ عربيّة وفارسيّة ⇒ لاتينيّة', () {
      expect(PhoneSearch.digitsOf('٠٧٨٠١٢٣٤٥٦٧'), '07801234567');
      expect(PhoneSearch.digitsOf('۰۷۸۰'), '0780');
    });
    test('لصقٌ من واتساب بعلامات الاتّجاه والمسافة غير المنكسرة', () {
      expect(PhoneSearch.digitsOf('‎+964 780 123 4567‏'), '9647801234567');
    });
    test('فيه حرف ⇒ ليس رقماً (user2020 لا يطابق كلّ هاتفٍ فيه 2020)', () {
      expect(PhoneSearch.digitsOf('user2020'), '');
      expect(PhoneSearch.digitsOf('علي 0780'), '');
      expect(PhoneSearch.digitsOf(''), '');
      expect(PhoneSearch.digitsOf('+ -'), '');
    });
  });

  group('PhoneSearch.matches', () {
    test('🐛 من كتب 07… يجد المخزَّن دوليّاً 9647… (كان لا يجده)', () {
      expect(PhoneSearch.matches('07801234567', ['9647801234567']), isTrue);
      expect(PhoneSearch.matches('0780123', ['9647801234567']), isTrue);
      expect(PhoneSearch.matches('9647801234567', ['07801234567']), isTrue);
      expect(PhoneSearch.matches('009647801234567', ['7801234567']), isTrue);
    });
    test('بمفتاحٍ (0 أو 964) يطابق أوّل الرقم لا أيّ موضع', () {
      expect(PhoneSearch.matches('0780', ['9647801234567']), isTrue);
      expect(PhoneSearch.matches('0780', ['9647717801234']), isFalse, reason: '780 في وسطه لا أوّله');
      expect(PhoneSearch.matches('96478', ['07801234567']), isTrue);
    });
    test('بلا مفتاح أيّ موضع — وآخر الرقم وإن بدأ بصفر', () {
      expect(PhoneSearch.matches('123456', ['9647801234567']), isTrue);
      expect(PhoneSearch.matches('0567', ['9647801230567']), isTrue);
      expect(PhoneSearch.matches('0567', ['07801230567']), isTrue);
    });
    test('ما كان يُوجد يبقى يُوجد: أرقامٌ داخل رقمٍ مكتوبٍ بمسافات', () {
      expect(PhoneSearch.matches('1234', ['0780 123 4567']), isTrue);
      expect(PhoneSearch.matches('780', ['+964 780 123 4567']), isTrue);
    });
    test('أقلّ من ثلاثة أرقام ⇒ لا مطابقة؛ والرقم الفارغ أو الغائب يُتخطّى', () {
      expect(PhoneSearch.matches('78', ['07801234567']), isFalse);
      expect(PhoneSearch.matches('0780', [null, '', '9647801234567']), isTrue);
      expect(PhoneSearch.matches('0780', [null, '']), isFalse);
    });
    test('رقمٌ لا يطابق ⇒ لا', () {
      expect(PhoneSearch.matches('07711112222', ['9647801234567', '07901234567']), isFalse);
    });
    test('أيّ رقمٍ من الأرقام يكفي (الهاتف أو الموبايل أو الثاني)', () {
      expect(PhoneSearch.matches('07901234567', ['9647801234567', null, '07901234567']), isTrue);
    });
    test('قلب الرقم', () {
      expect(PhoneSearch.core('+964 780 123 4567'), '7801234567');
      expect(PhoneSearch.core('009647801234567'), '7801234567');
      expect(PhoneSearch.core('07801234567'), '7801234567');
      expect(PhoneSearch.core('٠٧٨٠١٢٣٤٥٦٧'), '7801234567');
      expect(PhoneSearch.core(''), '');
    });
  });

  group('SubscriberContactsIndex', () {
    var fetches = 0;
    Map<String, String>? next;

    setUp(() {
      PermissionsService.debugSet(isEmployee: false);
      MergedMode.active.value = false;
      SubscriberContactsIndex.reset();
      fetches = 0;
      next = {'ali@x': '07801234567', 'zain@x': '07901112233'};
      SubscriberContactsIndex.debugFetch = () async {
        fetches++;
        return next;
      };
      SubscriberContactsIndex.debugFindOne = null;
    });

    tearDown(() {
      SubscriberContactsIndex.debugFetch = null;
      SubscriberContactsIndex.debugFindOne = null;
      SubscriberContactsIndex.reset();
      MergedMode.active.value = false;
      PermissionsService.debugReset();
    });

    test('يجلب مرّةً ويعرف الرقم الثاني بيوزره (بلا فرق الأحرف) — والمدّة تمنع الطلب الثاني', () async {
      final v0 = SubscriberContactsIndex.version.value;
      await SubscriberContactsIndex.ensure();
      expect(fetches, 1);
      expect(SubscriberContactsIndex.version.value, greaterThan(v0));
      expect(SubscriberContactsIndex.wa2Of(_sub('ALI@x ')), '07801234567');
      expect(SubscriberContactsIndex.wa2Of(_sub('other@x')), isNull);
      await SubscriberContactsIndex.ensure();
      expect(fetches, 1, reason: 'داخل الدقيقتين لا طلب');
      await SubscriberContactsIndex.ensure(fresh: true);
      expect(fetches, 2, reason: 'السحب للتحديث يطلب الآن');
    });

    test('طلبٌ واحدٌ جارٍ على الأكثر', () async {
      await Future.wait([SubscriberContactsIndex.ensure(), SubscriberContactsIndex.ensure(), SubscriberContactsIndex.ensure()]);
      expect(fetches, 1);
    });

    test('البحث: رقمه بالشركة (الهاتف أو الموبايل) أو رقمه الثاني', () async {
      await SubscriberContactsIndex.ensure();
      expect(SubscriberContactsIndex.phoneMatches(_sub('ali@x'), '0780123'), isTrue, reason: 'الثاني وحده');
      expect(SubscriberContactsIndex.phoneMatches(_sub('ali@x', phone: '9647711112222'), '07711112222'), isTrue);
      expect(SubscriberContactsIndex.phoneMatches(_sub('b@x', mobile: '9647722223333'), '0772222'), isTrue, reason: 'الموبايل');
      expect(SubscriberContactsIndex.phoneMatches(_sub('other@x'), '0780123'), isFalse);
    });

    test('فشل الجلب يبقي آخر ما عُرف', () async {
      await SubscriberContactsIndex.ensure();
      next = null;
      await SubscriberContactsIndex.ensure(fresh: true);
      expect(fetches, 2);
      expect(SubscriberContactsIndex.wa2Of(_sub('ali@x')), '07801234567');
    });

    test('المفتاح مطفأ (خريطةٌ فارغة) ⇒ لا رقم', () async {
      next = const {};
      await SubscriberContactsIndex.ensure();
      expect(SubscriberContactsIndex.wa2Of(_sub('ali@x')), isNull);
      expect(SubscriberContactsIndex.phoneMatches(_sub('ali@x'), '0780123'), isFalse);
    });

    test('المحفوظ من كارت المشترك يظهر فوراً، والمحذوف يختفي', () async {
      await SubscriberContactsIndex.ensure();
      final v = SubscriberContactsIndex.version.value;
      SubscriberContactsIndex.remember(_sub('new@x'), '07505556666');
      expect(SubscriberContactsIndex.wa2Of(_sub('new@x')), '07505556666');
      expect(SubscriberContactsIndex.version.value, v + 1);
      SubscriberContactsIndex.remember(_sub('ali@x'), null);
      expect(SubscriberContactsIndex.wa2Of(_sub('ali@x')), isNull);
      expect(fetches, 1, reason: 'بلا طلب');
    });

    test('الموظّف الذي لا يرى الهواتف: لا جلب ولا رقم', () async {
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true}, hidden: const {'phones'});
      await SubscriberContactsIndex.ensure();
      expect(fetches, 0);
      expect(SubscriberContactsIndex.wa2Of(_sub('ali@x')), isNull);
    });

    test('تبديل الحساب يمسحها', () async {
      await SubscriberContactsIndex.ensure();
      SubscriberContactsIndex.reset();
      expect(SubscriberContactsIndex.wa2Of(_sub('ali@x')), isNull);
    });

    test('«كل الشركات»: صفوف الشركات الأخرى برقمها كما كانت (الخريطة للمفتوحة وحدها)', () async {
      MergedMode.active.value = true;
      await SubscriberContactsIndex.ensure();
      expect(SubscriberContactsIndex.wa2Of(_sub('ali@x', key: 'c0000000000b2')), isNull, reason: 'صفّ شركةٍ أخرى');
      expect(SubscriberContactsIndex.wa2Of(_sub('ali@x')), '07801234567', reason: 'صفٌّ بلا مفتاح = المفتوحة');
    });

    test('الحساب الكبير: من يطابقه رقمه الثاني ولم يأتِ به الساس يُجلب بيوزره', () async {
      await SubscriberContactsIndex.ensure();
      final asked = <String>[];
      SubscriberContactsIndex.debugFindOne = (u) async {
        asked.add(u);
        return _sub(u, phone: '');
      };
      final extra = await SubscriberContactsIndex.bigExtras('0780123', [_sub('zain@x')]);
      expect(asked, ['ali@x']);
      expect(extra.map((s) => s.username), ['ali@x']);
      // جاء به الساس ⇒ لا طلب
      asked.clear();
      expect(await SubscriberContactsIndex.bigExtras('0780123', [_sub('ALI@x')]), isEmpty);
      expect(asked, isEmpty);
      // لا مطابقة ⇒ لا طلب
      expect(await SubscriberContactsIndex.bigExtras('0771', const []), isEmpty);
      expect(asked, isEmpty);
    });
  });
}

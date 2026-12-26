// الترجمة (٣ ديسمبر): tl() بالعربيّ تعطي النصّ نفسه حرفاً بحرف (كالإدراج $x تماماً)، وبالإنجليزيّ ترجمته من الجدول،
// والجدول كلّه سليم: الإدراج {0}… نفسه بالطرفين، ولا حرفٌ عربيّ في الترجمة.
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/i18n/tl_en.dart';

void main() {
  tearDown(() => AppLang.code = 'ar');

  test('بالعربيّ: النصّ نفسه، والإدراج مثل \$x بالضبط', () {
    AppLang.code = 'ar';
    const n = 17;
    const String? none = null;
    expect(tl('عنده {0} مشترك', [n]), 'عنده $n مشترك');
    expect(tl('{0} من {1}', [3, 'عشرة']), '3 من عشرة');
    expect(tl('قيمة: {0}', [none]), 'قيمة: $none');
    expect(tl('بلا إدراج'), 'بلا إدراج');
    expect(tl('{9} يبقى إن لم يوجد', [1]), '{9} يبقى إن لم يوجد');
    expect(tl('{0}{0}', ['x']), 'xx');
  });

  test('بالإنجليزيّ: الترجمة، وما لا ترجمة له يبقى عربيّاً', () {
    AppLang.code = 'en';
    expect(tl('مسح البحث'), 'Clear search');
    expect(tl('{0} من {1}', [3, 10]), '3 of 10');
    expect(tl('نصٌّ لا ترجمة له'), 'نصٌّ لا ترجمة له');
  });

  test('tlIs وtlAr: المقارنة تقبل العربيّ وترجمته', () {
    AppLang.code = 'ar';
    expect(tlIs('كاش', 'كاش'), isTrue);
    expect(tlIs('Cash', 'كاش'), isTrue, reason: 'حفظته شاشةٌ بالإنجليزيّ ثمّ صار التطبيق عربيّاً');
    // سببٌ حُفظ في حالة بطاقة جهازٍ والتطبيق بالإنجليزيّ (device_big_card: ثلاثتها بلا ترجمةٍ مشتركة)
    for (final reason in ['تعذّر الاتّصال', 'بلا بيانات دخول', 'لا مقاييس لهذه العلامة']) {
      expect(tlAr(kTlEn[reason]!), reason);
      expect(tlAr(reason), reason);
    }
    expect(tlIs('Other', 'كاش'), isFalse);
    expect(tlIs(null, 'كاش'), isFalse);
    AppLang.code = 'en';
    expect(tlIs('كاش', 'كاش'), isTrue, reason: 'بيانات الخادم عربيّة');
    expect(tlIs(tl('كاش'), 'كاش'), isTrue, reason: 'نصّ الواجهة المترجم');
    expect(tlIs(null, 'كاش'), isFalse);
    expect(tlAr(tl('تعذّر الاتّصال')), 'تعذّر الاتّصال');
    expect(tlAr('غير موجود في الجدول'), 'غير موجود في الجدول');
  });

  test('سهم «التالي»: يسار بالعربيّ كما كان، يمين بالإنجليزيّ', () {
    AppLang.code = 'ar';
    expect(tlChevronFwd, LucideIcons.chevronLeft300);
    AppLang.code = 'en';
    expect(tlChevronFwd, LucideIcons.chevronRight300);
  });

  test('الجدول سليم: الإدراج نفسه، ولا عربيّ بالترجمة', () {
    final ph = RegExp(r'\{\d+\}');
    final ar = RegExp(r'[؀-ۿ]');
    List<String> phs(String s) => ph.allMatches(s).map((m) => m[0]!).toList()..sort();
    final bad = <String>[];
    kTlEn.forEach((k, v) {
      if (v.isNotEmpty && phs(k).join() != phs(v).join()) bad.add('إدراج: $k ⇒ $v');
      if (ar.hasMatch(v)) bad.add('عربيّ: $k ⇒ $v');
    });
    expect(bad, isEmpty, reason: bad.take(10).join('\n'));
    expect(kTlEn.length, greaterThan(7000));
  });
}

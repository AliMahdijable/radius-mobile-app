// «يرجع على آخر ترتيب» (٣٠ نوفمبر — المالك: «نريد نسوي حفظ كاش يعني بالجهاز، من يفلتر المشتركين ترتيب حسب أعلى وهاي
// السوالف… إذا [الوكيل] رتب هنا وخرج يرجع على آخر ترتيب هو مرتبه»). SubscriberSortPrefs: آخر ترتيبٍ اختاره الوكيل لكلّ تبويب
// يُحفظ بالجهاز ويعود حين يرجع للتبويب أو يفتح التطبيق؛ تبويبٌ لم يرتّبه على افتراضه.
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_sort_prefs.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/sort_sheet.dart';

import 'visual_perm/visual_perm_harness.dart';

Future<void> _pumpFor(WidgetTester t, Duration d) async {
  final steps = d.inMilliseconds ~/ 250;
  for (var i = 0; i < steps; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
}

Future<ValueNotifier<SubscriberFilter?>> _open(WidgetTester t) async {
  final cmd = ValueNotifier<SubscriberFilter?>(null);
  await pumpVisual(t, phone, home: (_) => SubscribersScreen(filterCmd: cmd));
  await _pumpFor(t, const Duration(seconds: 3));
  return cmd;
}

void main() {
  group('الترميز والتهيئة', () {
    tearDown(SubscriberSortPrefs.debugReset);

    test('ذهابٌ وإياب، وما لا يُعرف اسمه (نسخةٌ أخرى) يُهمل', () {
      final m = {
        SubscriberFilter.all: (SortField.username, SortDirection.asc),
        SubscriberFilter.debtors: (SortField.notes, SortDirection.desc),
      };
      final raw = SubscriberSortPrefs.encode(m);
      expect(raw, 'all:username:asc,debtors:notes:desc');
      expect(SubscriberSortPrefs.decode(raw), m);
      expect(
        SubscriberSortPrefs.decode('all:nope:asc,zzz:username:asc,expired:expiration:up,bad,,active:phone:desc'),
        {SubscriberFilter.active: (SortField.phone, SortDirection.desc)},
      );
      expect(SubscriberSortPrefs.decode(''), isEmpty);
    });

    test('قبل init (الاختبارات القديمة): لا ذاكرة ولا حفظ — السلوك القديم كما هو', () async {
      await SubscriberSortPrefs.save(SubscriberFilter.all, SortField.username, SortDirection.asc);
      expect(SubscriberSortPrefs.of(SubscriberFilter.all), isNull);
    });

    test('الخزنة: ما حُفظ يعود بعد «إعادة فتح التطبيق»، ولكلّ تبويبٍ ترتيبه', () async {
      FlutterSecureStorage.setMockInitialValues({});
      await SubscriberSortPrefs.init();
      await SubscriberSortPrefs.save(SubscriberFilter.all, SortField.monthlyTraffic, SortDirection.desc);
      await SubscriberSortPrefs.save(SubscriberFilter.expired, SortField.username, SortDirection.asc);
      SubscriberSortPrefs.debugReset(); // «أُغلق التطبيق»
      expect(SubscriberSortPrefs.of(SubscriberFilter.all), isNull);
      await SubscriberSortPrefs.init(); // «فُتح من جديد»
      expect(SubscriberSortPrefs.of(SubscriberFilter.all), (SortField.monthlyTraffic, SortDirection.desc));
      expect(SubscriberSortPrefs.of(SubscriberFilter.expired), (SortField.username, SortDirection.asc));
      expect(SubscriberSortPrefs.of(SubscriberFilter.debtors), isNull);
    });
  });

  test('حارس: كلّ تغييرٍ للترتيب من الوكيل يُحفظ (الورقة، ورأس العمود/القائمة المنسدلة بالحاسبة)، وكلّ دخولٍ لتبويبٍ يقرأ المحفوظ', () {
    final src = File('lib/screens/subscribers/subscribers_screen.dart').readAsStringSync();
    String body(String sig) {
      final i = src.indexOf(sig);
      expect(i, isNot(-1), reason: sig);
      final j = src.indexOf('\n  }\n', i);
      return src.substring(i, j);
    }

    expect(body('Future<void> _openSortSheet() async {'), contains('SubscriberSortPrefs.save(_filter'));
    expect(body('void _setSort(SortField field'), contains('SubscriberSortPrefs.save(_filter'));
    expect(body('void _applySortFor(SubscriberFilter f) {'), contains('SubscriberSortPrefs.of(f) ?? _defaultSortByFilter[f]'));
    expect(src, isNot(contains('_applyDefaultSortFor')));
    expect(File('lib/main.dart').readAsStringSync(), contains('SubscriberSortPrefs.init(),'));
  });

  group('شاشة المشتركين', () {
    setUpAll(visualSetUpAll);
    tearDown(SubscriberSortPrefs.debugReset);

    testWidgets('ترتيبٌ محفوظ يظهر من أوّل فتح، ويعود بعد التنقّل بين التبويبات', (t) async {
      await visualSetUp(s1bSasOwner);
      await const FlutterSecureStorage().write(key: SubscriberSortPrefs.storageKey, value: 'all:username:asc');
      await SubscriberSortPrefs.init();
      final cmd = await _open(t);
      expect(find.text(sortFieldLabel(SortField.username)), findsWidgets);
      // «مديون» لم يُرتَّب: افتراضه (الدين)
      cmd.value = SubscriberFilter.debtors;
      await _pumpFor(t, const Duration(seconds: 1));
      expect(find.text(sortFieldLabel(SortField.notes)), findsWidgets);
      expect(find.text(sortFieldLabel(SortField.username)), findsNothing);
      // الرجوع لـ«الكل»: ترتيبه المحفوظ لا الافتراض
      cmd.value = SubscriberFilter.all;
      await _pumpFor(t, const Duration(seconds: 1));
      expect(find.text(sortFieldLabel(SortField.username)), findsWidgets);
      expect(find.text(sortFieldLabel(SortField.remainingDays)), findsNothing);
    });

    testWidgets('بلا ترتيبٍ محفوظ: افتراض التبويب كما كان', (t) async {
      await visualSetUp(s1bSasOwner);
      await SubscriberSortPrefs.init();
      await _open(t);
      expect(find.text(sortFieldLabel(SortField.remainingDays)), findsWidgets);
    });

    testWidgets('اختيار الترتيب من الورقة يُحفظ بالجهاز لتبويبه', (t) async {
      await visualSetUp(s1bSasOwner);
      await SubscriberSortPrefs.init();
      await _open(t);
      await t.tap(find.byIcon(Icons.swap_vert_rounded).first);
      await _pumpFor(t, const Duration(seconds: 1));
      await t.tap(find.text(sortFieldLabel(SortField.username)).last);
      await _pumpFor(t, const Duration(milliseconds: 500));
      await t.tap(find.text('sort.asc'.tr()).last);
      await _pumpFor(t, const Duration(milliseconds: 500));
      await t.tap(find.text('common.apply'.tr()).last);
      await _pumpFor(t, const Duration(seconds: 1));
      expect(SubscriberSortPrefs.of(SubscriberFilter.all), (SortField.username, SortDirection.asc));
      expect(await const FlutterSecureStorage().read(key: SubscriberSortPrefs.storageKey), 'all:username:asc');
      expect(SubscriberSortPrefs.of(SubscriberFilter.debtors), isNull);
    });
  });
}

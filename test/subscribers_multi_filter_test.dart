// «تصفية القائمة»: أكثر من مديرٍ وأكثر من باقة (٢ ديسمبر — المالك: «بفلاتر العرض اريد امكانيه تحديد اكثر من نوع بالتطبيق والويب يعني
// مثلا اكثر من نوع باقة اكثر من مدير»). الشاشة الحقيقيّة أمام خادمٍ وهميّ: داخل القسم «أيٌّ من» المختارين، وبين القسمين «و»؛ الشريحة
// تُختار وتُلغى بلمسة، و«الكل» تمسح قسمها، و«إعادة تعيين» تمسح الكلّ. ورأس الحاسبة: القائمة تبقى مفتوحة وكلّ بندٍ يُضاف ويُلغى،
// و«الكل» تمسح وتُغلق، والحساب الكبير (single) واحدٌ يستبدل ما قبله.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/sort_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscribers_desktop_header.dart';
import 'package:rad_mysvcs/services/known_slow_list.dart';

import 'visual_perm/visual_perm_harness.dart';

Map<String, Object?> _row(int i, String manager, String pkg) => {
      'idx': 800 + i,
      'username': 'u$i.mf',
      'firstname': 'مشترك$i',
      'lastname': 'تجربة',
      'parent_username': manager,
      'profile_name': pkg,
      'profile_id': 10 + i,
      'remaining_days': 10 + i,
      'expiration': '2026-12-20 00:00:00',
      'enabled': 1,
      'notes': '',
      'debt': 0,
      'hasDebt': false,
      'package_price': 25000,
    };

// u1 m1/P1 · u2 m1/P2 · u3 m2/P1 · u4 m2/P3 · u5 m3/P2 · u6 m3/P3
final _rows = [
  _row(1, 'm1', 'P1'),
  _row(2, 'm1', 'P2'),
  _row(3, 'm2', 'P1'),
  _row(4, 'm2', 'P3'),
  _row(5, 'm3', 'P2'),
  _row(6, 'm3', 'P3'),
];

class _Sas implements HttpClientAdapter {
  _Sas(this.inner);
  final HttpClientAdapter inner;

  static ResponseBody _json(Object body) => ResponseBody.fromString(jsonEncode(body), 200, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    if (o.method.toUpperCase() == 'GET' && o.uri.path == '/api/v2/subscribers') {
      if (o.uri.queryParameters.containsKey('page')) {
        return _json({'success': true, 'paged': true, 'data': _rows.take(1).toList(), 'total': _rows.length, 'last_page': _rows.length});
      }
      return _json({'success': true, 'data': _rows});
    }
    return inner.fetch(o, s, c);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
}

Finder get _sheet => find.byWidgetPredicate((w) => w.runtimeType.toString() == '_ManagerFilterSheet');

Future<void> _openSheet(WidgetTester t) async {
  await t.tap(find.byIcon(Icons.tune_rounded).first);
  await _settle(t);
  expect(_sheet, findsOneWidget);
}

/// شريحةٌ داخل الورقة بنصّها ([nth] = ترتيبها بين المطابقات — «الكل» في قسم المدراء ثمّ الباقات).
Future<void> _chip(WidgetTester t, String label, {int nth = 0}) async {
  final f = find.descendant(of: _sheet, matching: find.text(label)).at(nth);
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await t.pump(const Duration(milliseconds: 300));
}

Future<void> _apply(WidgetTester t) async {
  await t.tap(find.text('تطبيق'));
  await _settle(t);
}

void _shows(List<int> on, List<int> off) {
  for (final i in on) {
    expect(find.textContaining('u$i.mf'), findsWidgets, reason: 'u$i ظاهر');
  }
  for (final i in off) {
    expect(find.textContaining('u$i.mf'), findsNothing, reason: 'u$i مخفيّ');
  }
}

void main() {
  setUpAll(visualSetUpAll);

  testWidgets('الهاتف: أكثر من مديرٍ وأكثر من باقة — «أيٌّ من» داخل القسم و«و» بين القسمين', (t) async {
    ApiClient.dio.httpClientAdapter = _Sas(await visualSetUp(s1bSasOwner));
    KnownSlowList.adminId = () async => 'supernet:12';
    KnownSlowList.now = DateTime.now;
    SubscribersApi.clearAllCaches();
    BigSubscribersApi.reset();
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    // طويلٌ كي تُبنى الصفوف الستّة كلّها (القائمة تبني الظاهر وحده)
    await pumpVisual(t, phoneTall, home: (_) => SubscribersScreen(filterCmd: cmd));
    await _settle(t);
    _shows([1, 2, 3, 4, 5, 6], []);

    // مديران
    await _openSheet(t);
    expect(find.text('اختر واحداً أو أكثر من كلّ قسم'), findsOneWidget);
    await _chip(t, 'm1');
    await _chip(t, 'm2');
    expect(find.text('المدير الفرعي (2)'), findsOneWidget, reason: 'عدد المختار بجانب العنوان');
    await _apply(t);
    _shows([1, 2, 3, 4], [5, 6]);

    // الورقة تفتح على ما اختير، ثمّ باقتان فوقهما
    await _openSheet(t);
    expect(find.text('المدير الفرعي (2)'), findsOneWidget);
    await _chip(t, 'P2');
    await _chip(t, 'P3');
    expect(find.text('الباقة (2)'), findsOneWidget);
    await _apply(t);
    _shows([2, 4], [1, 3, 5, 6]);

    // لمسةٌ ثانية تُلغي
    await _openSheet(t);
    await _chip(t, 'm1');
    expect(find.text('المدير الفرعي'), findsOneWidget, reason: 'واحدٌ = بلا عدد');
    await _apply(t);
    _shows([4], [1, 2, 3, 5, 6]);

    // «الكل» في قسم المدراء تمسحه وحده — الباقتان باقيتان
    await _openSheet(t);
    await _chip(t, 'الكل', nth: 0);
    await _apply(t);
    _shows([2, 4, 5, 6], [1, 3]);

    // «إعادة تعيين» تمسح الكلّ
    await _openSheet(t);
    await t.tap(find.byWidgetPredicate((w) => w.runtimeType.toString() == '_ResetFilterButton'));
    await t.pump(const Duration(milliseconds: 300));
    await _apply(t);
    _shows([1, 2, 3, 4, 5, 6], []);
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox());
    await _settle(t);
  });

  group('الحاسبة: قائمة المدراء والباقات', () {
    const desk = VisualDevice('_desk', Size(1440, 900), 1);

    Future<({Set<String> mgr, Set<String> pkg, List<Set<String>> calls})> pump(WidgetTester t, {bool single = false}) async {
      await visualSetUp(s1bSasOwner);
      final st = (mgr: <String>{}, pkg: <String>{}, calls: <Set<String>>[]);
      final search = TextEditingController();
      addTearDown(search.dispose);
      await pumpVisual(
        t,
        desk,
        home: (_) => Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SubscribersDesktopHeader(
              title: 'المشتركون',
              subtitle: null,
              searchController: search,
              managers: const ['m1', 'm2', 'm3'],
              manager: {...st.mgr},
              onManager: (s) => setState(() {
                st.calls.add({...s});
                st.mgr
                  ..clear()
                  ..addAll(s);
              }),
              packages: const ['P1', 'P2'],
              package: {...st.pkg},
              onPackage: (s) => setState(() => st.pkg
                ..clear()
                ..addAll(s)),
              single: single,
              sortField: SortField.remainingDays,
              descending: true,
              onSortField: (_) {},
              onToggleDirection: () {},
              refreshing: false,
              onRefresh: () {},
              probing: false,
              onScanDevices: null,
              onAdd: () {},
              addLocked: false,
            ),
          ),
        ),
      );
      await settle(t, seconds: 2);
      return st;
    }

    Future<void> open(WidgetTester t, IconData icon) async {
      await t.tap(find.byIcon(icon));
      await settle(t, seconds: 1);
    }

    Future<void> tapItem(WidgetTester t, String label) async {
      await t.tap(find.text(label).last);
      await settle(t, seconds: 1);
    }

    testWidgets('القائمة تبقى مفتوحة: بندٌ يُضاف وآخر يُضاف ولمسةٌ تُلغي، والعنوان «الاسم +N»، و«الكل» تمسح وتُغلق', (t) async {
      final st = await pump(t);
      expect(find.text('كل المدراء'), findsOneWidget);

      await open(t, LucideIcons.userCog300);
      await tapItem(t, 'm1');
      expect(st.mgr, {'m1'});
      expect(find.text('m2'), findsOneWidget, reason: 'القائمة باقية مفتوحة');
      await tapItem(t, 'm3');
      expect(st.mgr, {'m1', 'm3'});
      expect(find.text('m1 +1'), findsOneWidget, reason: 'عنوان القائمة خلفها');
      expect(find.byIcon(LucideIcons.squareCheck300), findsNWidgets(2));

      await tapItem(t, 'm1');
      expect(st.mgr, {'m3'});

      await tapItem(t, 'كل المدراء');
      expect(st.mgr, isEmpty);
      expect(find.text('m2'), findsNothing, reason: '«الكل» تُغلق');
      expect(st.calls, [
        {'m1'},
        {'m1', 'm3'},
        {'m3'},
        <String>{},
      ]);

      // الباقات بالسلوك نفسه
      await open(t, LucideIcons.package300);
      await tapItem(t, 'P1');
      await tapItem(t, 'P2');
      expect(st.pkg, {'P1', 'P2'});
      expect(t.takeException(), isNull);
    });

    testWidgets('الحساب الكبير (single): البند يستبدل ما قبله ويُغلق كما كان', (t) async {
      final st = await pump(t, single: true);
      await open(t, LucideIcons.userCog300);
      expect(find.byIcon(LucideIcons.square300), findsNothing, reason: 'لا مربّعات اختيار في وضع الواحد');
      await tapItem(t, 'm2');
      expect(st.mgr, {'m2'});
      expect(find.text('m3'), findsNothing, reason: 'يُغلق');

      await open(t, LucideIcons.userCog300);
      await tapItem(t, 'm3');
      expect(st.mgr, {'m3'});
      expect(t.takeException(), isNull);
    });
  });
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

/// «تصفية القائمة» بأكثر من مديرٍ وأكثر من باقة (٢ ديسمبر) — لقطاتٌ للمراجعة بأسماءٍ كالتي في لقطة المالك: الورقة بثلاثة مدراء
/// وباقتين مختارة بعرض ٣٢٠ بخطٍّ ١٫٢ و٣٩٠ داكناً و٤٨٠، وقائمة المدراء مفتوحة على الحاسبة فاتحةً وداكنة. بياناتٌ تجريبيّة وحدها،
/// ولا استثناء رسمٍ (فيضٌ/نصٌّ مسحوق) في أيٍّ منها. المخرجات: VISUAL_OUT (أو build/visual_perm المُتجاهَل بgit).
const _phones = [
  VisualDevice('320_x1.2', Size(320, 760), 3),
  VisualDevice('390_dark', Size(390, 844), 3, dark: true),
  VisualDevice('480', Size(480, 960), 2),
];
const _desks = [
  VisualDevice('desk', Size(1440, 900), 1),
  VisualDevice('desk_dark', Size(1440, 900), 1, dark: true),
];

const _managers = ['LqBaji1', 'LqBaji6', 'LqBaji7', 'Nshwn@aswaq', 'admin@aem', 'admin@bj6', 'admin@bj7', 'admin@bj8', 'admin@bj9'];
const _packages = ['Economy', 'Free Admin Account', 'NB Business-TKT', 'NB MAX-TKT', 'NB1-TKT', 'NB2-TKT', 'NB3-TKT', 'Plus', 'Standard'];

List<Map<String, Object?>> get _rows => [
      for (var i = 0; i < 18; i++)
        {
          'idx': 900 + i,
          'username': 'user$i@bj',
          'firstname': 'مشترك$i',
          'lastname': 'تجربة',
          'parent_username': _managers[i % _managers.length],
          'profile_name': _packages[i % _packages.length],
          'profile_id': 20 + i % _packages.length,
          'remaining_days': 3 + i,
          'expiration': '2026-12-20 00:00:00',
          'enabled': 1,
          'notes': '',
          'debt': 0,
          'hasDebt': false,
          'package_price': 25000,
        },
    ];

class _Sas implements HttpClientAdapter {
  _Sas(this.inner);
  final HttpClientAdapter inner;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    if (o.method.toUpperCase() == 'GET' && o.uri.path == '/api/v2/subscribers' && !o.uri.queryParameters.containsKey('page')) {
      return ResponseBody.fromString(jsonEncode({'success': true, 'data': _rows}), 200, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });
    }
    return inner.fetch(o, s, c);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _shot(WidgetTester t, String name, VisualDevice d) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: d.dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('${visualOutDir()}/multifilter_${name}_${d.tag}.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
  final ex = t.takeException();
  expect(ex, isNull, reason: 'استثناء في $name ${d.tag}:\n$ex');
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  setUpAll(visualSetUpAll);

  for (final d in _phones) {
    testWidgets('الورقة ${d.tag}', (t) async {
      if (d.tag.contains('x1.2')) {
        t.platformDispatcher.textScaleFactorTestValue = 1.2;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      }
      ApiClient.dio.httpClientAdapter = _Sas(await visualSetUp(s1bSasOwner));
      KnownSlowList.adminId = () async => 'supernet:12';
      KnownSlowList.now = DateTime.now;
      SubscribersApi.clearAllCaches();
      BigSubscribersApi.reset();
      final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
      await pumpVisual(t, d, home: (_) => SubscribersScreen(filterCmd: cmd));
      await _settle(t);
      await t.tap(find.byIcon(Icons.tune_rounded).first);
      await _settle(t);
      final sheet = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_ManagerFilterSheet');
      for (final label in ['LqBaji1', 'admin@bj9', 'admin@aem', 'Economy', 'NB MAX-TKT']) {
        final f = find.descendant(of: sheet, matching: find.text(label));
        await t.ensureVisible(f);
        await t.pump();
        await t.tap(f);
        await t.pump(const Duration(milliseconds: 300));
      }
      // أعلى الورقة: العنوان والسطر وقسم المدراء
      await t.ensureVisible(find.descendant(of: sheet, matching: find.text('المدير الفرعي (3)')));
      await _settle(t);
      await _shot(t, 'sheet_top', d);
      await t.ensureVisible(find.descendant(of: sheet, matching: find.text('الباقة (2)')));
      await _settle(t);
      await _shot(t, 'sheet_packages', d);
      // بعد «تطبيق»: القائمة بنقطة الفلتر
      await t.tap(find.text('تطبيق'));
      await _settle(t);
      await _shot(t, 'list_after', d);
      await t.pumpWidget(const SizedBox());
      await _settle(t);
    });
  }

  for (final d in _desks) {
    testWidgets('الحاسبة ${d.tag}', (t) async {
      await visualSetUp(s1bSasOwner);
      final mgr = <String>{'LqBaji1', 'admin@bj9'};
      final search = TextEditingController();
      addTearDown(search.dispose);
      await pumpVisual(
        t,
        d,
        home: (_) => Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: StatefulBuilder(
              builder: (context, setState) => SubscribersDesktopHeader(
                title: 'المشتركون',
                subtitle: const Text('18 مشترك'),
                searchController: search,
                managers: _managers,
                manager: {...mgr},
                onManager: (s) => setState(() => mgr
                  ..clear()
                  ..addAll(s)),
                packages: _packages,
                package: const {},
                onPackage: (_) {},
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
        ),
      );
      await settle(t, seconds: 2);
      await t.tap(find.byIcon(LucideIcons.userCog300));
      await settle(t, seconds: 1);
      await t.tap(find.text('admin@aem').last);
      await settle(t, seconds: 1);
      await _shot(t, 'menu_open', d);
    });
  }
}

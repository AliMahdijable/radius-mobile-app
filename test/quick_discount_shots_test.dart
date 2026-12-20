import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/employees_api.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/util/amount_input.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/employees/sheets/employee_editor_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «الخصم السريع» عند التفعيل (٢٠ ديسمبر ٢٠٢٦) — الشكل على الشاشة الضيّقة بخطٍّ مكبَّر: حقل الخصم بنافذة التفعيل (شريحةٌ مختارة،
/// «مبلغ آخر» بخطئه، الجزئيّ بخطئه الطويل، الموظّف المقفل، وسقف الموظّف) وقسم السقف بمحرّر الموظّف. لا نصّ يخرج ولا سطر من سطورنا
/// يُقصّ بعرض ٣٢٠ و٤٨٠ × خطّ ١٫٢، و٣٩٠ داكناً. بياناتٌ تجريبيّة وحدها. اللقطات: VISUAL_OUT (أو build/quickdisc_shots المُتجاهَل
/// بgit) — لا تُكتب في المجلّد المتتبَّع.
const _idx = '55';

class _Dev {
  const _Dev(this.tag, this.width, {this.dark = false, this.scale = 1.0});
  final String tag;
  final double width;
  final bool dark;
  final double scale;
}

const _devices = [
  _Dev('320_x1.2', 320, scale: 1.2),
  _Dev('480_x1.2', 480, scale: 1.2),
  _Dev('320_dark_x1.2', 320, dark: true, scale: 1.2),
  _Dev('390_dark', 390, dark: true),
];

Map<String, dynamic> _data({Map<String, dynamic>? quick, num balance = 0}) => {
      'success': true,
      'data': {
        'user_price': 46000,
        'price_after_discount': 46000,
        'profile_name': 'Family',
        'profile_id': 4,
        'profile_duration': '30',
        'current_balance': balance,
        'manager_balance': 250000,
        if (quick != null) 'quick_discount': quick,
      },
    };

Map<String, dynamic> _quick({bool allowed = true, num? max}) => {'allowed': allowed, 'max_amount': max, 'step': 250};

/// النصّ بلا محارف العزل الاتّجاهيّ (بأرقامها — لا محارف خفيّة في الملفّ).
String _plain(String s) => String.fromCharCodes(
    s.runes.where((r) => !((r >= 0x2066 && r <= 0x2069) || r == 0x200E || r == 0x200F || (r >= 0x202A && r <= 0x202E))));

/// النصوص المقصوصة الآن (تجاوزت أسطرها).
List<String> _cut() => [
      for (final e in find.byType(RichText).evaluate())
        if (e.renderObject case final RenderParagraph p when p.didExceedMaxLines) _plain(p.text.toPlainText()),
    ];

/// سطورنا: كلّ ما يذكر الخصم أو السقف، وأيّ رقم.
bool _ours(String s) =>
    s.contains('خصم') || s.contains('سقف') || s.contains('مبلغ آخر') || RegExp(r'[0-9٠-٩]').hasMatch(s) || RegExp('discount|other amount|locked|maximum', caseSensitive: false).hasMatch(s);

Future<void> _shot(WidgetTester t, String name, _Dev d) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(simRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final dir = Platform.environment['VISUAL_OUT'] ?? 'build/quickdisc_shots';
  final f = File('$dir/${name}_${d.tag}.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
  final ex = t.takeException();
  expect(ex, isNull, reason: 'استثناء (نصٌّ خرج؟) في $name ${d.tag}:\n$ex');
  final cut = _cut();
  for (final s in cut) {
    stdout.writeln('QD-TRUNC|$name ${d.tag}|$s');
  }
  expect(cut.where(_ours), isEmpty, reason: 'رقمٌ أو سطرٌ من سطور الخصم مقصوص في $name ${d.tag}');
}

void main() {
  setUpAll(simSetUpAll);

  tearDown(() {
    AppLang.code = 'ar';
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  Future<void> scale(WidgetTester t, _Dev d) async {
    if (d.scale == 1.0) return;
    t.platformDispatcher.textScaleFactorTestValue = d.scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  }

  Future<void> tapText(WidgetTester t, String text) async {
    final f = find.text(text);
    await t.ensureVisible(f.last);
    await t.pumpAndSettle();
    await t.tap(f.last);
    await t.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester t, String key) async {
    final f = find.byKey(ValueKey(key));
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> typeAmount(WidgetTester t, String digits, {int at = 0}) async {
    final field = find.descendant(of: find.byType(AmountTextField).at(at), matching: find.byType(TextField));
    await t.ensureVisible(field);
    await t.pumpAndSettle();
    await t.enterText(field, digits);
    await t.pumpAndSettle();
  }

  /// يُظهر حقل الخصم وسط الشاشة قدر الإمكان (آخر سطوره ظاهر).
  Future<void> show(WidgetTester t, String key) async {
    await t.ensureVisible(find.byKey(ValueKey(key)));
    await t.pumpAndSettle();
  }

  Future<SimServer> openSheet(WidgetTester t, _Dev d, {required Map<String, dynamic> data, bool employee = false, Map<String, bool>? perms}) async {
    final server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'owner'});
    ProviderService.debugSet(null);
    if (employee) {
      PermissionsService.debugSet(isEmployee: true, permissions: perms ?? const {'subscribers.view': true, 'subscribers.activate': true});
    } else {
      PermissionsService.debugSet(isEmployee: false);
    }
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, data);
    final sub = Subscriber.fromJson({'idx': _idx, 'username': 'ali@net', 'firstname': 'علي', 'lastname': 'حسن', 'profile_id': 4, 'profile_name': 'Family'});
    await pumpSim(t, SimVariant(d.width, dark: d.dark), home: (_) => simLauncher((c) => showActivateSheet(c, sub)));
    await simOpen(t);
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    return server;
  }

  for (final d in _devices) {
    testWidgets('نافذة التفعيل: الشريحة المختارة، «مبلغ آخر» بخطئه، والجزئيّ بخطئه ${d.tag}', (t) async {
      debugDisableShadows = false;
      try {
        await scale(t, d);
        await openSheet(t, d, data: _data(quick: _quick(), balance: -20000));
        await tapText(t, 'نقدي');
        await show(t, 'quick-discount-hint');
        await _shot(t, '01_cash_none', d);
        await tapKey(t, 'quick-discount-5000');
        expect(t.widget<Text>(find.byKey(const ValueKey('quick-discount-total'))).data, 'IQD 41,000');
        await show(t, 'quick-discount-hint');
        await _shot(t, '02_cash_chip', d);
        await tapKey(t, 'quick-discount-custom');
        await typeAmount(t, '46000');
        expect(find.byKey(const ValueKey('quick-discount-error')), findsOneWidget);
        await show(t, 'quick-discount-hint');
        await _shot(t, '03_custom_error', d);
        await tapText(t, 'جزئي');
        await typeAmount(t, '30000');
        await tapKey(t, 'quick-discount-5000');
        expect(t.widget<Text>(find.byKey(const ValueKey('quick-discount-error'))).data,
            'مع الدفع الجزئيّ يُقبل الخصم حين يغطّي المدفوع الاشتراك بعد الخصم (41,000)');
        await show(t, 'quick-discount-hint');
        await _shot(t, '04_partial_error', d);
        // أعلى النافذة: «المبلغ المطلوب» بعد الخصم والأصليّ مشطوباً
        await tapText(t, 'نقدي');
        await t.ensureVisible(find.text('IQD 41,000').first);
        await t.pumpAndSettle();
        await _shot(t, '05_plan_card', d);
        await simDrain(t);
      } finally {
        debugDisableShadows = true;
      }
    });

    testWidgets('نافذة التفعيل للموظّف بلا الصلاحيّة: مقفلٌ بسببه ${d.tag}', (t) async {
      debugDisableShadows = false;
      try {
        await scale(t, d);
        await openSheet(t, d, data: _data(quick: _quick(allowed: false)), employee: true);
        await tapText(t, 'نقدي');
        await show(t, 'quick-discount-locked');
        expect(find.text('مقفل — اطلب صلاحيّته من مديرك'), findsOneWidget);
        await _shot(t, '06_employee_locked', d);
        await simDrain(t);
      } finally {
        debugDisableShadows = true;
      }
    });

    testWidgets('نافذة التفعيل للموظّف بسقفه: المكتوب فوقه خطأ، والسطر يذكر السقف ${d.tag}', (t) async {
      debugDisableShadows = false;
      try {
        await scale(t, d);
        await openSheet(t, d,
            data: _data(quick: _quick(max: 2000)),
            employee: true,
            perms: const {'subscribers.view': true, 'subscribers.activate': true, 'subscribers.quick_discount': true});
        await tapText(t, 'نقدي');
        await tapKey(t, 'quick-discount-custom');
        await typeAmount(t, '3000');
        expect(t.widget<Text>(find.byKey(const ValueKey('quick-discount-error'))).data, 'أقصى خصمٍ لك بالعمليّة 2,000');
        await show(t, 'quick-discount-hint');
        await _shot(t, '07_employee_cap', d);
        await simDrain(t);
      } finally {
        debugDisableShadows = true;
      }
    });

    testWidgets('محرّر الموظّف: قسم «سقف الخصم السريع عند التفعيل» ${d.tag}', (t) async {
      debugDisableShadows = false;
      try {
        await scale(t, d);
        final server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'owner'});
        ProviderService.debugSet(null);
        PermissionsService.debugSet(isEmployee: false);
        server.reply('GET', '/api/v2/managers', 200, {'success': true, 'data': []});
        server.reply('GET', '/api/v2/employees/7/quick-discount-cap', 200, {
          'success': true,
          'data': {'max_amount': 5000, 'has_permission': false},
        });
        final catalog = PermissionsCatalog.fromJson({
          'permissions': {
            'subscribers.view': {'category': 'subscribers', 'label': 'عرض المشتركين', 'default': true},
            'subscribers.quick_discount': {'category': 'subscribers', 'label': 'خصم سريع عند التفعيل النقديّ (بسقفٍ يحدّده المدير)', 'default': false},
          },
          'categories': {'subscribers': {'label': 'المشتركون'}},
          'defaults': {'subscribers.view': true, 'subscribers.quick_discount': false},
          'presets': {},
        });
        final emp = Employee.fromJson({
          'id': 7, 'username': 'ahmed', 'full_name': 'أحمد', 'is_active': true,
          'permissions': {'subscribers.view': true, 'subscribers.quick_discount': false},
        })!;
        await pumpSim(t, SimVariant(d.width, dark: d.dark), home: (_) => simLauncher((c) => showEmployeeEditorSheet(c, catalog: catalog, employee: emp)));
        await simOpen(t);
        const amount = ValueKey('emp-quickdisc-amount');
        await t.dragUntilVisible(find.byKey(amount), find.byType(ListView).first, const Offset(0, -200));
        await t.pumpAndSettle();
        await t.enterText(find.descendant(of: find.byKey(amount), matching: find.byType(TextField)), '5300');
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('emp-quickdisc-problem')), findsOneWidget);
        await t.ensureVisible(find.byKey(const ValueKey('emp-quickdisc-problem')));
        await t.pumpAndSettle();
        await _shot(t, '08_editor_cap', d);
        await simDrain(t);
      } finally {
        debugDisableShadows = true;
      }
    });
  }

  // الوضع الإنجليزيّ (tl): نصوص الحقل الإنجليزيّة أطول — على أضيق هاتف بخطٍّ مكبَّر لا يُقصّ منها شيء
  for (final d in const [_Dev('en_320_x1.2', 320, scale: 1.2), _Dev('en_390_dark', 390, dark: true)]) {
    testWidgets('الوضع الإنجليزيّ: الشريحة، خطأ الجزئيّ، وسقف الموظّف ${d.tag}', (t) async {
      debugDisableShadows = false;
      try {
        await scale(t, d);
        AppLang.code = 'en';
        await openSheet(t, d,
            data: _data(quick: _quick(max: 2000), balance: -20000),
            employee: true,
            perms: const {'subscribers.view': true, 'subscribers.activate': true, 'subscribers.quick_discount': true});
        await tapText(t, 'نقدي');
        expect(find.text('Quick discount'), findsOneWidget);
        expect(find.text('Other amount'), findsOneWidget);
        await tapKey(t, 'quick-discount-2000');
        expect(find.text('Subscriber pays after discount'), findsOneWidget);
        await show(t, 'quick-discount-hint');
        await _shot(t, '09_en_cash_chip', d);
        await tapText(t, 'جزئي');
        await typeAmount(t, '30000');
        expect(t.widget<Text>(find.byKey(const ValueKey('quick-discount-error'))).data,
            'With a partial payment, the discount is accepted when the amount paid covers the subscription after the discount (44,000)');
        await show(t, 'quick-discount-hint');
        await _shot(t, '10_en_partial_error', d);
        await tapText(t, 'نقدي');
        await tapKey(t, 'quick-discount-custom');
        await typeAmount(t, '3000');
        expect(t.widget<Text>(find.byKey(const ValueKey('quick-discount-error'))).data, isNot(contains('أقصى')));
        await show(t, 'quick-discount-hint');
        await _shot(t, '11_en_cap_error', d);
        await simDrain(t);
      } finally {
        debugDisableShadows = true;
      }
    });
  }
}

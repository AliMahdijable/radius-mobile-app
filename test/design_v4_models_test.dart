import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/core/widgets/width_switch.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/comms/comms_screen.dart';
import 'package:rad_mysvcs/screens/employees/employees_screen.dart';
import 'package:rad_mysvcs/screens/expenses/expenses_screen.dart';
import 'package:rad_mysvcs/screens/main_shell.dart';
import 'package:rad_mysvcs/screens/managers/managers_screen.dart';
import 'package:rad_mysvcs/screens/notifications/inbox_screen.dart';
import 'package:rad_mysvcs/screens/settlements/settlements_screen.dart';
import 'package:rad_mysvcs/screens/sales/sales_screen.dart';
import 'package:rad_mysvcs/screens/cards/cards_screen.dart';
import 'package:rad_mysvcs/screens/packages/packages_screen.dart';
import 'package:rad_mysvcs/screens/discounts/discounts_screen.dart';
import 'package:rad_mysvcs/screens/subscriber_prices/subscriber_prices_screen.dart';
import 'package:rad_mysvcs/screens/portal_settings/portal_settings_screen.dart';
import 'package:rad_mysvcs/screens/topup/topup_screen.dart';
import 'package:rad_mysvcs/screens/debts_import/debts_import_screen.dart';
import 'package:rad_mysvcs/screens/receipts/receipts_archive_screen.dart';
import 'package:rad_mysvcs/screens/whatsapp/whatsapp_templates_screen.dart';
import 'package:rad_mysvcs/screens/whatsapp/whatsapp_schedules_screen.dart';
import 'package:rad_mysvcs/screens/whatsapp/whatsapp_status_screen.dart';
import 'package:rad_mysvcs/screens/whatsapp/message_exclusions_screen.dart';
import 'package:rad_mysvcs/screens/whatsapp/connection_alerts_screen.dart';
import 'package:rad_mysvcs/screens/broadcast/broadcast_screen.dart';
import 'package:rad_mysvcs/screens/message_logs/message_logs_screen.dart';
import 'package:rad_mysvcs/screens/telegram/telegram_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/activations_report_v2_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/sessions_v2_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/activity_log_v2_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/package_dist_v2_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/manager_debts_v2_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/finance_report_v2_screen.dart';
import 'package:rad_mysvcs/screens/reports/balance_reports_screen.dart';
import 'package:rad_mysvcs/screens/reports/deleted_debts_screen.dart';
import 'package:rad_mysvcs/screens/reports/debt_cutoff_screen.dart';
import 'package:rad_mysvcs/screens/accounts/accounts_screen.dart';
import 'package:rad_mysvcs/screens/print_templates/print_templates_screen.dart';
import 'package:rad_mysvcs/screens/my_alerts/notif_sounds_screen.dart';
import 'package:rad_mysvcs/screens/tickets/tickets_screen.dart';
import 'package:rad_mysvcs/screens/field_team/field_team_screen.dart';
import 'package:rad_mysvcs/screens/free_users/free_users_screen.dart';
import 'package:rad_mysvcs/screens/balance_requests/incoming_balance_requests_screen.dart';
import 'package:rad_mysvcs/screens/reports/reports_hub_screen.dart';
import 'package:rad_mysvcs/screens/account/account_login_screen.dart';
import 'package:rad_mysvcs/screens/login_screen.dart';
import 'package:rad_mysvcs/screens/settings_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/add_credit_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/add_debt_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/add_subscriber_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/extend_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/pay_debt_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/theme/app_look.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/widgets/tablet_frame.dart';

import 'design_v4_fixtures.dart';
import 'support/app_fonts.dart';
import 'visual_perm/visual_perm_harness.dart';

/// «النماذج الكاملة للشاشات الحسّاسة» (تصميم V4 — المالك ٣٠ نوفمبر: «اكو اقسام تطلع مقصوصه … اريد النماذج كامله للشاشات الحساسه»).
///
/// كلّ شاشةٍ **بطولها** (430 × 2400) لا الجزء الظاهر وحده — الرئيسيّة، المشتركون، صفحة المشترك، ورقة التجديد، ورقة التسديد،
/// «قوائم أخرى»، الإعدادات — × الأنماط الثلاثة × فاتح/داكن، بالغلاف نفسه كالتطبيق (AppLookScope). وفي كلّ لقطة: **لا نصّ مقصوص**
/// (didExceedMaxLines) ولا فيضان — يُطبع المقصوص إن وُجد فيُرى ويُصلَح.
///   VISUAL_OUT=<مجلّد> flutter test test/design_v4_models_test.dart
const _tall = VisualDevice('_full', Size(430, 2400), 2);
const _tallDark = VisualDevice('_full_dark', Size(430, 2400), 2, dark: true);

/// فحص الأضيق (NARROW=1): عرض 320 بخطّ الهاتف ×1.2 — قاعدة المالك «لا نصّ يخرج ولا رقم يُقصّ» لكلّ نمط.
/// NARROW_W=<عرض> لمسح العروض الأخرى (360، 375، 390، 414…) بالخطّ نفسه.
final _narrowW = double.tryParse(Platform.environment['NARROW_W'] ?? '') ?? 320;

final _trace = Platform.environment['CLIP_TRACE'] == '1';

/// FONT=<cairo|tajawal|almarai|notoKufi|alexandria> — النماذج بخطٍّ آخر من الستّة (الافتراضي IBM Plex).
final _font = AppFont.values.firstWhere((f) => f.name == Platform.environment['FONT'], orElse: () => AppFont.ibmPlex);
final _narrow = VisualDevice('_${_narrowW.toInt()}x1.2', Size(_narrowW, 2400), 2);
final _isNarrow = Platform.environment['NARROW'] == '1';

/// الآيباد (IPAD=1): 1024 × 1366 بإطار التطبيق نفسه (TabletFrame — عمودٌ وسطيّ 720) فاتحاً وداكناً.
const _ipad = VisualDevice('_ipad', Size(1024, 1366), 2);
const _ipadDark = VisualDevice('_ipad_dark', Size(1024, 1366), 2, dark: true);
final _isIpad = Platform.environment['IPAD'] == '1';

class _ActivationServer implements HttpClientAdapter {
  _ActivationServer(this.inner);
  final HttpClientAdapter inner;

  static const _activation = {
    'success': true,
    'data': {
      'idx': '3',
      'username': 'hussein77@najaf',
      'firstname': 'حسين',
      'lastname': 'عبد الأمير',
      'user_price': 35000,
      'price_after_discount': 35000,
      'base_price': 35000,
      'profile_name': 'Plus',
      'profile_id': 7,
      'profile_duration': '30',
      'current_balance': -35000,
      'manager_balance': 1505000,
      'reward_points': 2,
      'manager_cost': 21000,
      'phone': '07701000003',
      'activation_methods': {'credit': true, 'card': false},
      'cards': {'enabled': false},
    },
  };

  /// خيارات «تمديد المشترك» (كما يبنيها الخادم من extensionData + allowedExtensions) — بدونها تظهر الورقة بحالة «تعذّر الجلب».
  static const _extension = {
    'success': true,
    'data': {
      'idx': '3',
      'current_profile_id': 7,
      'current_profile_name': 'Plus',
      'manager_balance': 1505000,
      'reward_points_balance': 2,
      'packages': [
        {'id': 21, 'name': 'تمديد يوم', 'price': 1500, 'reward_points_required': 1, 'duration': 1},
        {'id': 22, 'name': 'تمديد 3 أيام', 'price': 4000, 'reward_points_required': 3, 'duration': 3},
        {'id': 23, 'name': 'تمديد أسبوع', 'price': 8000, 'reward_points_required': 6, 'duration': 7},
      ],
    },
  };

  /// «الموظفون» و«المدراء» و«المصاريف» بقوائم حقيقيّة الشكل (١ ديسمبر) — بدونها: «تعذّر جلب الصلاحيّات» وقائمتان فارغتان، فلا يُرى
  /// تصميم الكرت نفسه. الأشكال كما يردّها الخادم (EmployeesApi / Manager.fromJson / ExpensesApi).
  static const _employees = {
    'success': true,
    'data': [
      {'id': 7, 'username': 'ali.kadhim', 'full_name': 'علي كاظم', 'is_active': true,
        'permissions': {'subscribers.view': true, 'subscribers.activate': true, 'reports.view': true}},
      {'id': 8, 'username': 'zainab', 'full_name': 'زينب حسن', 'is_active': true, 'permissions': {'subscribers.view': true}},
      {'id': 9, 'username': 'cashier', 'full_name': 'مصطفى الصرّاف', 'is_active': false, 'permissions': <String, Object>{}},
    ],
  };
  static const _catalog = {
    'success': true,
    'data': {
      'permissions': {
        'subscribers.view': {'label': 'عرض المشتركين', 'category': 'subscribers', 'default': true},
        'subscribers.activate': {'label': 'تفعيل وتجديد', 'category': 'subscribers'},
        'reports.view': {'label': 'التقارير', 'category': 'reports'},
      },
      'categories': {
        'subscribers': {'label': 'المشتركون', 'icon': 'Users'},
        'reports': {'label': 'التقارير', 'icon': 'ChartBar'},
      },
      'defaults': {'subscribers.view': true},
      'presets': <String, Object>{},
    },
  };
  static const _managers = {
    'success': true,
    'total': 3,
    'data': [
      {'id': 31, 'username': 'ahmed.najaf', 'firstname': 'أحمد', 'lastname': 'الكوفي', 'balance': 450000, 'users_count': 86,
        'acl_name': 'مدير فرعي', 'is_active': true},
      {'id': 32, 'username': 'hasan.kufa', 'firstname': 'حسن', 'lastname': 'جبّار', 'balance': -125000, 'users_count': 41,
        'acl_name': 'مدير فرعي', 'total_debt': 125000, 'is_active': true},
      {'id': 33, 'username': 'store.west', 'firstname': 'محلّ', 'lastname': 'الغربي', 'balance': 60000, 'users_count': 19,
        'acl_name': 'وكيل', 'is_active': true},
    ],
  };
  static const _managerDebts = {
    'success': true,
    'totals': {'total_remaining': 125000, 'debts_count': 1},
    'perDebtor': [
      {'debtor_admin_id': 32, 'debtor_admin_username': 'hasan.kufa', 'debts_count': 1, 'total_remaining': 125000},
    ],
  };
  static const _expenses = {
    'success': true,
    'total': 345000,
    'expenses': [
      {'id': 741, 'amount': '250000.00', 'note': 'إيجار المحل', 'expense_date': '2026-12-01T08:00:00.000Z'},
      {'id': 742, 'amount': '75000.00', 'note': 'المولّدة', 'expense_date': '2026-12-01T09:30:00.000Z'},
      {'id': 743, 'amount': '20000.00', 'note': 'قرطاسية وأوراق وصولات', 'expense_date': '2026-12-01T11:15:00.000Z'},
    ],
  };

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final get = o.method.toUpperCase() == 'GET';
    final path = o.uri.path;
    final fixture = o.path.endsWith('/activation-data')
        ? _activation
        : o.path.endsWith('/extension-options')
            ? _extension
            : !get
                ? null
                : switch (path) {
                    '/api/v2/employees' => _employees,
                    '/api/v2/employees/permissions-catalog' => _catalog,
                    '/api/v2/managers/full' => _managers,
                    '/api/admin/manager-debts/summary' => _managerDebts,
                    '/api/admin/expenses' => _expenses,
                    _ => null,
                  };
    if (fixture != null) {
      return ResponseBody.fromString(jsonEncode(fixture), 200, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });
    }
    // بقيّة الأقسام (design_v4_fixtures.dart): ردودٌ بشكل الخادم — عقوده المحفوظة وبيانات اختبارات الأقسام
    final section = designV4Fixture(o.method, path, o.queryParameters);
    if (section != null) {
      return ResponseBody.fromString(jsonEncode(section.$2), section.$1, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  final out = Platform.environment['VISUAL_OUT'];
  final skip = out == null || out.isEmpty;

  setUpAll(() async {
    await loadAllAppFonts();
    await visualSetUpAll();
  });

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  tearDown(() {
    AppLookPref.style.value = AppStyle.classic;
    AppColors.setStyle(AppStyle.classic);
    AppLookPref.font.value = AppFont.ibmPlex;
  });

  /// النصوص المقصوصة في الشاشة الآن — للطباعة لا للإسقاط (تقرير المقصوص لكلّ نموذج).
  List<String> clipped(WidgetTester t) => t
      .renderObjectList<RenderParagraph>(find.byType(RichText, skipOffstage: false))
      // معاينة نصٍّ متعدّد الأسطر بسطرٍ أو اثنين (قالب رسالة، آخر رسالة) قصٌّ مقصود — لا تسميةٌ ولا رقم
      .where((p) => p.didExceedMaxLines && !WidthSwitch.isInHiddenForm(p) && !p.text.toPlainText().contains('\n'))
      .map((p) => p.text.toPlainText().replaceAll('\n', ' ') +
          // CLIP_TRACE=1: من أين النصّ المقصوص (سلسلة العناصر فوقه) — لتتبّعه بالكود.
          (_trace ? ' @ ${(p.debugCreator as DebugCreator?)?.element.debugGetCreatorChain(10)}' : ''))
      .where((s) => s.trim().isNotEmpty)
      .toList();

  /// أرقامٌ إشارتها («−5,000»، «+25,000») مرسومةٌ **يمين** أوّل رقم — عيب الاتّجاه الثنائيّ (الناقص يقفز في السطر العربيّ؛ ١ ديسمبر:
  /// «0-» بالتقرير المالي). يُقاس بمواضع المحارف المرسومة لا بالنصّ.
  List<String> misSigned(WidgetTester t) {
    final sign = RegExp(r'(?<![\p{L}\p{N}.,])[\u2212+\-](?=\p{N})', unicode: true);
    final bad = <String>[];
    for (final p in t.renderObjectList<RenderParagraph>(find.byType(RichText, skipOffstage: false))) {
      if (WidthSwitch.isInHiddenForm(p)) continue;
      final s = p.text.toPlainText();
      for (final m in sign.allMatches(s)) {
        final a = p.getBoxesForSelection(TextSelection(baseOffset: m.start, extentOffset: m.start + 1));
        final b = p.getBoxesForSelection(TextSelection(baseOffset: m.start + 1, extentOffset: m.start + 2));
        if (a.isEmpty || b.isEmpty) continue;
        if (a.first.left >= b.first.right - 0.5) bad.add(s.replaceAll('\n', ' '));
      }
    }
    return bad;
  }

  Future<void> model(WidgetTester t, String name, VisualServer server, VisualDevice d) async {
    final c = clipped(t);
    final sg = misSigned(t);
    // ignore: avoid_print
    print('MODEL $name${d.tag}: clipped=${c.length}${c.isEmpty ? '' : ' → ${c.join(' | ')}'}'
        ' signs=${sg.length}${sg.isEmpty ? '' : ' → ${sg.join(' | ')}'}');
    await shoot(t, s1bSasOwner, name, d, server);
  }

  for (final style in AppStyle.values) {
    for (final d in _isNarrow ? [_narrow] : _isIpad ? const [_ipad, _ipadDark] : const [_tall, _tallDark]) {
      final tag = 'model_${AppStyle.values.indexOf(style) + 1}_${style.name}';

      Future<VisualServer> up() async {
        final server = await visualSetUp(s1bSasOwner);
        ApiClient.dio.httpClientAdapter = _ActivationServer(server);
        AppLookPref.style.value = style;
        AppColors.setStyle(style);
        AppLookPref.font.value = _font;
        return server;
      }

      Future<void> down(WidgetTester t) async {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pump(const Duration(seconds: 6));
        await visualTearDown();
      }

      Widget wrap(Widget c) => AppLookScope(child: _isIpad ? TabletFrame(child: c) : c);

      void m(String screen, Future<void> Function(WidgetTester t, VisualServer server) body) {
        testWidgets('$tag · $screen${d.tag}', (t) async {
          debugDisableShadows = false;
          if (_isNarrow) {
            t.platformDispatcher.textScaleFactorTestValue = 1.2;
            addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          }
          final server = await up();
          try {
            await body(t, server);
            await down(t);
          } finally {
            debugDisableShadows = true;
          }
        }, skip: skip);
      }

      Subscriber hussein() => Subscriber.fromJson(Map<String, dynamic>.from(fixtureSubscribers[2]));

      m('1_home', (t, server) async {
        await pumpVisual(t, d, home: (_) => const MainShell(), wrap: wrap);
        await settle(t);
        await model(t, '${tag}_1_home', server, d);
      });

      m('2_subs', (t, server) async {
        await pumpVisual(t, d, home: (_) => const MainShell(), wrap: wrap);
        await settle(t, seconds: 2);
        await t.tap(find.text('nav.subscribers'.tr()).last);
        await settle(t, seconds: 3);
        await model(t, '${tag}_2_subs', server, d);
      });

      m('3_subscriber', (t, server) async {
        await pumpVisual(t, d, home: (_) => SubscriberDetailScreen(sub: hussein()), wrap: wrap);
        await settle(t, seconds: 4);
        await model(t, '${tag}_3_subscriber', server, d);
      });

      m('4_renew', (t, server) async {
        final sub = hussein();
        await pumpVisual(t, d,
            home: (c) => Scaffold(
                backgroundColor: AppColors.bg,
                body: Center(child: TextButton(onPressed: () => showActivateSheet(c, sub), child: const Text('افتح')))),
            wrap: wrap);
        await settle(t, seconds: 1);
        await t.tap(find.text('افتح'));
        await settle(t, seconds: 3);
        await model(t, '${tag}_4_renew', server, d);
      });

      m('5_pay', (t, server) async {
        final sub = hussein();
        await pumpVisual(t, d,
            home: (c) => Scaffold(
                backgroundColor: AppColors.bg,
                body: Center(child: TextButton(onPressed: () => showPayDebtSheet(c, sub), child: const Text('افتح')))),
            wrap: wrap);
        await settle(t, seconds: 1);
        await t.tap(find.text('افتح'));
        await settle(t, seconds: 3);
        await model(t, '${tag}_5_pay', server, d);
      });

      m('6_more', (t, server) async {
        await pumpVisual(t, d, home: (_) => const MainShell(), wrap: wrap);
        await settle(t, seconds: 2);
        await t.tap(find.text('nav.more'.tr()).last);
        await settle(t, seconds: 2);
        await model(t, '${tag}_6_more', server, d);
      });

      // ── الشاشات الباقية (المالك ١ ديسمبر: «تمام كمل التصاميم البقية») — كلٌّ مدفوعةٌ كصفحة كما تُفتح بالتطبيق ──
      Future<void> page(WidgetTester t, VisualServer server, String name, Widget screen) async {
        final nav = GlobalKey<NavigatorState>();
        await pumpVisual(t, d, navigatorKey: nav, home: (_) => Scaffold(backgroundColor: AppColors.bg), wrap: wrap);
        await settle(t, seconds: 1);
        nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => screen));
        await settle(t, seconds: 3);
        await model(t, '${tag}_$name', server, d);
      }

      m('8_reports', (t, server) => page(t, server, '8_reports', const ReportsHubScreen()));
      // التقرير الذي يفتحه التطبيق (المحور والرئيسيّة): FinanceReportV2Screen — FinancialReportScreen القديم لم يعد يُفتح من مكان
      m('9_finance', (t, server) => page(t, server, '9_finance', const FinanceReportV2Screen()));
      m('10_devices', (t, server) async {
        await pumpVisual(t, d, home: (_) => const MainShell(), wrap: wrap);
        await settle(t, seconds: 2);
        await t.tap(find.text('nav.devices'.tr()).last);
        await settle(t, seconds: 3);
        await model(t, '${tag}_10_devices', server, d);
      });
      m('11_inbox', (t, server) => page(t, server, '11_inbox', const InboxScreen()));
      m('12_comms', (t, server) => page(t, server, '12_comms', const CommsScreen()));
      m('13_employees', (t, server) => page(t, server, '13_employees', const EmployeesScreen()));
      m('14_managers', (t, server) => page(t, server, '14_managers', const ManagersScreen()));
      m('15_expenses', (t, server) => page(t, server, '15_expenses', const ExpensesScreen()));

      // ── باقي الأوراق (الإضافة، الدين، الرصيد، التمديد) ──
      Future<void> sheet(WidgetTester t, VisualServer server, String name, Future<Object?> Function(BuildContext c) open) async {
        await pumpVisual(t, d,
            home: (c) => Scaffold(
                backgroundColor: AppColors.bg,
                body: Center(child: TextButton(onPressed: () => open(c), child: const Text('افتح')))),
            wrap: wrap);
        await settle(t, seconds: 1);
        await t.tap(find.text('افتح'));
        await settle(t, seconds: 3);
        await model(t, '${tag}_$name', server, d);
      }

      m('16_add_subscriber', (t, server) => sheet(t, server, '16_add_subscriber', (c) => showAddSubscriberSheet(c)));
      m('17_add_debt', (t, server) => sheet(t, server, '17_add_debt', (c) => showAddDebtSheet(c, hussein())));
      m('18_add_credit', (t, server) => sheet(t, server, '18_add_credit', (c) => showAddCreditSheet(c, hussein())));
      m('19_extend', (t, server) => sheet(t, server, '19_extend', (c) => showExtendSheet(c, hussein())));

      // واجهة الهويّة الأولى: الدخول بالحساب، دخول الشركة (الساس)، ونافذة تأكيد فوق الرئيسيّة.
      m('20_account_login', (t, server) async {
        await pumpVisual(t, d, home: (_) => const AccountLoginScreen(), wrap: wrap);
        await settle(t, seconds: 2);
        await model(t, '${tag}_20_account_login', server, d);
      });
      m('21_sas_login', (t, server) async {
        await pumpVisual(t, d, home: (_) => const LoginScreen(), wrap: wrap);
        await settle(t, seconds: 3);
        await model(t, '${tag}_21_sas_login', server, d);
      });
      m('22_dialog', (t, server) async {
        await pumpVisual(t, d, home: (_) => const MainShell(), wrap: wrap);
        await settle(t, seconds: 2);
        showDialog<void>(
          context: t.element(find.byType(MainShell)),
          builder: (c) => AlertDialog(
            title: const Text('إلغاء التسديد؟'),
            content: const Text('سيُعاد دين 25,000 د.ع على المشترك حسين عبد الأمير، وتُسجَّل الحركة باسمك.'),
            actions: [
              TextButton(onPressed: () {}, child: const Text('تراجع')),
              FilledButton(onPressed: () {}, child: const Text('إلغاء التسديد')),
            ],
          ),
        );
        await settle(t, seconds: 1);
        await model(t, '${tag}_22_dialog', server, d);
      });

      m('23_style_picker', (t, server) async {
        final nav = GlobalKey<NavigatorState>();
        await pumpVisual(t, d, navigatorKey: nav, home: (_) => Scaffold(backgroundColor: AppColors.bg), wrap: wrap);
        await settle(t, seconds: 1);
        nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
        await settle(t, seconds: 2);
        final row = find.text('settings.style'.tr()).first;
        await t.ensureVisible(row);
        await t.pump();
        await t.tap(row);
        await settle(t, seconds: 2);
        await model(t, '${tag}_23_style_picker', server, d);
      });

      // ── بقيّة الأقسام (١ ديسمبر ليلاً — المالك: «اكمل جميع تصميم التطبيق لاخر شي … سويهن كل قسم وحد وصورة») ──
      for (final (key, screen) in <(String, Widget Function())>[
        ('24_settlements', () => const SettlementsScreen()),
        ('25_sales', () => const SalesScreen()),
        ('26_cards', () => const CardsScreen()),
        ('27_packages', () => const PackagesScreen()),
        ('28_discounts', () => const DiscountsScreen()),
        ('29_subscriber_prices', () => const SubscriberPricesScreen()),
        ('30_portal', () => const PortalSettingsScreen()),
        ('31_topup', () => const TopupScreen()),
        ('32_debts_import', () => const DebtsImportScreen()),
        ('33_receipts', () => const ReceiptsArchiveScreen()),
        ('34_wa_templates', () => const WhatsAppTemplatesScreen()),
        ('35_wa_schedules', () => const WhatsAppSchedulesScreen()),
        ('36_wa_status', () => const WhatsAppStatusScreen()),
        ('37_broadcast', () => const BroadcastScreen()),
        ('38_message_logs', () => const MessageLogsScreen()),
        ('39_telegram', () => const TelegramScreen()),
        ('40_activations', () => const ActivationsReportV2Screen()),
        ('41_sessions', () => const SessionsV2Screen()),
        ('42_activity_log', () => const ActivityLogV2Screen()),
        ('43_package_dist', () => const PackageDistV2Screen()),
        ('44_manager_debts', () => const ManagerDebtsV2Screen()),
        ('45_balance_reports', () => const BalanceReportsScreen()),
        ('46_deleted_debts', () => const DeletedDebtsScreen()),
        ('47_debt_cutoff', () => const DebtCutoffScreen()),
        ('48_accounts', () => const AccountsScreen()),
        ('49_print_templates', () => const PrintTemplatesScreen(canRaster: false)), // المعاينة بلا صورةٍ نقطيّة (كاختباره)
        ('50_notif_sounds', () => const NotifSoundsScreen()),
        ('51_exclusions', () => const MessageExclusionsScreen()),
        ('52_conn_alerts', () => const ConnectionAlertsScreen()),
        ('53_tickets', () => const TicketsScreen()),
        ('54_field_team', () => const FieldTeamScreen()),
        ('55_free_users', () => const FreeUsersScreen()),
        ('56_balance_requests', () => const IncomingBalanceRequestsScreen()),
      ]) {
        m(key, (t, server) => page(t, server, key, screen()));
      }

      m('7_settings', (t, server) async {
        final nav = GlobalKey<NavigatorState>();
        await pumpVisual(t, d, navigatorKey: nav, home: (_) => Scaffold(backgroundColor: AppColors.bg), wrap: wrap);
        await settle(t, seconds: 1);
        nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
        await settle(t, seconds: 2);
        await model(t, '${tag}_7_settings', server, d);
      });
    }
  }
}

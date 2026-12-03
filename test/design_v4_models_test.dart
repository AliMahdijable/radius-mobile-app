import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' show LiquidGlassWidgets;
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
import 'package:rad_mysvcs/api/national_more_api.dart';
import 'package:rad_mysvcs/screens/national/national_map_screen.dart';
import 'package:rad_mysvcs/screens/national/national_money_screen.dart';
import 'package:rad_mysvcs/screens/national/national_notes_screen.dart';
import 'package:rad_mysvcs/screens/national/national_reports_screen.dart';
import 'package:rad_mysvcs/screens/national/national_sessions_screen.dart';
import 'package:rad_mysvcs/screens/national/national_team_screen.dart';
import 'package:rad_mysvcs/screens/national/national_tickets_screen.dart';
import 'package:rad_mysvcs/screens/national/national_wallet_screen.dart';
import 'package:rad_mysvcs/screens/national/national_work_screen.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/screens/topup/fiberx_topup_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/network_devices_screen.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:rad_mysvcs/api/agent_alerts_api.dart';
import 'package:rad_mysvcs/api/national_portal_api.dart';
import 'package:rad_mysvcs/core/widgets/app_sheet.dart';
import 'package:rad_mysvcs/screens/national/national_device_sheet.dart';
import 'package:rad_mysvcs/screens/national/national_onboard_screen.dart';
import 'package:rad_mysvcs/screens/national/national_task_sheet.dart';
import 'package:rad_mysvcs/screens/national/national_wallet_topup_sheet.dart';
import 'package:rad_mysvcs/screens/network_devices/agent_alerts_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/check/devices_check_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/device_alerts_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';
import 'package:rad_mysvcs/screens/network_devices/fiber/fiber_diagnosis_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/fiber/fiber_home_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/fiber/fiber_light_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/fiber/fiber_link_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/fiber/fiber_map_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/fiber/fiber_outage_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/fiber/fiber_pon_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/fiber/fiber_subscriber_card.dart';
import 'package:rad_mysvcs/screens/network_devices/fiber/fiber_tech_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/tower/tower_topology_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/tower/towers_screen.dart';
import 'package:rad_mysvcs/screens/setup/section_help.dart';
import 'package:rad_mysvcs/screens/setup/setup_guide.dart';
import 'package:rad_mysvcs/screens/voice/voice_command_sheet.dart';
import 'package:rad_mysvcs/services/device_alerts_service.dart';
import 'package:rad_mysvcs/services/devices_check.dart';
import 'package:rad_mysvcs/services/devices_check_runner.dart';
import 'package:rad_mysvcs/services/fiber/fiber_monitor.dart';
import 'package:rad_mysvcs/services/fiber/fiber_store.dart';
import 'package:rad_mysvcs/services/voice/voice_lang_pref.dart';
import 'package:rad_mysvcs/services/voice/voice_resolver.dart';
import 'package:rad_mysvcs/screens/national/national_widgets.dart';
import 'package:rad_mysvcs/widgets/list_kit.dart';
import 'package:rad_mysvcs/widgets/skeleton.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart';
import 'package:rad_mysvcs/api/device_reach.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/network_device_details_screen.dart';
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
import 'support/fiber_fixture.dart';
import 'tower_topology_screen_test.dart' as tw;
import 'support/device_cards_fixture.dart';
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

/// الإعلان (AD=1): شاشة الهاتف الظاهرة لا الطول كلّه — 430 × 932 ×3 = 1290 × 2796 (مقاس متجر أبل 6.9 إنش) فاتحاً وداكناً، وFONT=<…> لكلّ خطّ.
/// المالك ٢ ديسمبر: «اعطيني صورة للواجهة الرئيسية لل٦ اوضاع حتى اسويهن اعلان … مع الخطوط كذلك».
const _ad = VisualDevice('_ad', Size(430, 932), 3);
const _adDark = VisualDevice('_ad_dark', Size(430, 932), 3, dark: true);
final _isAd = Platform.environment['AD'] == '1';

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
        ? (designV4FiberX ? fiberxActivation : _activation)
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

/// يوجّه ما يطابق [match] إلى [target] والباقي إلى [inner] — خادم «شبكة الألياف» الوهميّ فوق خادم النماذج.
class _Routed implements HttpClientAdapter {
  _Routed(this.inner, this.match, this.target);
  final HttpClientAdapter inner;
  final bool Function(String path) match;
  final HttpClientAdapter target;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      (match(o.uri.path) ? target : inner).fetch(o, requestStream, cancelFuture);

  @override
  void close({bool force = false}) {}
}

void main() {
  final out = Platform.environment['VISUAL_OUT'];
  final skip = out == null || out.isEmpty;

  setUpAll(() async {
    await loadAllAppFonts();
    await visualSetUpAll();
    // «زجاجي» بمكتبة الزجاج السائل (تجربة ٣ ديسمبر): مظلّلاتها قبل أوّل نموذج (بالمحرّك الجديد: --enable-impeller)
    // المكتبة تقرأ مظلّلَي الزجاج الكامل في بيئة الاختبار من «shaders/…» بلا بادئة الحزمة (لاختباراتها هي) — نسخةٌ لاختبارنا وحده
    // من مكانها المبنيّ نفسه؛ التطبيق يقرأ مسار الحزمة كما هو.
    for (final n in const ['liquid_glass_render.frag', 'liquid_glass_geometry_blended.frag']) {
      final src = File('build/unit_test_assets/packages/liquid_glass_widgets/shaders/$n');
      final dst = File('build/unit_test_assets/shaders/$n');
      if (src.existsSync()) dst.writeAsBytesSync(src.readAsBytesSync(), flush: true);
    }
    await LiquidGlassWidgets.initialize(enablePerformanceMonitor: false);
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
    // الصور (صور الأجهزة، صورة الباقة) تُفكّ بوقتٍ حقيقيّ لا بالوقت الوهميّ — مهلةٌ حقيقيّة قصيرة ثمّ إطار، فلا تخرج أوّل لقطةٍ
    // لشاشةٍ بصورها فارغة (كانت تُفكّ أثناء التقاط اللقطة نفسها فتظهر في اللقطة التالية وحدها).
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pump();
    final c = clipped(t);
    final sg = misSigned(t);
    // ignore: avoid_print
    print('MODEL $name${d.tag}: clipped=${c.length}${c.isEmpty ? '' : ' → ${c.join(' | ')}'}'
        ' signs=${sg.length}${sg.isEmpty ? '' : ' → ${sg.join(' | ')}'}');
    await shoot(t, s1bSasOwner, name, d, server);
  }

  for (final style in AppStyle.values) {
    for (final d in _isNarrow ? [_narrow] : _isIpad ? const [_ipad, _ipadDark] : _isAd ? const [_ad, _adDark] : const [_tall, _tallDark]) {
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
          // CLIP_TRACE=1: الفيض يُطبع بموضعه («The relevant error-causing widget was: Row …:السطر») — الحصاد يلتقط رسالته وحدها
          final prevOnError = FlutterError.onError;
          if (_trace) {
            FlutterError.onError = (details) {
              // ignore: avoid_print
              print('OVERFLOW-TRACE ${details.toString().split('\n').where((l) => l.contains('relevant error-causing') || l.contains('.dart:')).take(4).join(' ⟂ ')}');
              prevOnError?.call(details);
            };
          }
          try {
            await body(t, server);
            await down(t);
          } finally {
            if (_trace) FlutterError.onError = prevOnError;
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
      // [phoneHeight]: شاشةٌ ترسم مخطّطاً بقدر ارتفاعها («مخطّط الشبكة») تُصوَّر بطول هاتفٍ عاديّ — بطول ٢٤٠٠ يصغر رسمها وسط فراغ.
      Future<void> page(WidgetTester t, VisualServer server, String name, Widget screen, {bool phoneHeight = false}) async {
        final dev = phoneHeight && !_isIpad ? VisualDevice(d.tag, Size(d.size.width, 932), d.dpr, dark: d.dark) : d;
        final nav = GlobalKey<NavigatorState>();
        await pumpVisual(t, dev, navigatorKey: nav, home: (_) => Scaffold(backgroundColor: AppColors.bg), wrap: wrap);
        await settle(t, seconds: 1);
        nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => screen));
        await settle(t, seconds: 3);
        await model(t, '${tag}_$name', server, dev);
      }

      m('8_reports', (t, server) => page(t, server, '8_reports', const ReportsHubScreen()));
      // التقرير الذي يفتحه التطبيق (المحور والرئيسيّة): FinanceReportV2Screen — FinancialReportScreen القديم لم يعد يُفتح من مكان
      m('9_finance', (t, server) => page(t, server, '9_finance', const FinanceReportV2Screen()));
      /// قراءاتٌ حيّة للأجهزة كأنّها قُرئت الآن (المعالج، الإشارة، المتّصلون، المنافذ، الـPON، جلسات PPP) — من بيانات «البطاقات الكبيرة»
      /// (device_cards_fixture) لكلّ جهازٍ بدوره؛ المفصولان والذي لم يُفحص والسويتش بلا بيانات دخول بحالاتهم كما هي. لا جلسة تُفتح:
      /// المخزن طازجٌ مفصّل فالبطاقة تعرضه ولا تقرأ.
      void seedDevices() {
        final fx = DeviceCardsFixture(DateTime.now());
        final byId = {for (final dv in fx.all) dv.id: dv};
        const map = {1: 1, 2: 1, 4: 2, 5: 3, 6: 4, 8: 5, 9: 6, 10: 1, 11: 2, 12: 1};
        for (final e in map.entries) {
          final st = fx.stateOf(byId[e.value]!);
          DeviceStatsCache.instance.putRaw(e.key, const {'design_v4': true});
          DeviceStatsCache.instance.putVitals(e.key, st.vitals ?? const [], st.detail);
        }
      }

      /// لا شبكة حقيقيّة في نماذج الأجهزة (عناوينها كشبكة مزوّدٍ عراقيّ — قد تطابق شبكة من يشغّل الاختبار): الـping وخدمة الإدارة
      /// ومنافذها بنتائج جاهزة — المفصولان بالبيانات وراوتر الطوارئ (لم يُفحص) لا يردّون، والبقيّة تردّ.
      void fakeDeviceNet() {
        const down = {'10.70.242.12', '10.70.250.2', '192.168.88.1'};
        Probe3 probe(String ip, int? ms) =>
            down.contains(ip) ? (status: 'offline', responseMs: null, packetLoss: 100.0) : (status: 'online', responseMs: ms ?? 9, packetLoss: 0.0);
        final icmp = NetworkDevicesApi.icmpProbe;
        final usable = NetworkDevicesApi.debugIcmpUsable;
        NetworkDevicesApi.debugIcmpUsable = true;
        NetworkDevicesApi.icmpProbe = (ip, count) async => probe(ip, null);
        NetworkDevicesApi.debugService = (dv) async => probe(dv.ip, dv.lastResponseMs);
        DeviceReach.debugConnect = (host, port, timeout) async =>
            (port: port, reply: down.contains(host) ? PortReply.silent : PortReply.open, ms: down.contains(host) ? null : 9);
        addTearDown(() {
          NetworkDevicesApi.icmpProbe = icmp;
          NetworkDevicesApi.debugIcmpUsable = usable;
          NetworkDevicesApi.debugService = null;
          DeviceReach.debugConnect = null;
        });
      }

      m('10_devices', (t, server) async {
        NetworkDevicesScreen.debugResetView();
        fakeDeviceNet();
        seedDevices();
        addTearDown(DeviceStatsCache.instance.clear);
        await pumpVisual(t, d, home: (_) => const MainShell(), wrap: wrap);
        await settle(t, seconds: 2);
        await t.tap(find.text('nav.devices'.tr()).last);
        await settle(t, seconds: 3);
        await model(t, '${tag}_10_devices', server, d);
      });
      // «بطاقات كبيرة» (المالك ٢ ديسمبر: «قسم الأجهزة ببيانات») — العرض المحفوظ كما يحفظه زرّ «نوع العرض»
      m('71_devices_big', (t, server) async {
        NetworkDevicesScreen.debugResetView();
        FlutterSecureStorage.setMockInitialValues({'devices.view.v1': 'big'});
        fakeDeviceNet();
        seedDevices();
        addTearDown(DeviceStatsCache.instance.clear);
        try {
          await pumpVisual(t, d, home: (_) => const MainShell(), wrap: wrap);
          await settle(t, seconds: 2);
          await t.tap(find.text('nav.devices'.tr()).last);
          await settle(t, seconds: 4);
          await model(t, '${tag}_71_devices_big', server, d);
        } finally {
          NetworkDevicesScreen.debugResetView();
        }
      });
      // صفحة جهاز (سكتر مايكروتك) بلوحته الحيّة: المعالج والذاكرة والحرارة والفولتيّة، المنافذ بسرعاتها، والمتّصلون بإشاراتهم —
      // جلسةٌ وهميّة (MikrotikApi.debugFetch) عدّاداتها تتقدّم بالوقت الحقيقيّ المنقضي (اللوحة تحسب السرعة بساعة الجدار).
      m('72_device_panel', (t, server) async {
        var n = 0;
        DateTime? at;
        final ctr = <String, (double, double)>{};
        void bump(String iface, double rx, double tx, double dt) {
          final c = ctr[iface] ?? (1e9, 4e8);
          ctr[iface] = (c.$1 + rx * dt / 8, c.$2 + tx * dt / 8);
        }

        MikrotikStats stats() {
          n++;
          final now = DateTime.now();
          final dt = at == null ? 0.0 : now.difference(at!).inMicroseconds / 1e6;
          at = now;
          final wave = 1 + 0.3 * math.sin(n / 3);
          bump('ether1', 58e6 * wave, 14e6 * wave, dt);
          bump('wlan1', 13e6 * wave, 55e6 * wave, dt);
          bump('bridge1', 2e5 * wave, 8e4 * wave, dt);
          MikrotikInterface i(String name, String type, {String? speed}) => MikrotikInterface(
              name: name, type: type, running: true, disabled: false,
              rxBytes: ctr[name]!.$1.round(), txBytes: ctr[name]!.$2.round(), linkSpeed: speed);
          MikrotikWirelessClient c(int k, String who, int sig, int tx, int rx, int up) => MikrotikWirelessClient(
              mac: 'AA:BB:CC:00:00:0$k', iface: 'wlan1', signalStrength: sig, txSignalStrength: sig - 4, signalToNoise: 40 + sig ~/ 8,
              txCcq: 100 - k, rxCcq: 100, txRate: tx, rxRate: rx, uptime: up, comment: who);
          return MikrotikStats(
            cpuLoad: 7, memUsedPercent: 37, memTotalBytes: 64 << 20, memFreeBytes: 40 << 20, uptime: '6w2d3h12m5s',
            version: '6.49.19 (long-term)', boardName: 'RB921GS-5HPacD', architectureName: 'mipsbe', cpuCount: 1, cpuFrequencyMhz: 720,
            temperature: 41, voltage: 24.1,
            interfaces: [i('bridge1', 'bridge'), i('ether1', 'ether', speed: '1Gbps'), i('wlan1', 'wlan')],
            pppActiveCount: 0,
            wirelessInterfaces: const [
              MikrotikWireless(name: 'wlan1', ssid: 'Shuhada.S2', mode: 'ap-bridge', band: '5ghz-a/n/ac', frequency: 5580,
                  channelWidth: 40, txPower: 24, disabled: false, running: true),
            ],
            wirelessClients: [
              c(1, 'ali-home', -52, 300, 270, 3 * 86400 + 600),
              c(2, 'hussein.k', -58, 270, 240, 2 * 86400),
              c(3, 'zainab-2', -61, 240, 216, 45 * 60),
              c(4, 'abbas-cafe', -64, 216, 180, 9 * 86400),
              c(5, 'noor-shop', -71, 150, 120, 7 * 3600),
            ],
            bridgePorts: const {'bridge1': ['ether1', 'wlan1']},
          );
        }

        MikrotikApi.debugFetch = () async => stats();
        fakeDeviceNet();
        try {
          final dev = NetworkDevice.fromJson({
            'id': 2, 'admin_id': '12', 'region_id': 1, 'name': 'سكتر برج الشهداء ٢', 'type': 'sector', 'brand': 'mikrotik',
            'model': 'RB921GS-5HPacD-19S', 'ip': '10.70.241.11', 'port': 8728, 'api_port': 8728, 'protocol': 'api',
            'location': 'سطح البرج', 'has_credentials': 1, 'last_status': 'online', 'last_response_ms': 12,
            'created_at': '2026-09-01T00:00:00Z',
          });
          final nav = GlobalKey<NavigatorState>();
          await pumpVisual(t, d, navigatorKey: nav, home: (_) => Scaffold(backgroundColor: AppColors.bg), wrap: wrap);
          await settle(t, seconds: 1);
          nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => NetworkDeviceDetailsScreen(device: dev)));
          await settle(t, seconds: 8);
          await model(t, '${tag}_72_device_panel', server, d);
        } finally {
          MikrotikApi.debugFetch = null;
        }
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

      // ── المشروع الوطنيّ (المالك ٢ ديسمبر: «تمام اكملهن») — صفحةٌ وطنيّة: المزوّد والقدرات كما يضبطها التطبيق بعد الدخول ──
      void natBody(String key, Future<void> Function(WidgetTester t, VisualServer server) body) {
        m(key, (t, server) async {
          ProviderService.debugSet('watani', label: 'المشروع الوطني');
          NationalMoreState.debugSet(const NationalCaps(beta: true, caps: {
            'wallet': true, 'revenue': true, 'sessions': true, 'team': true, 'reports': true, 'notifications': true, 'announcements': true,
          }));
          NationalMapScreen.debugNoTiles = true;
          designV4National = true;
          try {
            await body(t, server);
          } finally {
            designV4National = false;
            NationalMapScreen.debugNoTiles = false;
            NationalMoreState.debugSet(null);
            ProviderService.debugSet(null);
          }
        });
      }

      void nat(String key, Widget Function() screen) => natBody(key, (t, server) => page(t, server, key, screen()));

      nat('57_nat_tickets', () => const NationalTicketsScreen());
      nat('58_nat_requests', () => const NationalWorkScreen());
      nat('59_nat_tasks', () => const NationalWorkScreen(initialTab: 1));
      nat('60_nat_sessions', () => const NationalSessionsScreen());
      nat('61_nat_money', () => const NationalMoneyScreen());
      nat('62_nat_wallet', () => const NationalWalletScreen());
      nat('63_nat_team', () => const NationalTeamScreen());
      nat('64_nat_reports', () => const NationalReportsScreen());
      nat('65_nat_notes', () => const NationalNotesScreen());
      nat('66_nat_map', () => const NationalMapScreen());

      // ── فايبر اكس (المالك ٢ ديسمبر: «تمام اكملهن») — صفحة فايبر اكس بقدرات وكيلها من الخادم (fiberxRoutes.canonicalPermissions) ──
      void fx(String key, Future<void> Function(WidgetTester t, VisualServer server) body) {
        m(key, (t, server) async {
          ProviderService.debugSet('fiberx', label: 'فايبر اكس');
          PermissionsService.debugSet(isEmployee: false, managerRestricted: true, managerCaps: const {
            'subscribers.view': true, 'fiberx.activate': true, 'fiberx.extend': true, 'subscribers.activate': true,
            'subscribers.pay_debt': true, 'subscribers.add_debt': true, 'subscribers.edit_location': false, 'subscribers.edit': false,
            'subscribers.delete': false, 'subscribers.toggle': false, 'subscribers.disconnect': false, 'subscribers.show_password': false,
            'subscribers.extend': false, 'subscribers.add_credit': false, 'subscribers.send_whatsapp': true, 'discounts.manage': true,
            'subscriber_prices.manage': true, 'reports.account_statement': true, 'reports.sessions': false, 'whatsapp.send': true,
          });
          designV4FiberX = true;
          try {
            await body(t, server);
          } finally {
            designV4FiberX = false;
            PermissionsService.debugReset();
            ProviderService.debugSet(null);
          }
        });
      }

      fx('67_fx_subscriber', (t, server) async {
        await pumpVisual(t, d, home: (_) => SubscriberDetailScreen(sub: hussein()), wrap: wrap);
        await settle(t, seconds: 4);
        await model(t, '${tag}_67_fx_subscriber', server, d);
      });
      fx('68_fx_renew', (t, server) => sheet(t, server, '68_fx_renew', (c) => showActivateSheet(c, hussein())));
      fx('69_fx_topup', (t, server) => page(t, server, '69_fx_topup', const FiberxTopupScreen()));
      fx('70_fx_entertainment', (t, server) async {
        await pumpVisual(t, d, home: (_) => const MainShell(), wrap: wrap);
        await settle(t, seconds: 2);
        await t.tap(find.text('nav.subscribers'.tr()).last);
        await settle(t, seconds: 3);
        await t.tap(find.text('الخدمة الترفيهية').last);
        await settle(t, seconds: 3);
        await model(t, '${tag}_70_fx_entertainment', server, d);
      });

      // ══ الباقي كلّه (المالك ١ ديسمبر ليلاً: «اكمل الباقي كله») ══

      // ── «شبكة الألياف»: أولت BDCOM وهميّ بالذاكرة (SNMP) بمنفذين وصناديق — fiber_fixture، بلا شبكة ──
      void fiber(String key, Widget Function(FiberTestOlt olt) build, {void Function(FiberTestOlt olt)? before, bool phoneHeight = false}) {
        m(key, (t, server) async {
          final olt = FiberTestOlt();
          FiberMonitor.debugReset();
          FiberMonitor.backend = FiberTestBackend(olt);
          FiberStore.reset();
          FiberStore.debugSet(fiberTestLayout());
          FiberLinkScreen.debugReset();
          FiberSubscriberCard.debugReset();
          before?.call(olt);
          final fiberApi = FiberTestServer();
          ApiClient.dio.httpClientAdapter = _Routed(ApiClient.dio.httpClientAdapter, (p) => p.startsWith('/api/v2/admin/devices/fiber/') && p != '/api/v2/admin/devices/fiber/rx', fiberApi);
          try {
            await page(t, server, key, build(olt), phoneHeight: phoneHeight);
          } finally {
            await t.pumpWidget(const SizedBox.shrink());
            FiberMonitor.resetAll();
            FiberMonitor.debugReset();
            FiberStore.reset();
          }
        });
      }

      fiber('73_fiber_home', (olt) => FiberHomeScreen(olts: [fiberTestDevice()], initialOltId: 9));
      fiber('74_fiber_pon', (olt) => FiberPonScreen(monitor: FiberMonitor.of(fiberTestDevice()), pon: 'EPON0/3'));
      fiber('75_fiber_light', (olt) => FiberLightScreen(monitor: FiberMonitor.of(fiberTestDevice())));
      // صندوق 3-أ سقط كلّه (قطع ليف) — العطل بمكانه وأجهزته
      fiber('76_fiber_outage', (olt) => FiberHomeScreen(olts: [fiberTestDevice()], initialOltId: 9),
          before: (olt) => olt.drop([for (var i = 1; i <= 12; i++) 300 + i]));
      fiber('77_fiber_outage_box', (olt) => FiberOutageScreen(monitor: FiberMonitor.of(fiberTestDevice()), scopeKey: 'box:2'),
          before: (olt) => olt.drop([for (var i = 1; i <= 12; i++) 300 + i]));
      fiber('78_fiber_diagnosis', (olt) => FiberDiagnosisScreen(monitor: FiberMonitor.of(fiberTestDevice()), onuKey: 'EPON0/3:16'));
      fiber('79_fiber_tech', (olt) => FiberTechScreen(monitor: FiberMonitor.of(fiberTestDevice()), onuKey: 'EPON0/3:5'));
      fiber('80_fiber_link', (olt) => FiberLinkScreen(monitor: FiberMonitor.of(fiberTestDevice())));
      fiber('81_fiber_map', (olt) => FiberMapScreen(olts: [fiberTestDevice()], initialOltId: 9), phoneHeight: true);

      // ── «أبراجي» و«الترابط»: أربعة أبراج بلنكاتها وقراءات أطرافها (tower_topology_screen_test) — بلا شبكة ──
      void towers(String key, {int? openRegionId}) {
        m(key, (t, server) async {
          final api = tw.FakeTowersApi(devices: tw.fourTowersDevices(), regions: tw.fourRegions(), links: tw.starLinks());
          ApiClient.dio.httpClientAdapter = api;
          final probe = tw.ProbeData(tw.starReadings());
          TowerTopologyScreen.debugProbe = () => tw.FakeProbe(probe);
          TowersScreen.debugResetLast();
          fakeDeviceNet();
          MikrotikApi.debugFetch = () async => throw MikrotikException('انتهت مهلة الاتّصال بالجهاز', code: 'timeout');
          try {
            await page(t, server, key, TowersScreen(devices: tw.devicesOf(api), regions: tw.regionsOf(api), openRegionId: openRegionId));
          } finally {
            await t.pumpWidget(const SizedBox.shrink());
            await t.pump(const Duration(seconds: 35));
            TowerTopologyScreen.debugProbe = null;
            MikrotikApi.debugFetch = null;
            DeviceStatsCache.instance.clear();
          }
        });
      }

      towers('82_towers');
      towers('83_tower_main', openRegionId: 1);

      // ── «الفحص الشامل» للأجهزة: تقريرٌ لكلّ جهاز (devices_check_screen_test) — الفحص والقراءة بنتائج جاهزة ──
      m('84_devices_check', (t, server) async {
        NetworkDevice dv(int id, String name, String type, {String brand = 'mikrotik', bool creds = true}) => NetworkDevice(
            id: id, adminId: '2', name: name, type: type, brand: brand, ip: '10.9.0.$id', port: 8728, protocol: 'api',
            hasCredentials: creds, lastStatus: 'online', createdAt: DateTime(2026, 11, 1));
        ProbeResult r(DeviceDetail detail) => ProbeResult(vitals: const [], detail: detail, counters: const {});
        DevicesCheckRunner.debugLimits = () async => const CheckLimits(subSignal: -70, subCcq: 50);
        DevicesCheckRunner.debugSubscribers = () async => [
              Subscriber.fromJson(const {'idx': '7', 'username': 'omar.weak', 'last_mac': 'AA:BB:CC:00:00:01'}),
            ];
        DevicesCheckRunner.debugProbe = (d) async => (
              status: d.id == 4 ? 'offline' : 'online',
              responseMs: d.id == 4 ? null : 3,
              packetLoss: d.id == 6 ? 33.0 : 0.0,
              serviceOk: true,
            );
        DevicesCheckRunner.debugFetch = (d) async => switch (d.id) {
              1 => r(const DeviceDetail(glance: DeviceGlance(cpu: 96, mem: 40, temp: 50, uptimeSec: 86400 * 9, ppp: 340))),
              2 => r(const DeviceDetail(glance: DeviceGlance(isAp: true, cpu: 20), peers: [
                  PeerLink(name: 'ali.home', signal: -61, ccq: 95, txRate: 130, rxRate: 117),
                  PeerLink(name: 'omar.weak', signal: -79, ccq: 80),
                  PeerLink(name: 'zaid.ccq', signal: -66, ccq: 35),
                  PeerLink(name: 'sami', signal: -58, ccq: 90),
                  PeerLink(name: 'huda', signal: -60, ccq: 92),
                ])),
              3 => r(const DeviceDetail(glance: DeviceGlance(uptimeSec: 86400 * 3), ports: [
                  PortTraffic(name: 'ether1', up: true, linkSpeed: '1Gbps'),
                  PortTraffic(name: 'ether2', up: true, linkSpeed: '10Mbps'),
                  PortTraffic(name: 'ether3', up: false),
                ])),
              6 => r(const DeviceDetail(glance: DeviceGlance(cpu: 5, uptimeSec: 86400))),
              _ => throw StateError('no'),
            };
        try {
          await page(t, server, '84_devices_check', DevicesCheckScreen(devices: [
            dv(1, 'راوتر التوزيع', 'router'),
            dv(2, 'سكتر الشمال', 'sector', brand: 'ubnt'),
            dv(3, 'سويج الكابينة', 'switch'),
            dv(4, 'لنك القرية', 'link', brand: 'ubnt'),
            dv(5, 'كاميرا', 'camera', brand: 'other', creds: false),
            dv(6, 'سيرفر', 'router'),
          ], viaVpn: false));
        } finally {
          DevicesCheckRunner.debugLimits = null;
          DevicesCheckRunner.debugProbe = null;
          DevicesCheckRunner.debugFetch = null;
          DevicesCheckRunner.debugSubscribers = null;
        }
      });

      // ── «تنبيهات الوكيل» (الخادم يراقب الأجهزة) و«تنبيهات الأجهزة» على الهاتف ──
      m('85_agent_alerts', (t, server) async {
        AgentAlertsApi.forget();
        designV4AgentAlerts = true;
        try {
          await page(t, server, '85_agent_alerts', const AgentAlertsScreen());
        } finally {
          designV4AgentAlerts = false;
          AgentAlertsApi.forget();
        }
      });
      m('86_device_alerts', (t, server) async {
        await t.runAsync(() async {
          await DeviceAlertsService.instance.reset();
          for (final (id, name, ip, from, to) in const [
            (3, 'سكتر برج الزهراء ٢', '10.70.242.12', 'online', 'offline'),
            (13, 'أولت الكورنيش', '10.70.250.2', 'online', 'offline'),
            (5, 'لنك الكورنيش 60G', '10.70.240.6', 'offline', 'online'),
            (12, 'سكتر الحيدريّة ١', '10.70.242.10', 'online', 'offline'),
          ]) {
            await DeviceAlertsService.instance
                .checkTransition(deviceId: id, deviceName: name, deviceIp: ip, oldStatus: from, newStatus: to, bypassDedup: true);
          }
        });
        try {
          await page(t, server, '86_device_alerts', const DeviceAlertsScreen());
        } finally {
          await t.runAsync(() => DeviceAlertsService.instance.reset());
        }
      });

      // ── أوراق المشروع الوطنيّ وتسجيل زبون ──
      natBody('87_nat_ticket_sheet', (t, server) => sheet(t, server, '87_nat_ticket_sheet',
          (c) => showNationalTicketSheet(c, const NationalTicket(id: 't1', displayId: 'cc-26110', source: 'call_center', title: '', summary: '', status: ''))));
      natBody('88_nat_task_sheet', (t, server) => sheet(t, server, '88_nat_task_sheet',
          (c) => showNationalTaskSheet(c, const NationalTask(id: 'k1', title: 'Maintenance', status: ''))));
      natBody('89_nat_device_sheet', (t, server) => sheet(t, server, '89_nat_device_sheet',
          (c) => showNationalDeviceSheet(c, sid: '555', name: 'مريم عبد الله', fatOn: true, devOn: true)));
      natBody('90_nat_wallet_topup', (t, server) => sheet(t, server, '90_nat_wallet_topup',
          (c) => showNationalWalletTopupSheet(c, sid: '555', companyKey: null)));
      natBody('91_nat_onboard', (t, server) => page(t, server, '91_nat_onboard', const NationalOnboardScreen()));

      // ── «تمديد» فايبر اكس: تأكيدٌ ثمّ رسالةٌ منهم للمشترك ──
      fx('92_fx_extend', (t, server) async {
        await pumpVisual(t, d, home: (_) => SubscriberDetailScreen(sub: hussein()), wrap: wrap);
        await settle(t, seconds: 3);
        final ext = find.text('subscribers.op_extend'.tr()).first;
        await t.ensureVisible(ext);
        await t.pump();
        await t.tap(ext);
        await settle(t, seconds: 2);
        await model(t, '${tag}_92_fx_extend', server, d);
      });

      // ── «الأمر الصوتي»: جملةٌ تُفهم إلى عمليّةٍ تُؤكَّد (voice_command_sheet_v2_test) ──
      m('93_voice', (t, server) async {
        final load = VoiceResolver.loadSubscribers;
        final big = VoiceResolver.bigProbe;
        VoiceLangPref.debugReset('ar');
        VoiceResolver.bigProbe = () async => 0;
        Subscriber vs(String idx, String user, String first, String last, {String? notes, bool online = false}) => Subscriber.fromJson({
              'idx': idx, 'username': user, 'firstname': first, 'lastname': last, 'enabled': true, 'profile_name': 'Fiber 35',
              if (notes != null) 'notes': notes, if (online) 'online_status': 1,
            });
        VoiceResolver.loadSubscribers = () async => [
              vs('11', 'ali.hussein', 'علي', 'حسين', online: true),
              vs('12', 'ali77', 'علي', 'كاظم'),
              vs('13', 'zainab', 'زينب', 'علي', notes: '-40000'),
            ];
        try {
          await pumpVisual(t, d,
              home: (c) => Scaffold(
                  backgroundColor: AppColors.bg,
                  body: Center(
                      child: TextButton(
                          onPressed: () => showAppSheet<void>(
                                context: c,
                                isScrollControlled: true,
                                backgroundColor: Colors.transparent,
                                builder: (_) => VoiceCommandSheet(rootContext: c, autoListen: false),
                              ),
                          child: const Text('افتح')))),
              wrap: wrap);
          await settle(t, seconds: 1);
          await t.tap(find.text('افتح'));
          await settle(t, seconds: 1);
          await t.enterText(find.byKey(const ValueKey('voice-text')), 'فعّل علي حسين جزئي ١٠ الاف');
          await t.testTextInput.receiveAction(TextInputAction.go);
          await settle(t, seconds: 2);
          await model(t, '${tag}_93_voice', server, d);
        } finally {
          VoiceLangPref.debugReset();
          VoiceResolver.loadSubscribers = load;
          VoiceResolver.bigProbe = big;
        }
      });

      // ── «جهّز حسابك» (الرئيسيّة وورقته) و«شرح الأقسام» ──
      void setup(String key, Future<void> Function(WidgetTester t, VisualServer server) body) {
        m(key, (t, server) async {
          SetupGuideState.reset();
          SectionHelpState.reset();
          designV4Setup = true;
          SectionHelpState.enabled.value = true;
          try {
            await body(t, server);
          } finally {
            designV4Setup = false;
            SetupGuideState.reset();
            SectionHelpState.reset();
          }
        });
      }

      setup('94_setup_home', (t, server) async {
        await pumpVisual(t, d, home: (_) => const MainShell(), wrap: wrap);
        await settle(t, seconds: 4);
        await model(t, '${tag}_94_setup_home', server, d);
      });
      setup('95_setup_sheet', (t, server) async {
        await pumpVisual(t, d, home: (_) => const MainShell(), wrap: wrap);
        await settle(t, seconds: 4);
        final all = find.byKey(const ValueKey('setup-all'));
        await t.ensureVisible(all);
        await t.pump();
        await t.tap(all);
        await settle(t, seconds: 2);
        await model(t, '${tag}_95_setup_sheet', server, d);
      });
      setup('96_section_help', (t, server) => sheet(t, server, '96_section_help', (c) => showSectionHelpSheet(c, HelpSection.subscribers)));

      // ── «حالات الشاشات» (الحركة واللمسات): الفراغ · التحميل بهيكل · مؤشّر التحميل · تعذّر الاتّصال — بالمكوّنات الحقيقيّة ──
      m('97_states', (t, server) async {
        Widget title(String text) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
              child: Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textMid)),
            );
        await page(
            t,
            server,
            '97_states',
            // Builder: الألوان تُقرأ وقت الرسم (بعد ضبط الوضع الداكن) لا وقت إنشاء النموذج
            Builder(builder: (_) => Scaffold(
              backgroundColor: AppColors.bg,
              appBar: AppBar(title: const Text('حالات الشاشات'), backgroundColor: AppColors.appBar, foregroundColor: AppColors.textHi, elevation: 0),
              body: ListView(children: [
                title('لا يوجد بيانات'),
                const ListEmptyNote(icon: LucideIcons.receiptText300, title: 'لا وصولات بهذه المدّة', hint: 'وسّع المدّة أو ابحث برقم الوصل'),
                const NationalStateBox.empty(text: 'لا تذاكر مفتوحة الآن', icon: LucideIcons.ticket300),
                // التحميل الأوّل بهيكل القائمة (LookLoading — كلّ قوائم التطبيق وتقاريره): «أساسي» الدوّارة كما كانت
                title('جارٍ التحميل — هيكل القائمة'),
                const LookLoading(rows: 3, child: Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))),
                title('انتظار البوّابة'),
                const NationalStateBox.pending(),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: LinearProgressIndicator()),
                title('تعذّر الاتّصال'),
                NationalStateBox.error(text: 'تعذّر الاتّصال بالخادم — تحقّق من الإنترنت', onRetry: () {}),
              ]),
            )));
      });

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

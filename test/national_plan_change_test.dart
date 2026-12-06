import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/national_plan_change.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/edit_subscriber_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_limits.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/widgets/package_picker_field.dart';

import 'sim_el/sim_harness.dart';

/// المشروع الوطنيّ — «تغيير الباقة» من «تعديل» (٦ ديسمبر، قرار المالك «٢»؛ الخادم 294d6ff2 wataniPlanSchedule).
///
/// البوّابة لا تعدّل بيانات المشترك من هنا، فـ«تعديل» الوطنيّ = تغيير الباقة وحدها بمفتاح التفعيل:
///   • «حالاً» ⇒ تُغلق النافذة ويُفتح «تفعيل» على الباقة المختارة.
///   • «عند انتهاء الاشتراك» ⇒ معاينة الخادم ثمّ «جدولة التغيير» (لا مال الآن؛ البيع/الدين يوم يبدأ).
/// كان الحقل يُقفل بـ«صلاحيّتك في الساس لا تسمح بتغيير باقة المشترك» (can_change_profile:false) فظنّ الوكيل أنّ الباقة لا تتغيّر.
const _idx = '7101';
const _pcPath = '/api/v2/subscribers/$_idx/profile-change';
const _psPath = '/api/v2/subscribers/$_idx/plan-schedule';
const _cancelPath = '/api/v2/subscribers/$_idx/cancel-profile-change';
const _adPath = '/api/v2/subscribers/$_idx/activation-data';
const _noteActive = '«حالاً»: تبدأ الباقة الجديدة الآن لشهرٍ كامل وتضيع أيّامه الباقية (14 يوماً) بلا استرداد — والدفع كأيّ تفعيل';
const _noteExpired = '«حالاً»: المشترك منتهٍ — تبدأ الباقة الجديدة الآن لشهرٍ كامل كأيّ تفعيل';

const _pkgs = [
  {'id': 101, 'name': 'FIBER 35', 'price': 35000, 'cost': 33000},
  {'id': 102, 'name': 'FIBER 50', 'price': 45000, 'cost': 42000},
  {'id': 103, 'name': 'FIBER 75', 'price': 65000, 'cost': 60000},
];

Subscriber _sub() => Subscriber.fromJson({
      'idx': _idx,
      'username': 'sub_wt_1',
      'firstname': 'مشترك',
      'lastname': 'تجريبي',
      'phone': '07700000000',
      'profile_id': 101,
      'profile_name': 'FIBER 35',
      'expiration': '2026-12-20 10:00:00',
      'enabled': 1,
    });

Map<String, dynamic> _pcBody({
  bool on = true,
  bool active = true,
  Map<String, dynamic>? pending,
  bool paid = true,
  bool unreadable = false,
}) =>
    {
      'success': true,
      'data': {
        'idx': _idx,
        'profile_id': 101,
        'profile_name': 'FIBER 35',
        'active': active,
        'expiration': active ? '2026-12-20 10:00:00' : '2026-11-20 10:00:00',
        'pending': pending == null
            ? null
            : {'profile_id': pending['profile_id'], 'profile_name': pending['profile_name'], 'due_date': pending['starts_at']},
        'can_change_profile': false,
        'can_change_active': false,
        'immediate_keeps_date': true,
        'schedule_supported': false,
        if (paid)
          'paid_change': {
            'schedule_on': on,
            'active': active,
            'instant': 'activate',
            'instant_note': active ? _noteActive : _noteExpired,
            'schedule_note': on ? '«عند الانتهاء»: تبدأ بعد انتهاء الحاليّة' : null,
            'pending': pending,
            if (unreadable) 'pending_unreadable': true,
          },
      },
    };

Map<String, dynamic> _quote(Object? pid, {bool low = false}) {
  final p = _pkgs.firstWhere((x) => '${x['id']}' == '$pid');
  return {
    'success': true,
    'data': {
      'idx': _idx,
      'package': {'id': p['id'], 'name': p['name']},
      'current_package': 'FIBER 35',
      'starts_at': '2026-12-20 10:00',
      'new_expiration': '2027-01-20 10:00',
      'remaining_days': 14,
      'price': p['price'],
      'base_price': p['price'],
      'discount_amount': 0,
      'price_source': 'sell_price',
      'cost': p['cost'],
      'balance_low': low,
      'current_balance': 0,
      'payment_types': ['non-cash', 'cash', 'partial-cash'],
      'default_payment_type': 'non-cash',
      'note': 'لا يُخصم شيءٌ الآن ولا يُسجَّل دين — تُخصم كلفة الباقة من محفظتك يوم تبدأ (2026-12-20 10:00)',
    },
  };
}

/// نصٌّ ظاهر يحوي [x] بعد نزع محارف العزل الاتّجاهيّ (U+2066–2069 من iso()) — أسماء الباقات والتواريخ معزولةٌ في السطر العربيّ.
Finder _shows(String x) => find.byWidgetPredicate((w) {
      if (w is! Text) return false;
      final t = (w.data ?? w.textSpan?.toPlainText() ?? '').replaceAll(RegExp('[\u2066-\u2069\u200e\u200f]'), '');
      return t.contains(x);
    });

void main() {
  // ═══════════════════════════ النماذج ═══════════════════════════
  group('النماذج', () {
    test('paid_change: المفتاح والفعّال والمجدول، و«متى؟» للفعّال والمفتاح مفتوح وحدهما', () {
      final on = NationalPlanState.fromProfileChange(_pcBody()['data'] as Map<String, dynamic>);
      expect(on.profileId, 101);
      expect(on.paid, isNotNull);
      expect(on.paid!.scheduleOn, isTrue);
      expect(on.paid!.offersSchedule, isTrue);
      expect(on.paid!.instantNote, _noteActive);
      expect(on.paid!.pending, isNull);
      final off = NationalPlanState.fromProfileChange(_pcBody(on: false)['data'] as Map<String, dynamic>);
      expect(off.paid!.offersSchedule, isFalse, reason: 'المفتاح مطفأ ⇒ «حالاً» وحدها');
      final expired = NationalPlanState.fromProfileChange(_pcBody(active: false)['data'] as Map<String, dynamic>);
      expect(expired.paid!.offersSchedule, isFalse, reason: 'المنتهي «حالاً» وحدها — لا أيّام تضيع');
      final none = NationalPlanState.fromProfileChange(_pcBody(paid: false)['data'] as Map<String, dynamic>);
      expect(none.paid, isNull, reason: 'الخادم بلا paid_change ⇒ لا تغيير من هنا');
    });

    test('المجدول: من عندنا بنوع دفعه وسعره، أو من البوّابة، وأشكال «لا شيء»', () {
      final ours = NationalPendingPlan.tryParse({
        'profile_id': '102', 'profile_name': 'FIBER 50', 'starts_at': '2026-12-20 10:00', 'ours': true,
        'payment_type': 'partial-cash', 'price': '45,000',
      });
      expect(ours?.profileId, 102);
      expect(ours?.payType, NationalPayType.partial);
      expect(ours?.price, 45000);
      expect(nationalPendingNote(ours!), contains('يوم يبدأ يُسجَّل بيعٌ بدفعٍ جزئيّ'));
      expect(nationalPendingNote(ours), contains('IQD 45,000'));
      final portal = NationalPendingPlan.tryParse({'profile_name': 'FIBER 75', 'due_date': '2026-12-20', 'ours': false});
      expect(portal?.startsAt, '2026-12-20');
      expect(nationalPendingNote(portal!), contains('جُدول من البوّابة مباشرةً — لا يُسجَّل عندنا بيعٌ ولا دينٌ'));
      final unconfirmed = NationalPendingPlan.tryParse({'profile_id': 103, 'ours': true, 'unconfirmed': true});
      expect(nationalPendingNote(unconfirmed!), startsWith('لم تؤكّده البوّابة بعد'));
      expect(nationalPendingNote(unconfirmed), contains('يُسجَّل دين'), reason: 'بلا نوع دفعٍ معروف ⇒ الافتراض (دين)');
      for (final raw in <Object?>[null, false, const [], {'profile_id': 0}, {'starts_at': 'x'}]) {
        expect(NationalPendingPlan.tryParse(raw), isNull, reason: '$raw');
      }
    });

    test('المعاينة: السعر شرطٌ، والكلفة قد تُخفى عن الموظّف، والدين افتراضاً', () {
      final q = NationalPlanQuote.tryParse(_quote(102)['data']);
      expect(q?.price, 45000);
      expect(q?.cost, 42000);
      expect(q?.startsAt, '2026-12-20 10:00');
      expect(q?.defaultPayType, NationalPayType.debt);
      final noCost = Map<String, dynamic>.from(_quote(102)['data'] as Map)..remove('cost');
      expect(NationalPlanQuote.tryParse(noCost)?.cost, isNull);
      expect(NationalPlanQuote.tryParse({'price': 0}), isNull);
      expect(NationalPlanQuote.tryParse(null), isNull);
      expect(NationalPayType.values.map((t) => t.wire), ['non-cash', 'cash', 'partial-cash']);
    });
  });

  // ═══════════════════════════ مفتاح «تعديل» ═══════════════════════════
  group('مفتاح «تعديل»', () {
    tearDown(() => ProviderService.debugSet(null));
    test('الوطنيّ: التفعيل (نافذته تغيير الباقة وحدها)، وغيره subscribers.edit كما كان', () {
      ProviderService.debugSet('watani', label: 'المشروع الوطني');
      expect(isNationalSubscriber(_sub()), isTrue);
      expect(editActionKey(_sub()), 'subscribers.activate');
      ProviderService.debugSet(null);
      expect(isNationalSubscriber(_sub()), isFalse);
      expect(editActionKey(_sub()), 'subscribers.edit');
      ProviderService.debugSet('ftth');
      expect(editActionKey(_sub()), 'subscribers.edit', reason: 'الوطنيّ القديم قراءةٌ وحدها — لا تغيير');
      ProviderService.debugSet('nabd');
      expect(editActionKey(_sub()), 'subscribers.edit', reason: 'شركةٌ مُضافة غيره كما كانت');
    });
  });

  // ═══════════════════════════ النافذة ═══════════════════════════
  group('نافذة «تعديل» للوطنيّ', () {
    late SimServer server;

    setUpAll(simSetUpAll);

    setUp(() async {
      server = await simSetUp(secure: {'auth.admin_id': 'watani:900001', 'auth.admin_username': 'owner'});
      PermissionsService.debugSet(
        isEmployee: false,
        permissions: const {'subscribers.view': true, 'subscribers.activate': true},
      );
      ProviderService.debugSet('watani', label: 'المشروع الوطني');
      SubscribersApi.clearAllCaches();
      server.reply('GET', '/api/v2/packages', 200, {'success': true, 'data': _pkgs});
      server.on('GET', _psPath, (req) => SimReply(200, _quote(req.queryParameters['profile_id'])));
    });

    tearDown(() {
      PermissionsService.debugReset();
      ProviderService.debugSet(null);
      SubscribersApi.clearAllCaches();
    });

    Future<void> open(WidgetTester t, {SimVariant v = const SimVariant(390, dark: false)}) async {
      await pumpSim(t, v, home: (_) => simLauncher((c) => showEditSubscriberSheet(c, _sub())));
      await simOpen(t);
      expect(find.text('تعديل المشترك'), findsOneWidget);
    }

    Future<void> pick(WidgetTester t, String name) async {
      final dd = find.byType(DropdownButton<int>).first;
      await t.ensureVisible(dd);
      await t.pumpAndSettle();
      await t.tap(dd);
      await t.pumpAndSettle();
      await t.tap(find.text(name).last);
      await t.pumpAndSettle();
    }

    Future<void> tapKey(WidgetTester t, String key) async {
      final f = find.byKey(ValueKey(key));
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    String allText(WidgetTester t) => [
          for (final w in t.widgetList<Text>(find.byType(Text))) w.data ?? w.textSpan?.toPlainText() ?? '',
        ].join(' | ');

    testWidgets('🚨 الحقل مفتوح بلا «صلاحيّتك في الساس»، والنافذة الباقة وحدها: لا حقول ولا «حفظ» ولا كلمة مرور ولا مدراء', (t) async {
      server.reply('GET', _pcPath, 200, _pcBody());
      await open(t);
      final txt = allText(t);
      expect(txt, isNot(contains('صلاحيّتك في الساس')));
      expect(txt, contains('المشروع الوطني: تتغيّر من هنا الباقة وحدها'));
      expect(find.text('اسم المستخدم'), findsNothing);
      expect(find.text('كلمة المرور'), findsNothing);
      expect(find.text('رقم الهاتف'), findsNothing);
      expect(find.text('حفظ التغييرات'), findsNothing);
      expect(find.text('لا توجد تغييرات'), findsNothing);
      final dd = t.widget<DropdownButton<int>>(find.byType(DropdownButton<int>).first);
      expect(dd.onChanged, isNotNull, reason: 'الحقل مفتوح');
      expect(dd.value, 101);
      expect(server.calls('GET', '/api/v2/subscribers/$_idx/password'), isEmpty);
      expect(server.calls('GET', _adPath), isEmpty, reason: 'الحال من /profile-change وحده');
      expect(server.calls('GET', '/api/v2/managers'), isEmpty);
      expect(find.byKey(const ValueKey('national-plan')), findsNothing, reason: 'لا قسم قبل اختيار باقةٍ أخرى');
      await simDrain(t);
    });

    testWidgets('🚨 «عند انتهاء الاشتراك» افتراضاً ⇒ المعاينة ⇒ «جدولة التغيير» (دين) ⇒ «مجدول» والحقل مقفلٌ بسببه', (t) async {
      server.reply('GET', _pcPath, 200, _pcBody());
      server.on('POST', _psPath, (req) {
        final b = Map<String, dynamic>.from(req.data as Map);
        return SimReply(200, {
          'success': true,
          'outcome': 'scheduled',
          'message': 'جُدول تغيير الباقة إلى FIBER 50',
          'data': {
            'idx': _idx, 'profile_id': 102, 'profile_name': 'FIBER 50', 'starts_at': '2026-12-20 10:00',
            'new_expiration': '2027-01-20 10:00', 'price': 45000, 'payment_type': b['paymentType'],
          },
        });
      });
      await open(t);
      await pick(t, 'FIBER 50');
      final q = server.calls('GET', _psPath);
      expect(q, hasLength(1));
      expect(q.single.queryParameters['profile_id'], '102');
      final txt = allText(t);
      expect(txt, contains('2026-12-20 10:00'));
      expect(txt, contains('2027-01-20 10:00'));
      expect(txt, contains('IQD 45,000'));
      expect(txt, contains('IQD 42,000'));
      expect(txt, contains('لا يُخصم شيءٌ الآن ولا يُسجَّل دين'));
      expect(txt, isNot(contains('يوم تبدأ (2026')), reason: 'نصّ الخادم بتاريخه داخل سطرٍ عربيّ لا يُعرض');
      await tapKey(t, 'national-schedule');
      final posts = server.bodies('POST', _psPath);
      expect(posts, hasLength(1));
      expect(posts.single['profile_id'], 102);
      expect(posts.single['paymentType'], 'non-cash');
      expect(posts.single.containsKey('partialAmount'), isFalse);
      expect(_shows('جُدول تغيير الباقة — لا شيء يُخصم الآن'), findsOneWidget);
      expect(_shows('مجدول: FIBER 50'), findsOneWidget);
      expect(_shows('يوم يبدأ يُسجَّل دين بـIQD 45,000'), findsOneWidget);
      expect(_shows('لهذا المشترك تغيير باقةٍ مجدول — ألغِه أوّلاً'), findsOneWidget);
      final dd = t.widget<DropdownButton<int>>(find.byType(DropdownButton<int>).first);
      expect(dd.onChanged, isNull, reason: 'مقفلٌ بسبب المجدول');
      expect(dd.value, 101, reason: 'الحقل يعود للباقة الآن');
      expect(find.byKey(const ValueKey('national-plan')), findsNothing);
      expect(server.calls('PUT', '/api/v2/subscribers/$_idx'), isEmpty);
      await simDrain(t);
    });

    testWidgets('«جزئي»: مبلغٌ أكبر من السعر يُرفض بلا طلب، و20,000 يُرسل partialAmount', (t) async {
      server.reply('GET', _pcPath, 200, _pcBody());
      server.reply('POST', _psPath, 200, {
        'success': true,
        'outcome': 'scheduled',
        'data': {'idx': _idx, 'profile_id': 102, 'profile_name': 'FIBER 50', 'starts_at': '2026-12-20 10:00', 'price': 45000, 'payment_type': 'partial-cash'},
      });
      await open(t);
      await pick(t, 'FIBER 50');
      await tapKey(t, 'national-pay-partial-cash');
      final field = find.descendant(of: find.byKey(const ValueKey('national-partial')), matching: find.byType(TextField));
      await t.enterText(field, '50000');
      await t.pumpAndSettle();
      expect(_shows('اكتب مبلغاً بين 1 و45,000'), findsOneWidget);
      final btn = t.widget<FilledButton>(find.ancestor(of: find.text('جدولة التغيير'), matching: find.byWidgetPredicate((w) => w is FilledButton)));
      expect(btn.onPressed, isNull, reason: 'الزرّ معطّل');
      await t.enterText(field, '20000');
      await t.pumpAndSettle();
      expect(_shows('اكتب مبلغاً بين'), findsNothing);
      await tapKey(t, 'national-schedule');
      final posts = server.bodies('POST', _psPath);
      expect(posts, hasLength(1));
      expect(posts.single['paymentType'], 'partial-cash');
      expect(posts.single['partialAmount'], 20000);
      expect(_shows('يوم يبدأ يُسجَّل بيعٌ بدفعٍ جزئيّ'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('🚨 «حالاً» ⇒ التنبيه القاطع ثمّ «تفعيل بهذه الباقة»: تُغلق النافذة ويُفتح «تفعيل» على FIBER 50 بلا جدولة', (t) async {
      server.reply('GET', _pcPath, 200, _pcBody(on: false));
      server.reply('GET', _adPath, 200, {
        'success': true,
        'data': {
          'idx': _idx, 'username': 'sub_wt_1', 'profile_name': 'FIBER 35', 'profile_id': 101, 'user_price': 35000,
          'price_after_discount': 35000, 'base_price': 35000, 'current_balance': 0, 'manager_balance': 120000,
          'provider': 'watani', 'provider_label': 'المشروع الوطني', 'expiration': '2026-12-20 10:00:00',
          'packages': [for (final p in _pkgs) {'id': p['id'], 'name': p['name'], 'price': p['price'], 'cost': p['cost'], 'days': 30}],
          'package_change_allowed': true, 'package_change_timing': ['now'],
          'package_change_note': 'باقةٌ أخرى «حالاً» لمشتركٍ فعّال: تبدأ الآن لشهرٍ كامل وتضيع أيّامه الباقية (14 يوماً) بلا استرداد',
          'subscription_active': true,
        },
      });
      await open(t);
      await pick(t, 'FIBER 50');
      expect(find.byKey(const ValueKey('pkg-timing-schedule')), findsNothing, reason: 'المفتاح مطفأ ⇒ «حالاً» وحدها');
      expect(find.text(_noteActive), findsOneWidget);
      expect(server.calls('GET', _psPath), isEmpty, reason: 'لا معاينة لـ«حالاً»');
      await tapKey(t, 'national-activate-with');
      await t.pumpAndSettle();
      expect(find.text('تعديل المشترك'), findsNothing, reason: '«تعديل» أُغلق');
      expect(server.calls('GET', _adPath), hasLength(1), reason: '«تفعيل» فُتح');
      final picker = t.widget<PackagePickerField>(find.byType(PackagePickerField));
      expect(picker.selectedId, '102', reason: 'الباقة المختارة في «تعديل» مختارةٌ في «تفعيل»');
      expect(_shows('وتضيع أيّامه الباقية (14 يوماً) بلا استرداد'), findsWidgets);
      expect(server.calls('POST', _psPath), isEmpty);
      expect(server.calls('POST', '/api/v2/subscribers/$_idx/activate'), isEmpty, reason: 'لا شيء يُرسل قبل «تأكيد التفعيل»');
      await simDrain(t);
    });

    testWidgets('المفتاح مفتوح و«حالاً» مختارة: لا معاينة ولا جدولة — والمنتهي «حالاً» وحدها بنصّه', (t) async {
      server.reply('GET', _pcPath, 200, _pcBody());
      await open(t);
      await pick(t, 'FIBER 75');
      expect(server.calls('GET', _psPath), hasLength(1));
      await tapKey(t, 'pkg-timing-immediate');
      expect(find.text(_noteActive), findsOneWidget);
      expect(find.byKey(const ValueKey('national-activate-with')), findsOneWidget);
      expect(find.byKey(const ValueKey('national-schedule')), findsNothing);
      await simDrain(t);
    });

    testWidgets('المنتهي: «حالاً» وحدها بنصّ المنتهي ولو المفتاح مفتوح', (t) async {
      server.reply('GET', _pcPath, 200, _pcBody(active: false));
      await open(t);
      await pick(t, 'FIBER 50');
      expect(find.byKey(const ValueKey('pkg-timing-schedule')), findsNothing);
      expect(find.text(_noteExpired), findsOneWidget);
      expect(server.calls('GET', _psPath), isEmpty);
      await simDrain(t);
    });

    testWidgets('مجدولٌ من عندنا ⇒ سطره بماله، و«إلغاء الجدولة» بتأكيد ⇒ طلبٌ واحد والحقل يُفتح', (t) async {
      server.reply('GET', _pcPath, 200, _pcBody(pending: {
        'profile_id': 103, 'profile_name': 'FIBER 75', 'starts_at': '2026-12-20 10:00', 'ours': true, 'payment_type': 'cash', 'price': 65000,
      }));
      server.reply('POST', _cancelPath, 200, {'success': true, 'message': 'أُلغي', 'data': {'idx': _idx, 'cancelled': true, 'profile_change': null}});
      await open(t);
      expect(_shows('مجدول: FIBER 75'), findsOneWidget);
      expect(_shows('يوم يبدأ يُسجَّل بيعٌ نقديّ بـIQD 65,000'), findsOneWidget);
      expect(t.widget<DropdownButton<int>>(find.byType(DropdownButton<int>).first).onChanged, isNull);
      final cancel = find.text('إلغاء الجدولة');
      await t.ensureVisible(cancel);
      await t.pumpAndSettle();
      await t.tap(cancel);
      await t.pumpAndSettle();
      // تأكيد الإلغاء (نافذة التأكيد بزرّها «إلغاء الجدولة»)
      await t.tap(find.text('إلغاء الجدولة').last);
      await t.pumpAndSettle();
      expect(server.calls('POST', _cancelPath), hasLength(1));
      expect(_shows('مجدول: FIBER 75'), findsNothing);
      expect(t.widget<DropdownButton<int>>(find.byType(DropdownButton<int>).first).onChanged, isNotNull);
      await simDrain(t);
    });

    testWidgets('مجدولٌ من البوّابة مباشرةً ⇒ «لا يُسجَّل عندنا بيعٌ ولا دين»', (t) async {
      server.reply('GET', _pcPath, 200, _pcBody(pending: {'profile_id': 102, 'profile_name': 'FIBER 50', 'starts_at': '2026-12-20 10:00', 'ours': false}));
      await open(t);
      expect(_shows('جُدول من البوّابة مباشرةً — لا يُسجَّل عندنا بيعٌ ولا دين'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('🚨 نتيجةٌ لم تتأكّد ⇒ لا «فشل» ولا إعادة: الحال يُقرأ من جديد وطلبٌ واحد', (t) async {
      server.reply('GET', _pcPath, 200, _pcBody());
      server.reply('POST', _psPath, 409, {
        'success': false,
        'code': 'OUTCOME_UNKNOWN',
        'message': 'لم يتأكّد إن جُدول التغيير — افتح «تعديل» المشترك بعد دقيقة قبل أيّ إعادة (لا دين الآن)',
      });
      await open(t);
      expect(server.calls('GET', _pcPath), hasLength(1));
      await pick(t, 'FIBER 50');
      await tapKey(t, 'national-schedule');
      expect(server.calls('POST', _psPath), hasLength(1));
      expect(_shows('لم يتأكّد إن جُدول التغيير'), findsOneWidget);
      expect(server.calls('GET', _pcPath), hasLength(2), reason: 'الحال قُرئ من جديد');
      expect(find.byKey(const ValueKey('national-plan')), findsNothing, reason: 'الاختيار عاد للباقة الآن');
      await simDrain(t);
    });

    testWidgets('الخادم رفض المعاينة ⇒ رسالته و«أعد المحاولة» بلا زرّ جدولة', (t) async {
      server.reply('GET', _pcPath, 200, _pcBody());
      const msg = 'لهذا المشترك تغيير باقةٍ مجدول عند الانتهاء — ألغِه أوّلاً من «تعديل»';
      server.reply('GET', _psPath, 409, {'success': false, 'code': 'PROVIDER_REJECTED', 'message': msg});
      await open(t);
      await pick(t, 'FIBER 50');
      expect(find.text(msg), findsOneWidget);
      expect(find.byKey(const ValueKey('pkg-state-retry')), findsOneWidget);
      expect(find.byKey(const ValueKey('national-schedule')), findsNothing);
      await simDrain(t);
    });

    testWidgets('الخادم بلا paid_change ⇒ قفلٌ بسببٍ صحيح (لا «صلاحيّتك في الساس»)', (t) async {
      server.reply('GET', _pcPath, 200, _pcBody(paid: false));
      await open(t);
      expect(_shows('تغيير الباقة من هنا غير متاحٍ الآن — «تفعيل» يغيّرها «حالاً»'), findsOneWidget);
      expect(allText(t), isNot(contains('صلاحيّتك في الساس')));
      expect(t.widget<DropdownButton<int>>(find.byType(DropdownButton<int>).first).onChanged, isNull);
      await simDrain(t);
    });

    testWidgets('تعذّر الحال ⇒ «أعد المحاولة» يقرؤه من جديد ويفتح الحقل', (t) async {
      var n = 0;
      server.on('GET', _pcPath, (_) => ++n == 1 ? const SimReply(409, {'success': false}) : SimReply(200, _pcBody()));
      await open(t);
      expect(_shows('تعذّر قراءة حال اشتراك المشترك'), findsOneWidget);
      expect(t.widget<DropdownButton<int>>(find.byType(DropdownButton<int>).first).onChanged, isNull);
      await tapKey(t, 'pkg-state-retry');
      expect(n, 2);
      expect(t.widget<DropdownButton<int>>(find.byType(DropdownButton<int>).first).onChanged, isNotNull);
      await simDrain(t);
    });

    testWidgets('تعذّرت قراءة المجدول من البوّابة ⇒ سطرٌ يقولها والحقل مفتوح', (t) async {
      server.reply('GET', _pcPath, 200, _pcBody(unreadable: true));
      await open(t);
      expect(_shows('تعذّرت قراءة التغيير المجدول من البوّابة الآن'), findsOneWidget);
      expect(t.widget<DropdownButton<int>>(find.byType(DropdownButton<int>).first).onChanged, isNotNull);
      await simDrain(t);
    });

    // ── الرسم: لا نصّ يخرج ولا رقم يُقصّ (٣٢٠–٤١٤ × فاتح/داكن × خطٌّ مكبَّر ١٫٢) — أيّ تجاوزٍ يُسقط الاختبار ──
    for (final v in const [
      SimVariant(320, dark: false),
      SimVariant(320, dark: true),
      SimVariant(414, dark: false),
    ]) {
      for (final scale in const [1.0, 1.2]) {
        testWidgets('الرسم @${v.tag} ×$scale: المعاينة والدفع الجزئيّ والمجدول بلا تجاوز', (t) async {
          t.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          server.reply('GET', _pcPath, 200, _pcBody());
          server.on('GET', _psPath, (req) => SimReply(200, _quote(req.queryParameters['profile_id'], low: true)));
          server.reply('POST', _psPath, 200, {
            'success': true,
            'outcome': 'scheduled',
            'data': {'idx': _idx, 'profile_id': 102, 'profile_name': 'FIBER 50', 'starts_at': '2026-12-20 10:00', 'price': 45000, 'payment_type': 'partial-cash'},
          });
          await open(t, v: v);
          await pick(t, 'FIBER 50');
          expect(_shows('رصيد محفظتك الآن أقلّ من الكلفة'), findsOneWidget);
          await tapKey(t, 'national-pay-partial-cash');
          final field = find.descendant(of: find.byKey(const ValueKey('national-partial')), matching: find.byType(TextField));
          await t.enterText(field, '20000');
          await t.pumpAndSettle();
          await tapKey(t, 'pkg-timing-immediate');
          await tapKey(t, 'pkg-timing-schedule');
          await tapKey(t, 'national-pay-partial-cash');
          await t.enterText(field, '20000');
          await t.pumpAndSettle();
          await tapKey(t, 'national-schedule');
          expect(_shows('مجدول: FIBER 50'), findsOneWidget);
          expect(t.takeException(), isNull);
          await simDrain(t);
        });
      }
    }
  });
}

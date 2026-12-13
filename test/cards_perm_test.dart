import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/cards_api.dart';
import 'package:rad_mysvcs/api/employees_api.dart';
import 'package:rad_mysvcs/screens/app_modules.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «عرض الكارتات» صلاحيّةٌ مستقلّة (١٣ ديسمبر ٢٠٢٦ — المالك: «افصلها وخليها صلاحيّة مستقلّة»). كان قسم «الكارتات» يُفتح للموظّف
/// بالتفعيل أو التمديد، فإطفاء التمديد (والتفعيل مطفأ) يُقفله وتشغيله يُرجعه. الآن مفتاحه `cards.view` ([Perms.canViewCards])، والخادم
/// يرسل للموظّف الذي أُطفئت كارتاته وبيده التفعيل/التمديد `cards: {enabled:false, reason:'permission'}` ([CardsBadge.byPermission])
/// فيُخفيه التطبيق الأقدم ويُظهره هذا مقفلاً بمكانه.
void main() {
  setUpAll(simSetUpAll);
  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    CardsState.reset();
  });

  group('Perms.canViewCards', () {
    test('الموظّف بمفتاحه وحده — مستقلّةٌ عن التفعيل والتمديد', () {
      PermissionsService.debugSet(isEmployee: true, permissions: const {
        'cards.view': true, 'subscribers.activate': false, 'subscribers.extend': false,
      });
      expect(Perms.canViewCards, isTrue);
      PermissionsService.debugSet(isEmployee: true, permissions: const {
        'cards.view': false, 'subscribers.activate': true, 'subscribers.extend': true,
      });
      expect(Perms.canViewCards, isFalse);
    });

    test('خادمٌ أقدم لا يرسل المفتاح ⇒ معناه القديم (التفعيل أو التمديد)', () {
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.extend': true});
      expect(Perms.canViewCards, isTrue);
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true});
      expect(Perms.canViewCards, isFalse);
    });

    test('صاحب الحساب كما كان: التفعيل أو التمديد (مديرٌ مقيَّد بقدرات الساس)', () {
      PermissionsService.debugSet(isEmployee: false);
      expect(Perms.canViewCards, isTrue);
      PermissionsService.debugSet(isEmployee: false, managerRestricted: true, managerCaps: const {
        'subscribers.activate': false, 'subscribers.extend': false,
      });
      expect(Perms.canViewCards, isFalse);
      PermissionsService.debugSet(isEmployee: false, managerRestricted: true, managerCaps: const {
        'subscribers.activate': false, 'subscribers.extend': true,
      });
      expect(Perms.canViewCards, isTrue);
    });

    test('قبل التحميل ⇒ مفتوح (كـhas)', () {
      PermissionsService.debugReset();
      expect(Perms.canViewCards, isTrue);
    });
  });

  group('CardsBadge.byPermission', () {
    test('reason:permission ⇒ مقفلٌ بالصلاحيّة، ويعود من كاش اللوحة كما هو', () {
      final b = CardsBadge.fromJson(const {'enabled': false, 'remaining': null, 'reason': 'permission'})!;
      expect(b.enabled, isFalse);
      expect(b.byPermission, isTrue);
      expect(b.remaining, isNull);
      expect(CardsBadge.fromJson(b.toJson()), b);
      expect(b.toJson()['reason'], 'permission');
    });

    test('بلا reason (أخفاها صاحب الحساب، أو خادمٌ أقدم) ⇒ كما كان', () {
      final h = CardsBadge.fromJson(const {'enabled': false, 'remaining': null})!;
      expect(h.byPermission, isFalse);
      expect(h.toJson().containsKey('reason'), isFalse);
      expect(h == const CardsBadge(enabled: false), isTrue);
      expect(h == const CardsBadge(enabled: false, byPermission: true), isFalse);
      expect(CardsBadge.fromJson(const {'enabled': true, 'remaining': 6, 'reason': 'other'})!.byPermission, isFalse);
    });
  });

  group('موظّفو ايرث لنك', () {
    test('المفتاح في قائمتهم وفي «موظّف عام» و«تفعيل وتحصيل»، لا في فايبر اكس ولا المُضافة (لا كارتات عندهما)', () {
      expect(ElEmployeePerms.earthlinkKeys, contains('cards.view'));
      expect(ElEmployeePerms.fiberxKeys, isNot(contains('cards.view')));
      expect(ElEmployeePerms.kitKeys, isNot(contains('cards.view')));
      final presets = {for (final p in ElEmployeePerms.presets) p.id: p.keys};
      expect(presets['collect'], contains('cards.view'));
      expect(presets.values.where((k) => k.contains('cards.view')).length, greaterThanOrEqualTo(2));
    });
  });

  testWidgets('«قوائم أخرى»: الكارتات مقفلةٌ بمكانها لموظّفٍ بلا المفتاح، مفتوحةٌ به، ومخفيّةٌ حين أخفاها صاحب الحساب', (t) async {
    await simSetUp(secure: {'auth.admin_id': 'earthlink:1025', 'auth.admin_username': 'boss'});
    await pumpSim(t, const SimVariant(390, dark: false), home: (_) => const Scaffold(body: SizedBox()));
    ProviderService.debugSet('earthlink');
    AppModule? cards() {
      for (final m in buildAppModules()) {
        if (m.id == 'cards') return m;
      }
      return null;
    }

    // أُطفئت الكارتات وبيده التفعيل والتمديد: الخادم يرسل reason:permission ⇒ مقفلةٌ بمكانها
    PermissionsService.debugSet(isEmployee: true, permissions: const {
      'subscribers.view': true, 'subscribers.activate': true, 'subscribers.extend': true, 'cards.view': false,
    });
    CardsState.set(const CardsBadge(enabled: false, byPermission: true));
    expect(cards()?.locked, isTrue);

    // بلا الثلاث: الخادم لا يلفّ (الأقدم يُقفله أصلاً) ⇒ مقفلةٌ أيضاً
    PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true, 'cards.view': false});
    CardsState.set(const CardsBadge(enabled: true, remaining: 6));
    expect(cards()?.locked, isTrue);

    // «عرض الكارتات» وحدها (بلا تفعيلٍ ولا تمديد) ⇒ مفتوحة
    PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true, 'cards.view': true});
    expect(cards()?.locked, isFalse);

    // أخفاها صاحب الحساب (enabled:false بلا reason) ⇒ غائبة
    CardsState.set(const CardsBadge(enabled: false));
    expect(cards(), isNull);

    // صاحب الحساب كما كان
    PermissionsService.debugSet(isEmployee: false);
    CardsState.set(const CardsBadge(enabled: true, remaining: 6));
    expect(cards()?.locked, isFalse);
    await simDrain(t);
  });
}

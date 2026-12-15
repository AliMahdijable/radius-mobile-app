import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/debt_cutoff_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/screens/reports/debt_cutoff_screen.dart';
import 'package:rad_mysvcs/screens/reports/reports_hub_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/widgets/delivery_channels.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'debt_cutoff/dc_server.dart';
import 'employee_ledger/ledger_fixture.dart' show LedgerDiskLoader;

/// «إيقاف المدينين» بالتطبيق (٢٩ نوفمبر — المالك: «تمام الامور طيبه كمل التطبيق»).
/// `debt_cutoff/server_contract_debt_cutoff.json` **ولّده كود الخادم نفسه** (server/debtCutoffRoutes.js والخدمة والقارئ الحقيقيّة على
/// MySQL مؤقّت — `~/kits/debt_cutoff/src/e2e/svc_e2e.js` بـDUMP): يوم 10 بعد التشغيل، صفحةٌ من المستحقّين، بعد إيقاف u1، وبعد
/// «أطفئ الميزة». هنا: النموذج يقرأ كلّ مفتاح (مفتاحٌ جديد بلا قرارٍ يُفشل الاختبار) وأرقامه كما ردّها، ثمّ الشاشة على خادمٍ وهميّ
/// يقدّم الردود نفسها: البطل والعدّادات والمرشّحات بأرقام الخادم، العربيّ ثمّ اليوزر، الأزرار ونداؤها وتأكيدها، «إيقاف الكلّ» على
/// المستحقّين كلّهم، الموقوف و«شغّله الآن» بمهلته الجديدة، الإعدادات بأيّامٍ معيّنة ومعاينتها، المطفأة، تعذّر القائمة، الموظّف بلا
/// صلاحيّة، كرت «التقارير» — وبأضيق هاتف وخطٍّ ×1.2 بلا فيض.
void main() {
  final c = jsonDecode(File('test/debt_cutoff/server_contract_debt_cutoff.json').readAsStringSync()) as Map<String, dynamic>;
  Map<String, dynamic> data(String k) => (c[k] as Map)['data'] as Map<String, dynamic>;

  group('النموذج يقرأ ردّ الخادم الحقيقيّ', () {
    test('المفاتيح كلّها بقرارٍ هنا', () {
      const listKeys = {'settings', 'counts', 'items', 'total', 'offset', 'has_more'};
      const countKeys = {'indebt', 'watch', 'warn', 'due', 'disabled', 'exempt', 'mismatch', 'due_sum'};
      const itemKeys = {
        'sub', 'username', 'name', 'idx', 'status', 'due_total', 'balance', 'due', 'next_at', 'exempt', 'postponed_until', 'disabled_at',
        'disabled_by', 'last_error', 'rule',
      };
      const debtKeys = {'id', 'cat', 'at', 'amount', 'left', 'deadline'};
      const settingKeys = {'enabled', 'mode', 'kinds', 'reenable', 'warn', 'channels', 'scope', 'applies_from'};
      for (final k in ['list_day10', 'list_due_page', 'list_after_disable', 'list_off']) {
        final d = data(k);
        expect(d.keys.toSet(), listKeys, reason: '$k: مفتاحٌ جديد من الخادم بلا قرار');
        expect((d['counts'] as Map).keys.toSet(), countKeys, reason: k);
        expect((d['settings'] as Map).keys.toSet(), settingKeys, reason: k);
        for (final it in d['items'] as List) {
          expect((it as Map).keys.toSet().difference(itemKeys), isEmpty, reason: '$k: مفتاح سطرٍ جديد بلا قرار');
          for (final x in it['due'] as List) {
            expect((x as Map).keys.toSet(), debtKeys, reason: k);
          }
        }
      }
      expect(data('me').keys.toSet(), {'feature_enabled', 'can_manage', 'can_toggle'});
      expect(data('settings_on').keys.toSet(), settingKeys);
      expect(data('preview_all').keys.toSet(), {'settings', 'counts'});
    });

    test('يوم 10: العدّادات ومجموع المستحقّ والحالات بترتيب الخادم والأسماء وسطر الدين وسطر الإعدادات', () {
      final l = DcList.fromJson(data('list_day10'))!;
      final n = l.counts;
      expect([n.due, n.warn, n.watch, n.mismatch, n.disabled, n.exempt, n.indebt, n.listed], [4, 1, 1, 1, 0, 1, 10, 7]);
      expect(n.dueSum, 110000);
      expect(l.items.map((i) => '${i.sub}:${i.status.name}').toList(),
          ['bad:due', 'u1:due', 'u4:due', 'u7:due', 'u2:warn', 'u9:mismatch', 'u3:watch']);
      final u7 = l.items.firstWhere((i) => i.sub == 'u7');
      expect(dcWho(u7), (title: 'مصطفى جاسم', user: 'u7'));
      expect(dcWho(l.items.firstWhere((i) => i.sub == 'u3')), (title: 'u3', user: null), reason: 'بلا اسمٍ ⇒ اليوزر عنوانه وحده');
      expect([u7.dueTotal, u7.due.single.amount, u7.due.single.left], [20000, 35000, 20000]);
      expect(dcDebtLine(u7.due.single), 'دين تفعيل IQD 20,000 · من 2026/10/30 · انتهت مهلته 2026/11/06');
      expect(dcSettingsLine(l.settings), 'تفعيل: أسبوع · بيع مواد: 3 أيّام · يسألك أوّلاً');
      expect(dcDay(l.settings.appliesFromMs), '2026/10/29');
      final me = DcMe.fromJson(data('me'))!;
      expect([me.featureEnabled, me.canManage, me.canToggle], [true, true, true]);
      final pv = DcCounts.fromJson(data('preview_all')['counts']);
      expect([pv.due, pv.dueSum], [6, 175000]);
      expect(DcSettings.fromJson(data('preview_all')['settings']).kinds[DcCat.old], 10);
    });

    test('صفحةٌ من المستحقّين تحمل عدّ الكلّ ومجموعه؛ بعد الإيقاف؛ وبعد «أطفئ الميزة»', () {
      final pg = DcList.fromJson(data('list_due_page'))!;
      expect([pg.items.length, pg.total, pg.hasMore, pg.counts.due, pg.counts.dueSum], [2, 4, true, 4, 110000]);
      final ad = DcList.fromJson(data('list_after_disable'))!;
      final u1 = ad.items.firstWhere((i) => i.sub == 'u1');
      expect([u1.status, u1.disabledBy, dcDay(u1.disabledAtMs)], [DcStatus.disabled, 'owner', '2026/11/08']);
      expect(ad.items.firstWhere((i) => i.sub == 'bad').lastError, 'الشركة رفضت');
      final off = DcList.fromJson(data('list_off'))!;
      expect(off.settings.enabled, isFalse);
      expect(off.items.map((i) => i.status).toSet(), {DcStatus.disabled});
      expect([off.counts.disabled, off.counts.due, off.counts.dueSum], [2, 0, 0]);
    });

    test('المهل: الكلمات، والأيّام المعيّنة بالعربيّة والحدود، والجسم المرسل', () {
      expect([for (final d in [null, 1, 2, 3, 7, 10, 14, 20, 30, 45]) dcDaysLabel(d)],
          ['لا', 'يوم', 'يومين', '3 أيّام', 'أسبوع', '10 أيّام', 'أسبوعين', '20 يوماً', 'شهر', '45 يوماً']);
      expect([dcParseDays('10'), dcParseDays('١٥'), dcParseDays('90'), dcParseDays('0'), dcParseDays('91'), dcParseDays(''), dcParseDays('a')],
          [10, 15, 90, null, null, null, null]);
      expect(dcDaysInputText('١٢٣٤'), '123');
      expect(dcDaysInputText('7 أيام'), '7');
      final s = DcSettings.fromJson(data('settings_on')).withKind(DcCat.manual, 10);
      expect(s.toBody(), {
        'enabled': true,
        'mode': 'ask',
        'kinds': {'activation': 7, 'sale': 3, 'manual': 10, 'old': null},
        'reenable': 'full',
        'warn': true,
        'scope': 'new',
        // ٩ ديسمبر — الإعدادات المتقدّمة: خادمٌ بلاها ⇒ بلا حدٍّ (null) ولا أيّام
        'min_amount': null,
        'channels': ['telegram', 'app'],
        'quiet': {'days': [], 'dates': [], 'until': null},
        'skip_packages': [],
        'managers': {'mode': 'off', 'list': []},
        // (البند ٦) «الملتزمون بالدفع»: خادمٌ بلاه ⇒ مطفأ (٠) — كجسم الموقع
        'good_payers': 0,
      });
    });

    test('قناة رسالة التحذير من الخادم: قائمةٌ أو «تلقائي»، والمعاينة بلاها والحفظ بها', () {
      final on = DcSettings.fromJson(data('settings_on'));
      expect(on.channels, const DeliveryChoice.only({DeliveryChannel.telegram, DeliveryChannel.app}));
      expect(DcSettings.fromJson(data('list_day10')['settings']).channels, on.channels);
      for (final k in ['list_after_disable', 'list_off']) {
        expect((data(k)['settings'] as Map)['channels'], 'auto', reason: k);
        expect(DcSettings.fromJson(data(k)['settings']).channels.auto, isTrue, reason: k);
      }
      expect(DcSettings.fromJson(const {'enabled': true}).channels.auto, isTrue, reason: 'خادمٌ بلاها ⇒ «تلقائي»');
      expect(on.toPreviewBody().containsKey('channels'), isFalse, reason: 'القناة لا تغيّر العدّ');
      final next = on.copyWith(channels: const DeliveryChoice.auto());
      expect(next.toBody()['channels'], 'auto');
      expect(next.copyWith(mode: 'auto').channels.auto, isTrue, reason: 'copyWith يُبقيها');
      expect(on.copyWith(channels: on.channels.toggle(DeliveryChannel.whatsapp)).toBody()['channels'], ['whatsapp', 'telegram', 'app']);
    });
  });

  group('الشاشة', () {
    late DcFakeServer server;
    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      PermissionsService.debugReset();
      PermissionsService.debugSet(isEmployee: false);
      DebtCutoffState.reset();
      server = DcFakeServer(c);
      ApiClient.dio.httpClientAdapter = server;
    });
    tearDown(PermissionsService.debugReset);

    Widget app(Widget child, {double textScale = 1}) => EasyLocalization(
          supportedLocales: const [Locale('ar'), Locale('en')],
          path: 'assets/translations',
          startLocale: const Locale('ar'),
          fallbackLocale: const Locale('ar'),
          saveLocale: false,
          assetLoader: const LedgerDiskLoader(),
          child: Builder(
            builder: (ctx) => MaterialApp(
              locale: ctx.locale,
              supportedLocales: ctx.supportedLocales,
              localizationsDelegates: ctx.localizationDelegates,
              builder: (bc, w) => MediaQuery(data: MediaQuery.of(bc).copyWith(textScaler: TextScaler.linear(textScale)), child: w!),
              home: Directionality(textDirection: TextDirection.rtl, child: child),
            ),
          ),
        );
    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Finder k(String key) => find.byKey(ValueKey(key));
    String textOf(WidgetTester t, String key) {
      final w = t.widget(k(key));
      if (w is Text) return w.data ?? w.textSpan?.toPlainText() ?? '';
      return '';
    }

    Future<void> open(WidgetTester t, {double width = 420, double height = 9000, double textScale = 1}) async {
      t.view.physicalSize = Size(width, height);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const DebtCutoffScreen(), textScale: textScale));
      await settle(t);
    }

    Future<void> tap(WidgetTester t, Finder f) async {
      await t.ensureVisible(f);
      await t.tap(f);
      await settle(t);
    }

    Future<void> confirm(WidgetTester t, String label) async {
      final f = find.descendant(of: find.byType(SheetFooterBar), matching: find.text(label));
      expect(f, findsOneWidget, reason: 'زرّ التأكيد «$label»');
      await t.tap(f);
      await settle(t);
    }

    Future<void> end(WidgetTester t) async {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 5));
    }

    testWidgets('يوم 10: سطر الإعدادات، البطل بعدّ الخادم ومجموعه، العدّادات، المرشّحات، والمستحقّون بالعربيّ ثمّ اليوزر', (t) async {
      await open(t);
      expect(find.text('تفعيل: أسبوع · بيع مواد: 3 أيّام · يسألك أوّلاً · منذ 2026/10/29'), findsOneWidget);
      expect(find.text('4 مشترك · IQD 110,000'), findsOneWidget, reason: 'البطل من counts.due وdue_sum');
      expect(find.text('لا يُوقَف أحدٌ دون موافقتك — «إيقاف» أو «أجّل»'), findsOneWidget);
      expect(k('dc-kpi-mismatch'), findsOneWidget);
      for (final f in ['due', 'warn', 'watch', 'mismatch', 'all']) {
        expect(k('dc-filter-$f'), findsOneWidget, reason: f);
      }
      expect(k('dc-filter-disabled'), findsNothing, reason: '«موقوف» صفرٌ غائب');
      expect(server.lists.first['status'], 'due');
      for (final (sub, name) in [('bad', 'كرار سلمان'), ('u1', 'علي حسين'), ('u4', 'حيدر عبد الأمير'), ('u7', 'مصطفى جاسم')]) {
        expect(textOf(t, 'dc-title-$sub'), name);
        expect(textOf(t, 'dc-user-$sub'), sub);
        expect(k('dc-disable-$sub'), findsOneWidget);
        expect(k('dc-postpone-$sub'), findsOneWidget);
        expect(k('dc-exempt-$sub'), findsOneWidget);
      }
      expect(k('dc-item-u3'), findsNothing, reason: 'المرشّح «مستحقّ» وحده');
      expect(find.text('دين تفعيل IQD 20,000 · من 2026/10/30 · انتهت مهلته 2026/11/06'), findsOneWidget);
      expect(find.descendant(of: k('dc-disable-all'), matching: find.text('إيقاف الكلّ (4)')), findsOneWidget);
      await end(t);
    });

    testWidgets('«الكلّ»: طلبٌ بالمرشّح، بلا اسمٍ ⇒ اليوزر عنوانه، و«راجع حسابه» بلا أزرار، ولا «إيقاف الكلّ»', (t) async {
      await open(t);
      await tap(t, k('dc-filter-all'));
      expect(server.lists.last['status'], 'all');
      expect(textOf(t, 'dc-title-u3'), 'u3');
      expect(k('dc-user-u3'), findsNothing);
      expect(k('dc-disable-u9'), findsNothing);
      expect(k('dc-exempt-u9'), findsNothing);
      expect(find.text('حركات دينه لا تطابق رصيده — راجعه، ولن يُوقَف حتى تتطابق'), findsOneWidget);
      expect(textOf(t, 'dc-title-u2'), 'زينب كاظم');
      expect(k('dc-disable-u2'), findsNothing, reason: '«تنتهي مهلته خلال يوم» بلا إيقاف');
      expect(k('dc-exempt-u2'), findsOneWidget);
      expect(k('dc-disable-all'), findsNothing);
      await end(t);
    });

    testWidgets('الأزرار ونداؤها: إيقاف (بتأكيدٍ باسمه) · أجّل… (المدّة والسبب) · لا يُوقَف…', (t) async {
      await open(t);
      await tap(t, k('dc-disable-u1'));
      expect(find.text('إيقاف علي حسين الآن؟ يعود للعمل حين يسدّد.'), findsOneWidget);
      await confirm(t, 'إيقاف');
      expect(server.acts.where((a) => a.$1 == 'disable').map((a) => a.$2['subs']).toList(), [
        ['u1'],
      ]);
      expect(find.textContaining('أُوقف 1 مشترك'), findsOneWidget);
      await tap(t, k('dc-postpone-u4'));
      // ١٦ ديسمبر («مواعيد الإيقاف»): «أجّل…» يفتح ورقة المدّة والسبب — فيُسجَّل التأجيل بسببه باسم من فعله
      expect(k('dc-decision-sheet'), findsOneWidget);
      await tap(t, k('dc-decision-day-3'));
      await tap(t, k('dc-decision-reason-promise'));
      await tap(t, k('dc-decision-save'));
      expect(server.acts.last.$1, 'postpone');
      expect(server.acts.last.$2, {'subs': ['u4'], 'days': 3, 'reason': 'promise'});
      // ٩ ديسمبر: «لا يُوقَف…» يفتح ورقة المدّة والسبب — «أبداً» افتراضاً ⇒ الجسم القديم نفسه {sub, on}
      await tap(t, k('dc-exempt-u7'));
      expect(k('dc-exempt-sheet'), findsOneWidget);
      await tap(t, find.descendant(of: k('dc-exempt-save'), matching: find.text('حفظ')));
      expect(server.acts.last.$1, 'exempt');
      expect(server.acts.last.$2, {'sub': 'u7', 'on': true});
      expect(find.text('أصبح «لا يُوقَف أبداً»'), findsOneWidget);
      await end(t);
    });

    testWidgets('«إيقاف الكلّ»: المستحقّون كلّهم من الخادم (لا الصفحة) ثمّ إيقافهم', (t) async {
      await open(t);
      await tap(t, k('dc-disable-all'));
      expect(find.text('إيقاف 4 مشترك الآن؟ يعودون للعمل حين يسدّدون.'), findsOneWidget);
      await confirm(t, 'إيقاف الكلّ (4)');
      expect(server.lists.any((q) => q['status'] == 'due' && '${q['limit']}' == '${DebtCutoffApi.maxBatch}'), isTrue);
      final sent = server.acts.where((a) => a.$1 == 'disable').expand((a) => (a.$2['subs'] as List).cast<String>()).toList()..sort();
      expect(sent, ['bad', 'u1', 'u4', 'u7']);
      await end(t);
    });

    testWidgets('بعد الإيقاف: «موقوف» متى وبمن، وفشل الشركة ظاهر، و«شغّله الآن» بمهلته الجديدة', (t) async {
      server.listKey = 'list_after_disable';
      await open(t);
      expect(find.text('آخر محاولة: الشركة رفضت'), findsOneWidget);
      await tap(t, k('dc-filter-disabled'));
      expect(textOf(t, 'dc-off-at-u1'), 'أُوقف 2026/11/08 — بواسطة owner');
      expect(k('dc-disable-u1'), findsNothing);
      await tap(t, k('dc-enable-u1'));
      expect(server.acts.last.$1, 'enable');
      expect(server.acts.last.$2, {'subs': ['u1']});
      final until = dcDay(DateTime.now().add(const Duration(days: 7)).millisecondsSinceEpoch);
      expect(find.textContaining('عاد للعمل — مهلته الجديدة حتى $until'), findsOneWidget);
      await end(t);
    });

    testWidgets('«أطفئ الميزة»: البطاقة وسطر «أوقفته قبل إطفائها» و«موقوفون بسببها» بلا مرشّحات ولا بطل', (t) async {
      server.listKey = 'list_off';
      await open(t);
      expect(k('dc-start'), findsOneWidget);
      expect(textOf(t, 'dc-held'), startsWith('2 مشترك أوقفته قبل إطفائها'));
      expect(k('dc-filters'), findsNothing);
      expect(k('dc-hero'), findsNothing);
      expect(find.text('موقوفون بسببها'), findsOneWidget);
      expect(k('dc-enable-u2'), findsOneWidget);
      expect(server.lists.last['status'], 'all', reason: 'المطفأة ⇒ قائمةٌ واحدة بلا مرشّح');
      await end(t);
    });

    testWidgets('المفتاح مطفأ للصفحة ⇒ سطرٌ ولا قائمة تُطلب؛ وتعذّر القائمة ⇒ سطرٌ و«أعد المحاولة»', (t) async {
      server.me = {'success': true, 'data': {'feature_enabled': false, 'can_manage': true, 'can_toggle': true}};
      await open(t);
      expect(k('dc-off'), findsOneWidget);
      expect(server.lists, isEmpty);
      await end(t);

      DebtCutoffState.reset();
      server.me = c['me'] as Map<String, dynamic>;
      server.failList = true;
      await open(t);
      expect(k('dc-error'), findsOneWidget);
      expect(k('dc-empty'), findsNothing, reason: 'لا «لا أحد» كاذبة');
      server.failList = false;
      await tap(t, k('dc-retry'));
      expect(k('dc-item-u1'), findsOneWidget);
      await end(t);
    });

    testWidgets('بلا «إيقاف الحساب» ولا «الإعدادات»: الأزرار مقفلةٌ بمكانها ولا نداء', (t) async {
      server.me = {'success': true, 'data': {'feature_enabled': true, 'can_manage': false, 'can_toggle': false}};
      await open(t);
      expect(k('dc-disable-u1'), findsOneWidget, reason: 'مقفلٌ لا مخفيّ');
      await tap(t, k('dc-disable-u1'));
      await tap(t, k('dc-postpone-u4'));
      await tap(t, k('dc-exempt-u7'));
      await tap(t, k('dc-disable-all'));
      expect(server.acts, isEmpty);
      await tap(t, k('dc-settings-open'));
      expect(k('dc-kind-activation'), findsNothing, reason: 'الإعدادات لا تُفتح');
      await end(t);
    });

    testWidgets('الإعدادات: المهل المختارة، المعاينة، أيّامٌ معيّنة (والعربيّة)، خارج الحدّ يقفل الحفظ، التفريغ يرجع، والحفظ', (t) async {
      await open(t, height: 2400);
      await tap(t, k('dc-settings-open'));
      bool sel(String key) => t.widget<DcDayChip>(k(key)).selected;
      expect([sel('dc-day-activation-7'), sel('dc-day-sale-3'), sel('dc-day-manual-0')], [true, true, true]);
      expect(find.text('بهذه الإعدادات الآن:'), findsOneWidget);
      expect(textOf(t, 'dc-preview-counts'), 'مستحقّ إيقاف 4 · خلال يوم 1 · ضمن المهلة 1');
      expect(server.previews.first['kinds'], {'activation': 7, 'sale': 3, 'manual': null, 'old': null});

      await t.ensureVisible(k('dc-days-activation'));
      await t.enterText(k('dc-days-activation'), '10');
      await settle(t);
      expect(sel('dc-day-activation-7'), isFalse, reason: 'الخانة تغلب الخيار');
      expect((server.previews.last['kinds'] as Map)['activation'], 10);

      await t.ensureVisible(k('dc-days-sale'));
      await t.enterText(k('dc-days-sale'), '١٥');
      await settle(t);
      expect(t.widget<TextField>(k('dc-days-sale')).controller!.text, '15');
      expect((server.previews.last['kinds'] as Map)['sale'], 15);

      await t.ensureVisible(k('dc-days-manual'));
      await t.enterText(k('dc-days-manual'), '120');
      await settle(t);
      expect(textOf(t, 'dc-days-manual-bad'), 'من 1 إلى 90 يوماً');
      expect(t.widget<SheetFooterBar>(k('dc-save')).enabled, isFalse);
      expect(server.previews.any((p) => (p['kinds'] as Map)['manual'] == 120), isFalse, reason: 'لا معاينة بقيمةٍ خارج الحدّ');
      await t.enterText(k('dc-days-manual'), '');
      await settle(t);
      expect(sel('dc-day-manual-0'), isTrue);
      expect(t.widget<SheetFooterBar>(k('dc-save')).enabled, isTrue);

      await t.ensureVisible(k('dc-scope'));
      await t.tap(find.descendant(of: k('dc-scope'), matching: find.text('كلّ الديون')));
      await settle(t);
      expect(k('dc-kind-old'), findsOneWidget);
      expect(server.previews.last['scope'], 'all');
      expect(textOf(t, 'dc-preview-counts'), 'مستحقّ إيقاف 6 · خلال يوم 1 · ضمن المهلة 1');

      await t.tap(find.descendant(of: k('dc-save'), matching: find.text('حفظ')));
      await settle(t);
      final sv = server.saves.single;
      expect(sv['kinds'], {'activation': 10, 'sale': 15, 'manual': null, 'old': null});
      expect([sv['enabled'], sv['scope'], sv['mode']], [true, 'all', 'ask']);
      expect(find.textContaining('حُفظت'), findsOneWidget);
      await end(t);
    });

    testWidgets('قناة رسالة التحذير: المحفوظ، «تلقائي» وحده، آخر قناةٍ ⇒ «تلقائي»، لا معاينة لأجلها، تختفي بلا تحذير، والحفظ بها', (t) async {
      await open(t, height: 2400);
      await tap(t, k('dc-settings-open'));
      final pick = find.byType(DeliveryChannelsPicker);
      expect(pick, findsOneWidget);
      DeliveryChoice v() => t.widget<DeliveryChannelsPicker>(pick).value;
      expect(v(), const DeliveryChoice.only({DeliveryChannel.telegram, DeliveryChannel.app}), reason: 'المحفوظ بالخادم');
      expect(find.text('تمرّ رسالة التحذير عبر'), findsOneWidget);
      expect(find.text('المستثنون من «التذكيرات» لا تصلهم'), findsOneWidget);
      expect(find.textContaining('بالواتساب'), findsNothing);
      final p0 = server.previews.length;

      Finder tile(String key) => find.descendant(of: pick, matching: k(key));
      await tap(t, tile('channel-auto'));
      expect(v().auto, isTrue);
      expect(textOf(t, 'channel-hint'), 'رسالةٌ واحدة لكلّ مشترك: واتساب، فإن لم يكن لديه أو فشل فتلغرام، ثمّ التطبيق');
      await tap(t, tile('channel-whatsapp'));
      expect(v(), const DeliveryChoice.only({DeliveryChannel.whatsapp}));
      await tap(t, tile('channel-whatsapp'));
      expect(v().auto, isTrue, reason: 'آخر قناةٍ تُزال ⇒ «تلقائي»');
      await tap(t, tile('channel-app'));
      await tap(t, tile('channel-whatsapp'));
      expect(v(), const DeliveryChoice.only({DeliveryChannel.whatsapp, DeliveryChannel.app}));
      await t.pump(const Duration(seconds: 1));
      expect(server.previews.length, p0, reason: 'تغيير القناة لا يعيد المعاينة');
      expect(server.previews.any((p) => p.containsKey('channels')), isFalse);

      await tap(t, find.descendant(of: k('dc-warn'), matching: find.byType(Switch)));
      expect(pick, findsNothing, reason: 'التحذير مطفأ ⇒ لا قنوات');
      await tap(t, find.descendant(of: k('dc-warn'), matching: find.byType(Switch)));
      expect(v(), const DeliveryChoice.only({DeliveryChannel.whatsapp, DeliveryChannel.app}), reason: 'يرجع بالاختيار نفسه');

      await t.tap(find.descendant(of: k('dc-save'), matching: find.text('حفظ')));
      await settle(t);
      final sv = server.saves.single;
      expect([sv['channels'], sv['warn'], sv['enabled']], [
        ['whatsapp', 'app'],
        true,
        true,
      ]);
      await end(t);
    });

    testWidgets('أضيق هاتف وخطٌّ ×1.2: الصفحة والإعدادات بلا فيض', (t) async {
      for (final w in const [320.0, 390.0]) {
        server = DcFakeServer(c);
        ApiClient.dio.httpClientAdapter = server;
        DebtCutoffState.reset();
        await open(t, width: w, height: 7000, textScale: 1.2);
        expect(t.takeException(), isNull, reason: 'الصفحة @$w');
        await tap(t, k('dc-filter-all'));
        expect(t.takeException(), isNull, reason: '«الكلّ» @$w');
        await tap(t, k('dc-settings-open'));
        await t.ensureVisible(k('dc-days-activation'));
        await t.enterText(k('dc-days-activation'), '120');
        await settle(t);
        expect(t.takeException(), isNull, reason: 'الإعدادات بالتنبيه @$w');
        await end(t);
      }
    });

    testWidgets('كرت «التقارير»: يظهر حين تُفتح الميزة للصفحة، ولا يظهر مطفأةً', (t) async {
      t.view.physicalSize = const Size(420, 4000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const ReportsHubScreen()));
      await settle(t);
      expect(k('report-debt-cutoff'), findsOneWidget);
      await end(t);
      DebtCutoffState.reset();
      server.me = {'success': true, 'data': {'feature_enabled': false, 'can_manage': true, 'can_toggle': true}};
      await t.pumpWidget(app(const ReportsHubScreen()));
      await settle(t);
      expect(k('report-debt-cutoff'), findsNothing);
      await end(t);
    });
  });
}

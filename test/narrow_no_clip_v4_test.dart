import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/recent_activities.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/services/active_company.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/theme/app_look.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/widgets/active_company_line.dart';

import 'sim_el/sim_harness.dart';

/// أضيق شاشة بلا «…» (١ ديسمبر — المالك: «صلّحهن بالأنماط الثلاثة»).
///
/// بشاشة ٣٢٠ وخطّ الهاتف ×١٫٢ كانت تُبتر: اليوزر بكرت المشترك («munt…»)، والاسم الطويل («علي حسن الموس…»)، وعدّاد ترويسة
/// المشتركين («17 مشترك • 4…»)، وسطر «آخر النشاطات» («تفعيل…» — الصفّ يقسم الباقي بأنصبةٍ متساوية فيُبتر أطولها ولو اتّسع
/// المجموع). القرار بالقياس كما يرسمه Text (فوق نمط النصّ المحيط): يتّسع ⇒ كما كان حرفاً؛ وإلّا سطرٌ ثانٍ كامل.
List<String> _clipped(WidgetTester t, Finder root) => t
    .renderObjectList<RenderParagraph>(find.descendant(of: root, matching: find.byType(RichText)))
    .where((p) => p.didExceedMaxLines)
    .map((p) => p.text.toPlainText())
    .toList();

Map<String, dynamic> _row({required String user, String first = 'علي', String last = 'حسن', int online = 1}) {
  final exp = DateTime.now().add(const Duration(days: 20, hours: 3));
  String two(int n) => n.toString().padLeft(2, '0');
  return {
    'idx': '7101',
    'username': user,
    'firstname': first,
    'lastname': last,
    'profile_name': 'Economy',
    'package_price': 25000,
    'expiration': '${exp.year}-${two(exp.month)}-${two(exp.day)} ${two(exp.hour)}:${two(exp.minute)}:00',
    'remaining_days': 20,
    'online_status': online,
    'enabled': 1,
  };
}

void main() {
  setUpAll(simSetUpAll);

  setUp(() async {
    await simSetUp(secure: {'auth.admin_id': '1', 'auth.admin_username': 'admin'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
  });

  tearDown(() {
    PermissionsService.debugReset();
    AppLookPref.style.value = AppStyle.classic;
    AppColors.setStyle(AppStyle.classic);
  });

  Future<void> look(WidgetTester t, AppStyle style, {double scale = 1.2}) async {
    AppLookPref.style.value = style;
    AppColors.setStyle(style);
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  }

  Future<void> card(WidgetTester t, Map<String, dynamic> row, double width) async {
    await pumpSim(t, SimVariant(width, dark: false),
        home: (_) => Scaffold(
              body: ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [
                SubscriberCardV3(sub: Subscriber.fromJson(row), selected: false, onTap: () {}, onLongPress: () {}),
              ]),
            ));
    await t.pump();
  }

  for (final style in AppStyle.values) {
    testWidgets('${style.name}: كرت المشترك بـ٣٢٠ ×١٫٢ — الاسم الطويل واليوزر الطويل كاملان', (t) async {
      await look(t, style);
      await card(t, _row(user: 'mustafa.office@najaf', first: 'علي حسن', last: 'عبد الأمير الموسوي'), 320);
      expect(_clipped(t, find.byType(SubscriberCardV3)), isEmpty);
      expect(find.text('mustafa.office@najaf'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('يتّسع ⇒ اليوزر بجانب الحالة بسطرها كما كان (480 ×١)', (t) async {
    await look(t, AppStyle.classic, scale: 1.0);
    final row = _row(user: 'ali1');
    await card(t, row, 480);
    final status = SubscriberCardV3.statusOf(Subscriber.fromJson(row)).label;
    final userY = t.getCenter(find.text('ali1')).dy;
    final statusY = t.getCenter(find.text(status)).dy;
    expect((userY - statusY).abs(), lessThan(2), reason: 'اليوزر نزل سطراً وهو يتّسع بجانب الحالة');
  });

  testWidgets('لا يتّسع ⇒ اليوزر سطرٌ تحت الحالة (320 ×١٫٢)', (t) async {
    await look(t, AppStyle.classic);
    final row = _row(user: 'mustafa.office@najaf');
    await card(t, row, 320);
    final status = SubscriberCardV3.statusOf(Subscriber.fromJson(row)).label;
    expect(t.getCenter(find.text('mustafa.office@najaf')).dy, greaterThan(t.getCenter(find.text(status)).dy + 8));
  });

  const company = ActiveCompanyInfo(label: 'سوبرنت', sasCode: 'sn', sasUrl: 'https://sas.example.com', username: 'mahdi');

  Future<void> companyLine(WidgetTester t, double width) async {
    await pumpSim(t, const SimVariant(320, dark: false),
        home: (_) => Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: const ActiveCompanyLine(info: company, showWho: false, trailing: '17 مشترك • 4 متصل', fontSize: 12.5),
                ),
              ),
            ));
    await t.pump();
  }

  testWidgets('عدّاد الترويسة: يتّسع ⇒ سطرٌ واحد كما كان', (t) async {
    await look(t, AppStyle.classic, scale: 1.0);
    await companyLine(t, 300);
    expect(_clipped(t, find.byType(ActiveCompanyLine)), isEmpty);
    expect(find.byType(FittedBox), findsNothing);
    expect(find.text('17 مشترك • 4 متصل'), findsNothing, reason: 'العدّاد داخل سطر الشركة لا سطرٌ وحده');
  });

  testWidgets('عدّاد الترويسة: يضيق قليلاً ⇒ يصغر ولا يُبتر؛ ويضيق كثيراً ⇒ سطرٌ ثانٍ كامل', (t) async {
    await look(t, AppStyle.classic);
    await companyLine(t, 150);
    expect(_clipped(t, find.byType(ActiveCompanyLine)), isEmpty);
    await companyLine(t, 100);
    expect(_clipped(t, find.byType(ActiveCompanyLine)), isEmpty);
    expect(find.text('17 مشترك • 4 متصل'), findsOneWidget, reason: 'العدّاد نزل سطراً تحت الشركة');
  });

  Future<void> activities(WidgetTester t, double width) async {
    await pumpSim(t, SimVariant(width, dark: false),
        home: (_) => Scaffold(
              body: ListView(children: [
                RecentActivities(items: [
                  {
                    'action': 'activate',
                    'description': 'تفعيل نقدي',
                    'user_firstname': 'علي حسن',
                    'user_lastname': 'الموسوي',
                    'user_username': 'ali1@najaf',
                    'amount': 25000,
                    'created_at': DateTime.now().toIso8601String(),
                    'admin_username': 'admin@najaf948',
                  },
                  {
                    'action': 'debt_payment',
                    'description': 'تسديد دين',
                    'user_firstname': 'زينب',
                    'user_lastname': 'كاظم',
                    'user_username': 'zainab.k@najaf',
                    'amount': 10000,
                    'created_at': DateTime.now().toIso8601String(),
                    'admin_username': 'admin@najaf948',
                  },
                ]),
              ]),
            ));
    await t.pump();
  }

  for (final style in AppStyle.values) {
    testWidgets('${style.name}: «آخر النشاطات» بـ٣٢٠ ×١٫٢ بلا «…»', (t) async {
      await look(t, style);
      await activities(t, 320);
      expect(_clipped(t, find.byType(RecentActivities)), isEmpty);
      expect(t.takeException(), isNull);
    });
  }
}

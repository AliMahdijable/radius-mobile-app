import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/whatsapp_api.dart';
import 'package:rad_mysvcs/screens/whatsapp/widgets/wa_follow_notice.dart';
import 'package:rad_mysvcs/theme/colors.dart';

/// «الصفحة التابعة تتبع الرئيسيّة» (١٩ ديسمبر ٢٠٢٦): سطرٌ بأعلى القوالب والرسائل المجدولة لصفحةٍ تتبع واتساب صفحةٍ أخرى — يسمّي
/// الرئيسيّة ويقول طريق الاستقلال؛ صفحةٌ لا تتبع أحداً أو تعذّر حال الاتّصال ⇒ لا شيء؛ وأضيق شاشةٍ بخطٍّ مكبّر بلا فيض.

Widget _app(Widget child, {double width = 390, double scale = 1.0}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: Size(width, 900), textScaler: TextScaler.linear(scale)),
        child: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: ListView(children: [child]))),
      ),
    );

void main() {
  setUp(() => AppColors.setDarkMode(false));

  testWidgets('تابعة ⇒ السطر يسمّي الرئيسيّة ويقول «اربط واتساب مستقلّ»؛ لا تتبع ⇒ لا شيء؛ التعذّر ⇒ لا شيء', (t) async {
    final shared = WhatsConnectionStatus.fromJson({
      'success': true,
      'connected': true,
      'shared': {'host_admin_id': '2', 'host_username': 'admin@popq'},
    });
    await t.pumpWidget(_app(WaFollowNotice(load: () async => shared)));
    await t.pump();
    expect(find.byKey(const ValueKey('wa-follow-notice')), findsOneWidget);
    expect(find.textContaining('هذه الصفحة تتبع واتساب «'), findsOneWidget);
    expect(find.textContaining('admin@popq'), findsOneWidget);
    expect(find.textContaining('«اربط واتساب مستقلّ» من بطاقة «واتساب واحد لكلّ صفحاتك»'), findsOneWidget);

    final solo = WhatsConnectionStatus.fromJson({'success': true, 'connected': true});
    await t.pumpWidget(_app(WaFollowNotice(key: const ValueKey('solo'), load: () async => solo)));
    await t.pump();
    expect(find.byKey(const ValueKey('wa-follow-notice')), findsNothing);

    await t.pumpWidget(_app(WaFollowNotice(key: const ValueKey('err'), load: () async => throw Exception('net'))));
    await t.pump();
    expect(find.byKey(const ValueKey('wa-follow-notice')), findsNothing);
    expect(t.takeException(), isNull);

    // ٢٠ ديسمبر (المالك «تمام عدله»): اسم الرئيسيّة من «معلومات الشركة» قبل يوزرها
    final named = WhatsConnectionStatus.fromJson({
      'success': true,
      'connected': true,
      'shared': {'host_admin_id': '2', 'host_username': 'admin@popq', 'host_name': 'شبكة الأنوار الرئيسيّة'},
    });
    expect(named.sharedHostLabel, 'شبكة الأنوار الرئيسيّة');
    await t.pumpWidget(_app(WaFollowNotice(key: const ValueKey('named'), load: () async => named)));
    await t.pump();
    expect(find.textContaining('شبكة الأنوار الرئيسيّة'), findsOneWidget, reason: 'معزولٌ بمحارف الاتّجاه داخل «»');
    expect(find.textContaining('admin@popq'), findsNothing, reason: 'الاسم لا اليوزر');
    final blankName = WhatsConnectionStatus.fromJson({
      'success': true,
      'connected': true,
      'shared': {'host_admin_id': '2', 'host_username': 'admin@popq', 'host_name': '   '},
    });
    expect(blankName.sharedHostLabel, 'admin@popq', reason: 'اسمٌ فارغ ⇒ اليوزر');

    // بلا يوزر ⇒ المعرّف
    final idOnly = WhatsConnectionStatus.fromJson({'success': true, 'connected': true, 'shared': {'host_admin_id': '2251'}});
    await t.pumpWidget(_app(WaFollowNotice(key: const ValueKey('id'), load: () async => idOnly)));
    await t.pump();
    expect(find.textContaining('2251'), findsOneWidget);
  });

  testWidgets('أضيق شاشة ٣٢٠ × ١٫٢: السطر يلتفّ بلا فيض', (t) async {
    t.view.physicalSize = const Size(320, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final shared = WhatsConnectionStatus.fromJson({
      'success': true,
      'connected': true,
      'shared': {'host_admin_id': '2', 'host_username': 'admin@some-very-long-page-name.example'},
    });
    await t.pumpWidget(_app(WaFollowNotice(load: () async => shared), width: 320, scale: 1.2));
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('wa-follow-notice')), findsOneWidget);
  });
}

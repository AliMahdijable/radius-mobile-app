import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/packages_summary_card.dart';
import 'package:rad_mysvcs/screens/main_shell.dart';
import 'package:rad_mysvcs/screens/reports/widgets/scope_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'visual_perm/visual_perm_harness.dart';

/// ٢٥ ديسمبر (Crashlytics لـ220: «Null check operator used on a null value» داخل `State.setState` من
/// `_PackagesSummaryCardState._load`، ٢٠ حدثاً عند مستخدمَين): البطاقة تنتظر نطاق التقارير (رقم المدير من التخزين الآمن — بطيءٌ على
/// بعض الهواتف) والأرباح ظاهرة، فتُغلق الرئيسيّة أثناء الانتظار ثمّ يصل الرقم ⇒ كان `setState` على حالةٍ أُغلقت. الآن: لا تحديث لكارتٍ
/// مغلق ولا طلب تقريرٍ لا يُعرض.
void main() {
  setUpAll(visualSetUpAll);

  testWidgets('الرئيسيّة تُغلق أثناء انتظار نطاق التقارير والأرباح ظاهرة ⇒ لا setState بعد الإغلاق ولا طلب تقرير', (t) async {
    final server = await visualSetUp(s1bSasOwner);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('pkgcard.show_profit', true);
    final gate = Completer<List<String>>();
    var asked = 0;
    PackagesSummaryCard.scopeIds = () {
      asked++;
      return gate.future;
    };
    try {
      await pumpVisual(t, const VisualDevice('', Size(390, 2400), 2), home: (_) => const MainShell());
      // البطاقة (خلف تبويب «الإيرادات») تبدأ تحميلها بعد المشتركين وتقف عند النطاق
      for (var i = 0; i < 40 && asked == 0; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(asked, greaterThan(0), reason: 'البطاقة لم تطلب النطاق — الفحص لم يبلغ السباق');
      final pkgReads = server.log.where((r) => r.contains('package')).length;

      await t.pumpWidget(const SizedBox()); // الرئيسيّة تُغلق والانتظار قائم
      gate.complete(const ['1']);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));

      expect(t.takeException(), isNull, reason: 'setState على بطاقةٍ أُغلقت');
      expect(server.log.where((r) => r.contains('package')).length, pkgReads, reason: 'لا طلب تقريرٍ لبطاقةٍ أُغلقت');
      await t.pump(const Duration(seconds: 6));
    } finally {
      PackagesSummaryCard.scopeIds = loadScopeUserIds;
      await visualTearDown();
    }
  });
}

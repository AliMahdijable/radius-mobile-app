import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/screens/app_modules.dart';
import 'package:rad_mysvcs/theme/app_look.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/theme/look.dart';

/// «ملوّن» — لكلّ قسمٍ لونه (تصميم V4، المالك ٣٠ نوفمبر: «الملوون حسيته بس ملون خضار فقط وين التلوين بالموضوع»).
/// يثبت: العائلات التسع مقروءة بالوضعين (الرقم الكبير والأيقونة على أرضيّة الكرت ≥ 3:1، والنصّ ≥ 4.5:1، والأيقونة البيضاء
/// على المربّع الممتلئ ≥ 3:1)؛ العائلات متمايزة؛ كلّ قسمٍ من «قوائم أخرى» له عائلة؛ و`Look.colorful` لا يصدق إلّا بـ«ملوّن».
double _lum(Color c) {
  double ch(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double _contrast(Color a, Color b) {
  final la = _lum(a), lb = _lum(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  tearDown(() {
    AppColors.setStyle(AppStyle.classic);
    AppColors.setDarkMode(false);
  });

  for (final dark in [false, true]) {
    group(dark ? 'الداكن' : 'الفاتح', () {
      setUp(() {
        AppColors.setStyle(AppStyle.colorful);
        AppColors.setDarkMode(dark);
      });

      for (final f in Fam.values) {
        test('${f.name}: مقروءة على أرضيّتها', () {
          final t = Look.tone(f);
          expect(_contrast(t.fill, t.soft), greaterThanOrEqualTo(3.0), reason: 'الرقم/الأيقونة على الأرضيّة');
          expect(_contrast(t.on, t.soft), greaterThanOrEqualTo(4.5), reason: 'النصّ على الأرضيّة');
          expect(_contrast(t.fill, AppColors.surface), greaterThanOrEqualTo(3.0), reason: 'الأيقونة على سطح الكرت');
          expect(_contrast(Look.onFill(t), t.fill), greaterThanOrEqualTo(3.0), reason: 'الأيقونة على المربّع الممتلئ');
          expect(t.soft, isNot(equals(AppColors.surface)), reason: 'الأرضيّة مصبوغة فعلاً');
        });
      }

      test('العائلات متمايزة — لا لونان متطابقان', () {
        final fills = Fam.values.map((f) => Look.tone(f).fill).toSet();
        expect(fills.length, Fam.values.length);
      });
    });
  }

  test('Look.colorful بـ«ملوّن» وحده', () {
    for (final s in AppStyle.values) {
      AppColors.setStyle(s);
      expect(Look.colorful, s == AppStyle.colorful, reason: s.name);
    }
  });

  test('كلّ قسمٍ في «قوائم أخرى» له عائلة (والإعدادات للمجهول وحده)', () {
    final src = File('lib/screens/app_modules.dart').readAsStringSync();
    final ids = RegExp(r"id: '([a-z_]+)'").allMatches(src).map((m) => m.group(1)!).toSet();
    expect(ids, isNotEmpty);
    final unmapped = ids.where((id) => famForModule(id) == Fam.settings).toList();
    expect(unmapped, isEmpty, reason: 'أقسامٌ بلا عائلة: $unmapped');
    expect(famForModule('reports'), Fam.reports);
    expect(famForModule('expenses'), Fam.debt);
    expect(famForModule('settlements'), Fam.money);
    expect(famForModule('cards'), Fam.devices);
    expect(famForModule('managers'), Fam.subscribers);
    expect(famForModule('discounts'), Fam.comms);
    // مرجعٌ يمنع حذف الاستيراد: الملفّ يعرّف الأقسام بأنفسها.
    expect(AppModule, isNotNull);
  });
}

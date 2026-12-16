import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/screens/desktop/desktop_shell.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_table_row.dart';

/// «الشاشات الكبيرة» ببرنامج الحاسوب (١٦ ديسمبر — المالك بصورة شاشة 27 إنش: «مع الشاشات الكبيره الحقول تبقى متجمده ماتتوسع»
/// ⇒ «بنسخه الحاسوب»): أقسام الجداول تملأ النافذة، وغيرها بحدّ 1240؛ وجدول المشتركين يملأ ما يُعطى فلا فراغ بعد آخر عمود.
void main() {
  test('أقسام الجداول تملأ النافذة العريضة، وغيرها بحدّ 1240، والضيّقة كما هي', () {
    for (final s in ['tab:1', 'tab:2', 'mod:discounts', 'mod:subscriber_prices']) {
      expect(DesktopShell.contentWidthFor(s, 2272), 2272, reason: s);
      expect(DesktopShell.contentWidthFor(s, 1600), 1600, reason: s);
      expect(DesktopShell.contentWidthFor(s, 900), 900, reason: s);
    }
    for (final s in ['tab:0', 'mod:packages', 'mod:managers', 'mod:reports', 'settings']) {
      expect(DesktopShell.contentWidthFor(s, 2272), 1240, reason: s);
      expect(DesktopShell.contentWidthFor(s, 1600), 1240, reason: s);
      expect(DesktopShell.contentWidthFor(s, 900), 900, reason: s);
    }
  });

  test('جدول المشتركين: بحدّ 1240 القديم يتمرّر ويتجمّد، وبعرض النافذة الكبيرة يظهر كلّه و«المشترك» يملأ الباقي', () {
    // ما يحتاجه الجدول بأعمدته (الافتراضيّة ١٢ عموداً ≈ ٢٠١٢): أضيق منه يتمرّر أفقيّاً
    final need = SubscriberTableColumns.forWidth(0).content;
    expect(need, greaterThan(DesktopShell.maxContent), reason: 'بحدّ 1240 كان يتمرّر دائماً — «الحقول تبقى متجمده»');
    expect(SubscriberTableColumns.forWidth(DesktopShell.maxContent).scrolls, isTrue);
    for (final w in [need + 2 + 40, 2272.0, 2560.0]) {
      final cols = SubscriberTableColumns.forWidth(w);
      expect(cols.scrolls, isFalse, reason: '$w');
      expect(cols.content, cols.viewport, reason: '$w');
      final used = SubscriberTableColumns.lead +
          cols.nameWidth +
          cols.shown.fold<double>(0, (s, c) => s + cols.widthOf(c)) +
          SubscriberTableColumns.actions;
      expect(used, closeTo(cols.viewport, 0.01), reason: 'الأعمدة تملأ العرض $w');
      expect(cols.nameWidth, greaterThan(SubscriberTableColumns.nameDefault), reason: '«المشترك» يتّسع $w');
    }
  });

  test('الإطار يأخذ عرض المحتوى من contentWidthFor (لا حدٌّ ثابتٌ ثانٍ)', () {
    final src = File('lib/screens/desktop/desktop_shell.dart').readAsStringSync();
    expect(src, contains('DesktopShell.contentWidthFor(_section, '));
    expect(RegExp(r'_maxContent|_maxDevicesContent|maxWidth: 1240|> 1240').hasMatch(src), isFalse);
  });
}

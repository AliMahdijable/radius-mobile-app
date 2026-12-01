import 'package:flutter/material.dart';

import '../core/platform/app_platform.dart';
import '../core/platform/desktop_layout.dart';
import '../theme/colors.dart';

/// الآيباد: التطبيق مصمَّمٌ للهاتف، فعلى الشاشة العريضة يُعرض في عمودٍ وسطيّ بعرضٍ
/// مريح بدل أن تتمدّد البطاقات والصفوف على عرض الشاشة كلّه (أرقامٌ بعيدةٌ عن
/// عناوينها وفراغاتٌ واسعة). يُضيَّق `MediaQuery` معه فيحسب كلّ ما يعتمد على العرض
/// (الشبكات والجداول والمودلات) على عرض العمود. الهاتف (أقصر بُعدٍ < 600) لا
/// يتغيّر ولا في الوضع الأفقيّ، ولا نافذة آيباد ضيّقة (Split View).
class TabletFrame extends StatelessWidget {
  const TabletFrame({super.key, required this.child});
  final Widget child;

  static const double _maxWidth = 720;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final mq = MediaQuery.of(context);
    if (mq.size.shortestSide < 600 || mq.size.width <= _maxWidth) return child;
    // الحاسبة بغلافها العريض (DesktopShell): القائمة والمحتوى يأخذان النافذة كلّها.
    if (DesktopLayout.shellActive.value) return child;
    // الحاسبة قبل الغلاف (شاشات البداية): كلّ شاشةٍ ترسم لوحة العلامة بجانب نموذجها
    // ([DeskAuthLayout]) — والـNavigator بعرض النافذة فتغطّيها النوافذ المنبثقة كاملة.
    if (AppPlatform.isDesktop && mq.size.width >= DesktopLayout.minWidth) {
      return DeskAuthScope(child: child);
    }
    return ColoredBox(
      color: AppColors.bgSolid,
      child: Center(
        child: SizedBox(
          width: _maxWidth,
          // حدٌّ جانبيّ خفيف يجعل العمود لوحةً مقصودة: شريط العنوان وشريط التبويب
          // الأبيضان ينتهيان عنده بدل أن يبدوا مقطوعين وسط الشاشة.
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Border.symmetric(vertical: BorderSide(color: AppColors.border)),
            ),
            child: MediaQuery(
              data: mq.copyWith(size: Size(_maxWidth, mq.size.height)),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

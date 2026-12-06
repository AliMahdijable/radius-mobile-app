import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/util/bidi.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الصفحات» لايرث لنك (٦ ديسمبر — المالك: «بشرط انه المدير اللي جوا يكون فاتحه بالتطبيق او عنده الرمز مالته»): حسابٌ تابع لا
/// كلمة سرٍّ له عندنا (لم يفتح صاحبه التطبيق، أو غيّرها لدى ايرث لنك) ⇒ يكتبها المالك **مرّةً** هنا. اليوزر مقترحٌ من الخادم
/// (admin@<اسم الحساب> غالباً) وقابلٌ للتعديل. الدخول نفسه يخزّن الكلمة للمرّة القادمة — لا يحفظ هذا الشيت شيئاً.
///
/// يعيد اليوزر وكلمة السرّ، أو null عند الإغلاق.
Future<({String username, String password})?> showTypedLoginSheet(
  BuildContext context, {
  required String name,
  required String username,
  required String note,
}) {
  return showAppSheet<({String username, String password})>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => TypedLoginSheet(name: name, username: username, note: note),
  );
}

class TypedLoginSheet extends StatefulWidget {
  const TypedLoginSheet({super.key, required this.name, required this.username, required this.note});

  /// اسم الحساب كما تعرضه «الصفحات».
  final String name;

  /// يوزر الدخول المقترح.
  final String username;

  /// سبب الطلب (لم يفتح التطبيق / الكلمة المحفوظة لم تعد صحيحة).
  final String note;

  @override
  State<TypedLoginSheet> createState() => _TypedLoginSheetState();
}

class _TypedLoginSheetState extends State<TypedLoginSheet> {
  late final _user = TextEditingController(text: widget.username);
  final _pw = TextEditingController();
  bool _show = false;

  bool get _ready => _user.text.trim().isNotEmpty && _pw.text.isNotEmpty;

  @override
  void dispose() {
    _user.dispose();
    _pw.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_ready) return;
    Navigator.of(context).pop((username: _user.text.trim(), password: _pw.text));
  }

  @override
  Widget build(BuildContext context) {
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.keyRound300,
        // الاسم لاتينيٌّ غالباً (najaf1884) — معزولاً، وإلّا التصق بالقوس فانقلب «…» حوله
        title: tl('الدخول بحساب «{0}»', [iso(widget.name)]),
        subtitle: tl('ايرث لنك — حسابٌ تابع'),
        onClose: () => Navigator.of(context).maybePop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.note,
            key: const ValueKey('typed-login-note'),
            style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.6),
          ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: tl('اسم الدخول'),
            child: SheetBox(
              focused: false,
              child: TextField(
                key: const ValueKey('typed-login-user'),
                controller: _user,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.emailAddress,
                textDirection: ui.TextDirection.ltr,
                textInputAction: TextInputAction.next,
                onChanged: (_) => setState(() {}),
                style: AppType.input(),
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
          ),
          const SizedBox(height: Sp.md),
          SheetSection(
            label: tl('كلمة السرّ'),
            child: SheetBox(
              focused: _pw.text.isNotEmpty,
              padding: const EdgeInsetsDirectional.only(start: 15, end: 4, top: 4, bottom: 4).resolve(Directionality.of(context)),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('typed-login-pw'),
                      controller: _pw,
                      autofocus: true,
                      obscureText: !_show,
                      autocorrect: false,
                      enableSuggestions: false,
                      textDirection: ui.TextDirection.ltr,
                      textInputAction: TextInputAction.done,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _submit(),
                      style: AppType.input(),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(vertical: 9),
                        hintText: '••••••',
                        hintStyle: AppType.input(color: AppColors.textPlaceholder),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('typed-login-eye'),
                    tooltip: _show ? tl('إخفاء') : tl('إظهار'),
                    onPressed: () => setState(() => _show = !_show),
                    icon: Icon(_show ? LucideIcons.eyeOff300 : LucideIcons.eye300, size: 18, color: AppColors.textMid),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: Sp.sm),
          Text(
            tl('تُحفظ بعد الدخول، فالمرّة القادمة يتبدّل إليه بلا كلمة.'),
            style: AppType.micro(color: AppColors.textMid),
          ),
        ],
      ),
      footer: SheetFooterBar(
        label: tl('دخول'),
        icon: LucideIcons.logIn300,
        enabled: _ready,
        onPressed: _submit,
      ),
    );
  }
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// حارس اللوحة — يمنع عودة الألوان الخام إلى `lib/`.
///
/// اللون الخام `Color(0xFF…)` **لا يعرف الوضع الليلي**: يبقى كما هو على
/// السطح الداكن، فينتج نصّاً غير مقروء أو حبّة تختفي. هذه هي العلّة
/// الجذريّة التي جعلت الوضع الليلي معطّلاً فعليّاً رغم أنّ بنيته
/// (`ThemeService` + `AppColors.setDarkMode`) قائمة وتعمل.
///
/// 2026-08-29: كانت 612 موضعاً، حُوّلت إلى توكنات. الباقي مستثنى أدناه
/// **بسبب مذكور لكلّ استثناء** — لا استثناء بلا تعليل.
void main() {
  test('لا ألوان خام في lib/ خارج القائمة المستثناة', () {
    // ── الاستثناءات وأسبابها ──
    const allowedFiles = <String, String>{
      'lib/theme/colors.dart':
          'تعريف اللوحة نفسها — هنا مكان الأرقام الخام الوحيد',
      'lib/theme/spacing.dart': 'قِيَم الظلال معرّفة مع سلّم المسافات',
      'lib/theme/look.dart':
          'نمط «زجاجي» (تصميم V4): بقع خلفيّة الشفق ولون الكبسولة وظلّها — عتباتها في test/look_test.dart',
      'lib/screens/network_devices/widgets/brand_badge.dart':
          'تدرّجات شعارات المصنّعين (Mikrotik · Ubiquiti · Mimosa · Cisco) '
              '— هويّة طرف ثالث لا حالة في واجهتنا',
      'lib/screens/reports/widgets/report_export.dart':
          'PdfColors — مستند مطبوع على ورق أبيض، خارج ثيم التطبيق',
      'lib/services/phone_output.dart':
          'صورة الوصل بالهاتف: الصفحة تُلصق على ورقٍ أبيض — رسم أندرويد يتركها شفّافة فيختفي الحبر على خلفيّة واتساب الداكنة',
      'lib/screens/subscribers/sheets/qr_login_sheet.dart':
          'بطاقة QR — الأبيض والحبر شرط لقراءة الرمز بالكاميرا',
      'lib/screens/telegram/sheets/telegram_link_generator_sheet.dart':
          'بطاقة QR — نفس السبب',
      'lib/screens/sales/camera_scan.dart':
          'شاشة المسح بالكاميرا — سوداء وإطارٌ أبيض فوق الصورة الحيّة في الوضعين',
      'lib/screens/sales/label_preview.dart':
          'معاينة ملصق المادّة المطبوع — ورقٌ أبيض وحبرٌ أسود في الوضعين، والباركود يُقرأ بالقارئ',
      'lib/screens/field_team/field_team_qr.dart':
          'رمز QR لرابط تطبيق فريق الصيانة — يُمسح بكاميرا الفنّي في الوضعين',
      'lib/widgets/pay_qr_tile.dart':
          'باركود الدفع (زين كاش/الماستر) — الأبيض والحبر شرط لتقرأه كاميرا الصيرفة من الهاتف في الوضعين',
      'lib/screens/renew/pay_qr_field.dart':
          'معاينة صورة باركود الدفع على أبيض — كما يراها المشترك وتقرؤها الصيرفة',
      'lib/screens/subscribers/sheets/location_picker_screen.dart':
          'طبقات فوق خريطة خارجيّة — تُقرأ على صور القمر الصناعي لا على '
              'أسطح التطبيق، فلا تتبع اللوحة',
      'lib/screens/stories/feature_story_viewer.dart':
          '«قصص الميزات» بملء الشاشة — سطحٌ داكن ثابت كمشغّل الفيديو، والصورة لا تتبع اللوحة، في الوضعين',
    };
    // ألوان علامات الطرف الثالث: تعريف قناة لا تعبير عن حالة.
    const allowedLiterals = <String, String>{
      // ⚠️ أخضر واتساب وأزرق تلغرام **ليسا** هنا عمداً: لهما توكنان
      // (`channelWhatsApp` و`channelTelegram`) بالقيمتين ذاتهما، وكانا
      // مشفَّرين حرفيّاً في 36 موضعاً بالتوازي معهما. السماح بالحرفي
      // يعني عودة الازدواج، وتعديل لون القناة لا يصل نصف مواضعها.
      '0xFF4285F4': 'أزرق Google Maps — زرّ «فتح في الخرائط»',
      '0xFF33CCFF': 'أزرق Waze — زرّ «فتح في Waze»',
    };

    final raw = RegExp(r'Color\((0x[0-9A-Fa-f]{8})\)');
    final offenders = <String>[];

    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (allowedFiles.containsKey(path)) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        // التعليقات ليست كوداً — الفحص على ما يُنفَّذ فقط.
        if (lines[i].trimLeft().startsWith('//')) continue;
        for (final m in raw.allMatches(lines[i])) {
          final hex = m.group(1)!.toUpperCase().replaceFirst('0X', '0x');
          if (allowedLiterals.containsKey(hex)) continue;
          // محوّلات hex القادمة من الـAPI تبني اللون من عدد لا من ثابت.
          if (lines[i].contains('0xFF000000 |')) continue;
          offenders.add('$path:${i + 1}  ${m.group(0)}');
        }
      }
    }

    expect(
      offenders,
      isEmpty,
      reason: 'ألوان خام جديدة — استعمل توكناً من AppColors، أو أضف '
          'الملفّ إلى allowedFiles **مع سبب**:\n${offenders.join('\n')}',
    );
  });

  test('لا Colors.white/black خام في lib/', () {
    // `Colors.white` هنا كانت تعني دائماً «نصّ أو أيقونة فوق تعبئة
    // ملوّنة» — وهذا عقد `AppColors.onBrand`. الفرق ليس لونيّاً اليوم
    // (كلاهما أبيض) بل تعاقديّ: لو تبدّلت التعبئة غداً إلى
    // `warningFill` بقي `onBrand` صحيحاً وبقي `Colors.white` صدفة.
    const allowed = <String, String>{
      'lib/theme/colors.dart': 'تعريف اللوحة',
      'lib/screens/subscribers/sheets/qr_login_sheet.dart':
          'بطاقة QR — الأبيض والحبر شرط قراءة الرمز بالكاميرا',
      'lib/screens/telegram/sheets/telegram_link_generator_sheet.dart':
          'بطاقة QR — نفس السبب',
      'lib/screens/field_team/field_team_qr.dart':
          'رمز QR لرابط تطبيق فريق الصيانة — نفس السبب (يُمسح بكاميرا الفنّي في الوضعين)',
      'lib/screens/telegram/widgets/tg_account_card.dart':
          'رمز QR لربط حساب تلغرام — نفس السبب (يُمسح بكاميرا تلغرام في الوضعين)',
      'lib/widgets/pay_qr_tile.dart':
          'باركود الدفع (زين كاش/الماستر) — نفس السبب (تقرؤه كاميرا الصيرفة من هاتف المشترك/المدير الفرعيّ في الوضعين)',
      'lib/screens/renew/pay_qr_field.dart':
          'معاينة صورة باركود الدفع على أبيض — نفس السبب',
      'lib/screens/setup/help_video_screen.dart':
          'مشغّل فيديو «شرح الأقسام» بشاشةٍ كاملة سوداء كأيّ مشغّل — الفيديو لا يتبع اللوحة، فخلفيّته سوداء وأزراره بيضاء في الوضعين',
      'lib/screens/stories/feature_story_viewer.dart':
          '«قصص الميزات» بملء الشاشة كمشغّل «شرح الأقسام»: نصوصها وأزرارها بيضاء على خلفيّتها الداكنة الثابتة في الوضعين',
      'lib/screens/network_devices/widgets/brand_badge.dart':
          'شعارات المصنّعين — الأبيض جزء من هويّة الشعار',
      'lib/screens/account/apple_sign_in_button.dart':
          'زرّ Sign in with Apple — إرشادات Apple تفرض الأسود/الأبيض حرفيّاً',
    };
    final bad = RegExp(r'(?<![A-Za-z])Colors\.(white|black)(?![A-Za-z0-9])');
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (allowed.containsKey(path)) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i];
        if (l.trimLeft().startsWith('//') || l.trimLeft().startsWith('///')) {
          continue;
        }
        if (bad.hasMatch(l)) offenders.add('$path:${i + 1}  ${l.trim()}');
      }
    }
    expect(offenders, isEmpty,
        reason: 'استعمل AppColors.onBrand (أو scrim للطبقة المعتّمة):\n'
            '${offenders.join('\n')}');
  });

  // ٢٦ ديسمبر (المالك على «54%» الباهت بصفّ السكتر ليلاً: «اي صلحه هم للنسخة 223»): لونا الأصفر واحدٌ نهاراً فلا يُرى الفرق، وليلاً
  // `warningFill` يبقى #97650B على كرتٍ داكن (3.1:1) — بهتت به أرقامٌ وأيقوناتٌ في ثلاثين موضعاً — و`warning` يفتح إلى #E0B457
  // فلا يُكتب عليه أبيض (1.9:1).
  test('`warningFill` خلفيّةٌ تحت نصٍّ أبيض أو رسم — لا لون نصٍّ ولا رقمٍ ولا أيقونة', () {
    // العدد لكلّ ملفّ: زاد؟ إن كان خلفيّةً فوقها أبيض فزِده هنا، وإن كان نصّاً أو رقماً أو أيقونة فهو `AppColors.warning`.
    const allowed = <String, (int, String)>{
      'lib/theme/colors.dart': (2, 'تعريفه و`AppTone.solid`'),
      'lib/screens/sales/sales_screen.dart': (1, 'زرّ البيع بالدين'),
      'lib/screens/managers/sheets/add_custom_debt_sheet.dart': (1, 'زرّ «إضافة الدين»'),
      'lib/screens/subscribers/sheets/add_debt_sheet.dart': (1, 'زرّ «إضافة دين»'),
      'lib/screens/subscribers/sheets/el_add_subscriber_sheet.dart': (1, 'خلفيّة الإشعار السفليّ'),
      'lib/screens/subscribers/sheets/pay_fix_sheet.dart': (2, 'زرّا «تصحيح الدفع»'),
      'lib/screens/subscribers/widgets/subscriber_card_v3.dart': (1, 'زرّ «تنبيه المشترك» الممتلئ'),
      'lib/screens/national/national_map_screen.dart': (2, 'علامة الخريطة المختارة: خلفيّتها وحدّها'),
      'lib/screens/reports/deleted_debts_screen.dart': (3, 'زرّ الإضافة وزرّ الشيت وزرّ التأكيد'),
      'lib/screens/network_devices/tower/tower_topology_paint.dart': (1, 'خطّ الوصلة المتوسّطة — رسم'),
      'lib/screens/network_devices/tower/tower_topology_screen.dart': (1, 'دليل ألوان الخطوط — بلون الخطّ نفسه'),
    };
    final word = RegExp(r'\bwarningFill\b');
    final found = <String, int>{};
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      for (final l in entity.readAsLinesSync()) {
        if (l.trimLeft().startsWith('//')) continue;
        final n = word.allMatches(l).length;
        if (n > 0) found.update(entity.path.replaceAll(r'\', '/'), (v) => v + n, ifAbsent: () => n);
      }
    }
    expect(found, {for (final e in allowed.entries) e.key: e.value.$1},
        reason: 'نصٌّ أو رقمٌ أو أيقونة؟ ⇒ AppColors.warning (أو AppTone.warning.fill). خلفيّةٌ تحت أبيض؟ ⇒ حدّث العدد بسببه');
  });

  test('زرّ أسفل النافذة نصّه أبيض ⇒ أصفره `solid`/`warningFill` لا الأصفر الذي يُقرأ به', () {
    final light = RegExp(r'AppColors\.warning\b|(?<!AppTone\.danger)(?<!AppTone\.success)(?<!AppTone\.brand)(?<!AppTone\.info)\.fill\b');
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (!lines[i].contains('SheetFooterBar(') || lines[i].trimLeft().startsWith('//')) continue;
        // وسائطه: حتى يُغلق قوسه
        var depth = 0;
        for (var j = i; j < lines.length; j++) {
          final l = lines[j];
          if (l.trimLeft().startsWith('color:') && light.hasMatch(l)) {
            offenders.add('${entity.path.replaceAll(r'\', '/')}:${j + 1}  ${l.trim()}');
          }
          depth += '('.allMatches(l).length - ')'.allMatches(l).length;
          if (depth <= 0) break;
        }
      }
    }
    expect(offenders, isEmpty, reason: 'الأبيض على الأصفر الفاتح ليلاً 1.9:1 — استعمل tone.solid:\n${offenders.join('\n')}');
  });
}

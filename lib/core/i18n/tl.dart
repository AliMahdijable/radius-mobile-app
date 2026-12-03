// نصوص الواجهة المكتوبة بالكود بالعربيّ — ترجمتها حين تكون لغة التطبيق إنجليزيّة (٣ ديسمبر — المالك: «الترجمه هناك كثير
// من القوائم والازرار تبقى عربي في وضع الاجنبي»).
//
// tl('نصّ') بالعربيّ يرجع النصّ نفسه حرفاً بحرف (لا تغيّر شيء)، وبالإنجليزيّ يرجع ترجمته من [kTlEn] إن وُجدت وإلّا العربيّ.
// الإدراج: tl('عنده {0} مشترك', [n]) = 'عنده $n مشترك' بالضبط — {0} و{1}… تُملأ بالترتيب، والترجمة تحمل الأرقام نفسها.
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'tl_en.dart';

abstract final class AppLang {
  /// 'ar' أو 'en' — يضبطه جذر التطبيق من لغة EasyLocalization قبل بناء الشاشات، وتبديل اللغة عبر [sync].
  static String code = 'ar';

  static bool get english => code == 'en';

  /// يُستدعى من جذر التطبيق في كلّ بناء: إن تغيّرت لغة EasyLocalization يضبط الرمز ثمّ يعيد بناء الواجهة كلّها بعد هذا الإطار
  /// مع حفظ حالتها (الصفحات المفتوحة تبقى) — لأنّ النصوص تُقرأ وقت البناء، والشاشات التي لا تعتمد على اللغة لا تُبنى وحدها.
  static void sync(String languageCode) {
    if (code == languageCode) return;
    code = languageCode;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      void rebuild(Element e) {
        e.markNeedsBuild();
        e.visitChildren(rebuild);
      }

      WidgetsBinding.instance.rootElement?.visitChildren(rebuild);
    });
  }
}

String tl(String ar, [List<Object?> args = const []]) {
  var s = ar;
  if (AppLang.code == 'en') {
    final e = kTlEn[ar];
    if (e != null) s = e;
  }
  return args.isEmpty ? s : _fill(s, args);
}

String _fill(String s, List<Object?> args) {
  final n = s.length;
  final b = StringBuffer();
  var last = 0;
  var i = 0;
  while (i < n) {
    if (s.codeUnitAt(i) == 0x7B) {
      var j = i + 1;
      var v = 0;
      while (j < n) {
        final d = s.codeUnitAt(j);
        if (d < 0x30 || d > 0x39) break;
        v = v * 10 + d - 0x30;
        j++;
      }
      if (j > i + 1 && j < n && s.codeUnitAt(j) == 0x7D && v < args.length) {
        b.write(s.substring(last, i));
        b.write(args[v]);
        i = j + 1;
        last = i;
        continue;
      }
    }
    i++;
  }
  if (last == 0) return s;
  b.write(s.substring(last));
  return b.toString();
}

/// مقارنةُ قيمةٍ قد تكون معروضةً مترجَمة بنصّها العربيّ: صحيحٌ إن ساوته بالعربيّ (بيانات الخادم) أو بترجمته (نصّ واجهة).
bool tlIs(String? v, String ar) => v == ar || (v != null && AppLang.code == 'en' && v == kTlEn[ar]);

Map<String, String>? _back;

/// العكس: نصٌّ معروض (ربّما مترجَم) ⇒ مفتاحه العربيّ إن عُرف، وإلّا كما هو — لمطابقة switch مكتوبٍ بالعربيّ.
String tlAr(String v) {
  if (AppLang.code != 'en') return v;
  final m = _back ??= {for (final e in kTlEn.entries) e.value: e.key};
  return m[v] ?? v;
}

/// سهم «افتح/التالي» في الصفوف: يسارٌ بالعربيّ كما كان حرفاً بحرف، ويمينٌ بالإنجليزيّ.
IconData get tlChevronFwd => AppLang.code == 'en' ? LucideIcons.chevronRight300 : LucideIcons.chevronLeft300;

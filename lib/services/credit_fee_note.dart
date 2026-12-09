import '../core/util/format.dart';
import 'employee_visibility.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «زيادة الآجل» (٩ ديسمبر ٢٠٢٦ — server/creditFee.js؛ المالك: «تنكتب هاي بالتقارير والحركات حتى يفهم الوكيل»): ما أُضيف على سعر
/// تفعيلٍ لأنّه بالدين (آجل أو جزئي) — داخل مبلغ الحركة أصلاً. من وصف الحركة الذي يكتبه الخادم لكلّ الشركات («(زيادة آجل 5000)» لساس
/// فور، و«منه زيادة آجل 5000» لايرث لنك وفايبر اكس والمُضافة). 0 بلاها.
num creditFeeOfDesc(String? desc) {
  final m = RegExp(r'زيادة آجل\s*([0-9][0-9,٬]*)').firstMatch(desc ?? '');
  if (m == null) return 0;
  final n = num.tryParse(m.group(1)!.replaceAll(RegExp('[,٬]'), ''));
  return n != null && n.isFinite && n > 0 ? n : 0;
}

/// «منه زيادة آجل 5,000» — سطرٌ صغير تحت مبلغ الحركة (المبلغ يشملها)؛ null بلاها. «ما يراه الموظّف»: الزيادة من «سعر الباقة» ⇒ لمن
/// أُخفي عنه السعر لا سطر (كنافذة التفعيل: «مخفي»).
String? creditFeeNote(num fee) => fee > 0 && Sees.prices ? tl('منه زيادة آجل {0}', [formatIQD(fee)]) : null;

/// يضمّ سطور «تحت المبلغ» (الكلفة/منها بالدين + الزيادة) — null حين لا شيء.
String? joinNotes(List<String?> xs) {
  final out = [for (final x in xs) if (x != null && x.trim().isNotEmpty) x];
  return out.isEmpty ? null : out.join(' · ');
}

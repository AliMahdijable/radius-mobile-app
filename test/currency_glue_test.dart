import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/util/format.dart';

/// الرقم وعملته بمسافةٍ لاصقة في رسالة واتساب الوكيل اليدويّة (٢١ ديسمبر ٢٠٢٦ — المالك على صورة «الدين الحالي : 40,000» و«IQD»
/// وحدها بالسطر التالي). الحالات نفسها في اختبار الخادم tests/iqd-text.unit.test.js («المسافة اللاصقة»).
void main() {
  const nb = '\u00a0';

  test('«N IQD» و«IQD N» و«N دينار [عراقي]» ⇒ لاصقة (كالخادم حرفاً)', () {
    expect(glueCurrency('🪙 الدين الحالي : 40,000 IQD'), '🪙 الدين الحالي : 40,000${nb}IQD');
    expect(glueCurrency('السعر 45,000 IQD والدين -2,500 IQD'), 'السعر 45,000${nb}IQD والدين -2,500${nb}IQD');
    expect(glueCurrency('IQD 5,000'), 'IQD${nb}5,000');
    expect(glueCurrency('المبلغ IQD  5,000'), 'المبلغ IQD${nb}5,000');
    expect(glueCurrency('45,000 دينار عراقي'), '45,000\u00a0دينار\u00a0عراقي');
    expect(glueCurrency('مبلغ مستحق قدره 35,000 دينار'), 'مبلغ مستحق قدره 35,000\u00a0دينار');
  });

  test('ما ليس مبلغاً كما هو، و«د.ع» باختيار الوكيل (الضيّقة) لا تُمسّ', () {
    for (final s in ['IQDX 5', '5 IQDX', 'العملة IQD', 'دينار عراقي', 'كلّ IQD هنا', 'abcIQD 5', 'مرحباً', '']) {
      expect(glueCurrency(s), s, reason: s);
    }
    expect(glueCurrency('45,000\u202fد.ع'), '45,000\u202fد.ع');
  });

  test('متساوية القوى، ولا موضع كسرٍ بين الرقم والعملة، والتغيير مسافاتٌ وحدها', () {
    final breakAt = RegExp(r'\d[ \t]+IQD|IQD[ \t]+-?\d|\d[ \t]+دينار|دينار[ \t]+عراقي');
    for (final s in ['🪙 الدين الحالي : 40,000 IQD', 'الدين 40,000 IQD\nالانتهاء 2027/01/18', 'IQD 5,000 و 7 IQD', '45,000 دينار عراقي']) {
      final a = glueCurrency(s);
      expect(glueCurrency(a), a, reason: s);
      expect(breakAt.hasMatch(a), isFalse, reason: a);
      expect(a.replaceAll(nb, ' ').replaceAll(RegExp(' +'), ' '), s.replaceAll(RegExp(' +'), ' '), reason: a);
    }
  });

  test('واتساب الوكيل اليدويّ: اللاصقة آخر ما يمرّ به النصّ (بعد صيغة الوكيل)', () {
    final src = File('lib/services/manual_wa_sender.dart').readAsStringSync();
    expect(src.contains('Uri.encodeComponent(glueCurrency(await MsgFormatStore.format(message, companyKey)))'), isTrue);
  });
}

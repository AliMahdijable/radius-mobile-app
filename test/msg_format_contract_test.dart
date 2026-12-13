import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/util/msg_format.dart';

/// «شكل المبالغ والتاريخ» (١٣ ديسمبر): نسخة التطبيق = الخادم حرفاً. العقد `test/fixtures/msg_format_contract.json` مولَّدٌ من
/// server/msgFormat.js نفسه (~/release_work/msg_format_1213/web/gen_contract.js … compact): ٦٠ مُدخلاً منتقًى + ٣٠٠ عشوائيّ ببذرةٍ
/// ثابتة × ١٢ تفضيلاً (null = النصّ كما هو) — والموقع يُقارَن بالعقد نفسه كاملاً (48,720 حالة).
void main() {
  final fx = jsonDecode(File('test/fixtures/msg_format_contract.json').readAsStringSync()) as Map<String, dynamic>;
  final prefs = [
    for (final p in fx['prefs'] as List) MsgFormat(currency: (p as List)[0] as String?, date: p[1] as String?),
  ];
  final cases = [for (final c in fx['cases'] as List) (input: (c as List)[0] as String, outs: c[1] as List)];

  test('العقد: ${cases.length} مُدخلاً × ${prefs.length} تفضيلاً = server/msgFormat.formatText حرفاً', () {
    var n = 0;
    final bad = <String>[];
    for (final c in cases) {
      for (var i = 0; i < prefs.length; i++) {
        final want = (c.outs[i] as String?) ?? c.input;
        final got = formatMsgText(c.input, prefs[i]);
        n++;
        if (got != want && bad.length < 5) bad.add('${jsonEncode(c.input)} ${prefs[i]} ⇒ ${jsonEncode(got)} لا ${jsonEncode(want)}');
      }
    }
    expect(bad, isEmpty);
    expect(n, cases.length * prefs.length);
    expect(cases.length, greaterThanOrEqualTo(360));
  });

  test('المعاينة: عيّنة الخادم بكلّ صيغة = التطبيق', () {
    const sample = 'السعر: 45,000 IQD\nتاريخ الانتهاء: 2027/01/06 12:24 مساءً';
    final s = Map<String, dynamic>.from((fx['previews'] as Map)['sample'] as Map);
    expect(s.length, 6);
    for (final e in s.entries) {
      final p = e.key.split(':');
      expect(formatMsgText(sample, MsgFormat(currency: p[0], date: p[1])), e.value, reason: e.key);
    }
    expect(s['dinar:words'], 'السعر: 45,000 دينار عراقي\nتاريخ الانتهاء: الأربعاء 6 كانون الثاني 2027، 12:24 مساءً');
  });

  test('متساوية القوى: مرّتان = مرّة على كلّ العقد', () {
    for (final c in cases) {
      for (final p in prefs) {
        final once = formatMsgText(c.input, p);
        expect(formatMsgText(once, p), once, reason: '${jsonEncode(c.input)} $p');
      }
    }
  });

  test('msg_format: لم يختر/غريب ⇒ null؛ ويطبّع', () {
    expect(MsgFormat.fromJson(null), isNull);
    expect(MsgFormat.fromJson(const {}), isNull);
    expect(MsgFormat.fromJson(const {'currency': 'usd', 'date': 'iso'}), isNull);
    expect(MsgFormat.fromJson(const {'currency': ' DINAR ', 'date': null}), const MsgFormat(currency: 'dinar'));
    expect(MsgFormat.fromJson(const {'date_fmt': 'words'}), const MsgFormat(date: 'words'));
    expect(formatMsgText('IQD 5,000 — 2027-01-06', null), 'IQD 5,000 — 2027-01-06');
  });

  test('الوصل: «د.ع» ⇒ «دينار عراقي» لـdinar وحدها', () {
    const dinar = MsgFormat(currency: 'dinar');
    expect(receiptCurrencyText('25,000 د.ع', dinar), '25,000 دينار عراقي');
    expect(receiptCurrencyText('25,000 د.ع', const MsgFormat(currency: 'iqd', date: 'words')), '25,000 د.ع');
    expect(receiptCurrencyText('25,000 د.ع', null), '25,000 د.ع');
    expect(receiptCurrencyText('25,000 IQD', dinar), '25,000 IQD', reason: 'عملةٌ اختارها «تصميم الوصل» تبقى');
  });
}

// اختبار نقيّ لنموذج الوصفة (بلا شبكة): المطابقة، فحص القفل، تعمية كلمة السرّ، مسار JSON، والاستخراج إلى الحقول المعروفة.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/net/cpe_recipe.dart';

void main() {
  late CpeRecipe r;
  setUpAll(() {
    final j = jsonDecode(File('test/support/cpe_recipes/tenda_goahead.json').readAsStringSync()) as Map<String, dynamic>;
    r = CpeRecipe.parse(j)!;
  });

  test('تحليل الغلاف: النوع والمورّد والقدرات من الغلاف، والبنية من recipe', () {
    expect([r.id, r.vendor, r.kind, r.supported, r.pwEnc], ['tenda.goahead.base', 'tenda', CpeKind.router, true, 'base64']);
    expect([r.caps.enabled, r.caps.read, r.caps.wifiSet, r.caps.reboot], [true, true, false, false]);
    expect([for (final s in r.reads) (s.as, s.opt)], [('status', false), ('qos', true)]);
    expect(r.maxTries, 1);
  });

  test('التعرّف: GoAhead + 302/تحويل login.html ⇒ نعم؛ غيره ⇒ لا', () {
    expect(r.detect.test(302, {'server': 'GoAhead-Webs', 'location': 'http://h/login.html'}, ''), isTrue);
    expect(r.detect.test(200, {'server': 'GoAhead-Webs'}, ''), isFalse, reason: 'any: لا 302 ولا تحويل');
    expect(r.detect.test(302, {'server': 'lighttpd/1.4.39', 'location': '/login.html'}, ''), isFalse, reason: 'all: ليس GoAhead');
  });

  test('فحص القفل الفارغ ⇒ لا يمنع؛ ومع علامة ⇒ يُطابق', () {
    expect(r.preflight.isEmpty, isTrue);
    final locked = CpeCondSet.fromJson({
      'all': [
        {'in': 'body', 're': 'tooManyErr|locked'}
      ]
    });
    expect(locked.test(200, const {}, 'state: tooManyErr'), isTrue);
    expect(locked.test(200, const {}, 'ok'), isFalse);
  });

  test('تعمية كلمة السرّ: القالب يقودها', () {
    expect(CpePwEnc.encode('base64', 'admin'), base64.encode(utf8.encode('admin')));
    expect(CpePwEnc.encode('md5', 'x'), md5.convert(utf8.encode('x')).toString());
    expect(CpePwEnc.encode('md5b64nonce', 'p', nonce: 'NN'),
        md5.convert(utf8.encode('${base64.encode(utf8.encode('p'))}NN')).toString());
    expect(CpePwEnc.supported.contains('base64'), isTrue);
    expect(CpePwEnc.supported.contains('rsa'), isFalse, reason: 'المشفّر ليس وصفة');
  });

  test('مسار JSON المصغّر: نقاطٌ وفهارس', () {
    final obj = {
      'a': {
        'b': [
          {'c': 7},
          {'c': 9}
        ]
      }
    };
    expect(CpeExtract.jsonPath(obj, r'$.a.b[1].c'), 9);
    expect(CpeExtract.jsonPath(obj, r'$.a.b[5].c'), isNull, reason: 'فهرسٌ خارج الحدود ⇒ null لا كراش');
    expect(CpeExtract.jsonPath(obj, r'$.x.y'), isNull);
  });

  test('الاستخراج إلى الحقول المعروفة من ردّ getStatus حقيقيّ الشكل', () {
    final status = {
      'deviceStastics': {'statusOnlineNumber': '9', 'statusDownSpeed': '294'}, // هكذا يكتبها الجهاز
      'systemInfo': {'wanType': 'pppoe', 'wanConnectTime': '282886'},
      'wanAdvCfg': {'wanSpeedCurrent': '100'}
    };
    final src = {'status': status};
    expect(CpeExtract.first(src, r.extract['clients']), 9);
    expect(CpeExtract.first(src, r.extract['wanType']), 'PPPoE');
    expect(CpeExtract.apply(src, Map<String, dynamic>.from(r.extract['wanLinkMbps'] as Map)), 100);
    expect(CpeExtract.apply(src, Map<String, dynamic>.from(r.extract['wanOnlineSeconds'] as Map)), 282886);
    // حقلٌ مفقود ⇒ null لا صفر
    final miss = {'from': 'status', 'path': r'$.systemInfo.ghost', 'type': 'int'};
    expect(CpeExtract.apply(src, miss), isNull);
  });

  test('تحويل div/map', () {
    final src = {'s': {'t': '2560'}};
    expect(CpeExtract.apply(src, {'from': 's', 'path': r'$.t', 'type': 'int', 'div': 10}), 256);
    expect(CpeExtract.apply({'s': {'m': 'pppoe'}}, {'from': 's', 'path': r'$.m', 'map': {'pppoe': 'PPPoE'}}), 'PPPoE');
  });
}

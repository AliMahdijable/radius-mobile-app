// لغة الوصفات (إصدار ٢) — نقيّةٌ بلا شبكة: القوالب، سلسلة التحويل، حارس الكتابة، التعابير الآمنة، تفكيك الصفحات، الأرقام بوحداتها،
// الاستخراج، والفحص الذي يمنع تشغيل ما لا نفهمه كاملاً.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/net/cpe_recipe.dart';
import 'package:rad_mysvcs/core/net/cpe_recipe_engine.dart' show CpeReading;

const _dir = 'test/support/cpe_recipes';
Map<String, dynamic> _load(String f) => jsonDecode(File('$_dir/$f').readAsStringSync()) as Map<String, dynamic>;
Map<String, dynamic> _copy(Object j) => jsonDecode(jsonEncode(j)) as Map<String, dynamic>;

final _files = [
  for (final d in const ['', 'examples/'])
    for (final f in Directory('$_dir/$d').listSync().whereType<File>())
      if (f.path.endsWith('.json')) '$d${f.uri.pathSegments.last}'
]..sort();

void main() {
  String? Function(String) vars(Map<String, String> m) => (k) => m[k];

  group('القوالب', () {
    final v = vars({'p': 'a b&"<1>', 'u': 'admin', 'tok': 'AB-9_x', 'bad': 'x/../y', 'nl': 'a\nb', 'sp': 'a b', 'up1': '..', 'up2': 'a..b', 'dot': 'v1.2'});
    test('كلّ موضعٍ بترميزه', () {
      expect(CpeTpl.render('x={p}&u={u}', v, esc: CpeEsc.form), 'x=a+b%26%22%3C1%3E&u=admin');
      expect(jsonDecode(CpeTpl.render('{"x":"{p}"}', v, esc: CpeEsc.json)!), {'x': 'a b&"<1>'});
      expect(CpeTpl.render('<x>{p}</x>', v, esc: CpeEsc.xml), '<x>a b&amp;&quot;&lt;1&gt;</x>');
      expect(CpeTpl.render('{p}', v), 'a b&"<1>');
    });
    test('متغيّرٌ غائب أو لا يصلح لموضعه ⇒ لا طلب', () {
      expect(CpeTpl.render('/a/{none}', v, esc: CpeEsc.path), isNull);
      expect(CpeTpl.render('/a;stok={tok}/b', v, esc: CpeEsc.path), '/a;stok=AB-9_x/b');
      for (final k in const ['bad', 'nl', 'sp', 'p', 'up1', 'up2']) {
        expect(CpeTpl.render('/a/{$k}', v, esc: CpeEsc.path), isNull, reason: k);
      }
      expect(CpeTpl.render('/a/{dot}', v, esc: CpeEsc.path), '/a/v1.2');
      expect(CpeTpl.render('A: {nl}', v, esc: CpeEsc.header), isNull, reason: 'لا حقن ترويسة');
      expect(CpeTpl.render('{u:rot13}', v), isNull, reason: 'تحويلٌ مجهول');
    });
    test('التحويل داخل القالب، والأسماء التي يعتمد عليها', () {
      expect(CpeTpl.render('{u:md5|upper|cut:0:8}', v), md5.convert(utf8.encode('admin')).toString().toUpperCase().substring(0, 8));
      expect(CpeTpl.names('{a}{b:hmac-md5:key}{c:md5b64nonce}'), {'a', 'b', 'key', 'c', 'nonce'});
      expect(CpeTpl.blank('/x/{a:md5}/{b}', '1'), '/x/1/1');
      expect(CpeTpl.tokens('{"a":1,"b":{"c":2}}'), isEmpty, reason: 'JSON ليس قالباً');
    });
  });

  group('سلسلة التحويل', () {
    final v = vars({'key': 'Jefe', 'nonce': 'N1'});
    String? run(String s, String chain) => CpePipe.run(s, chain, v);
    test('تجزئاتٌ بقيمها المنشورة', () {
      expect(run('abc', 'md5'), '900150983cd24fb0d6963f7d28e17f72');
      expect(run('abc', 'sha1'), 'a9993e364706816aba3e25717850c26c9cd0d89d');
      expect(run('abc', 'sha256'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(run('abc', 'sha512'), startsWith('ddaf35a193617abacc417349ae204131'));
      expect(run('what do ya want for nothing?', 'hmac-md5:key'), '750c783e6ab0b503eaa86e310a5db738');
      expect(run('what do ya want for nothing?', 'hmac-sha1:key'), 'effcdf6ae5eb2fa2d27416d5f184df9c259a7c79');
      expect(run('what do ya want for nothing?', 'hmac-sha256:key'), '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843');
    });
    test('بايتاتٌ وسلاسل', () {
      expect(run('abc', 'md5raw|base64'), base64.encode(md5.convert(utf8.encode('abc')).bytes));
      expect(run('abc', 'sha1raw|base64'), base64.encode(sha1.convert(utf8.encode('abc')).bytes));
      expect(run('abc', 'sha256raw|hex'), run('abc', 'sha256'));
      expect(run('abc', 'base64'), 'YWJj');
      expect(run('YWJj', 'unbase64'), 'abc');
      expect(run('YWI', 'unbase64'), 'ab', reason: 'بلا حشو');
      expect(run('616263', 'unhex'), 'abc');
      expect(run('abc', 'hex|upper'), '616263');
      expect(run('AbC', 'lower'), 'abc');
      expect(run('abc', 'reverse'), 'cba');
      expect(run('a b/c', 'url'), 'a+b%2Fc');
      expect(run('abcdef', 'cut:1:3'), 'bc');
      expect(run('ab', 'cut:0:9'), 'ab');
      expect(run('ab', 'cut:5:9'), '');
      expect(run('abc', ''), 'abc');
      expect(run('سرّ', 'plain'), 'سرّ');
    });
    test('الأسماء القديمة كما كانت حرفاً', () {
      for (final t in CpePwEnc.supported) {
        expect(run('p@ss', t), CpePwEnc.encode(t, 'p@ss', nonce: 'N1'), reason: t);
      }
    });
    test('ما لا يصلح null، والمجهول يُسمّى', () {
      expect(run('zz', 'unhex'), isNull);
      expect(run('abc', 'unhex'), isNull, reason: 'فرديّ');
      expect(run('!!', 'unbase64'), isNull);
      expect(run('abc', 'hmac-md5:ghost'), isNull);
      expect(run('x' * 9000, 'hex'), isNull, reason: 'أكبر من الحدّ');
      expect(CpePipe.problem('rsa', const {}), contains('rsa'));
      expect(CpePipe.problem('hmac-md5:k', const {}), contains('k'));
      expect(CpePipe.problem('hmac-md5:k', const {'k'}), isNull);
      expect(CpePipe.problem('cut:9:2', const {}), isNotNull);
      expect(CpePipe.problem('cut:x', const {}), isNotNull);
      expect(CpePipe.problem('md5b64nonce', const {}), contains('nonce'));
    });
  });

  group('حارس الكتابة', () {
    test('مسارات القراءة تمرّ', () {
      for (final p in const [
        '/goform/getStatus?modules=internetStatus,deviceStatistics,systemInfo,wanAdvCfg', '/cgi-bin/luci/admin/network/wan/status?detail=1', //
        '/api/misystem/newstatus', '/wifiSetting.asp', '/api/system/settings', '/setup.cgi?todo=status', '/js/offset.js', '/preset/list',
        '/charset', '/dataset.json', '/api/address', '/userRpm/StatusRpm.htm', '/getUploadSpeed', '/power_saver', '/cgi-bin/subset',
      ]) {
        expect(CpeGuard.writes(p), isFalse, reason: p);
      }
      expect(CpeGuard.writes('{"topicurl":"setting/getSysStatusCfg"}'), isFalse);
    });
    test('والكتابة تُعرف منفصلةً وملتصقة', () {
      for (final p in const [
        '/goform/setWifi', '/goform/WifiBasicSet', '/goform/setwifi', '/cgi-bin/wifiset', '/api/set', '/x?action=set', '/saveconfig.cgi', '/goform/SAVE', //
        '/applyChanges', '/api/client/block', '/goform/addStaticRoute', '/delete.asp', '/removeuser', '/commit', '/x/edit', '/SETWIFI',
        '/goform/SysToolReboot', '/fastreboot', '/sysreset.cgi', '/restoredefault', '/firmwareupgrade.cgi', '/RestartWan', '/shutdown', '/factory',
      ]) {
        expect(CpeGuard.writes(p), isTrue, reason: p);
      }
      expect(CpeGuard.writes('{"topicurl":"setting/setWiFiBasicCfg"}'), isTrue);
    });
    test('المُهلك يُرفض حتى بالدخول، والدخول العاديّ لا', () {
      expect(CpeGuard.destructive('/goform/SysToolReboot'), isTrue);
      expect(CpeGuard.destructive('/fastreboot'), isTrue);
      expect(CpeGuard.destructive('/login/reset.cgi'), isTrue);
      expect(CpeGuard.destructive('/preset'), isFalse);
      expect(CpeGuard.destructive('{"topicurl":"setting/setUserLogin"}'), isFalse);
    });
    test('المسار على الجهاز نفسه وحده', () {
      expect(CpeGuard.safePath('/a/b?c=d&e=1'), isTrue);
      for (final p in const ['a', '', '/a/../b', '/x?u=http://evil', '/a b', '/a\r\nHost: x', '/a#b', r'/a\b', 'http://x/']) {
        expect(CpeGuard.safePath(p), isFalse, reason: p);
      }
      expect(CpeGuard.safePath('/${'a' * 1100}'), isFalse);
    });
    test('الترويسات التي تبدّل الاتّصال ممنوعة', () {
      expect(['X-CSRF-Token', 'SOAPAction', 'HNAP_AUTH', 'Authorization', 'Referer'].every(CpeGuard.headerAllowed), isTrue);
      expect(['Host', 'cookie', 'Content-Length', 'Transfer-Encoding', 'a b', 'x:y'].any(CpeGuard.headerAllowed), isFalse);
    });
  });

  group('التعابير النمطيّة', () {
    test('المقبول', () {
      for (final r in const [
        r'login\.html\?[23]', r'key:\s{0,4}["' "'" r']([0-9a-f]{8,64})', r'<td>([^<]{1,40})</td>', r'Uptime[\s\S]{0,200}?(\d{1,9})', r'(?:a|b)+c', //
        r'^abc$', r'too many (?:login )?failures', r'(?<n>\d{1,3})x', r'a(?=b)', r'[^\]]*x', r'\d+\.\d+', r'GoAhead-Webs|Boa/',
      ]) {
        expect(CpeRe.problem(r), isNull, reason: r);
      }
    });
    test('والمُجمِّد أو الناقص يُسمّى', () {
      const bad = {
        '': 'empty', r'(': 'syntax', r'a.*b': 'unbounded any', r'a[\s\S]+b': 'unbounded any', r'a.{0,5000}b': 'span', r'(a+)+b': 'nested', //
        r'(?:\d+x)*y': 'nested', r'(?:a.{0,9}){1,9}b': 'nested', r'(a)\1': 'backreference', r'.{0,99}a': 'starts with any',
        r'a.{0,99}b.{0,99}c.{0,99}d.{0,99}e': 'too many spans', r'x|.{0,50}y': 'starts with any',
      };
      bad.forEach((r, why) => expect(CpeRe.problem(r), contains(why), reason: r));
      expect(CpeRe.problem('a' * 1001), 'too long');
      expect(CpeRe.problem('abc', group: true), 'no group');
      expect(CpeRe.problem('a(bc)', group: true), isNull);
      expect(CpeRe.problem('a(?:bc)', group: true), 'no group');
    });
    test('كلّ تعبيرٍ بوصفاتنا يجيب بسرعة على صفحاتٍ عدائيّة ٢٥٦ ك.ب', () {
      final res = <String>{};
      void walk(Object? x) {
        if (x is Map) {
          x.forEach((k, v) => k == 're' && v is String ? res.add(v) : walk(v));
        } else if (x is List) {
          x.forEach(walk);
        }
      }

      for (final f in _files) {
        walk(_load(f));
      }
      expect(res.length, greaterThan(20));
      for (final r in res) {
        final literal = r.replaceAll(RegExp(r'\\.|[^A-Za-z0-9 :<>"=/]'), ''); // حروف التعبير نفسها مكرّرةً: أسوأ ما يقاربه
        for (final page in [' ' * 262144, '0' * 262144, 'a<' * 131072, if (literal.isNotEmpty) (literal * (262144 ~/ literal.length + 1)).substring(0, 262144)]) {
          final sw = Stopwatch()..start();
          CpeRe.of(r).allMatches(page).length;
          expect(sw.elapsedMilliseconds, lessThan(1500), reason: r);
        }
      }
    });
  });

  group('تفكيك الصفحات', () {
    test('JSON كما هو، وبغلاف، وغيره null', () {
      expect(CpePage.json('{"a":1}'), {'a': 1});
      expect(CpePage.json('cb({"a":[1,2]});'), {'a': [1, 2]});
      expect(CpePage.json(')]}\',\n[1,2]'), [1, 2], reason: 'بادئة منع الخطف');
      expect(CpePage.json('x{"a":1'), isNull, reason: 'مبتور');
      expect(CpePage.json('a}{b'), isNull);
      expect(CpePage.json('<html>'), isNull);
    });
    test('أسطر key=value بصيغها', () {
      expect(CpePage.kv('model=WR840N\r\nvar up = "12:00:01";\nwan.type: pppoe\n# x\nmodel=OTHER\nempty='), {
        'model': 'WR840N', 'up': '12:00:01', 'wan.type': 'pppoe', 'empty': '' //
      });
    });
    const html = '''<html><head><title>R1 &amp; Co</title><style>td{a:b}</style><script>var Uptime = "99";</script></head><body>
<table><tr><td>Protocol</td><td>PPPoE</td></tr>
<tr><td>Connected&nbsp;Time</td><td class="v"><b>3d 04:05:06</b></td></tr>
<tr><td>DNS</td><td></td></tr><tr><td>Gateway</td><td>-</td></tr>
<tr><td><div class="pc">SSID</div><div class="mobile">SSID</div></td><td>Home &lt;5G&gt;</td></tr></table>
<!-- <td>Secret</td><td>1</td> --><p>Clients : 12</p><p>Load</p></body></html>''';
    test('الصفحة بتسمياتها', () {
      final p = CpePage(html);
      expect(p.after(['Protocol']), 'PPPoE');
      expect(p.after(['connected time:']), '3d 04:05:06', reason: 'الحالة و«:» والمسافة الصلبة لا تهمّ');
      expect(p.after(['SSID']), 'Home <5G>', reason: 'التسمية مكرّرةٌ لنسختي الهاتف والحاسبة');
      expect(p.after(['Clients']), '12', reason: 'بسطرٍ واحد');
      expect(p.after(['Ghost', 'Gateway']), '-', reason: 'بدائل التسمية بترتيبها');
      expect(p.after(['DNS']), isNull, reason: 'خانةٌ فارغة ليست تسمية الصفّ التالي');
      expect(p.after(['Load']), isNull);
      expect(p.after(['Uptime']), isNull, reason: 'السكربت ليس نصّاً');
      expect(p.after(['Secret']), isNull, reason: 'ولا التعليق');
      expect(CpePage('a < b <p>x').lines, contains('a < b'));
      expect(CpePage('<script>x').lines, isEmpty);
      expect(CpePage('').after(['x']), isNull);
    });
  });

  group('الأرقام بوحداتها', () {
    test('المُدد', () {
      const t = {
        '90861': 90861, '05:12:32': 18752, '71 Day 05:12:32': 6153152, '3d 4h 5m 6s': 273906, '2 weeks, 1 day': 1296000, '1 hour': 3600, //
        '4天 3小时 2分 1秒': 356521, '12 min': 720, '1 month': 2592000,
      };
      t.forEach((s, n) => expect(CpeNum.seconds(s), n, reason: s));
      expect(CpeNum.seconds('--'), isNull);
      expect(CpeNum.seconds(''), isNull);
    });
    test('الأحجام والسرعات', () {
      expect(CpeNum.bytes('45258676102'), 45258676102);
      expect(CpeNum.bytes('1,024 KB'), 1048576);
      expect(CpeNum.bytes('1.5 GiB'), 1610612736);
      expect(CpeNum.bytes('x'), isNull);
      expect(CpeNum.kbps('866.7 Mbps'), 866700);
      expect(CpeNum.kbps('1 Gbps'), 1000000);
      expect(CpeNum.kbps('100'), isNull, reason: 'بلا وحدة لا يُخمَّن');
    });
  });

  group('الاستخراج', () {
    final src = <String, Object?>{
      'j': {
        'n': '12 users', 'z': 0, 'e': '', 'dash': '-', 'list': [{'on': 1}, {'on': 0}, {'on': 1}], 'm': {'a': {'s': 'up'}, 'b': {'s': 'down'}}, 'rx': '1.5 GB', //
        'neg': '-67 dBm', 'big': 99999,
      },
      'kv': {'model': 'X1', 'Up': '10'},
      't': 'a=1;a=2;host=R7;',
      'h': CpePage('<tr><td>Uptime</td><td>1 day</td></tr>'),
    };
    Object? get(Object spec) => CpeExtract.first(src, spec);
    test('البدائل: قائمةٌ أو items — أوّل ما يُعرف', () {
      final a = {'from': 'j', 'path': r'$.ghost'}, b = {'from': 'j', 'path': r'$.e'}, c = {'from': 'kv', 'key': ['none', 'model']};
      expect(get([a, b, c]), 'X1');
      expect(get({'items': [a, b, c]}), 'X1');
      expect(get({'items': c}), 'X1');
      expect(get({'items': [a, b]}), isNull);
      expect(get([]), isNull);
    });
    test('المجهول null لا صفر، والصفر الحقيقيّ صفر', () {
      expect(get({'from': 'j', 'path': r'$.z', 'type': 'int'}), 0);
      expect(get({'from': 'j', 'path': r'$.dash', 'type': 'int'}), isNull);
      expect(get({'from': 'j', 'path': r'$.e', 'type': 'int'}), isNull);
      expect(get({'from': 'none', 'path': r'$.z', 'type': 'int'}), isNull);
      expect(get({'from': 'j', 'path': r'$.dash', 'not': ['-']}), isNull);
      expect(get({'from': 'j'}), isNull, reason: 'المصدر كلّه ليس قيمة');
      expect(get({'from': 't'}), isNull);
      expect(get({'from': 'j', 'path': r'$.list'}), isNull, reason: 'قائمةٌ ليست قيمة');
    });
    test('الأنواع والحدود', () {
      expect(get({'from': 'j', 'path': r'$.n', 'type': 'int'}), 12);
      expect(get({'from': 'j', 'path': r'$.neg', 'type': 'int'}), -67);
      expect(get({'from': 'j', 'path': r'$.rx', 'type': 'bytes'}), 1610612736);
      expect(get({'from': 'h', 'after': 'Uptime', 'type': 'dur'}), 86400);
      expect(get({'from': 'kv', 'key': 'Up', 'type': 'int', 'mul': 60}), 600);
      expect(get({'from': 'kv', 'key': 'Up', 'type': 'float', 'div': 4}), 2.5);
      expect(get({'from': 'kv', 'key': 'Up', 'type': 'int', 'div': 0}), isNull);
      expect(get({'from': 'j', 'path': r'$.big', 'type': 'int', 'max': 1000}), isNull);
      expect(get({'from': 'j', 'path': r'$.z', 'type': 'int', 'min': 1}), isNull);
    });
    test('العدّ والجمع والتعبير والخريطة', () {
      expect(get({'from': 'j', 'path': r'$.list', 'count': true}), 3);
      expect(get({'from': 'j', 'path': r'$.list', 'count': true, 'where': {'path': r'$.on', 're': '^1\$'}}), 2);
      expect(get({'from': 'j', 'path': r'$.m', 'count': true, 'where': {'path': r'$.s', 're': 'up'}}), 1);
      expect(get({'from': 't', 'count': true, 're': r'a=\d'}), 2);
      expect(get({'from': 'none', 'count': true, 're': r'a=\d'}), isNull, reason: 'صفحةٌ لم تُقرأ ليست صفراً');
      expect(get({'from': 'j', 'path': r'$.ghost', 'count': true}), isNull);
      expect(get({'from': 't', 're': r'host=(\w{1,9})'}), 'R7');
      expect(get({'from': 't', 're': r'ghost=(\w{1,9})'}), isNull);
      expect(get({'sum': [{'from': 'kv', 'key': 'Up', 'type': 'int'}, {'from': 'j', 'path': r'$.ghost'}, {'from': 'j', 'path': r'$.n', 'type': 'int'}], 'type': 'int'}), 22);
      expect(get({'sum': [{'from': 'j', 'path': r'$.ghost'}], 'type': 'int'}), isNull);
      expect(get({'from': 'kv', 'key': 'model', 'map': {'X1': 'Router X1'}}), 'Router X1');
      expect(get({'from': 'kv', 'key': 'model', 'map': {'Y': 'y', '*': 'other'}}), 'other');
      expect(get({'from': 'kv', 'key': 'model', 'map': {'Y': 'y'}}), 'X1');
      expect(get({'from': 'kv', 'key': 'model', 'lower': true, 'trim': true}), 'x1');
    });
    test('القراءة: الحقول المعروفة وحدها، وما خرج عن مداه مجهول', () {
      Map<String, dynamic> k(String key) => {'from': 's', 'key': key};
      final v = CpeReading.of({
        's': {'c': '5000', 'sig': '-61', 'ccq': '101', 'm': 'A\u0007B ', 'w': 'x' * 30, 'up': '77'}
      }, {'clients': k('c'), 'signalDbm': k('sig'), 'ccqPercent': k('ccq'), 'model': k('m'), 'wanType': k('w'), 'uptimeSeconds': k('up'), 'evil': k('c')});
      expect([v.number('clients'), v.number('signalDbm'), v.number('ccqPercent'), v.number('uptimeSeconds')], [null, -61, null, 77]);
      expect([v.text('model'), v.text('wanType'), v.text('evil')], ['AB', '', '']);
      expect(CpeReading.of(const {}, {'clients': k('c')}).isEmpty, isTrue);
    });
  });

  group('الشروط', () {
    const body = '{"a":{"code":3},"s":"up"}';
    bool t(Map<String, dynamic> c) => CpeCondSet.of(c).test(200, const {'server': 'Boa/0.94'}, body);
    test('المداخل كلّها', () {
      expect(t({'in': 'status', 'eq': 200}), isTrue);
      expect(t({'in': 'header:Server', 're': '^boa'}), isTrue);
      expect(t({'in': 'header:location', 're': r'^$'}), isTrue, reason: 'ترويسةٌ غائبة');
      expect(t({'in': r'json:$.a.code', 'eq': 3}), isTrue);
      expect(t({'in': r'json:$.b', 're': '.'}), isFalse);
      expect(t({'in': 'body:hash', 're': '^${sha256.convert(utf8.encode(body))}\$'}), isTrue);
      expect(t({'in': 'cookie', 're': '.'}), isFalse, reason: 'مدخلٌ مجهول لا يطابق');
    });
    test('all وany وnone معاً', () {
      final c = {'all': [{'in': 'status', 'eq': 200}], 'any': [{'in': 'body', 're': 'zzz'}, {'in': 'body', 're': 'up'}], 'none': [{'in': 'body', 're': 'locked'}]};
      expect(t(c), isTrue);
      expect(CpeCondSet.of(c).test(200, const {}, '$body locked'), isFalse);
      expect(CpeCondSet.of(c).test(200, const {}, 'x'), isFalse);
      expect(CpeCondSet.of(null).isEmpty && CpeCondSet.of(const {}).isEmpty, isTrue);
    });
  });

  group('فحص الوصفة', () {
    late Map<String, dynamic> base;
    setUp(() => base = _load('examples/cudy_luci.json'));
    List<String> problems(void Function(Map<String, dynamic> recipe) change) {
      final j = _copy(base);
      change(j['recipe'] as Map<String, dynamic>);
      return CpeRecipe.parse(j)?.problems ?? const ['does not parse'];
    }

    test('كلّ وصفةٍ بالمستودع سليمة، وبأسماء حقولٍ معروفة', () {
      expect(_files.length, greaterThanOrEqualTo(5));
      for (final f in _files) {
        final j = _load(f);
        final r = CpeRecipe.parse(j)!;
        expect(r.problems, isEmpty, reason: f);
        final known = {...CpeReading.numbers.keys, ...CpeReading.texts.keys};
        expect(r.extract.keys.where((k) => !known.contains(k)), isEmpty, reason: '$f: حقلٌ لا يعرضه التطبيق');
        expect(r.caps.enabled, !f.startsWith('examples/'), reason: '$f: الأمثلة مطفأة');
      }
    });

    test('لغة هذه النسخة ٢ وخمسة عشر طلباً — رقمان متّفقٌ عليهما مع الخادم، والأحدث يُتجاهَل', () {
      expect([kCpeEngine, kCpeMaxRequests], [2, 15]);
      expect(problems((r) => r['engine'] = 3), ['needs engine 3']);
      for (final e in const [1, 2]) {
        expect(problems((r) => r['engine'] = e), isEmpty, reason: '$e');
      }
    });

    test('كلّ سببٍ يمنع التشغيل يُسمّى', () {
      final cases = <String, void Function(Map<String, dynamic> r)>{
        'needs engine': (r) => r['engine'] = kCpeEngine + 1,
        'unknown key recipe.steps': (r) => r['steps'] = [],
        'unknown key login.retry': (r) => r['login']['retry'] = 3,
        'unknown key read.timeout': (r) => r['read'][0]['timeout'] = 1,
        'unknown key detect.maybe': (r) => r['detect']['maybe'] = [],
        'unknown key preflight.wait': (r) => r['preflight']['wait'] = 1,
        'unknown key extract.model.default': (r) => r['extract']['model']['default'] = 'x',
        'preflight meaning': (r) => r['preflight']['meaning'] = 'gone',
        'preflight without conditions': (r) => r['preflight'] = {'meaning': 'locked', 'get': '/'},
        'port 22': (r) => r['base']['port'] = 22,
        'input cookie': (r) => r['detect']['any'] = [{'in': 'cookie', 're': 'abcd'}, {'in': 'body', 're': 'Cudy'}],
        'probe without conditions': (r) => r['detect']['probe'] = {'get': '/x'},
        'probe path template': (r) => r['detect']['probe']['get'] = '/x/{now}',
        'detect too wide': (r) => r['detect'] = {'all': [{'in': 'status', 'eq': 200}]},
        'login type digest': (r) => r['login']['type'] = 'digest',
        'login path': (r) => r['login']['post'] = '/a/../b',
        'login writes': (r) => r['login']['post'] = '/goform/SysToolReboot',
        'login body uses {ghost}': (r) => r['login']['body'] = 'x={ghost}',
        'let h uses {late}': (r) => r['login']['let'][1]['t'] = '{late}{token}',
        'let name p': (r) => r['login']['let'][0]['v'] = 'p',
        'transform rsa': (r) => r['login']['let'][0]['enc'] = 'rsa',
        'var salt source': (r) => r['login']['pre'][0]['vars']['salt'] = {'def': 'x'},
        'no group': (r) => r['login']['pre'][0]['vars']['salt'] = {'re': 'salt'},
        'login header Host': (r) => r['login']['h'] = {'Host': 'x'},
        'login ct yaml': (r) => r['login']['ct'] = 'yaml',
        'reject': (r) => r['login']['reject'] = 'x',
        'read path': (r) => r['read'][0]['get'] = '//x y',
        'read writes': (r) => r['read'][0]['get'] = '/goform/setWifi',
        'read secret in path': (r) => r['read'][0]['get'] = '/x?p={p}',
        'read method': (r) => r['read'][0]['m'] = 'PUT',
        'read fmt yaml': (r) => r['read'][0]['fmt'] = 'yaml',
        'nothing to read': (r) => r['read'] = [],
        'nothing to extract': (r) => r['extract'] = {},
        'extract.model from ghost': (r) => r['extract']['model']['from'] = 'ghost',
        'extract.model does not fit html': (r) => r['extract']['model'] = {'from': 'home', 'path': r'$.a'},
        'extract.model type': (r) => r['extract']['model']['type'] = 'date',
        'extract.model regex': (r) => r['extract']['model']['re'] = 'a(.*)b',
        'extract.model regex no group': (r) => r['extract']['model']['re'] = 'WR[0-9]+',
        'logout path': (r) => r['logout'] = {'get': '/admin/bye'},
        'requests': (r) => r['read'] = [for (var i = 0; i < 12; i++) {'get': '/a$i', 'as': i == 0 ? 'wan' : (i == 1 ? 'devs' : (i == 2 ? 'wifi' : 'home')), 'fmt': 'html'}],
      };
      cases.forEach((why, change) => expect(problems(change).join(' · '), contains(why), reason: why));
      expect(problems((_) {}), isEmpty);
    });

    test('كلمة السرّ لا تُجرَّب إلّا على جهازٍ سُمّي: شرطٌ يصدق على أيّ صفحةٍ لا يكفي', () {
      List<String> on(Map<String, dynamic> d) => problems((r) => r['detect'] = d);
      const wide = [
        {'any': [{'in': 'body', 're': 'Cudy'}, {'in': 'status', 'eq': 200}]}, // بديلٌ واسعٌ واحد يفتحها كلّها
        {'all': [{'in': 'body', 're': '<a>'}]}, // حرفٌ أو ثلاثة ليست اسماً
        {'all': [{'in': 'body', 're': 'abc'}]},
        {'all': [{'in': 'body', 're': r'.{4,9}'}]},
        {'none': [{'in': 'body', 're': 'Tenda'}]},
      ];
      for (final d in wide) {
        expect(on(d).join(), contains('detect too wide'), reason: '$d');
      }
      const good = [
        {'any': [{'in': 'body', 're': 'Cudy'}, {'in': 'header:x-powered-by', 're': 'WR3000'}]},
        {'all': [{'in': 'status', 'eq': 200}, {'in': 'header:server', 're': 'Cudy'}]},
        {'all': [{'in': 'status', 'eq': 200}], 'probe': {'get': '/info', 'all': [{'in': 'body', 're': 'Cudy'}]}},
      ];
      for (final d in good) {
        expect(on(d), isEmpty, reason: '$d');
      }
    });

    test('الكتابة تُعرف من جسم الطلب كما من مساره', () {
      Map<String, dynamic> post(Object body) => {'post': '/cgi/get', 'body': body, 'as': 'wan', 'fmt': 'html'};
      expect(problems((r) => r['read'][0] = post('get=status')), isEmpty);
      for (final body in ['action=reboot', 'topic=setWifiCfg', {'method': 'factoryReset'}]) {
        expect(problems((r) => r['read'][0] = post(body)).join(), contains('read writes'), reason: '$body');
      }
    });

    test('سرٌّ محسوبٌ من كلمة السرّ سرٌّ مثلها', () {
      expect(problems((r) => r['read'][0]['get'] = '/x?h={h}').join(), contains('secret in path'));
      expect(problems((r) => r['read'][0]['get'] = '/x?t={token}'), isEmpty, reason: 'رمز الجلسة من الجهاز ليس سرّاً');
      expect(problems((r) {
        (r['login']['let'] as List).add({'v': 'sig', 't': '{token}', 'enc': 'hmac-md5:p'});
        r['read'][0]['get'] = '/x?s={sig}';
      }).join(), contains('secret in path'), reason: 'كلمة السرّ مفتاحُ التوقيع');
    });

    test('الخروج: loginOut وlogoff نعم، وبصحبة ريبوت لا', () {
      expect(problems((r) => r['logout'] = {'post': '/goform/loginOut', 'body': 'action=loginout'}), isEmpty);
      expect(problems((r) => r['logout'] = {'get': '/cgi/logoff'}), isEmpty);
      expect(problems((r) => r['logout'] = {'get': '/cgi/LogOut'}), isEmpty);
      expect(problems((r) => r['logout'] = {'get': '/user/sign-out'}), isEmpty);
      expect(problems((r) => r['logout'] = {'post': '/x', 'body': {'method': 'logout'}}), isEmpty);
      expect(problems((r) => r['logout'] = {'get': '/logout?then=reboot'}).join(), contains('logout path'));
    });

    test('الإشارة والضجيج وCCQ من راديو وحده: بها يُحكم على اتّصال المشترك، وإشارة راوترٍ إلى هاتفٍ ليست إشارته', () {
      List<String> on(String kind, String field) => CpeRecipe.parse({
            'id': 'mini.one', 'rev': 1, 'kind': kind, 'vendor': 'mini', 'caps': {'enabled': true, 'read': true}, //
            'recipe': {
              'engine': 2,
              'detect': {'all': [{'in': 'body', 're': 'MiniRouter'}]},
              'login': {'type': 'none'},
              'read': [{'get': '/st', 'as': 'st'}],
              'extract': {field: {'from': 'st', 'path': r'$.n', 'type': 'int'}},
            }
          })!.problems;
      for (final f in ['signalDbm', 'noiseFloorDbm', 'ccqPercent']) {
        expect(on('router', f), ['extract.$f needs radio']);
        expect(on('radio', f), isEmpty, reason: f);
      }
      expect(on('router', 'clients'), isEmpty);
    });

    test('وصفةٌ تالفة أو بلا معرّف لا تُشغَّل ولا ترمي', () {
      expect(CpeRecipe.parse({'recipe': {'read': 'x'}}), isNull);
      expect(CpeLint.of({'recipe': {'login': {'pre': 'x'}}}), isNotEmpty);
      final j = _copy(base)..remove('id');
      expect(CpeRecipe.parse(j)!.problems, contains('id'));
    });
  });

  group('غلاف الخادم', () {
    test('الفحص قبل الدخول بشكل الخادم: واحدةٌ أو قائمة أو كتلة أو {}', () {
      final j = _load('tenda_goahead.json');
      List<CpePageCheck> gates(Object? pf) => CpeRecipe.parse(_copy(j)..['recipe']['preflight'] = pf)!.gates;
      expect(gates(<String, dynamic>{}), isEmpty);
      expect(gates(null), isEmpty);
      final one = gates({'meaning': 'locked', 're': 'tooManyErr|locked'}).single;
      expect([one.path, one.busy, one.when.test(200, const {}, 'x locked')], ['/', false, true]);
      final two = gates([
        {'meaning': 'locked', 're': 'lock', 'get': '/login.html'},
        <String, dynamic>{},
        {'meaning': 'busy', 'in': 'header:location', 're': r'\?2'}
      ]);
      expect([for (final g in two) (g.path, g.busy)], [('/login.html', false), ('/', true)]);
      expect(two[1].when.test(302, const {'location': '/login.html?2'}, ''), isTrue);
      expect(two[1].when.test(302, const {}, '?2'), isFalse, reason: 'ينظر حيث قالت الوصفة');
      final block = gates({'all': [{'in': 'body', 're': 'locked'}]}).single;
      expect(block.when.test(200, const {}, 'locked'), isTrue);
      for (final pf in [{'meaning': 'locked', 're': 'lock'}, [{'meaning': 'busy', 're': 'busy', 'in': 'body'}], <String, dynamic>{}]) {
        expect(CpeRecipe.parse(_copy(j)..['recipe']['preflight'] = pf)!.problems, isEmpty, reason: '$pf');
      }
    });

    test('الدخول بـget أو post أو p، والجسم كائن JSON', () {
      final j = _load('tenda_goahead.json');
      CpeStep login(Map<String, dynamic> x) => CpeRecipe.parse(_copy(j)..['recipe']['login'] = x)!.loginStep!;
      expect([login({'get': '/a'}).method, login({'post': '/a'}).method, login({'p': '/a'}).method, login({'p': '/a', 'm': 'get'}).method], ['GET', 'POST', 'POST', 'GET']);
      final s = login({'post': '/a', 'body': {'cmd': 100, 'pw': '{p:md5}'}});
      expect([s.ct, jsonDecode(s.body!)], ['json', {'cmd': 100, 'pw': '{p:md5}'}]);
    });

    test('القدرات والنوع والمورّد من الغلاف', () {
      final r = CpeRecipe.parse(_load('examples/xiaomi_miwifi.json'))!;
      expect([r.kind, r.vendor, r.caps.enabled, r.engine, r.tls, r.probe!.path, r.loginType], [CpeKind.router, 'xiaomi', false, 2, false, '/cgi-bin/luci/api/xqsystem/init_info', 'form']);
      final bare = _load('tenda_goahead.json');
      (bare['recipe'] as Map).remove('engine');
      expect(CpeRecipe.parse(bare)!.engine, 1, reason: 'وصفةٌ بلا رقم إصدار = الأولى');
    });
  });
}

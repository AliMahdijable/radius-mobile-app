import 'dart:convert';

import 'package:crypto/crypto.dart';

/// «وصفة» قارئ جهازٍ عامّة (بيانات لا كود) — تنزل من الخادم، فنوعٌ جديد لا يحتاج تحديث تطبيق (الكاشف، ٢٦ ديسمبر).
/// هذا الملفّ **نقيٌّ بلا شبكة**: النموذج والمطابقة وتعمية كلمة السرّ والاستخراج — يشغّلها [CpeRecipeEngine] (الملفّ الآخر) عبر DeviceNet.
/// ⛔ التعمية المدعومة بسيطةٌ فقط (plain/base64/md5/sha256 وتركيبها بـnonce)؛ العائلات المشفّرة (RSA/AES/TDDP) تبقى قرّاء Dart.

/// نوع الجهاز الذي تعرضه الوصفة — يقود العرض بلا قائمة مورّدين مكتّبة بالكود (نوعٌ جديد = لا تغيير تطبيق).
enum CpeKind { router, radio, ont, other }

CpeKind _kind(String? s) => switch (s) {
      'router' => CpeKind.router,
      'radio' => CpeKind.radio,
      'ont' => CpeKind.ont,
      _ => CpeKind.other,
    };

/// قدرات العائلة كما يسمح بها الخادم (الكتابة مغلقةٌ افتراضاً حتى تحقّقٍ حيّ).
class CpeCaps {
  const CpeCaps({this.enabled = true, this.read = true, this.wifiShow = false, this.wifiSet = false, this.reboot = false});
  final bool enabled, read, wifiShow, wifiSet, reboot;
  factory CpeCaps.fromJson(Map<String, dynamic>? j) => j == null
      ? const CpeCaps()
      : CpeCaps(
          enabled: j['enabled'] != false,
          read: j['read'] != false,
          wifiShow: j['wifi_show'] == true,
          wifiSet: j['wifi_set'] == true,
          reboot: j['reboot'] == true,
        );
}

/// شرطٌ واحد على ردّ: أين ننظر (status · header:<name> · body · body:hash) وكيف (eq رقم، أو re تعبيرٌ نمطيّ).
class CpeCond {
  const CpeCond({required this.inp, this.re, this.eq});
  final String inp;
  final String? re;
  final int? eq;
  factory CpeCond.fromJson(Map<String, dynamic> j) => CpeCond(inp: '${j['in']}', re: j['re'] as String?, eq: (j['eq'] as num?)?.toInt());

  /// قيمة المدخل من ردٍّ مُفكّك.
  static String _pick(String inp, int status, Map<String, String> headers, String body) {
    if (inp == 'status') return '$status';
    if (inp == 'body') return body;
    if (inp == 'body:hash') return sha256.convert(utf8.encode(body)).toString();
    if (inp.startsWith('header:')) return headers[inp.substring(7).toLowerCase()] ?? '';
    return '';
  }

  bool test(int status, Map<String, String> headers, String body) {
    final v = _pick(inp, status, headers, body);
    if (eq != null) return int.tryParse(v.trim()) == eq;
    if (re != null) return RegExp(re!, caseSensitive: false).hasMatch(v);
    return v.isNotEmpty;
  }
}

/// كتلة تعرّف/قفل: كلّ `all` وأيّ `any`.
class CpeCondSet {
  const CpeCondSet({this.all = const [], this.any = const []});
  final List<CpeCond> all, any;
  factory CpeCondSet.fromJson(Map<String, dynamic>? j) => j == null
      ? const CpeCondSet()
      : CpeCondSet(
          all: [for (final c in (j['all'] as List? ?? const [])) CpeCond.fromJson(Map<String, dynamic>.from(c as Map))],
          any: [for (final c in (j['any'] as List? ?? const [])) CpeCond.fromJson(Map<String, dynamic>.from(c as Map))],
        );
  bool get isEmpty => all.isEmpty && any.isEmpty;
  bool test(int status, Map<String, String> headers, String body) {
    for (final c in all) {
      if (!c.test(status, headers, body)) return false;
    }
    if (any.isNotEmpty && !any.any((c) => c.test(status, headers, body))) return false;
    return true;
  }
}

/// تعمية كلمة السرّ البسيطة (لا RSA/AES). nonce = قيمةٌ تُجلب قبل الدخول (md5b64nonce).
class CpePwEnc {
  static String encode(String type, String pw, {String? nonce}) {
    switch (type) {
      case 'plain':
        return pw;
      case 'base64':
        return base64.encode(utf8.encode(pw));
      case 'md5':
        return md5.convert(utf8.encode(pw)).toString();
      case 'sha256':
        return sha256.convert(utf8.encode(pw)).toString();
      case 'md5b64':
        return md5.convert(utf8.encode(base64.encode(utf8.encode(pw)))).toString();
      case 'md5b64nonce':
        return md5.convert(utf8.encode('${base64.encode(utf8.encode(pw))}${nonce ?? ''}')).toString();
      default:
        return pw;
    }
  }

  static const supported = {'plain', 'base64', 'md5', 'sha256', 'md5b64', 'md5b64nonce'};
}

/// مسار JSON مصغّر (`$.a.b[0]`) على كائنٍ مُفكّك، أو regex بمجموعةٍ واحدة على نصّ. ثمّ تحويلاتٌ بسيطة.
class CpeExtract {
  /// يقرأ من مصدرٍ مُسمّى (json مُفكّك أو نصّ). spec: {from, path|re, type, div, mul, map, ...}.
  static Object? apply(Map<String, Object?> sources, Map<String, dynamic> spec) {
    final src = sources['${spec['from']}'];
    Object? v;
    if (spec['path'] != null && src is Map) {
      v = jsonPath(src, '${spec['path']}');
    } else if (spec['path'] != null && src is List) {
      v = jsonPath(src, '${spec['path']}');
    } else if (spec['re'] != null && src is String) {
      final m = RegExp('${spec['re']}', caseSensitive: false).firstMatch(src);
      v = m != null && m.groupCount >= 1 ? m.group(1) : null;
    }
    return _transform(v, spec);
  }

  static Object? _transform(Object? v, Map<String, dynamic> spec) {
    if (v == null) return null;
    var s = v is String ? v : '$v';
    if (spec['trim'] == true) s = s.trim();
    if (spec['lower'] == true) s = s.toLowerCase();
    if (spec['map'] is Map) {
      final m = Map<String, dynamic>.from(spec['map'] as Map);
      if (m.containsKey(s)) return m[s];
    }
    final type = spec['type'];
    if (type == 'int' || type == 'float') {
      var n = v is num ? v.toDouble() : double.tryParse(s.replaceAll(RegExp(r'[^0-9.\-]'), ''));
      if (n == null) return null;
      if (spec['div'] is num) n = n / (spec['div'] as num);
      if (spec['mul'] is num) n = n * (spec['mul'] as num);
      return type == 'int' ? n.round() : n;
    }
    return s;
  }

  /// `$.a.b[0]` — نقاطٌ وفهارس. يبدأ بـ`$` اختياريّاً.
  static Object? jsonPath(Object? root, String path) {
    var cur = root;
    final clean = path.startsWith(r'$') ? path.substring(1) : path;
    for (final raw in clean.split('.')) {
      if (raw.isEmpty) continue;
      final m = RegExp(r'^([^\[\]]*)((?:\[\d+\])*)$').firstMatch(raw);
      if (m == null) return null;
      final key = m.group(1)!;
      if (key.isNotEmpty) {
        if (cur is Map && cur.containsKey(key)) {
          cur = cur[key];
        } else {
          return null;
        }
      }
      for (final idx in RegExp(r'\[(\d+)\]').allMatches(m.group(2) ?? '')) {
        final i = int.parse(idx.group(1)!);
        if (cur is List && i < cur.length) {
          cur = cur[i];
        } else {
          return null;
        }
      }
    }
    return cur;
  }
}

/// الوصفة كاملةً (بياناتٌ من الخادم).
class CpeRecipe {
  CpeRecipe({
    required this.id,
    required this.rev,
    required this.kind,
    required this.vendor,
    required this.label,
    required this.prio,
    required this.detect,
    required this.preflight,
    required this.login,
    required this.read,
    required this.extract,
    required this.caps,
    required this.maxTries,
    required this.raw,
  });

  final String id;
  final int rev;
  final CpeKind kind;
  final String vendor;
  final String label;
  final int prio;
  final CpeCondSet detect;
  final CpeCondSet preflight; // يُقرأ قبل الدخول: مطابقته ⇒ مقفول/مشغول ⇒ لا دخول
  final Map<String, dynamic>? login; // null ⇒ قراءةٌ بلا دخول
  final List<Map<String, dynamic>> read;
  final Map<String, dynamic> extract;
  final CpeCaps caps;
  final int maxTries;
  final Map<String, dynamic> raw;

  /// اسم التعمية من قالب جسم الدخول: `{p}`=plain · `{p:md5}` · `{p:base64}` … (القالب يقود التعمية، لا حقلٌ منفصل).
  static final _pwTok = RegExp(r'\{p(?::([a-z0-9]+))?\}');
  String? get pwEnc {
    final body = login == null ? null : '${login!['body'] ?? ''}';
    if (body == null) return null;
    final m = _pwTok.firstMatch(body);
    if (m == null) return login!['type'] == 'none' ? null : 'plain';
    return m.group(1) ?? 'plain';
  }

  /// هل كلّ ما تطلبه الوصفة مدعومٌ بهذا الإصدار؟ (تعميةٌ معروفة فقط) — وإلّا تُتجاهَل بأمان (العائلات المشفّرة قرّاء Dart).
  bool get supported {
    final enc = pwEnc;
    return enc == null || CpePwEnc.supported.contains(enc);
  }

  /// يقبل غلاف الجلب `{id, rev, kind, vendor, caps, recipe:{detect, login, read, extract, …}}` — القدرات والنوع والمورّد من الغلاف
  /// (الخادم يملكها، لا الوصفة)، وبقيّة البنية من `recipe` (أو من الجذر مباشرةً للاختبارات).
  static CpeRecipe? parse(Map<String, dynamic> j) {
    try {
      final b = j['recipe'] is Map ? Map<String, dynamic>.from(j['recipe'] as Map) : j;
      final login = b['login'] is Map ? Map<String, dynamic>.from(b['login'] as Map) : null;
      return CpeRecipe(
        id: '${j['id'] ?? b['id']}',
        rev: (j['rev'] as num?)?.toInt() ?? (b['rev'] as num?)?.toInt() ?? 1,
        kind: _kind('${j['kind'] ?? b['kind']}'),
        vendor: '${j['vendor'] ?? b['vendor'] ?? 'other'}',
        label: '${j['label'] ?? b['label'] ?? j['vendor'] ?? b['vendor'] ?? ''}',
        prio: (b['detect'] is Map ? (b['detect']['prio'] as num?)?.toInt() : null) ?? 50,
        detect: CpeCondSet.fromJson(b['detect'] is Map ? Map<String, dynamic>.from(b['detect'] as Map) : null),
        preflight: CpeCondSet.fromJson(b['preflight'] is Map ? Map<String, dynamic>.from(b['preflight'] as Map) : null),
        login: login,
        read: [for (final r in (b['read'] as List? ?? const [])) Map<String, dynamic>.from(r as Map)],
        extract: b['extract'] is Map ? Map<String, dynamic>.from(b['extract'] as Map) : const {},
        caps: CpeCaps.fromJson(j['caps'] is Map ? Map<String, dynamic>.from(j['caps'] as Map) : null),
        maxTries: (login?['max_tries'] as num?)?.toInt() ?? 1,
        raw: j,
      );
    } catch (_) {
      return null;
    }
  }
}

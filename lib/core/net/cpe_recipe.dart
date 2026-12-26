import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'cpe_recipe_text.dart';

export 'cpe_recipe_text.dart';

/// «وصفة» قارئ جهازٍ عامّة (بيانات لا كود) — تنزل من الخادم، فنوعٌ جديد لا يحتاج تحديث تطبيق (الكاشف، ٢٦ ديسمبر).
/// هذا الملفّ **نقيٌّ بلا شبكة**: النموذج والمطابقة وفحص الوصفة والاستخراج — يشغّلها [CpeRecipeEngine] (الملفّ الآخر) عبر DeviceNet،
/// والنصوص (القوالب، سلسلة التحويل، تفكيك الصفحة) في `cpe_recipe_text.dart`.
///
/// ## لغة الوصفة (إصدار [kCpeEngine])
/// - `detect`: شروطٌ على ردّ `/` بلا دخول (`all`/`any`/`none`)، و`probe` اختياريّ: صفحةٌ ثانية تفصل عائلتين يتشابه أوّلهما.
/// - `preflight`: صفحةٌ (الافتراض `/`) تُقرأ قبل الدخول؛ مطابقتها (`meaning`: locked أو busy) ⇒ لا دخول. واحدةٌ أو قائمة.
/// - `login`: `pre` (طلباتٌ تلتقط متغيّرات)، `let` (متغيّراتٌ محسوبة)، الطلب نفسه، ثمّ `ok`/`reject`/`busy`/`locked`، و`max_tries`.
/// - `read`: خطواتٌ تُسمّى (`as`) بصيغة `json`/`text`/`html`/`kv`؛ `opt` لا يُسقط القراءة إن غابت. `logout` بعدها.
/// - `extract`: حقولٌ معروفة وحدها (القائمة في المحرّك) — من مسار JSON، أو مفتاح، أو تسميةٍ بصفحة، أو تعبيرٍ نمطيّ،
///   و`{"items":[…]}` بدائل: أوّل ما يُعرف منها.
///
/// ⛔ الوصفة تُشغَّل كاملةً أو لا تُشغَّل: مفتاحٌ لا نعرفه، أو إصدارٌ أعلى، أو تحويلٌ مجهول، أو مسار كتابة ⇒ [CpeRecipe.problems] ⇒ تُتجاهَل.
/// ⛔ التعمية المدعومة بسيطةٌ فقط (تجزئةٌ وbase64 وhmac)؛ العائلات المشفّرة (RSA/AES/TDDP) تبقى قرّاء Dart.

/// إصدار لغة الوصفات الذي يفهمه هذا التطبيق. وصفةٌ كُتبت لإصدارٍ أعلى (`engine`) تُتجاهَل بأمان — فلا تكسر وصفاتُ الغد نسخةَ اليوم.
const kCpeEngine = 2;

/// أكثر ما يُطلب من جهازٍ في قراءةٍ واحدة (الدخول وما قبله، والقراءات، والخروج).
const kCpeMaxRequests = 15;

/// نوع الجهاز الذي تعرضه الوصفة — يقود العرض بلا قائمة مورّدين مكتّبة بالكود (نوعٌ جديد = لا تغيير تطبيق).
enum CpeKind { router, radio, ont, other }

CpeKind _kind(String? s) => switch (s) {
      'router' => CpeKind.router,
      'radio' => CpeKind.radio,
      'ont' => CpeKind.ont,
      _ => CpeKind.other,
    };

Map<String, dynamic>? _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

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

/// شرطٌ واحد على ردّ: أين ننظر (status · header:<name> · body · body:hash · json:<path>) وكيف (eq رقم، أو re تعبيرٌ نمطيّ).
class CpeCond {
  const CpeCond({required this.inp, this.re, this.eq});
  final String inp;
  final String? re;
  final int? eq;
  factory CpeCond.fromJson(Map<String, dynamic> j) => CpeCond(inp: '${j['in']}', re: j['re'] as String?, eq: (j['eq'] as num?)?.toInt());

  static bool knownInput(String s) =>
      s == 'status' || s == 'body' || s == 'body:hash' || (s.startsWith('header:') && s.length > 7) || (s.startsWith('json:') && s.length > 5);

  /// قيمة المدخل من ردٍّ مُفكّك.
  static String _pick(String inp, int status, Map<String, String> headers, String body) {
    if (inp == 'status') return '$status';
    if (inp == 'body') return body;
    if (inp == 'body:hash') return sha256.convert(utf8.encode(body)).toString();
    if (inp.startsWith('header:')) return headers[inp.substring(7).toLowerCase()] ?? '';
    if (inp.startsWith('json:')) {
      final v = CpeExtract.jsonPath(CpePage.json(body), inp.substring(5));
      return v == null ? '' : '$v';
    }
    return '';
  }

  bool test(int status, Map<String, String> headers, String body) {
    final v = _pick(inp, status, headers, body);
    if (eq != null) return int.tryParse(v.trim()) == eq;
    if (re != null) return CpeRe.of(re!).hasMatch(v);
    return v.isNotEmpty;
  }
}

/// كتلة تعرّف/قفل: كلّ `all`، وأيّ `any`، ولا واحد من `none`.
class CpeCondSet {
  const CpeCondSet({this.all = const [], this.any = const [], this.none = const []});
  final List<CpeCond> all, any, none;
  static List<CpeCond> _list(Object? v) => [for (final c in (v as List? ?? const [])) CpeCond.fromJson(Map<String, dynamic>.from(c as Map))];
  factory CpeCondSet.fromJson(Map<String, dynamic>? j) =>
      j == null ? const CpeCondSet() : CpeCondSet(all: _list(j['all']), any: _list(j['any']), none: _list(j['none']));

  /// شرطٌ واحد (`{in, re}`) أو كتلةٌ كاملة (`{all, any, none}`) — لحقول نتيجة الدخول.
  factory CpeCondSet.of(Object? spec) {
    final j = _map(spec);
    if (j == null) return const CpeCondSet();
    return j.containsKey('in') ? CpeCondSet(all: [CpeCond.fromJson(j)]) : CpeCondSet.fromJson(j);
  }

  bool get isEmpty => all.isEmpty && any.isEmpty && none.isEmpty;
  bool test(int status, Map<String, String> headers, String body) {
    for (final c in all) {
      if (!c.test(status, headers, body)) return false;
    }
    if (any.isNotEmpty && !any.any((c) => c.test(status, headers, body))) return false;
    return !none.any((c) => c.test(status, headers, body));
  }
}

/// صفحةٌ بشروطها (`detect.probe` و`preflight`): أيّ مسارٍ يُقرأ وماذا يعني أن يطابق.
class CpePageCheck {
  const CpePageCheck(this.path, this.when, {this.busy = false});
  final String path;
  final CpeCondSet when;

  /// لفحص ما قبل الدخول: المطابقة = الجهاز مشغولٌ بجلسةٍ أخرى (وإلّا مقفول).
  final bool busy;

  /// `preflight` كما يخزّنه الخادم: `{meaning, re, in?, get?}` — واحدةٌ أو قائمة، أو كتلة `{all, any, none}`. و`{}` = لا فحص.
  static List<CpePageCheck> gates(Object? v) => [
        for (final x in v is List ? v : [v])
          if (_map(x) case final m? when m.isNotEmpty) CpePageCheck('${m['get'] ?? m['p'] ?? '/'}', _gate(m), busy: m['meaning'] == 'busy')
      ];

  static CpeCondSet _gate(Map<String, dynamic> m) {
    final set = CpeCondSet.fromJson(m);
    if (m['re'] == null && m['eq'] == null) return set;
    return CpeCondSet(all: [CpeCond.fromJson({'in': 'body', ...m}), ...set.all], any: set.any, none: set.none);
  }
}

/// متغيّرٌ محسوب: قالبٌ ثمّ سلسلة تحويل — `{"v":"h","t":"{p}{salt}","enc":"sha256"}`.
class CpeLet {
  const CpeLet(this.name, this.template, this.chain);
  final String name, template, chain;
  static String _chain(Object? e) => e is List ? e.join('|') : (e == null ? '' : '$e');
  factory CpeLet.fromJson(Map<String, dynamic> j) => CpeLet('${j['v']}', '${j['t'] ?? ''}', _chain(j['enc']));
}

/// خطوةٌ واحدة: طلبٌ (مسارٌ وجسمٌ وترويساتٌ — قوالب) وما يُلتقط من ردّه.
class CpeStep {
  const CpeStep({
    required this.method,
    required this.path,
    this.body,
    this.ct = 'form',
    this.headers = const {},
    this.let = const [],
    this.vars = const {},
    this.as = 'r',
    this.fmt = 'json',
    this.opt = false,
    this.status,
  });

  final String method, path;
  final String? body;
  final String ct; // form · json · xml · text
  final Map<String, String> headers;
  final List<CpeLet> let;
  final Map<String, Map<String, dynamic>> vars;
  final String as, fmt;
  final bool opt;

  /// رموز الردّ المقبولة — null ⇒ أيّ رمز (صفحة الدخول قد تجيء 403).
  final Set<int>? status;

  static List<CpeLet> lets(Object? v) => [for (final l in (v as List? ?? const [])) CpeLet.fromJson(Map<String, dynamic>.from(l as Map))];

  static Set<int>? _statuses(Object? v) => switch (v) {
        final num n => {n.toInt()},
        final List l => {for (final x in l) (x as num).toInt()},
        _ => null,
      };

  /// الجسم نصٌّ، أو كائن JSON يُكتب كما هو (وقوالبه داخله).
  static String? bodyText(Object? v) => v == null ? null : (v is Map || v is List ? jsonEncode(v) : '$v');

  factory CpeStep.fromJson(Map<String, dynamic> j, {String method = 'GET', Set<int>? status}) => CpeStep(
        method: '${j['m'] ?? (j['get'] != null ? 'GET' : (j['post'] != null ? 'POST' : method))}'.toUpperCase(),
        path: '${j['get'] ?? j['post'] ?? j['p'] ?? ''}',
        body: bodyText(j['body']),
        ct: '${j['ct'] ?? (j['body'] is Map || j['body'] is List ? 'json' : 'form')}',
        headers: {for (final e in (_map(j['h']) ?? const {}).entries) e.key: '${e.value}'},
        let: lets(j['let']),
        vars: {for (final e in (_map(j['vars']) ?? const {}).entries) e.key: Map<String, dynamic>.from(e.value as Map)},
        as: '${j['as'] ?? 'r'}',
        fmt: '${j['fmt'] ?? 'json'}',
        opt: j['opt'] == true,
        status: _statuses(j['status']) ?? status,
      );
}

/// تعمية كلمة السرّ بالأسماء المركّبة القديمة (تبقى كما كانت حرفاً). nonce = قيمةٌ تُجلب قبل الدخول (md5b64nonce).
/// وما عداها سلسلة تحويلٍ عامّة ([CpePipe]).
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

/// من مصدرٍ مُسمّى إلى قيمة: مسار JSON مصغّر (`$.a.b[0]`)، أو مفتاح (`key`)، أو تسميةٌ بصفحة (`after`)، أو تعبيرٌ بمجموعةٍ واحدة —
/// ثمّ تحويلاتٌ بسيطة. ما لا يُعرف null لا صفر.
class CpeExtract {
  /// مواصفةٌ واحدة، أو قائمةُ بدائل (`[…]` أو `{"items":[…]}`): أوّل ما يُعرف منها.
  static Object? first(Map<String, Object?> sources, Object? spec) {
    if (spec is Map && spec['items'] != null) return first(sources, spec['items']);
    if (spec is List) {
      for (final s in spec) {
        final v = first(sources, s);
        if (v != null && v != '') return v;
      }
      return null;
    }
    return spec is Map ? apply(sources, Map<String, dynamic>.from(spec)) : null;
  }

  /// يقرأ من مصدرٍ مُسمّى (json مُفكّك أو نصّ أو صفحة). spec: {from, path|key|after|re, count, sum, type, div, mul, map, not, min, max…}.
  static Object? apply(Map<String, Object?> sources, Map<String, dynamic> spec) {
    if (spec['sum'] is List) {
      num? total;
      for (final s in spec['sum'] as List) {
        final v = first(sources, s);
        final n = v is num ? v : (v is String ? num.tryParse(v) : null);
        if (n != null) total = (total ?? 0) + n;
      }
      return _transform(total, spec);
    }
    final src = sources['${spec['from']}'];
    final re = spec['re'] is String ? '${spec['re']}' : null;
    final text = src is CpePage ? src.raw : src;
    if (spec['count'] == true) {
      if (re != null && spec['path'] == null) return text is String ? CpeRe.of(re).allMatches(text).length : null;
      final v = spec['path'] != null ? jsonPath(src, '${spec['path']}') : src;
      return v == null || (v is! List && v is! Map) ? null : _count(v, _map(spec['where']));
    }
    Object? v;
    var picked = true;
    if (spec['path'] != null) {
      v = src is Map || src is List ? jsonPath(src, '${spec['path']}') : null;
    } else if (spec['key'] != null) {
      v = src is Map ? _names(spec['key']).map((k) => src[k]).firstWhere((x) => x != null, orElse: () => null) : null;
    } else if (spec['after'] != null) {
      v = src is CpePage ? src.after(_names(spec['after'])) : null;
    } else {
      v = text is String ? text : null;
      picked = false;
    }
    if (re != null) {
      final s = v is String ? v : (v == null || v is Map || v is List ? null : '$v');
      final m = s == null ? null : CpeRe.of(re).firstMatch(s);
      v = m != null && m.groupCount >= 1 ? m.group(1) : null;
    } else if (!picked) {
      v = null; // مصدرٌ كامل بلا مسارٍ ولا تعبير ليس قيمة
    }
    return _transform(v, spec);
  }

  static List<String> _names(Object? v) => v is List ? [for (final x in v) '$x'] : ['$v'];

  static int _count(Object v, Map<String, dynamic>? where) {
    final items = v is Map ? v.values : v as List;
    if (where == null) return items.length;
    final re = CpeRe.of('${where['re']}');
    return items.where((e) {
      final x = where['path'] == null ? e : jsonPath(e, '${where['path']}');
      return x != null && re.hasMatch('$x');
    }).length;
  }

  static Object? _transform(Object? v, Map<String, dynamic> spec) {
    if (v == null || v is Map || v is List) return null;
    var s = v is String ? v : '$v';
    if (spec['trim'] == true) s = s.trim();
    if (spec['lower'] == true) s = s.toLowerCase();
    if (spec['not'] is List && (spec['not'] as List).any((x) => '$x'.toLowerCase() == s.trim().toLowerCase())) return null;
    if (spec['map'] is Map) {
      final m = Map<String, dynamic>.from(spec['map'] as Map);
      if (m.containsKey(s)) return m[s];
      if (m.containsKey('*')) return m['*'];
    }
    final type = spec['type'];
    if (type == 'int' || type == 'float' || type == 'dur' || type == 'bytes' || type == 'kbps') {
      var n = switch (type) {
        'dur' => CpeNum.seconds(s)?.toDouble(),
        'bytes' => CpeNum.bytes(s),
        'kbps' => CpeNum.kbps(s),
        _ => v is num ? v.toDouble() : double.tryParse(s.replaceAll(_notNum, '')),
      };
      if (n == null) return null;
      if (spec['div'] is num) n = n / (spec['div'] as num);
      if (spec['mul'] is num) n = n * (spec['mul'] as num);
      if (!n.isFinite) return null;
      if (spec['min'] is num && n < (spec['min'] as num)) return null;
      if (spec['max'] is num && n > (spec['max'] as num)) return null;
      return type == 'float' ? n : n.round();
    }
    return s;
  }

  static final _notNum = RegExp(r'[^0-9.\-]');
  static final _seg = RegExp(r'^([^\[\]]*)((?:\[\d+\])*)$');
  static final _idx = RegExp(r'\[(\d+)\]');

  /// `$.a.b[0]` — نقاطٌ وفهارس. يبدأ بـ`$` اختياريّاً.
  static Object? jsonPath(Object? root, String path) {
    var cur = root;
    final clean = path.startsWith(r'$') ? path.substring(1) : path;
    for (final raw in clean.split('.')) {
      if (raw.isEmpty) continue;
      final m = _seg.firstMatch(raw);
      if (m == null) return null;
      final key = m.group(1)!;
      if (key.isNotEmpty) {
        if (cur is Map && cur.containsKey(key)) {
          cur = cur[key];
        } else {
          return null;
        }
      }
      for (final idx in _idx.allMatches(m.group(2) ?? '')) {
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
    required this.login,
    required this.read,
    required this.extract,
    required this.caps,
    required this.maxTries,
    required this.raw,
    this.engine = 1,
    this.tls = false,
    this.port,
    this.probe,
    this.gates = const [],
    this.pre = const [],
    this.loginStep,
    this.reads = const [],
    this.logout,
  });

  final String id;
  final int rev;
  final CpeKind kind;
  final String vendor;
  final String label;

  /// اسم شركته كما يُعرض — [label]، وإلّا مورّدها.
  String get name => label.trim().isEmpty ? vendor : label.trim();
  final int prio;
  final CpeCondSet detect;
  final Map<String, dynamic>? login; // null ⇒ قراءةٌ بلا دخول
  final List<Map<String, dynamic>> read;
  final Map<String, dynamic> extract;
  final CpeCaps caps;

  /// كم اعتماداً مرفوضاً يحتمله الجهاز قبل أن يُترك ليستريح (`max_tries`) — والافتراض دون أشدّ قفلٍ معروف (٣).
  final int maxTries;
  final Map<String, dynamic> raw;

  /// إصدار اللغة الذي كُتبت له ([kCpeEngine]) — الأعلى يُتجاهَل.
  final int engine;

  /// واجهة الجهاز على https (و[port] إن لم يكن الافتراضيّ).
  final bool tls;
  final int? port;

  /// الفحص الثاني للتمييز بعد مطابقة `/`.
  final CpePageCheck? probe;

  /// تُقرأ قبل الدخول (`preflight`): مطابقة واحدةٍ ⇒ مقفولٌ أو مشغول ⇒ لا دخول.
  final List<CpePageCheck> gates;
  CpeCondSet get preflight => gates.isEmpty ? const CpeCondSet() : gates.first.when;

  /// ما قبل الدخول، والدخول نفسه، والقراءات، والخروج — مُفكّكةً.
  final List<CpeStep> pre;
  final CpeStep? loginStep;
  final List<CpeStep> reads;
  final CpeStep? logout;

  /// نوع الدخول: form (طلب) · basic (ترويسة) · cookie (كوكي مركّبة) · none.
  String get loginType => login == null ? 'none' : '${login!['type'] ?? 'form'}';

  /// اسم التعمية من قالب جسم الدخول: `{p}`=plain · `{p:md5}` · `{p:base64}` … (القالب يقود التعمية، لا حقلٌ منفصل).
  static final _pwTok = RegExp(r'\{p(?::([a-z0-9]+))?\}');
  String? get pwEnc {
    final body = login == null ? null : '${login!['body'] ?? ''}';
    if (body == null) return null;
    final m = _pwTok.firstMatch(body);
    if (m == null) return login!['type'] == 'none' ? null : 'plain';
    return m.group(1) ?? 'plain';
  }

  /// ما يمنع تشغيل الوصفة بهذا الإصدار (فارغة = سليمة). أيّ شيءٍ لا نفهمه أو لا نسمح به سببٌ — لا تشغيل ناقص.
  late final List<String> problems = CpeLint.of(raw);

  /// هل كلّ ما تطلبه الوصفة مدعومٌ ومسموحٌ بهذا الإصدار؟ وإلّا تُتجاهَل بأمان (العائلات المشفّرة قرّاء Dart).
  bool get supported => problems.isEmpty;

  /// يقبل غلاف الجلب `{id, rev, kind, vendor, caps, recipe:{detect, login, read, extract, …}}` — القدرات والنوع والمورّد من الغلاف
  /// (الخادم يملكها، لا الوصفة)، وبقيّة البنية من `recipe` (أو من الجذر مباشرةً للاختبارات).
  static CpeRecipe? parse(Map<String, dynamic> j) {
    try {
      final b = bodyOf(j);
      final login = _map(b['login']);
      final detect = _map(b['detect']);
      final probe = _map(detect?['probe']);
      final base = _map(b['base']);
      final nonce = _map(login?['nonce']);
      return CpeRecipe(
        id: '${j['id'] ?? b['id']}',
        rev: (j['rev'] as num?)?.toInt() ?? (b['rev'] as num?)?.toInt() ?? 1,
        kind: _kind('${j['kind'] ?? b['kind']}'),
        vendor: '${j['vendor'] ?? b['vendor'] ?? 'other'}',
        label: '${j['label'] ?? b['label'] ?? j['vendor'] ?? b['vendor'] ?? ''}',
        prio: (detect?['prio'] as num?)?.toInt() ?? 50,
        detect: CpeCondSet.fromJson(detect),
        login: login,
        read: [for (final r in (b['read'] as List? ?? const [])) Map<String, dynamic>.from(r as Map)],
        extract: _map(b['extract']) ?? const {},
        caps: CpeCaps.fromJson(_map(j['caps'])),
        maxTries: (login?['max_tries'] as num?)?.toInt() ?? 2,
        raw: j,
        engine: ((b['engine'] ?? j['engine']) as num?)?.toInt() ?? 1,
        tls: base?['tls'] == true,
        port: (base?['port'] as num?)?.toInt(),
        probe: probe == null ? null : CpePageCheck('${probe['get'] ?? probe['p'] ?? ''}', CpeCondSet.fromJson(probe)),
        gates: CpePageCheck.gates(b['preflight']),
        pre: [
          for (final s in (login?['pre'] as List? ?? const [])) CpeStep.fromJson(Map<String, dynamic>.from(s as Map)),
          // الصيغة القديمة: قيمةٌ واحدة تُجلب قبل الدخول باسم nonce
          if (nonce != null)
            CpeStep(
              method: '${nonce['m'] ?? 'GET'}'.toUpperCase(),
              path: '${nonce['p'] ?? nonce['get'] ?? ''}',
              vars: {
                'nonce': {if (nonce['json'] != null) 'json': '${nonce['json']}', if (nonce['re'] != null) 're': '${nonce['re']}'}
              },
            ),
        ],
        loginStep: login == null ? null : CpeStep.fromJson(login, method: 'POST'),
        reads: [for (final r in (b['read'] as List? ?? const [])) CpeStep.fromJson(Map<String, dynamic>.from(r as Map), status: const {200})],
        logout: _map(b['logout']) == null ? null : CpeStep.fromJson(_map(b['logout'])!),
      );
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> bodyOf(Map<String, dynamic> j) => _map(j['recipe']) ?? j;
}

/// فحص الوصفة قبل تشغيلها — نقيّ، ويعمل على ما نزل من الخادم حرفاً. كلّ سببٍ يمنع التشغيل (لا تشغيل ناقصاً):
/// إصدارٌ أعلى، مفتاحٌ أو مدخلٌ أو تحويلٌ لا نعرفه، متغيّرٌ يُستعمل قبل أن يُعرَّف، كلمة السرّ بمسار قراءة، مسار كتابة، تعبيرٌ نمطيّ
/// يُجمّد الواجهة على صفحةٍ كبيرة، أو تعرّفٌ واسع يُدخل على جهازٍ ليس من العائلة.
class CpeLint {
  CpeLint._();

  final _out = <String>[];
  final _defined = <String>{...CpeTpl.builtins};
  final _secret = <String>{'p', 'up'};
  final _sources = <String, String>{}; // اسم المصدر ⇒ صيغته

  static const _recipeKeys = {
    'engine', 'id', 'rev', 'kind', 'vendor', 'label', 'caps', 'base', 'detect', 'preflight', 'login', 'read', 'extract', 'logout', 'note' //
  };
  static const _detectKeys = {'prio', 'all', 'any', 'none', 'probe', 'note'};
  static const _checkKeys = {'get', 'p', 'all', 'any', 'none', 'note'};
  static const _gateKeys = {..._checkKeys, 'in', 're', 'eq', 'meaning'};
  static const _loginKeys = {
    'type', 'get', 'post', 'p', 'm', 'body', 'ct', 'h', 'pre', 'nonce', 'let', 'vars', 'ok', 'reject', 'busy', 'locked', 'cookie_name', //
    'cookie', 'max_tries', 'note'
  };
  static const _stepKeys = {'get', 'post', 'p', 'm', 'body', 'ct', 'h', 'let', 'vars', 'as', 'fmt', 'opt', 'status', 'note'};
  static const _condKeys = {'in', 're', 'eq', 'note'};
  static const _okKeys = {'cookie', 'status', 'in', 're', 'eq', 'all', 'any', 'none', 'note'};
  static const _nonceKeys = {'get', 'p', 'm', 'json', 're', 'note'};
  static const _varKeys = {'json', 're', 'header', 'cookie', 'def', 'note'};
  static const _letKeys = {'v', 't', 'enc', 'note'};
  static const _specKeys = {
    'from', 'path', 'key', 'after', 're', 'count', 'where', 'sum', 'type', 'div', 'mul', 'map', 'not', 'min', 'max', 'trim', 'lower', 'note' //
  };
  static const _types = {'int', 'float', 'dur', 'bytes', 'kbps'};
  static const ports = {80, 443, 4433, 8080, 8443};

  static List<String> of(Map<String, dynamic> j) {
    final l = CpeLint._();
    try {
      l._recipe(CpeRecipe.bodyOf(j), j);
    } catch (_) {
      l._out.add('malformed');
    }
    return List.unmodifiable(l._out);
  }

  void _bad(String why) => _out.add(why);

  void _keys(Map<String, dynamic> m, Set<String> known, String at) {
    for (final k in m.keys) {
      if (!known.contains(k)) _bad('unknown key $at.$k');
    }
  }

  void _recipe(Map<String, dynamic> b, Map<String, dynamic> envelope) {
    final engine = ((b['engine'] ?? envelope['engine']) as num?)?.toInt() ?? 1;
    if (engine > kCpeEngine) return _bad('needs engine $engine'); // ما بعده قد يكون لغةً لا نعرفها أصلاً
    _keys(b, _recipeKeys, 'recipe');
    if ('${envelope['id'] ?? b['id'] ?? ''}'.isEmpty) _bad('id');

    final base = _map(b['base']);
    if (base != null) {
      _keys(base, const {'tls', 'port', 'note'}, 'base');
      if (base['port'] != null && !ports.contains(base['port'])) _bad('port ${base['port']}');
    }

    final detect = _map(b['detect']) ?? const {};
    _keys(detect, _detectKeys, 'detect');
    _set(detect, 'detect');
    final probe = _map(detect['probe']);
    if (probe != null) {
      _keys(probe, _checkKeys, 'probe');
      _set(probe, 'probe');
      _readPath('${probe['get'] ?? probe['p'] ?? ''}', 'probe', plain: true);
      if (CpeCondSet.fromJson(probe).isEmpty) _bad('probe without conditions');
    }

    final pf = b['preflight'];
    if (pf != null && pf is! Map && pf is! List) _bad('preflight');
    for (final x in pf is List ? pf : [pf]) {
      if (x != null && x is! Map) _bad('preflight');
      final m = _map(x);
      if (m == null || m.isEmpty) continue;
      _keys(m, _gateKeys, 'preflight');
      _set(m, 'preflight');
      if (m['re'] != null || m['eq'] != null || m['in'] != null) _cond({'in': m['in'] ?? 'body', 're': m['re'], 'eq': m['eq']}, 'preflight');
      if (m['meaning'] != null && !const {'locked', 'busy'}.contains(m['meaning'])) _bad('preflight meaning ${m['meaning']}');
      _readPath('${m['get'] ?? m['p'] ?? '/'}', 'preflight', plain: true);
      if (CpePageCheck.gates(m).first.when.isEmpty) _bad('preflight without conditions');
    }

    final login = _map(b['login']);
    if (login != null) _login(login);
    // تعرّفٌ لا يسمّي العائلة (رمز الحالة وحده) يُرسل كلمة سرّ المشترك إلى جهازٍ ليس منها
    if (login != null && '${login['type']}' != 'none' && !_names(detect) && !_names(probe)) _bad('detect too wide');

    for (final s in (b['read'] as List? ?? const [])) {
      _step(Map<String, dynamic>.from(s as Map), 'read');
    }
    if ((b['read'] as List? ?? const []).isEmpty) _bad('nothing to read');

    final extract = _map(b['extract']) ?? const {};
    if (extract.isEmpty) _bad('nothing to extract');
    for (final e in extract.entries) {
      _spec(e.value, 'extract.${e.key}');
    }
    // بهذه يُحكم على اتّصال المشترك ويُنبَّه ⇒ من راديو وحده: إشارة راوترٍ إلى شبكة الهاتف ليست إشارته إلى السكتر
    if ('${envelope['kind'] ?? b['kind']}' != 'radio') {
      for (final k in const ['signalDbm', 'noiseFloorDbm', 'ccqPercent'].where(extract.containsKey)) {
        _bad('extract.$k needs radio');
      }
    }

    final logout = _map(b['logout']);
    if (logout != null) {
      _step(logout, 'logout', write: true);
      final p = '${logout['get'] ?? logout['post'] ?? logout['p'] ?? ''} ${CpeStep.bodyText(logout['body']) ?? ''}';
      if (!CpeGuard.leave.hasMatch(p) || CpeGuard.destructive(p)) _bad('logout path');
    }

    final pre = (login?['pre'] as List? ?? const []).length + (login?['nonce'] == null ? 0 : 1);
    final gates = {for (final g in CpePageCheck.gates(pf)) g.path}.length;
    final all = gates + pre + (login == null ? 0 : 1) + (b['read'] as List? ?? const []).length + (logout == null ? 0 : 1);
    if (all > kCpeMaxRequests) _bad('$all requests');
  }

  /// كتلةٌ لا تتحقّق إلّا بشيءٍ يُسمّى: شرطٌ مُسمّى بين `all`، أو كلّ بدائل `any` مُسمّاة. والمُسمّى تعبيرٌ من ٤ حروفٍ فأكثر على
  /// ترويسةٍ أو نصّ (لا رمز حالة)، أو بصمة الصفحة.
  static bool _names(Map<String, dynamic>? set) {
    bool named(Object? c) {
      final m = _map(c) ?? const {};
      return m['in'] != 'status' && m['re'] is String && RegExp(r'[A-Za-z0-9]').allMatches('${m['re']}').length >= 4;
    }

    final any = set?['any'] as List? ?? const [];
    return (set?['all'] as List? ?? const []).any(named) || (any.isNotEmpty && any.every(named));
  }

  void _login(Map<String, dynamic> login) {
    _keys(login, _loginKeys, 'login');
    final type = '${login['type'] ?? 'form'}';
    if (!const {'form', 'basic', 'cookie', 'none'}.contains(type)) _bad('login type $type');
    if (login['max_tries'] case final Object n when n is! int || n < 1) _bad('max_tries $n');
    for (final s in (login['pre'] as List? ?? const [])) {
      _step(Map<String, dynamic>.from(s as Map), 'pre');
    }
    final nonce = _map(login['nonce']);
    if (nonce != null) {
      _keys(nonce, _nonceKeys, 'nonce');
      _readPath('${nonce['p'] ?? nonce['get'] ?? ''}', 'nonce');
      if (nonce['re'] != null) _re('${nonce['re']}', 'nonce', group: true);
      if (nonce['json'] == null && nonce['re'] == null) _bad('nonce source');
      _defined.add('nonce');
    }
    _lets(login['let'], 'login');
    if (type == 'form') {
      final path = '${login['get'] ?? login['post'] ?? login['p'] ?? ''}';
      final body = CpeStep.bodyText(login['body']) ?? '';
      _use(path, 'login path'); // الدخول وحده قد يحمل كلمة السرّ بمساره (بروتوكول الجهاز نفسه) — مُرمَّزةً
      if (!CpeGuard.safePath(CpeTpl.blank(path))) _bad('login path');
      if (CpeGuard.destructive('$path $body')) _bad('login writes');
      if (login['m'] != null && !const {'GET', 'POST'}.contains('${login['m']}'.toUpperCase())) _bad('login method');
      _use(body, 'login body');
      _ct(login['ct'], 'login');
      _headers(login['h'], 'login');
    }
    if (type == 'cookie') {
      if (login['cookie'] is! String) _bad('login cookie');
    }
    if (login['cookie'] != null) _use('${login['cookie']}', 'login cookie');
    final ok = login['ok'];
    if (ok is Map) {
      final m = Map<String, dynamic>.from(ok);
      _keys(m, _okKeys, 'ok');
      if (m.containsKey('in')) _cond({'in': m['in'], if (m['re'] != null) 're': m['re'], if (m['eq'] != null) 'eq': m['eq']}, 'ok');
      _set(m, 'ok');
    } else if (ok != null) {
      _bad('ok');
    }
    for (final k in const ['reject', 'busy', 'locked']) {
      final m = _map(login[k]);
      if (login[k] != null && m == null) _bad(k);
      if (m == null) continue;
      if (m.containsKey('in')) {
        _cond(m, k);
      } else {
        _keys(m, const {'all', 'any', 'none', 'note'}, k);
        _set(m, k);
      }
    }
    _vars(login['vars'], 'login');
  }

  void _step(Map<String, dynamic> s, String at, {bool write = false}) {
    _keys(s, _stepKeys, at);
    _lets(s['let'], at);
    final m = s['m'] == null ? null : '${s['m']}'.toUpperCase();
    if (m != null && !const {'GET', 'POST'}.contains(m)) _bad('$at method');
    _readPath('${s['get'] ?? s['post'] ?? s['p'] ?? ''}', at, write: write);
    final body = CpeStep.bodyText(s['body']);
    if (body != null) {
      _use(body, '$at body');
      if (!write && CpeGuard.writes(body)) _bad('$at writes');
    }
    _ct(s['ct'], at);
    _headers(s['h'], at);
    if (s['fmt'] != null && !const {'json', 'text', 'html', 'kv'}.contains(s['fmt'])) _bad('$at fmt ${s['fmt']}');
    _vars(s['vars'], at);
    if (at == 'read') _sources['${s['as'] ?? 'r'}'] = '${s['fmt'] ?? 'json'}';
  }

  /// مسارٌ يُقرأ: على الجهاز نفسه، ليس كتابةً، وبلا كلمة السرّ فيه.
  void _readPath(String p, String at, {bool plain = false, bool write = false}) {
    if (!CpeGuard.safePath(CpeTpl.blank(p))) _bad('$at path');
    if (!write && CpeGuard.writes(p)) _bad('$at writes');
    final toks = CpeTpl.names(p);
    if (plain && toks.isNotEmpty) _bad('$at path template');
    if (toks.any(_secret.contains)) _bad('$at secret in path');
    _use(p, '$at path');
  }

  void _use(String template, String at) {
    for (final t in CpeTpl.tokens(template)) {
      if (!_defined.contains(t.name)) _bad('$at uses {${t.name}}');
      _pipe(t.chain, at);
    }
  }

  void _pipe(String chain, String at) {
    for (final op in CpePipe.split(chain)) {
      final why = CpePipe.problem(op, _defined);
      if (why != null) _bad('$at $why');
    }
  }

  void _lets(Object? v, String at) {
    for (final l in (v as List? ?? const [])) {
      final m = Map<String, dynamic>.from(l as Map);
      _keys(m, _letKeys, 'let');
      final x = CpeLet.fromJson(m);
      if (!CpeTpl.validName(x.name) || CpeTpl.builtins.contains(x.name)) _bad('$at let name ${x.name}');
      _use(x.template, '$at let ${x.name}');
      _pipe(x.chain, '$at let ${x.name}');
      if (CpeTpl.names(x.template).any(_secret.contains) || CpePipe.args(x.chain).any(_secret.contains)) _secret.add(x.name);
      _defined.add(x.name);
    }
  }

  void _vars(Object? v, String at) {
    for (final e in (_map(v) ?? const {}).entries) {
      final m = Map<String, dynamic>.from(e.value as Map);
      _keys(m, _varKeys, 'vars');
      if (!CpeTpl.validName(e.key) || CpeTpl.builtins.contains(e.key)) _bad('$at var name ${e.key}');
      if (m['re'] != null) _re('${m['re']}', '$at var ${e.key}', group: true);
      if (m['json'] == null && m['re'] == null && m['cookie'] == null) _bad('$at var ${e.key} source');
      _defined.add(e.key);
    }
  }

  void _headers(Object? v, String at) {
    for (final e in (_map(v) ?? const {}).entries) {
      if (!CpeGuard.headerAllowed(e.key)) _bad('$at header ${e.key}');
      _use('${e.value}', '$at header');
    }
  }

  void _ct(Object? v, String at) {
    if (v != null && !const {'form', 'json', 'xml', 'text'}.contains(v)) _bad('$at ct $v');
  }

  void _set(Map<String, dynamic> m, String at) {
    for (final k in const ['all', 'any', 'none']) {
      for (final c in (m[k] as List? ?? const [])) {
        _cond(Map<String, dynamic>.from(c as Map), at);
      }
    }
  }

  void _cond(Map<String, dynamic> c, String at) {
    _keys(c, _condKeys, at);
    if (!CpeCond.knownInput('${c['in']}')) _bad('$at input ${c['in']}');
    if (c['re'] != null) _re('${c['re']}', at);
    if (c['eq'] != null && c['eq'] is! num) _bad('$at eq');
  }

  void _re(String re, String at, {bool group = false}) {
    final why = CpeRe.problem(re, group: group);
    if (why != null) _bad('$at regex $why');
  }

  void _spec(Object? spec, String at) {
    if (spec is List) {
      for (final s in spec) {
        _spec(s, at);
      }
      return;
    }
    if (spec is! Map) return _bad(at);
    final m = Map<String, dynamic>.from(spec);
    if (m['items'] != null) {
      _keys(m, const {'items', 'note'}, at);
      return _spec(m['items'], at);
    }
    _keys(m, _specKeys, at);
    if (m['type'] != null && !_types.contains(m['type'])) _bad('$at type ${m['type']}');
    if (m['sum'] is List) {
      for (final s in m['sum'] as List) {
        _spec(s, at);
      }
      return;
    }
    final fmt = _sources['${m['from']}'];
    if (fmt == null) {
      _bad('$at from ${m['from']}');
    } else {
      final fits = m['path'] != null
          ? fmt == 'json'
          : m['key'] != null
              ? fmt == 'kv' || fmt == 'json'
              : m['after'] != null
                  ? fmt == 'html'
                  : m['re'] != null
                      ? fmt == 'text' || fmt == 'html'
                      : m['count'] == true && fmt == 'json';
      if (!fits) _bad('$at does not fit $fmt');
    }
    if (m['re'] != null) _re('${m['re']}', at, group: m['count'] != true);
    final where = _map(m['where']);
    if (where != null) {
      _keys(where, const {'path', 're', 'note'}, '$at.where');
      _re('${where['re'] ?? ''}', '$at.where');
    }
  }
}

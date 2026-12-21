import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/net/device_net.dart';

/// **SNMP v2c client خفيف** — pure Dart، بدون تبعيّات خارجيّة.
///
/// **لماذا داخلي بدل مكتبة**: كل مكتبات SNMP على pub.dev قديمة (Dart 2.x)
/// وغير مصانة. البروتوكول بسيط (BER over UDP) و ~300 سطر يكفي لكل احتياجاتنا.
///
/// **يدعم**: GET + GETBULK (v2c) — كافٍ للـMimosa (scalar OIDs + client table).
/// **لا يدعم**: v3 (auth/priv)، SET (لا نحتاجه لأننا قارئ فقط)، MIB parsing.
///
/// **الاستعمال**:
/// ```dart
/// final snmp = SnmpV2c(host: '192.168.1.1', community: 'public');
/// final result = await snmp.get(['1.3.6.1.2.1.1.5.0']);
/// print(result.first.value); // hostname
/// ```
class SnmpV2c {
  final String host;
  final int port;
  final String community;
  final Duration timeout;

  /// قارئٌ في الخلفيّة (ضوء الـONU وصانعها وأجهزة خلفها…): على عنوانٍ «بالدور» ([markSerial]) ينتظر ما دام قارئٌ أماميّ
  /// (نبضة اللوحة: الحالة والترفك) ينتظر دوره — فلا تتناوب نبضةٌ من ٢٣ دفعةً مع طلبات ضوءٍ كلٌّ منها ثانية. لغير «بالدور» لا أثر له.
  final bool background;

  static int _requestIdCounter = 1;

  SnmpV2c({
    required this.host,
    this.port = 161,
    this.community = 'public',
    this.timeout = const Duration(seconds: 4),
    this.background = false,
  });

  /// خطّافٌ بعد كلّ GET (لا GETBULK ولا walk): يكمّل ما لا يكشفه جهازٌ بعينه من مصدرٍ آخر — اليوم `HsgqWeb.fill`: جدول الـONU
  /// الغائب من أولت HSGQ ببرمجيّةٍ قديمة يُملأ من صفحته، لعنوانٍ سُجّل له دخولها وحده. `null` = لا شيء (كلّ الأجهزة الأخرى).
  static Future<List<Varbind>> Function(String host, List<Varbind> vbs)? afterGet;

  /// خطّافٌ قبل الإرسال: جوابٌ جاهز يُغني عن رحلةٍ إلى الجهاز، أو `null` فيُرسل الطلب كما هو. اليوم `HsgqWeb.answer`: بعد أن
  /// عُرف أنّ جدول الـONU غائبٌ عن أولتٍ بعينه، تُجاب أسئلته من صفحته بلا رحلة SNMP لا جواب لها (‏٣٢ دفعة ≈ ٦ ث عبر VPN).
  static Future<List<Varbind>?> Function(String host, List<String> oids)? beforeGet;

  // ── طلبٌ واحد في الطريق لوكيلٍ بطيء ─────────────────────────────
  //
  // 🐛 ٢٠ ديسمبر (المالك، أولت هواوي MA5608T فيه ٨٩٤ مشتركاً عبر VPN): «قراءةٌ ناقصة: لم يُجب الأولت بحالة الـONT». لوحته
  // تمسح الجداول (~٢٣ دفعة للعمود) وقارئ الضوء في الخلفيّة يسأل ٥٣٨ وحدةً متّصلة (١٨٠ طلباً، كلٌّ ٠٫٦–١٫٤ث — الضوء يُسأل من
  // الوحدة نفسها) **في الوقت نفسه**. ووكيل هواوي يعالج طلباً بعد طلب، فيطول طابوره حتى تتجاوز دفعةٌ مهلتها وتسقط القراءة كلّها
  // — وإعادة الإرسال عند ٤٥٪ من المهلة تزيد الطابور بدل أن تنقذه. فلعنوان هذا الوكيل ([markSerial]) طلبٌ واحد في الطريق من
  // التطبيق كلّه: كلّ قارئٍ (اللوحة، الضوء، الألياف، البطاقة) ينتظر دوره، والدور لا يُحسب من المهلة.
  static final Set<String> _serial = {};
  static final Map<String, _Turns> _turns = {};

  /// وكيل [host]:[port] يعالج طلباً واحداً في المرّة (أولت هواوي) — الطلبات إليه بالدور من الآن.
  static void markSerial(String host, int port) => _serial.add('$host:$port');

  static bool isSerial(String host, int port) => _serial.contains('$host:$port');

  @visibleForTesting
  static void debugResetSerial() {
    _serial.clear();
    for (final t in _turns.values) {
      t.grace?.cancel();
    }
    _turns.clear();
  }

  /// GET request — يجلب قيمة واحدة أو أكثر من scalar OIDs.
  Future<List<Varbind>> get(List<String> oids) async {
    if (oids.isEmpty) return const [];
    final pre = beforeGet;
    if (pre != null) {
      final ready = await pre(host, oids);
      if (ready != null) return ready;
    }
    final requestId = _nextRequestId();
    final packet = _buildRequest(
      pduType: _pduGetRequest,
      requestId: requestId,
      oids: oids,
    );
    final response = await _send(packet);
    final vbs = _parseResponse(response, expectedRequestId: requestId);
    final hook = afterGet;
    return hook == null ? vbs : hook(host, vbs);
  }

  /// SET لقيمةٍ نصّيّة واحدة (OctetString) — يحتاج community الكتابة. يُرجع ما ردّه الجهاز (القيمة كما قبلها).
  ///
  /// أُضيف ١٨ ديسمبر لاسم الـONT على أولت هواوي: سطر أوامره يرفض الحروف العربيّة (يردّ بصفّارة BEL ويُسقطها)، والـSNMP
  /// يكتب البايتات كما هي — فيعود الاسم الأصليّ بايتاً ببايت. الإعادة بعد ٤٥٪ من المهلة آمنة: القيمة نفسها.
  Future<List<Varbind>> setOctets(String oid, List<int> value) async {
    final requestId = _nextRequestId();
    final packet = _buildRequest(
      pduType: _pduSetRequest,
      requestId: requestId,
      oids: [oid],
      octets: [value],
    );
    final response = await _send(packet);
    return _parseResponse(response, expectedRequestId: requestId);
  }

  /// GETBULK — لجلب صفوف الجدول (client table). يبدأ من baseOid ويرجع
  /// آخر [maxRepetitions] OIDs بعده. يُستخدم للـtables (خصوصاً Mimosa
  /// PtMP client info).
  Future<List<Varbind>> getBulk(
    String baseOid, {
    int maxRepetitions = 20,
    int nonRepeaters = 0,
  }) async {
    final requestId = _nextRequestId();
    final packet = _buildRequest(
      pduType: _pduGetBulkRequest,
      requestId: requestId,
      oids: [baseOid],
      errorStatus: nonRepeaters, // في GETBULK: non-repeaters
      errorIndex: maxRepetitions, // في GETBULK: max-repetitions
    );
    final response = await _send(packet);
    return _parseResponse(response, expectedRequestId: requestId);
  }

  /// Read related columns in the same response. Important for indexed tables
  /// whose rows can move between separate walks (for example a live MAC table).
  Future<List<Varbind>> getBulkColumns(
    List<String> cursors, {
    int maxRepetitions = 25,
  }) async {
    if (cursors.isEmpty) return const [];
    final requestId = _nextRequestId();
    final response = await _send(_buildRequest(
      pduType: _pduGetBulkRequest,
      requestId: requestId,
      oids: cursors,
      errorStatus: 0,
      errorIndex: maxRepetitions,
    ));
    return _parseResponse(response, expectedRequestId: requestId);
  }

  /// Walk — يجلب كل الـOIDs تحت baseOid عبر GETBULK متكرّر.
  /// يتوقّف لمّا OID المرجع يخرج من subtree الـbaseOid.
  Future<List<Varbind>> walk(
    String baseOid, {
    int chunkSize = 25,
    int maxIterations = 100,
  }) =>
      _walk(baseOid, chunkSize: chunkSize, maxIterations: maxIterations, retries: 0);

  /// [walk] لا يسقط بدفعةٍ واحدة لم تُجب: تُعاد الدفعة نفسها من حيث وقف المسح [retries] مرّة بعد [pause] — وكيلٌ تعثّر ثوانيَ
  /// (أولت هواوي مشغول) لا يُضيع مسح ٨٩٤ صفّاً قُرئ نصفها. وما لا يُجيب بعد الإعادات يرمي كما كان.
  Future<List<Varbind>> walkRetrying(
    String baseOid, {
    int chunkSize = 25,
    int maxIterations = 100,
    int retries = 2,
    Duration pause = const Duration(milliseconds: 500),
  }) =>
      _walk(baseOid, chunkSize: chunkSize, maxIterations: maxIterations, retries: retries, pause: pause);

  Future<List<Varbind>> _walk(
    String baseOid, {
    required int chunkSize,
    required int maxIterations,
    required int retries,
    Duration pause = Duration.zero,
  }) async {
    final all = <Varbind>[];
    String cursor = baseOid;
    for (int i = 0; i < maxIterations; i++) {
      final chunk = await _bulkRetrying(cursor, chunkSize, retries, pause);
      if (chunk.isEmpty) break;
      // نُبقي فقط الـOIDs الي تحت baseOid — البقيّة (من subtree التالي) نتجاهلها
      bool outOfSubtree = false;
      for (final vb in chunk) {
        if (!vb.oid.startsWith('$baseOid.') && vb.oid != baseOid) {
          outOfSubtree = true;
          break;
        }
        all.add(vb);
      }
      if (outOfSubtree) break;
      // لو الـchunk انتهى بـend-of-view (Null tag = 0x82 مثلاً) نوقف
      cursor = chunk.last.oid;
    }
    return all;
  }

  /// دفعة GETBULK — وإن لم تُجب أُعيدت [retries] مرّة بعد [pause]. صفر = مرّةٌ واحدة كما كان.
  Future<List<Varbind>> _bulkRetrying(String cursor, int n, int retries, Duration pause) async {
    for (var left = retries;; left--) {
      try {
        return await getBulk(cursor, maxRepetitions: n);
      } on SnmpTimeoutException {
        if (left <= 0) rethrow;
        if (pause > Duration.zero) await Future<void>.delayed(pause);
      }
    }
  }

  // ═══════════════════════════════════════════════════════════
  // Internal — UDP send/receive
  // ═══════════════════════════════════════════════════════════

  /// الإرسال — بالدور لعنوانٍ وكيلُه يعالج طلباً واحداً ([markSerial])، وإلّا فوراً كما كان. الدور بطابورين: الأماميّ أوّلاً
  /// ثمّ الخلفيّ ([background])، وكلٌّ بترتيب طلبه؛ طلبٌ واحد في الطريق دائماً.
  Future<Uint8List> _send(Uint8List packet) async {
    final key = '$host:$port';
    if (!_serial.contains(key)) return _sendNow(packet);
    final turns = _turns.putIfAbsent(key, _Turns.new);
    final held = turns.grace;
    if (!turns.busy) {
      turns.busy = true;
    } else if (!background && held != null) {
      // الدور ممسوكٌ لطلبٍ أماميّ يلي سابقه (دفعة المسح التالية) — وهو هذا.
      held.cancel();
      turns.grace = null;
    } else {
      final mine = Completer<void>();
      (background ? turns.back : turns.front).add(mine);
      await mine.future;
    }
    try {
      return await _sendNow(packet);
    } finally {
      _next(key, turns, front: !background);
    }
  }

  /// مسح اللوحة يسأل دفعته التالية فور جواب السابقة، فبعد طلبٍ أماميّ والخلفيّ ينتظر يُمسك الدور هذه اللحظة — وإلّا تناوب
  /// المسح مع الضوء طلباً بطلب كما كان.
  static const frontGrace = Duration(milliseconds: 40);

  /// لا يجوع الخلفيّ: بعد هذا العدد من الأدوار الأماميّة المتتالية وهو ينتظر يأخذ دوراً واحداً.
  static const frontRunMax = 40;

  /// الدور لمن بعده: أماميٌّ ينتظر ثمّ خلفيّ — وإلّا فالطريق فارغ.
  static void _next(String key, _Turns turns, {required bool front}) {
    turns.frontRun = turns.back.isEmpty ? 0 : (front ? turns.frontRun + 1 : 0);
    final starving = turns.back.isNotEmpty && turns.frontRun >= frontRunMax;
    if (turns.front.isNotEmpty && !starving) {
      turns.front.removeFirst().complete();
    } else if (turns.back.isNotEmpty && front && !starving) {
      turns.grace = Timer(frontGrace, () {
        turns.grace = null;
        _handOff(key, turns);
      });
    } else {
      _handOff(key, turns);
    }
  }

  static void _handOff(String key, _Turns turns) {
    if (turns.front.isNotEmpty && turns.frontRun < frontRunMax) {
      turns.front.removeFirst().complete();
    } else if (turns.back.isNotEmpty) {
      turns.frontRun = 0;
      turns.back.removeFirst().complete();
    } else if (turns.front.isNotEmpty) {
      turns.front.removeFirst().complete();
    } else {
      turns.busy = false;
      if (identical(_turns[key], turns)) _turns.remove(key);
    }
  }

  Future<Uint8List> _sendNow(Uint8List packet) async {
    // «وضع VPN» (٧ نوفمبر): الرسالة وردّها عبر ممرّ الخادم وغرفة نفق الوكيل (الإعادة عند ٤٥٪ هناك) — كلّ قارئ SNMP كما هو
    if (DeviceNet.viaPipe(host)) {
      try {
        return await DeviceNet.udp(host, port, packet, timeout);
      } on TimeoutException {
        throw SnmpTimeoutException('SNMP timeout بعد ${timeout.inSeconds}s عبر الـVPN — $host:$port. '
            'تحقّق: الـcommunity المحفوظة، SNMP مفعّل على الجهاز، الـport مفتوح.');
      }
    }
    RawDatagramSocket? socket;
    StreamSubscription? sub;
    Timer? resend;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      final addr = InternetAddress.tryParse(host) ??
          (await InternetAddress.lookup(host)).first;
      socket.send(packet, addr, port);
      // ⚡ حزمةٌ ضاعت على رابطٍ بعيد (أولتٌ عبر VPN، ~٢٥٠ مللي) كانت تكلّف المهلة كلّها (٤–٥ث) وتُسقط دفعتها كاملة —
      // ٢٠ دفعةً ضائعة = ٨٠ ثانيةً في أوّل فتحٍ لشبكة الألياف على أولتٍ فيه ٣٠٢ جهاز (٢٧ أكتوبر). نعيد إرسالها مرّةً بعد
      // ٤٥٪ من المهلة على المنفذ نفسه وبالرقم نفسه: أيّ ردٍّ يصل (للأولى أو المعادة) يُقبل، والمهلة الكلّيّة كما هي.
      if (timeout >= const Duration(seconds: 2)) {
        final s = socket;
        resend = Timer(timeout * 0.45, () {
          try {
            s.send(packet, addr, port);
          } catch (_) {/* المنفذ أُغلق — انتهى الطلب */}
        });
      }

      final completer = Completer<Uint8List>();
      sub = socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = socket!.receive();
          if (dg != null && !completer.isCompleted) {
            completer.complete(dg.data);
          }
        }
      }, onError: (e) {
        if (!completer.isCompleted) completer.completeError(e);
      }, cancelOnError: true);

      return await completer.future.timeout(timeout, onTimeout: () {
        // ⚠️ الـcommunity كلمة سرّ القراءة — لا تُكتب في رسالةٍ تظهر
        // للمستخدم أو تُنسخ إلى سجلّ أو لقطة شاشة.
        throw SnmpTimeoutException(
            'SNMP timeout بعد ${timeout.inSeconds}s — $host:$port. '
            'تحقّق: الـcommunity المحفوظة، SNMP مفعّل على الجهاز، الـport مفتوح.');
      });
    } finally {
      resend?.cancel();
      // 2026-08-28 (Google 2027 audit): subscription كان يُلغى فقط في
      // success branch — timeout/onError كانا يتركانه معلّقاً (leak
      // على كل poll لأي جهاز غير متجاوب). الآن unconditional cancel.
      try {
        await sub?.cancel();
      } catch (_) {}
      socket?.close();
    }
  }

  static int _nextRequestId() {
    _requestIdCounter = (_requestIdCounter + 1) & 0x7FFFFFFF;
    if (_requestIdCounter == 0) _requestIdCounter = 1;
    return _requestIdCounter;
  }

  // ═══════════════════════════════════════════════════════════
  // BER encoding — request builder
  // ═══════════════════════════════════════════════════════════

  static const int _pduGetRequest = 0xA0;
  static const int _pduSetRequest = 0xA3;
  static const int _pduGetBulkRequest = 0xA5;
  static const int _pduGetResponse = 0xA2;

  static const int _tagInteger = 0x02;
  static const int _tagOctetString = 0x04;
  static const int _tagNull = 0x05;
  static const int _tagOid = 0x06;
  static const int _tagSequence = 0x30;

  /// يبني حزمة SNMP v2c كاملة (SEQUENCE (version, community, PDU (...)))
  Uint8List _buildRequest({
    required int pduType,
    required int requestId,
    required List<String> oids,
    int errorStatus = 0,
    int errorIndex = 0,
    List<List<int>>? octets,
  }) {
    // varbinds: SEQUENCE of SEQUENCE (OID, NULL) — وفي SET: ‏(OID, OctetString).
    final varbindsList = <int>[];
    for (var i = 0; i < oids.length; i++) {
      final oidBytes = _encodeOid(oids[i]);
      final vb = <int>[
        ..._tlv(_tagOid, oidBytes),
        ...(octets != null ? _tlv(_tagOctetString, octets[i]) : _tlv(_tagNull, const [])),
      ];
      varbindsList.addAll(_tlv(_tagSequence, vb));
    }
    final varbinds = _tlv(_tagSequence, varbindsList);

    // PDU: request-id, error-status/non-repeaters, error-index/max-reps, varbinds
    final pdu = <int>[
      ..._tlv(_tagInteger, _encodeInt(requestId)),
      ..._tlv(_tagInteger, _encodeInt(errorStatus)),
      ..._tlv(_tagInteger, _encodeInt(errorIndex)),
      ...varbinds,
    ];
    final pduBytes = _tlv(pduType, pdu);

    // Message: version=1 (v2c), community, pdu
    final msg = <int>[
      ..._tlv(_tagInteger,
          _encodeInt(1)), // v2c = version 1 (0-indexed: v1=0, v2c=1)
      ..._tlv(_tagOctetString, community.codeUnits),
      ...pduBytes,
    ];

    return Uint8List.fromList(_tlv(_tagSequence, msg));
  }

  /// TLV: tag + length + value (BER)
  List<int> _tlv(int tag, List<int> value) {
    return [tag, ..._encodeLength(value.length), ...value];
  }

  /// BER length: short form (<128) أو long form (0x80 + n بايت big-endian)
  List<int> _encodeLength(int len) {
    if (len < 128) return [len];
    final bytes = <int>[];
    int n = len;
    while (n > 0) {
      bytes.insert(0, n & 0xFF);
      n >>= 8;
    }
    return [0x80 | bytes.length, ...bytes];
  }

  /// BER integer (signed) — أضف leading 0x00 لو الـMSB set لمنع سالب.
  List<int> _encodeInt(int v) {
    if (v == 0) return [0x00];
    final bytes = <int>[];
    int n = v.abs();
    while (n > 0) {
      bytes.insert(0, n & 0xFF);
      n >>= 8;
    }
    if (v > 0 && (bytes[0] & 0x80) != 0) bytes.insert(0, 0x00);
    if (v < 0) {
      // two's complement encoding for negative
      // (Mimosa OIDs don't need negative request IDs, but keep it correct)
      // ~n + 1 in variable-length representation. Simple hack for typical
      // range — we don't use negative in this file.
      throw UnimplementedError(
          'negative int not supported in this minimal encoder');
    }
    return bytes;
  }

  /// OID → bytes (base-128 encoding). First byte = 40*a + b.
  List<int> _encodeOid(String oid) {
    final parts = oid.split('.').map(int.parse).toList();
    if (parts.length < 2) {
      throw ArgumentError('OID must have ≥2 components: $oid');
    }
    final bytes = <int>[parts[0] * 40 + parts[1]];
    for (int i = 2; i < parts.length; i++) {
      bytes.addAll(_encodeBase128(parts[i]));
    }
    return bytes;
  }

  List<int> _encodeBase128(int v) {
    if (v < 128) return [v];
    final buf = <int>[];
    while (v > 0) {
      buf.insert(0, v & 0x7F);
      v >>= 7;
    }
    // set high bit on all but last
    for (int i = 0; i < buf.length - 1; i++) {
      buf[i] |= 0x80;
    }
    return buf;
  }

  // ═══════════════════════════════════════════════════════════
  // BER decoding — response parser
  // ═══════════════════════════════════════════════════════════

  List<Varbind> _parseResponse(Uint8List data, {int? expectedRequestId}) {
    final r = _Reader(data);
    r.expect(_tagSequence);
    r.readLength();

    // version
    r.expect(_tagInteger);
    final vLen = r.readLength();
    r.pos += vLen;

    // community
    r.expect(_tagOctetString);
    final cLen = r.readLength();
    r.pos += cLen;

    // PDU
    final pduTag = r.data[r.pos++];
    if (pduTag != _pduGetResponse) {
      throw SnmpException('غير متوقّع: PDU tag = 0x${pduTag.toRadixString(16)} '
          '(المتوقّع 0xA2 GetResponse)');
    }
    r.readLength();

    // request-id
    r.expect(_tagInteger);
    final ridLen = r.readLength();
    final rid = _readIntBytes(r.data, r.pos, ridLen);
    r.pos += ridLen;
    if (expectedRequestId != null && rid != expectedRequestId) {
      if (kDebugMode) {
        debugPrint(
            '⚠️ SNMP request-id mismatch: expected=$expectedRequestId got=$rid');
      }
    }

    // error-status
    r.expect(_tagInteger);
    final esLen = r.readLength();
    final errStatus = _readIntBytes(r.data, r.pos, esLen);
    r.pos += esLen;

    // error-index
    r.expect(_tagInteger);
    final eiLen = r.readLength();
    r.pos += eiLen;

    if (errStatus != 0) {
      throw SnmpException(
          'SNMP error-status=$errStatus (${_errorText(errStatus)})');
    }

    // varbinds SEQUENCE
    r.expect(_tagSequence);
    final vbListLen = r.readLength();
    final vbEnd = r.pos + vbListLen;

    final result = <Varbind>[];
    while (r.pos < vbEnd) {
      r.expect(_tagSequence);
      final vbLen = r.readLength();
      final vbEnd2 = r.pos + vbLen;

      // OID
      r.expect(_tagOid);
      final oidLen = r.readLength();
      final oid = _decodeOid(r.data.sublist(r.pos, r.pos + oidLen));
      r.pos += oidLen;

      // value (any tag)
      final valueTag = r.data[r.pos++];
      final valueLen = r.readLength();
      final valueBytes = r.data.sublist(r.pos, r.pos + valueLen);
      r.pos += valueLen;

      result.add(Varbind(
        oid: oid,
        rawTag: valueTag,
        rawBytes: valueBytes,
      ));

      r.pos = vbEnd2; // safety
    }

    return result;
  }

  static String _decodeOid(List<int> bytes) {
    if (bytes.isEmpty) return '';
    final parts = <int>[bytes[0] ~/ 40, bytes[0] % 40];
    int i = 1;
    while (i < bytes.length) {
      int v = 0;
      while (i < bytes.length && (bytes[i] & 0x80) != 0) {
        v = (v << 7) | (bytes[i] & 0x7F);
        i++;
      }
      if (i < bytes.length) {
        v = (v << 7) | bytes[i];
        i++;
      }
      parts.add(v);
    }
    return parts.join('.');
  }

  static int _readIntBytes(Uint8List data, int start, int len) {
    if (len == 0) return 0;
    int v = 0;
    final signBit = (data[start] & 0x80) != 0;
    for (int i = 0; i < len; i++) {
      v = (v << 8) | data[start + i];
    }
    if (signBit && len < 8) {
      v -= 1 << (len * 8);
    }
    return v;
  }

  static String _errorText(int status) {
    switch (status) {
      case 1:
        return 'tooBig — الحزمة كبيرة جدّاً';
      case 2:
        return 'noSuchName — OID غير موجود';
      case 3:
        return 'badValue';
      case 5:
        return 'genErr — خطأ عام';
      default:
        return 'unknown';
    }
  }
}

// ═══════════════════════════════════════════════════════════
// Varbind — نتيجة SNMP (OID + قيمة مُترجَمة)
// ═══════════════════════════════════════════════════════════

class Varbind {
  final String oid;
  final int rawTag;
  final Uint8List rawBytes;

  Varbind({required this.oid, required this.rawTag, required this.rawBytes});

  /// هل ردّ الجهاز بأنّ هذا الـOID **غير موجود** عنده؟
  ///
  /// 🐛 عطلٌ صامت (٢٠٢٦-٠٩-٠٢): `asInt` يعيد صفراً لأيّ وسمٍ مجهول،
  /// بما فيه هذه الوسوم الثلاثة. فكان «الـOID غير موجود» يظهر في
  /// السجلّ وفي الواجهة رقماً صفراً لا يُميَّز عن قيمةٍ حقيقيّة —
  /// وضاعت أشهرٌ من قراءة أصفارٍ تُظنّ بيانات.
  ///
  /// 0x80 noSuchObject · 0x81 noSuchInstance · 0x82 endOfMibView
  bool get isAbsent => rawTag == 0x80 || rawTag == 0x81 || rawTag == 0x82;

  /// `null` حين يكون الـOID غائباً — لتُميّز الشاشة «لا يدعمه الجهاز»
  /// عن «القيمة صفر».
  int? get asIntOrNull => isAbsent ? null : asInt;

  /// هل الوسم عدديّ (INTEGER · Counter32 · Gauge32 · TimeTicks ·
  /// Counter64)؟ `asInt` يُعيد صفراً لما سواه، وصفرٌ من نصٍّ ليس قراءة.
  bool get isNumeric =>
      rawTag == 0x02 ||
      rawTag == 0x41 ||
      rawTag == 0x42 ||
      rawTag == 0x43 ||
      rawTag == 0x46;

  /// القيمة كنص — يعمل مع OctetString + OID + IpAddress.
  String get asString {
    if (isAbsent) return '<غير موجود>';
    switch (rawTag) {
      case 0x04: // OCTET STRING
        return String.fromCharCodes(rawBytes);
      case 0x06: // OID
        return SnmpV2c._decodeOid(rawBytes);
      case 0x40: // IpAddress (4 bytes)
        if (rawBytes.length == 4) {
          return '${rawBytes[0]}.${rawBytes[1]}.${rawBytes[2]}.${rawBytes[3]}';
        }
        return rawBytes.join('.');
      default:
        return asInt.toString();
    }
  }

  /// القيمة كعدد صحيح — يعمل مع INTEGER / Counter32 / Gauge32 / TimeTicks / Counter64.
  int get asInt {
    switch (rawTag) {
      case 0x02: // INTEGER (signed)
        return SnmpV2c._readIntBytes(rawBytes, 0, rawBytes.length);
      case 0x41: // Counter32
      case 0x42: // Gauge32 / Unsigned32
      case 0x43: // TimeTicks
      case 0x46: // Counter64
        int v = 0;
        for (final b in rawBytes) {
          v = (v << 8) | b;
        }
        return v;
      default:
        return 0;
    }
  }

  /// MAC address (OCTET STRING 6 bytes)
  String? get asMac {
    if (rawTag != 0x04 || rawBytes.length != 6) return null;
    return rawBytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join(':')
        .toUpperCase();
  }

  /// hex dump للـdebug
  String get asHex {
    return rawBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ');
  }

  /// end-of-mib-view (SNMPv2 exception) — tag = 0x82
  bool get isEndOfMibView => rawTag == 0x82;
  bool get isNoSuchObject => rawTag == 0x80;
  bool get isNoSuchInstance => rawTag == 0x81;

  @override
  String toString() =>
      'Varbind($oid, tag=0x${rawTag.toRadixString(16)}, value=$asString)';
}

class _Reader {
  final Uint8List data;
  int pos = 0;
  _Reader(this.data);

  void expect(int tag) {
    if (pos >= data.length) {
      throw SnmpException('SNMP response truncated');
    }
    final got = data[pos++];
    if (got != tag) {
      throw SnmpException(
          'BER expected tag 0x${tag.toRadixString(16)} got 0x${got.toRadixString(16)} at pos ${pos - 1}');
    }
  }

  int readLength() {
    if (pos >= data.length) throw SnmpException('BER length truncated');
    final first = data[pos++];
    if (first < 128) return first;
    final n = first & 0x7F;
    if (n == 0 || n > 4) {
      throw SnmpException('BER unsupported length form: $n bytes');
    }
    int len = 0;
    for (int i = 0; i < n; i++) {
      len = (len << 8) | data[pos++];
    }
    return len;
  }
}

// ═══════════════════════════════════════════════════════════
// Exceptions
// ═══════════════════════════════════════════════════════════

class SnmpException implements Exception {
  final String message;
  SnmpException(this.message);
  @override
  String toString() => message;
}

class SnmpTimeoutException extends SnmpException {
  SnmpTimeoutException(super.msg);
}

/// دور عنوانٍ «بالدور»: هل في الطريق طلب، ومن ينتظر — الأماميّ ثمّ الخلفيّ.
class _Turns {
  bool busy = false;

  /// الدور ممسوكٌ لحظةً لطلبٍ أماميّ تالٍ ([SnmpV2c.frontGrace]).
  Timer? grace;

  /// أدوارٌ أماميّة متتالية والخلفيّ ينتظر ([SnmpV2c.frontRunMax]).
  int frontRun = 0;
  final Queue<Completer<void>> front = Queue<Completer<void>>();
  final Queue<Completer<void>> back = Queue<Completer<void>>();
}

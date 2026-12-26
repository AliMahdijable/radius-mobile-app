import 'package:flutter/foundation.dart';

import '../models/radio_edit.dart' show RadioEditException;
import 'mikrotik_binary_api.dart';
import 'mikrotik_radio_edit.dart';

/// جلسة PPP قائمة على الراوتر (مشتركٌ متّصل بـPPPoE أو بنفق).
@immutable
class RosPppSession {
  const RosPppSession({required this.id, required this.name, this.service = '', this.callerId = '', this.address = '', this.uptime = ''});

  /// معرّفها الداخليّ على الراوتر (`*8000A1`) — يتبدّل مع كلّ اتّصالٍ جديد، ويأخذه غيرها بعد انتهائها.
  final String id;

  /// اسم المشترك.
  final String name;

  /// `pppoe` · `l2tp` · `ovpn` · `pptp` · `sstp`
  final String service;

  /// ماك جهازه (PPPoE) أو عنوانه (الأنفاق).
  final String callerId;
  final String address;

  /// كما يكتبه الراوتر: «1d2h3m4s».
  final String uptime;
}

/// ما قُرئ من جلسات الراوتر: عددها دائماً، وقائمتها كلّها حين لا تتجاوز [MikrotikPpp.listMax].
@immutable
class RosPppList {
  const RosPppList({required this.total, required this.sessions, required this.complete});

  /// عدد الجلسات القائمة على الراوتر.
  final int total;

  /// الجلسات — كلّها حين [complete]، وفارغةٌ لراوترٍ كبير (يُبحث فيه بالاسم كاملاً).
  final List<RosPppSession> sessions;
  final bool complete;
}

/// ما تحتاجه شاشة الجلسات من الراوتر — يُستبدل في اختبار الشاشة.
abstract class RouterPppLink {
  Future<RosPppList> list();

  /// جلسات مشتركٍ باسمه **كاملاً** (الراوتر لا يبحث بجزءٍ من الاسم).
  Future<List<RosPppSession>> find(String name);

  /// يقطع الجلسة — جهاز المشترك يعيد الاتّصال وحده. يرمي [RadioEditException] بـ`gone` حين لم تعد الجلسة قائمة، وبـ`net` حين
  /// انقطع الاتّصال قبل ردّ الراوتر (لا يُعرف هل قُطعت).
  Future<void> disconnect(RosPppSession s);
  Future<void> close();
}

/// «جلسات PPP» على ميكروتك (٢٦ ديسمبر — السطر ٨ من جدول تعديل الأجهزة): قراءة الجلسات القائمة وقطع جلسة مشتركٍ ليعيد الاتّصال
/// (باقةٌ تغيّرت، عنوانٌ علق، سرعةٌ لم تتحدّث) — من الراوتر مباشرةً لمن راوتره هو خادم الـPPPoE.
///
/// لا رجوع يُسلَّح هنا: الجلسة المقطوعة يعيدها جهاز المشترك نفسه بعد ثوانٍ — والقطع لا يمسّ إعداداً على الراوتر.
/// ما يُحرَس: **أيّ جلسةٍ تُقطع**. معرّف الجلسة يتبدّل مع كلّ اتّصال ويأخذه غيرها بعد انتهائها، فالقائمة على الشاشة قد تحمل معرّفاً
/// صار لمشتركٍ آخر — فلا قطع قبل أن يُقرأ من الراوتر الآن أنّ المعرّف ما زال لهذا الاسم بعينه.
///
/// ⛔ أمر الكتابة واحدٌ وحده ([writeCommands]). الاختبار يثبّت ذلك.
/// ⛔ الـAPI وحده (كالمنافذ).
/// ⛔ لم تُجرَّب على راوترٍ حقيقيّ بعد ⇒ القدرة `ppp:routeros` مغلقةٌ بالخادم حتى تنجح تجربتها.
class MikrotikPpp implements RouterPppLink {
  MikrotikPpp._(this._l);
  final RosLink _l;

  static const cmdRemove = '/ppp/active/remove';

  /// كلّ ما يُكتب على الجهاز.
  @visibleForTesting
  static const writeCommands = [cmdRemove];

  /// راوترٌ عليه أكثر منها لا تُقرأ قائمته كلّها (آلاف الصفوف في كلّ فتح) — يُبحث فيه بالاسم كاملاً.
  static const listMax = 400;

  static const _props = '.id,name,service,caller-id,address,uptime';

  /// يفتح الطريق إلى الراوتر بحساب الجهاز المحفوظ — الـAPI وحده، ومنفذه المقفل يُقال بسببه.
  static Future<MikrotikPpp> open({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    return MikrotikPpp._(await MikrotikRadioEdit.openLink(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds, timeout: timeout, apiOnly: true));
  }

  @override
  Future<void> close() async {
    try {
      await _l.close();
    } catch (_) {}
  }

  static String _clean(String msg) => msg.replaceAll(RegExp(r'\s+'), ' ').trim();
  static bool _isPerm(String msg) => msg.toLowerCase().contains('not enough permissions');
  static bool _okId(String id) => RegExp(r'^\*[0-9A-Fa-f]{1,8}$').hasMatch(id);

  /// اسمٌ يُرسل في كلمة استعلام: حروفٌ تُطبع وحدها، بلا سطرٍ جديد ولا حرف تحكّم.
  @visibleForTesting
  static bool okName(String name) => name.isNotEmpty && name.length <= 64 && !RegExp(r'[\x00-\x1F\x7F]').hasMatch(name);

  Future<List<Map<String, String>>> _q(List<String> words) => _l.api(words);

  RadioEditException _readError(MikrotikBinaryException e) => _l.broken
      ? RadioEditException('انقطع الاتّصال بالراوتر — أعد المحاولة', code: 'net')
      : RadioEditException('تعذّرت قراءة جلسات الراوتر: ${_clean(e.message)}');

  static List<RosPppSession> _sessions(Iterable<Map<String, String>> rows) => [
        for (final r in rows)
          if ((r['.id'] ?? '').isNotEmpty && (r['name'] ?? '').isNotEmpty)
            RosPppSession(
              id: r['.id']!,
              name: r['name']!,
              service: (r['service'] ?? '').trim(),
              callerId: (r['caller-id'] ?? '').trim(),
              address: (r['address'] ?? '').trim(),
              uptime: (r['uptime'] ?? '').trim(),
            ),
      ];

  @override
  Future<RosPppList> list() async {
    // العدد أوّلاً: به يُعرف هل تُقرأ القائمة كلّها
    int? total;
    try {
      final c = await _q(['/ppp/active/print', '=count-only=']);
      total = int.tryParse((c.isEmpty ? '' : (c.first['ret'] ?? '')).trim());
    } on MikrotikBinaryException catch (e) {
      if (_l.broken) throw _readError(e);
      // راوترٌ لا يعدّ بهذه الصيغة: تُقرأ القائمة وتُعدّ هنا
    }
    if (total != null && total > listMax) return RosPppList(total: total, sessions: const [], complete: false);
    final List<Map<String, String>> rows;
    try {
      rows = await _q(['/ppp/active/print', '=.proplist=$_props']);
    } on MikrotikBinaryException catch (e) {
      throw _readError(e);
    }
    final all = _sessions(rows);
    // قائمةٌ كبرت بين العدّ والقراءة (أو راوترٌ لم يعدّ): تُعرض كاملةً ما دامت قُرئت
    return RosPppList(total: all.length, sessions: all, complete: true);
  }

  @override
  Future<List<RosPppSession>> find(String name) async {
    final n = name.trim();
    if (!okName(n)) throw RadioEditException('اسم المشترك بحروفٍ لا تُرسل بأمان', code: 'refused');
    final List<Map<String, String>> rows;
    try {
      rows = await _q(['/ppp/active/print', '?name=$n', '=.proplist=$_props']);
    } on MikrotikBinaryException catch (e) {
      throw _readError(e);
    }
    // الاسم يُفحص هنا أيضاً: طريقٌ يتجاهل «?name=» يعيد جلسات الراوتر كلّها
    return [for (final s in _sessions(rows)) if (s.name == n) s];
  }

  @override
  Future<void> disconnect(RosPppSession s) async {
    if (!_okId(s.id)) throw RadioEditException('لم يُقرأ معرّف الجلسة — حدّث القائمة');
    // ١) الجلسة كما هي على الراوتر الآن: المعرّف ما زال لهذا الاسم بعينه
    final now = await find(s.name);
    if (!now.any((x) => x.id == s.id)) {
      throw RadioEditException(
          now.isEmpty ? 'الجلسة لم تعد قائمة — المشترك غير متّصلٍ الآن' : 'جلسة المشترك تجدّدت منذ قُرئت القائمة — حدّثها ثمّ أعد',
          code: 'gone');
    }
    // ٢) القطع
    try {
      await _q([cmdRemove, '=.id=${s.id}']);
    } on MikrotikBinaryException catch (e) {
      if (e.message.toLowerCase().contains('no such item')) {
        throw RadioEditException('الجلسة انتهت قبل قطعها — المشترك يعيد الاتّصال وحده', code: 'gone');
      }
      if (_isPerm(e.message)) {
        throw RadioEditException('حساب الجهاز المحفوظ للقراءة فقط — قطع الجلسات يحتاج حساباً له صلاحيّة الكتابة (write) على الراوتر', code: 'perm');
      }
      // أُرسل ولم يصل ردّه: لا يُعرف هل قُطعت
      if (_l.broken) throw RadioEditException('انقطع الاتّصال بالراوتر أثناء قطع الجلسة — حدّث القائمة لترى ما تمّ', code: 'net');
      throw RadioEditException('رفض الراوتر قطع الجلسة: ${_clean(e.message)}', code: 'refused');
    }
    // ٣) تحقّق: المعرّف القديم لم يعد قائماً (وجلسةٌ جديدة للمشترك بمعرّفٍ آخر = أعاد الاتّصال، وهذا المطلوب)
    final List<RosPppSession> after;
    try {
      after = await find(s.name);
    } on RadioEditException catch (e) {
      // القطع ردّ عليه الراوتر بـ«تمّ»؛ التحقّق وحده تعذّر
      if (e.code == 'net') return;
      rethrow;
    }
    if (after.any((x) => x.id == s.id)) throw RadioEditException('الجلسة ما زالت قائمةً على الراوتر', code: 'unsupported');
  }
}

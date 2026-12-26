import 'package:flutter/foundation.dart';

import '../models/radio_edit.dart' show RadioEditException;
import 'mikrotik_binary_api.dart';
import 'mikrotik_radio_edit.dart';

/// ملفّ نسخةٍ احتياطيّة على الراوتر.
@immutable
class RosBackupFile {
  const RosBackupFile({required this.id, required this.name, this.sizeBytes, this.created = ''});

  /// معرّف الملفّ الداخليّ على الجهاز (`*1F`).
  final String id;

  /// الاسم كما على الجهاز، بلاحقته (`ms-20261226-0300.backup` · `flash/ms-…`).
  final String name;
  final int? sizeBytes;

  /// وقت الإنشاء بنصّ الجهاز وساعته.
  final String created;

  /// نسخةٌ أنشأها التطبيق (باسمه) — هي وحدها تُحذف من هنا؛ نسخ المالك لا تُمسّ.
  bool get ours => MikrotikBackup.ourName.hasMatch(name);

  /// متى أُنشئت نسخة التطبيق — **من اسمها** (ساعة الهاتف لحظتها): ساعة الراوتر قد تكون خاطئةً تماماً (سكترا التجربة الحيّة أرّخا
  /// ملفّيهما 2009 و2010)، فتاريخ الجهاز لا يُعرض لها. null لنسخةٍ ليست من التطبيق.
  DateTime? get takenAt {
    final m = RegExp(r'ms-(\d{4})(\d{2})(\d{2})-(\d{2})(\d{2})(?:-(\d{2}))?\.backup$').firstMatch(name);
    if (m == null || !ours) return null;
    final v = [for (var i = 1; i <= 6; i++) int.tryParse(m.group(i) ?? '0') ?? 0];
    if (v[1] < 1 || v[1] > 12 || v[2] < 1 || v[2] > 31 || v[3] > 23 || v[4] > 59 || v[5] > 59) return null;
    return DateTime(v[0], v[1], v[2], v[3], v[4], v[5]);
  }
}

@immutable
class RosBackupState {
  const RosBackupState({required this.files, this.freeBytes, this.flashDir = false, this.version = ''});
  final List<RosBackupFile> files;

  /// المساحة الحرّة على تخزين الجهاز؛ null = لم تُقرأ.
  final int? freeBytes;

  /// للجهاز مجلّد `flash` (ما خارجه ذاكرةٌ مؤقّتة تُمحى بإعادة التشغيل) ⇒ النسخة تُحفظ داخله.
  final bool flashDir;
  final String version;
}

/// ما تحتاجه شاشة النسخ الاحتياطيّة من الجهاز — يُستبدل في اختبار الشاشة.
abstract class RouterBackupSession {
  Future<RosBackupState> read();

  /// اسم النسخة التي ستُنشأ الآن (يُسجَّل قبل لمس الجهاز). يرمي حين لا تكفي المساحة.
  Future<String> nextName();
  Future<RosBackupFile> create(String name);
  Future<void> remove(RosBackupFile f);
  Future<void> close();
}

/// «نسخة احتياطيّة على الراوتر» (٢٦ ديسمبر — السطر ٨ من جدول تعديل الأجهزة): `/system backup save` على RouterOS — الملفّ يُحفظ
/// **على الراوتر نفسه** ولا يخرج منه (فيه إعداده كلّه بأسراره)، نقطةَ رجوعٍ قبل أيّ تعديل. الاسترجاع من WinBox (Files ← Restore) —
/// لا يُعرض هنا: يعيد تشغيل الراوتر ويستبدل إعداده كلّه.
///
/// ⛔ أمرا الكتابة اثنان وحدهما ([writeCommands]): إنشاء النسخة، وحذف نسخةٍ **أنشأها التطبيق** ([ourName]). الاختبار يثبّت ذلك.
/// الإنشاء يُتحقَّق منه بالقراءة: نسخةٌ لم تظهر في ملفّات الجهاز بعد الأمر لا تُعدّ منشأة.
/// ✅ جُرّب حيّاً (٢٦ ديسمبر، بكلمة المالك، على سكترَيه الفارغين BaseBox 5 · RouterOS 6.49.19 — هذا الكود نفسه عبر وسيطٍ، بالطريقين
/// على الجهازين): القراءة (لا نسخ، 107 ميغابايت حرّة، بلا مجلّد flash)؛ الإنشاء ~0.5 ث ثمّ النسخة ظاهرةٌ باسمها (30–35 كيلوبايت،
/// معرّفها `*1F010208` — ثمانية أرقام ستّ عشريّة)؛ طرفيّة SSH تطبع «Configuration backup saved» ثمّ علامتنا؛ الحذف (بالمعرّف في
/// الـAPI وبالاسم في SSH) ثمّ الراوتر على ملفّاته الأولى. `creation-time` بساعة الراوتر (كانت 2009 و2010!) ⇒ تاريخ نسخنا من اسمها.
/// لم يُجرَّب حيّاً: RouterOS 7، وجهازٌ بمجلّد `flash` (الاسم يُسبق به — من الوثائق).
class MikrotikBackup implements RouterBackupSession {
  MikrotikBackup._(this._l);
  final RosLink _l;

  String get via => _l.via;

  static const cmdSave = '/system/backup/save';
  static const cmdRemove = '/file/remove';

  /// كلّ ما يُكتب على الجهاز.
  @visibleForTesting
  static const writeCommands = [cmdSave, cmdRemove];

  /// اسم نسخ التطبيق: `ms-YYYYMMDD-HHMM[-SS].backup`، داخل `flash/` حين وُجد.
  static final ourName = RegExp(r'^(flash/)?ms-\d{8}-\d{4}(-\d{2})?\.backup$');

  /// أقلّ مساحةٍ حرّة يُنشأ معها (نسخة الراوتر عادةً عشرات إلى مئات الكيلوبايتات).
  static const minFreeBytes = 2 * 1024 * 1024;

  /// يُنبَّه لحذف القديم حين تتجاوز نسخ التطبيق هذا العدد.
  static const keepHint = 3;

  // ─────────────── سكربتات SSH (بحروفها — تُطابَق في الاختبار وفي وسيط التجربة الحيّة) ───────────────

  /// المساحة والإصدار، ثمّ ملفّات النسخ (الاسم آخر السطر)، ثمّ هل يوجد `flash`، ثمّ سطر النهاية.
  static const sshReadScript = r':put ("START|kind=res|free=" . [/system resource get free-hdd-space] . "|version=" . [/system resource get version]); '
      r':foreach i in=[/file find where type="backup"] do={:local r [/file get $i]; '
      r':put ("START|kind=file|.id=" . $i . "|size=" . ($r->"size") . "|creation-time=" . ($r->"creation-time") . "|name=" . ($r->"name"))}; '
      r':put ("START|kind=flash|n=" . [:len [/file find where name="flash"]]); :put "END|backup"';

  /// الاسم بلا لاحقته (الراوتر يضيف `.backup`). null لاسمٍ ليس من أسمائنا.
  @visibleForTesting
  static String? sshSaveScript(String base) =>
      ourName.hasMatch('$base.backup') ? '/system backup save name="$base"; :put "START|ok=1"' : null;

  @visibleForTesting
  static String? sshRemoveScript(String name) =>
      ourName.hasMatch(name) ? '/file remove [find where name="$name"]; :put "START|ok=1"' : null;

  /// `ms-20261226-0300` من وقت الهاتف — و[seconds] حين وُجد اسم الدقيقة نفسها.
  @visibleForTesting
  static String baseName(DateTime t, {bool flash = false, bool seconds = false}) {
    String two(int n) => n.toString().padLeft(2, '0');
    final b = 'ms-${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${seconds ? '-${two(t.second)}' : ''}';
    return flash ? 'flash/$b' : b;
  }

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @visibleForTesting
  static void resetForTest() => clock = DateTime.now;

  /// يفتح الطريق إلى الراوتر — كإعدادات الراديو: الـAPI أو SSH بحساب الجهاز المحفوظ. المهلة أطول: حفظ النسخة يأخذ ثوانيَ.
  static Future<MikrotikBackup> open({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    Duration timeout = const Duration(seconds: 20),
  }) async =>
      MikrotikBackup._(await MikrotikRadioEdit.openLink(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds, timeout: timeout));

  @override
  Future<void> close() async {
    try {
      await _l.close();
    } catch (_) {}
  }

  static String _clean(String msg) => msg.replaceAll(RegExp(r'\s+'), ' ').trim();

  static RadioEditException _refused(String what, MikrotikBinaryException e) {
    if (e.message.toLowerCase().contains('not enough permissions')) {
      return RadioEditException('حساب الجهاز المحفوظ للقراءة فقط — النسخة الاحتياطيّة تحتاج حساباً له صلاحيّة الكتابة (write) على الراوتر', code: 'perm');
    }
    return RadioEditException('$what: ${_clean(e.message)}', code: 'refused');
  }

  RadioEditException _lost(String what) =>
      RadioEditException('انقطع الاتّصال بالراوتر أثناء $what — حدّث القائمة لترى ما تمّ', code: 'net');

  /// سطور `START|k=v|…|name=…` من مخرج الطرفيّة؛ بلا سطر النهاية ⇒ الجلسة انقطعت.
  static List<Map<String, String>> _sshRows(String out) {
    final lines = out.split(RegExp(r'\r?\n')).map((l) => l.trimRight()).toList();
    if (!lines.contains('END|backup')) throw MikrotikBinaryException('لم يكتمل ردّ الجهاز عبر SSH');
    final rows = <Map<String, String>>[];
    for (final line in lines) {
      if (!line.startsWith('START|')) continue;
      final cut = line.indexOf('|name=');
      final head = cut < 0 ? line : line.substring(0, cut);
      final row = <String, String>{};
      for (final piece in head.split('|').skip(1)) {
        final eq = piece.indexOf('=');
        if (eq > 0) row[piece.substring(0, eq)] = piece.substring(eq + 1);
      }
      if (cut >= 0) row['name'] = line.substring(cut + 6);
      rows.add(row);
    }
    return rows;
  }

  /// نتيجة أمر كتابةٍ على SSH: علامة النجاح، أو نصّ خطأ الجهاز، أو لا شيء (مآلٌ مجهول).
  static void _sshWritten(String out) {
    if (RegExp(r'^START\|ok=1\s*$', multiLine: true).hasMatch(out)) return;
    // «Saving system configuration» · «Configuration backup saved» سطرا تقدّمٍ لا خطأ
    final err = out
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty && !RegExp(r'^(saving system configuration|configuration backup saved)', caseSensitive: false).hasMatch(l), orElse: () => '');
    if (err.isEmpty) throw const _Unknown();
    throw MikrotikBinaryException(err.length > 160 ? err.substring(0, 160) : err);
  }

  /// النسخ الموجودة والمساحة الحرّة.
  @override
  Future<RosBackupState> read() async {
    try {
      if (_l.isSsh) {
        final rows = _sshRows(await _l.ssh(sshReadScript));
        final res = rows.where((r) => r['kind'] == 'res').firstOrNull ?? const {};
        return RosBackupState(
          files: _files(rows.where((r) => r['kind'] == 'file')),
          freeBytes: int.tryParse((res['free'] ?? '').trim()),
          flashDir: (int.tryParse((rows.where((r) => r['kind'] == 'flash').firstOrNull?['n'] ?? '').trim()) ?? 0) > 0,
          version: (res['version'] ?? '').trim(),
        );
      }
      final res = await _l.api(['/system/resource/print', '=.proplist=free-hdd-space,version']);
      final files = await _l.api(['/file/print', '?type=backup', '=.proplist=.id,name,type,size,creation-time']);
      final flash = await _l.api(['/file/print', '?name=flash', '=.proplist=name,type']);
      return RosBackupState(
        // النوع يُفحص هنا أيضاً: طريقٌ يتجاهل الفلتر يعيد ملفّات الراوتر كلّها
        files: _files(files.where((r) => r['type'] == 'backup' || (r['name'] ?? '').endsWith('.backup'))),
        freeBytes: res.isEmpty ? null : int.tryParse((res.first['free-hdd-space'] ?? '').trim()),
        flashDir: flash.any((r) => r['name'] == 'flash' && const {'directory', 'disk'}.contains(r['type'])),
        version: res.isEmpty ? '' : (res.first['version'] ?? '').trim(),
      );
    } on MikrotikBinaryException catch (e) {
      if (_l.broken) throw RadioEditException('انقطع الاتّصال بالراوتر — أعد المحاولة', code: 'net');
      throw RadioEditException('تعذّرت قراءة ملفّات الراوتر: ${_clean(e.message)}');
    }
  }

  static List<RosBackupFile> _files(Iterable<Map<String, String>> rows) {
    final out = [
      for (final r in rows)
        if ((r['name'] ?? '').isNotEmpty)
          RosBackupFile(id: r['.id'] ?? '', name: r['name']!, sizeBytes: int.tryParse((r['size'] ?? '').trim()), created: (r['creation-time'] ?? '').trim()),
    ];
    // الأحدث أوّلاً: أسماء التطبيق تُرتَّب بتاريخها، وغيرها بعدها كما جاء
    out.sort((a, b) {
      if (a.ours != b.ours) return a.ours ? -1 : 1;
      return a.ours ? b.name.replaceFirst('flash/', '').compareTo(a.name.replaceFirst('flash/', '')) : 0;
    });
    return out;
  }

  /// الاسم الذي ستأخذه نسخةٌ تُنشأ الآن — يُسجَّل قبل لمس الجهاز. يرمي حين لا تكفي المساحة.
  @override
  Future<String> nextName() async {
    final st = await read();
    final free = st.freeBytes;
    if (free != null && free < minFreeBytes) {
      throw RadioEditException('المساحة الحرّة على الراوتر لا تكفي لنسخةٍ احتياطيّة — احذف ملفّاتٍ قديمة منه أوّلاً', code: 'refused');
    }
    final now = clock();
    final taken = {for (final f in st.files) f.name};
    var base = baseName(now, flash: st.flashDir);
    if (taken.contains('$base.backup')) base = baseName(now, flash: st.flashDir, seconds: true);
    if (taken.contains('$base.backup')) throw RadioEditException('أُنشئت نسخةٌ للتوّ — انتظر لحظةً ثمّ أعد', code: 'refused');
    return '$base.backup';
  }

  /// ينشئ النسخة باسم [name] (من [nextName]) ثمّ يتحقّق أنّها ظهرت في ملفّات الجهاز. يرمي [RadioEditException] برسالةٍ تُعرض.
  @override
  Future<RosBackupFile> create(String name) async {
    if (!ourName.hasMatch(name)) throw RadioEditException('اسم نسخةٍ غير صالح');
    final base = name.substring(0, name.length - '.backup'.length);
    try {
      if (_l.isSsh) {
        _sshWritten(await _l.ssh(sshSaveScript(base)!));
      } else {
        await _l.api([cmdSave, '=name=$base']);
      }
    } on _Unknown {
      throw _lost('إنشاء النسخة');
    } on MikrotikBinaryException catch (e) {
      if (_l.broken) throw _lost('إنشاء النسخة');
      throw _refused('رفض الراوتر إنشاء النسخة', e);
    }
    final made = (await read()).files.where((f) => f.name == name).firstOrNull;
    if (made == null || (made.sizeBytes ?? 1) <= 0) {
      throw RadioEditException('الراوتر لم يُظهر النسخة بعد إنشائها — لا تُعدّ منشأة', code: 'unsupported');
    }
    return made;
  }

  /// يحذف نسخةً أنشأها التطبيق — وغيرها يُرفض هنا قبل أيّ أمر.
  @override
  Future<void> remove(RosBackupFile f) async {
    if (!f.ours) throw RadioEditException('هذه النسخة لم ينشئها التطبيق — احذفها من صفحة الراوتر', code: 'refused');
    try {
      if (_l.isSsh) {
        _sshWritten(await _l.ssh(sshRemoveScript(f.name)!));
      } else {
        if (!RegExp(r'^\*[0-9A-Fa-f]{1,8}$').hasMatch(f.id)) throw RadioEditException('لم يُقرأ معرّف الملفّ — حدّث القائمة');
        await _l.api([cmdRemove, '=.id=${f.id}']);
      }
    } on _Unknown {
      throw _lost('حذف النسخة');
    } on MikrotikBinaryException catch (e) {
      if (_l.broken) throw _lost('حذف النسخة');
      throw _refused('رفض الراوتر حذف النسخة', e);
    }
    if ((await read()).files.any((x) => x.name == f.name)) {
      throw RadioEditException('النسخة ما زالت على الراوتر — لم تُحذف', code: 'unsupported');
    }
  }
}

/// أمر كتابةٍ على SSH بلا علامة نجاحٍ ولا نصّ خطأ: مآله مجهول.
class _Unknown implements Exception {
  const _Unknown();
}

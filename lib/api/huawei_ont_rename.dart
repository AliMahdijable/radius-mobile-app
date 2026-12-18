import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'huawei_cli.dart';
import 'huawei_cli_reads.dart';
import 'huawei_olt.dart';
import 'snmp_client.dart';

/// كيف حُفظ الاسم.
enum HuaweiRenameVia { snmp, cli }

/// اسم المشترك على أولت هواوي (وصف الـONT) — ١٨ ديسمبر.
///
/// ⚠️ سطر أوامر الجهاز يرفض الحروف العربيّة: صفّارة BEL لكلّ بايتٍ فوق ASCII ثمّ يُسقطه (ثبت حيّاً بأمر عرضٍ لا يغيّر شيئاً:
/// `display ont info by-desc` بالاسم العربيّ ⇒ «The required ONT does not exist» والصدى بلا الحروف). فالاسم بالـSNMP:
/// community الكتابة تُقرأ من الجهاز نفسه بحساب «دخول الأوامر» (`display snmp-agent community write` — لا تُحفظ ولا تُطبع)، ثمّ
/// SET على عمود الوصف (‏43.1.9) بالبايتات كما هي، ثمّ قراءةٌ تتحقّق أنّها حُفظت كما أُرسلت. ثبت حيّاً على 0/0/1 رقم 3: اسمٌ
/// تجريبيّ ثمّ إعادة الأصليّ مطابقاً بايتاً ببايت. وجهازٌ بلا community كتابة: سطر الأوامر للاسم الإنجليزيّ وحده.
class HuaweiOntRename {
  HuaweiOntRename._();

  /// حدٌّ آمن بالبايت (سطر الأوامر يقبل ١٢٨، والقراءة بالـSNMP رأيناها تقطع الأطول) — نحو ٣٠ حرفاً عربيّاً.
  static const maxBytes = 64;

  /// مسافاتٌ مفردة بلا رموز تحكّم.
  static String normalize(String name) =>
      name.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  /// ما يمنع الاسم، أو `null`.
  static String? problem(String name) {
    final n = normalize(name);
    if (n.isEmpty) return 'اكتب الاسم';
    if (n.contains('"')) return 'الاسم بلا علامة تنصيص (")';
    if (utf8.encode(n).length > maxBytes) return 'الاسم أطول ممّا تقبله البدالة — اختصره';
    return null;
  }

  static bool isAscii(String s) => RegExp(r'^[ !#-~]+$').hasMatch(s);

  /// الاختبارات: نتيجةٌ جاهزة بدل الجهاز.
  @visibleForTesting
  static Future<HuaweiRenameVia> Function(int slot, int port, int ontId, String name)? debugRename;

  /// الاختبارات: بايتات الاسم المُعادة (إرجاع ONT محذوفة).
  @visibleForTesting
  static Future<void> Function(int ontKey, List<int> bytes)? debugSetBytes;

  /// community الكتابة من الجهاز (`display snmp-agent community write`)، أو `null` — لا تُحفظ ولا تُطبع.
  static Future<String?> _writeCommunity(HuaweiCliTarget t) async {
    final cli = await HuaweiCli.open(host: t.host, port: t.port, user: t.user, pass: t.pass);
    try {
      return HuaweiCliParse.writeCommunity(await cli.run('display snmp-agent community write'));
    } on HuaweiCliException {
      return null;
    } finally {
      await cli.close();
    }
  }

  static Future<void> _setAndVerify(
      HuaweiCliTarget t, int snmpPort, String readCommunity, String write, int ontKey, List<int> bytes) async {
    final oid = HuaweiOlt.colOid(HuaweiOlt.descOid, ontKey);
    await SnmpV2c(host: t.host, port: snmpPort, community: write, timeout: const Duration(seconds: 5))
        .setOctets(oid, bytes);
    final back = await SnmpV2c(host: t.host, port: snmpPort, community: readCommunity, timeout: const Duration(seconds: 5))
        .get([oid]);
    if (back.isEmpty || back.first.isAbsent || !listEquals(back.first.rawBytes, bytes)) {
      throw const HuaweiCliException('أُرسل الاسم لكنّ البدالة لم تحفظه كما هو — أعد المحاولة');
    }
  }

  /// الاسم ببايتاته كما كانت (إرجاع ONT محذوفة: مسافة البداية وكلّ شيء) — بالـSNMP وحده.
  static Future<void> setDescBytes(HuaweiCliTarget t,
      {required int snmpPort, required String readCommunity, required int ontKey, required List<int> bytes}) async {
    final hook = debugSetBytes;
    if (hook != null) return hook(ontKey, bytes);
    final w = await _writeCommunity(t);
    if (w == null) throw const HuaweiCliException('لا كتابة SNMP في هذه البدالة — أُرجع الجهاز بلا اسمه');
    await _setAndVerify(t, snmpPort, readCommunity, w, ontKey, bytes);
  }

  /// يسمّي الـONT ‏[ontKey] (مفتاحها في اللقطة) ويتحقّق من الحفظ. [readCommunity] و[snmpPort] من بيانات الجهاز.
  static Future<HuaweiRenameVia> rename(
    HuaweiCliTarget t, {
    required int snmpPort,
    required String readCommunity,
    required int slot,
    required int port,
    required int ontId,
    required int ontKey,
    required String name,
  }) async {
    final n = normalize(name);
    final why = problem(n);
    if (why != null) throw HuaweiCliException(why);
    final hook = debugRename;
    if (hook != null) return hook(slot, port, ontId, n);

    String? write;
    final cli = await HuaweiCli.open(host: t.host, port: t.port, user: t.user, pass: t.pass);
    try {
      try {
        write = HuaweiCliParse.writeCommunity(await cli.run('display snmp-agent community write'));
      } on HuaweiCliException {
        write = null;
      }
      if (write == null) {
        if (!isAscii(n)) {
          throw const HuaweiCliException(
              'هذه البدالة لا تقبل العربيّ من سطر أوامرها ولا كتابة SNMP فيها — اكتب الاسم بحروفٍ إنجليزيّة');
        }
        await cli.run('config');
        await cli.run('interface gpon 0/$slot');
        await cli.run('ont modify $port $ontId desc "$n"');
        await cli.run('quit');
        return HuaweiRenameVia.cli;
      }
    } finally {
      await cli.close();
    }

    await _setAndVerify(t, snmpPort, readCommunity, write, ontKey, utf8.encode(n));
    return HuaweiRenameVia.snmp;
  }
}

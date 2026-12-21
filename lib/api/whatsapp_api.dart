import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/util/error_text.dart';
import '../core/util/format.dart';
import '../core/util/phone.dart' show waPhone;
import '../models/subscriber.dart';
import '../models/whatsapp_schedule.dart';
import '../services/auth_storage.dart';
import '../services/manual_wa_sender.dart';
import '../services/msg_format_store.dart';
import '../services/wa_targets.dart';
import '../services/merged_mode.dart';
import '../widgets/manual_wa_chip.dart';
import 'api_client.dart';
import 'broadcast_api.dart';
import 'company_route.dart';
import 'package_names_api.dart';
import 'portal_settings_api.dart';
import 'subscribers_api.dart';

/// ردّ POST /api/whatsapp/start-session-code (١٢ نوفمبر، بلاغ وكيل «فصل نهائياً ومجاي يربط»): رمز اقتران،
/// أو «متّصل أصلاً» على الرقم نفسه، أو 409 LINKED_TO_OTHER_NUMBER حين يكون الحساب مربوطاً على رقمٍ آخر —
/// يلزم «فكّ الربط» قبل رمز الرقم الجديد (كان الخادم يعيد الربط القديم بصمت فتكتب الشاشة «خطأ»).
class WaPairCodeStart {
  final bool ok;
  final String? code;
  final String? message;
  final bool alreadyConnected;
  final bool linkedToOtherNumber;
  final String? linkedPhone;
  final String? pushname;
  final String? requestedPhone;

  const WaPairCodeStart({
    required this.ok,
    this.code,
    this.message,
    this.alreadyConnected = false,
    this.linkedToOtherNumber = false,
    this.linkedPhone,
    this.pushname,
    this.requestedPhone,
  });

  static bool isLinkedToOtherNumber(Map<dynamic, dynamic> body) =>
      body['linkedToOtherNumber'] == true || body['code'] == 'LINKED_TO_OTHER_NUMBER';

  factory WaPairCodeStart.fromBody(Map<String, dynamic> body) {
    String? s(Object? v) {
      final t = v?.toString().trim();
      return (t == null || t.isEmpty) ? null : t;
    }

    final linkedOther = isLinkedToOtherNumber(body);
    final success = body['success'] == true;
    return WaPairCodeStart(
      ok: success && !linkedOther,
      // ⚠️ «code» في ردّ الرفض رمزُ سبب (LINKED_TO_OTHER_NUMBER) لا رمز اقتران.
      code: linkedOther ? null : (s(body['pairCode']) ?? (success ? s(body['code']) : null)),
      message: s(body['message']),
      alreadyConnected: body['alreadyConnected'] == true && !linkedOther,
      linkedToOtherNumber: linkedOther,
      linkedPhone: s(body['linkedPhone']),
      pushname: s(body['pushname']),
      requestedPhone: s(body['requestedPhone']),
    );
  }

  /// 9647xxxxxxxxx ⇒ 07xxxxxxxxx للعرض؛ غيرها أرقامه كما هي.
  static String localPhone(String? v) {
    final d = (v ?? '').split('@').first.replaceAll(RegExp(r'\D'), '');
    return RegExp(r'^9647\d{9}$').hasMatch(d) ? '0${d.substring(3)}' : d;
  }
}

/// A WhatsApp template row as the backend returns from
/// /api/whatsapp/templates/:adminId. We only need a tiny subset of
/// the fields the v1 web shows.
class WhatsTemplate {
  const WhatsTemplate({
    required this.templateType,
    required this.isActive,
    required this.messageContent,
    this.defaultChannel = 'auto',
  });

  /// e.g. 'debt_reminder' / 'expiry_warning' / 'subscriber_info'.
  final String templateType;
  final bool isActive;

  /// Raw body with {variable} placeholders the client renders before
  /// calling sendMessage.
  final String messageContent;

  /// 2026-08-26: قناة افتراضيّة لهذا القالب — 'auto' (بحسب binding
  /// المشترك) / 'whatsapp' (يجبر WA) / 'telegram' (يجبر TG). backend
  /// يقرأها في _v2NotifySubscriberWA ويمرّر forceChannel.
  final String defaultChannel;
}

/// «معلومات الوكيل» للقوالب (`GET /api/v2/whatsapp/templates/agent-info`، ٧ ديسمبر): أيّ كتلةٍ متاحة ونصّها كما يصل المشترك.
/// المفاتيح: `portal` (بوّابةٌ مفتوحة برمز الوكيل) · `pay` (زين كاش/ماستر) · `contact` (هاتف/واتساب/تلغرام…).
class TemplateAgentInfo {
  const TemplateAgentInfo({required this.available, required this.texts, this.qrOnly = false, this.values = const {}});

  static const keys = <String>['portal', 'pay', 'contact'];

  final Map<String, bool> available;

  /// نصّ الكتلة كما يصل (بقيم الحساب) — فارغ لغير المتاح.
  final Map<String, String> texts;

  /// فايبر اكس والكِت: الدخول برمز QR بلا رابط.
  final bool qrOnly;

  /// قيمة كلّ متغيّرٍ من [WhatsAppApi.agentInfoTokens] كما يملؤها الخادم لحظة الإرسال (`templateHelper.agentInfoValues`) — الكتل
  /// الثلاث بنصّ الخادم نفسه، والأجزاء من القيم الخامّة؛ الفارغ يُحذف سطره.
  final Map<String, String> values;

  bool has(String key) => available[key] == true;
  bool get any => keys.any(has);
  String textOf(String key) => texts[key] ?? '';

  /// ردّ الخادم (`data`) ⇒ النموذج؛ شكلٌ غير متوقّع ⇒ لا شيء متاح (لا يرمي).
  static TemplateAgentInfo fromJson(Object? data) {
    final d = _waMap(data) ?? const <String, dynamic>{};
    final av = _waMap(d['available']) ?? const <String, dynamic>{};
    final available = <String, bool>{};
    final texts = <String, String>{};
    for (final k in keys) {
      available[k] = _waBool(av[k]) == true;
      final t = _waMap(d[k])?['text'];
      texts[k] = available[k]! && t != null ? t.toString().trim() : '';
    }
    final qrOnly = _waBool(_waMap(d['portal'])?['qr_only']) == true;
    // الأجزاء كـagentInfoValues بالخادم: بلا محارف اتّجاهٍ خفيّة ومشذَّبة؛ الرابط للبوّابة المفتوحة برمزٍ وبلا QR وحده
    String raw(String block, String field) =>
        (_waMap(d[block])?[field]?.toString() ?? '').replaceAll(_aiBidi, '').trim();
    final code = available['portal'] == true && RegExp(r'^\d{6}$').hasMatch(raw('portal', 'code')) ? raw('portal', 'code') : '';
    final values = <String, String>{
      '{portal_info}': texts['portal']!,
      '{portal_link}': code.isNotEmpty && !qrOnly ? 'https://pro.mysvcs.net/mysub/?code=$code' : '',
      '{pay_methods}': texts['pay']!,
      '{pay_zaincash}': raw('pay', 'zaincash'),
      '{pay_master}': raw('pay', 'master'),
      '{contact}': texts['contact']!,
      '{support_phone}': raw('contact', 'phone'),
      '{whatsapp_number}': waLinkOf(raw('contact', 'whatsapp')),
      '{telegram}': raw('contact', 'telegram'),
    };
    return TemplateAgentInfo(available: available, texts: texts, qrOnly: qrOnly, values: values);
  }

  /// رابط واتساب التواصل كالخادم (`_waLink`): الدوليّ كما هو، والعراقيّ المحلّيّ 07… ⇒ 9647…؛ ناقصٌ أو غير دوليّ ⇒ لا رابط.
  /// التطبيع بـ[waPhone] (حارس wa_phone_test: لا رابط برقمٍ غير مطبَّع) — ويزيد على الخادم الأرقامَ العربيّة/الفارسيّة و96407….
  static String waLinkOf(String? n) {
    final wa = waPhone(n ?? '');
    if (wa.isEmpty || wa.startsWith('0') || wa.length < 10 || wa.length > 15) return '';
    return 'wa.me/$wa';
  }
}

// محارف الاتّجاه الخفيّة (LRM/RLM/LRE…/LRI…) — كـ_AI_BIDI بالخادم
final RegExp _aiBidi = RegExp('[\u200E\u200F\u202A-\u202E\u2066-\u2069]');

/// قالبٌ تتغيّر رسالته بـ«أضف معلوماتي للقوالب»: نوعه واسمه وحاله، ونصّه بعد الإضافة بعيّنة مشتركٍ وبمعلومات الحساب.
/// «هكذا تصل» (٢٠ ديسمبر): مسودّة القالب مملوءةً كما يُرسل — [wa] بعلامات واتساب («*…*» عريض) لصيغة الوكيل وسُمك خطّه، و[text]
/// بلا علامات، و[unknown] متغيّراتٌ لا يعرفها الخادم (تصل كما كُتبت).
class TemplatePreview {
  const TemplatePreview({required this.wa, required this.text, this.unknown = const []});
  final String wa;
  final String text;
  final List<String> unknown;
}

/// «معلوماتي في القوالب» (٢٠ ديسمبر): قالبٌ بقي فيه متغيّرٌ طُلب حذفه لأنّه داخل نصٍّ كتبه الوكيل بيده — يُقال له ولا يُمسّ.
class TemplateInfoKept {
  const TemplateInfoKept({required this.type, required this.name, required this.tokens});
  final String type;
  final String name;
  final List<String> tokens;
}

class TemplateInfoChange {
  const TemplateInfoChange({
    required this.type,
    required this.name,
    required this.active,
    required this.preview,
  });
  final String type;
  final String name;
  final bool active;
  final String preview;
}

Map<String, dynamic>? _waMap(dynamic value) {
  if (value is! Map) return null;
  return value.map((key, item) => MapEntry(key.toString(), item));
}

dynamic _waFirst(Map<String, dynamic>? source, List<String> keys) {
  if (source == null) return null;
  for (final key in keys) {
    final value = source[key];
    if (value != null) return value;
  }
  return null;
}

bool? _waBool(dynamic value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    switch (value.trim().toLowerCase()) {
      case 'true':
      case '1':
      case 'yes':
        return true;
      case 'false':
      case '0':
      case 'no':
        return false;
    }
  }
  return null;
}

int? _waInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

int? _waUnixSeconds(dynamic value) {
  final numeric = _waInt(value);
  if (numeric != null) {
    // WAHA returns seconds. Accept milliseconds as a defensive fallback.
    return numeric > 10000000000 ? numeric ~/ 1000 : numeric;
  }
  final parsed = DateTime.tryParse(value?.toString() ?? '');
  if (parsed == null) return null;
  return parsed.millisecondsSinceEpoch ~/ 1000;
}

/// WhatsApp's per-cycle allowance for opening new 1:1 conversations.
/// `CAPPED` blocks new conversations until [cycleEnd], while existing chats
/// keep working. The session must not be logged out or re-paired for this.
class WhatsMessageCapping {
  const WhatsMessageCapping({
    required this.status,
    this.totalQuota,
    this.usedQuota,
    this.cycleStart,
    this.cycleEnd,
    this.mvStatus,
    this.oteStatus,
  });

  final String status;
  final int? totalQuota;
  final int? usedQuota;
  final int? cycleStart;
  final int? cycleEnd;
  final String? mvStatus;
  final String? oteStatus;

  bool get isCapped => status == 'CAPPED';
  bool get isWarning => status.isNotEmpty && status != 'NONE' && !isCapped;

  static WhatsMessageCapping? fromJson(dynamic value) {
    final j = _waMap(value);
    if (j == null) return null;
    final status = (_waFirst(j, const [
              'cappingStatus',
              'capping_status',
              'status',
            ]) ??
            '')
        .toString()
        .toUpperCase();
    if (status.isEmpty && j.isEmpty) return null;
    return WhatsMessageCapping(
      status: status,
      totalQuota: _waInt(_waFirst(j, const ['totalQuota', 'total_quota'])),
      usedQuota: _waInt(_waFirst(j, const ['usedQuota', 'used_quota'])),
      cycleStart: _waUnixSeconds(_waFirst(
          j, const ['cycleStart', 'cycle_start', 'cycle_start_timestamp'])),
      cycleEnd: _waUnixSeconds(
          _waFirst(j, const ['cycleEnd', 'cycle_end', 'cycle_end_timestamp'])),
      mvStatus: _waFirst(j, const ['mvStatus', 'mv_status'])?.toString(),
      oteStatus: _waFirst(j, const ['oteStatus', 'ote_status'])?.toString(),
    );
  }
}

/// حالة اتصال واتساب الـadmin الحالية.
class WhatsConnectionStatus {
  const WhatsConnectionStatus({
    required this.connected,
    this.stabilizing = false,
    this.phone,
    this.pushname,
    this.platform,
    this.sessionStatus,
    this.needsPairing = false,
    this.metaRestricted = false,
    this.reachoutRestricted = false,
    this.restrictionEndsAt,
    this.restrictionEnforcementType,
    this.messageCapping,
    this.remoteLogoutAt,
    this.remoteLogoutAfterPairSec,
    this.sharedHostId,
    this.sharedHostUsername,
    this.sharedHostName,
  });
  const WhatsConnectionStatus.disconnected()
      : connected = false,
        stabilizing = false,
        phone = null,
        pushname = null,
        platform = null,
        sessionStatus = null,
        needsPairing = false,
        metaRestricted = false,
        reachoutRestricted = false,
        restrictionEndsAt = null,
        restrictionEnforcementType = null,
        messageCapping = null,
        remoteLogoutAt = null,
        remoteLogoutAfterPairSec = null,
        sharedHostId = null,
        sharedHostUsername = null,
        sharedHostName = null;
  final bool connected;
  final bool stabilizing;
  final String? phone;
  final String? pushname;
  final String? platform;
  final String? sessionStatus;
  final bool needsPairing;
  final bool metaRestricted;
  final bool reachoutRestricted;
  final int? restrictionEndsAt;
  final String? restrictionEnforcementType;
  final WhatsMessageCapping? messageCapping;

  /// ٢٣ أكتوبر: انفصالٌ من جهة واتساب (الخادم يختمه: كان متّصلاً فصار FAILED بلا إيقافٍ يدويّ) — ثوانٍ يونكس،
  /// وبُعده عن الربط بالثواني (null = لا يُعرف). يُمسح حين يعود متّصلاً.
  final int? remoteLogoutAt;
  final int? remoteLogoutAfterPairSec;

  /// «واتساب واحد لكلّ صفحاتك» (١٨ ديسمبر): الصفحة ترسل من واتساب صفحةٍ أخرى من صفحات الحساب — الخادم يضع `shared`
  /// (معرّف صفحة الرقم ويوزرها) والحال حال ذلك الرقم؛ الربط والفصل والـQR من صفحته (الخادم يرفضها هنا 409 WA_SHARED_PAGE).
  final String? sharedHostId;
  final String? sharedHostUsername;

  /// اسم الصفحة الرئيسيّة كما في «معلومات الشركة» (٢٠ ديسمبر، الخادم 96170c3e — المالك «تمام عدله») — يُعرض قبل اليوزر.
  final String? sharedHostName;
  bool get shared => (sharedHostId ?? '').isNotEmpty;

  /// ما يُكتب في «هذه الصفحة تتبع واتساب «X»»: الاسم، ثمّ اليوزر، ثمّ رقم الصفحة.
  String? get sharedHostLabel {
    for (final v in [sharedHostName, sharedHostUsername, sharedHostId]) {
      final t = v?.trim() ?? '';
      if (t.isNotEmpty) return t;
    }
    return null;
  }

  bool get hasSendingRestriction =>
      metaRestricted || messageCapping?.isCapped == true;

  factory WhatsConnectionStatus.fromJson(Map<String, dynamic> body) {
    final session = _waMap(body['session']);
    final me = _waMap(body['me']) ?? _waMap(session?['me']);
    final reachout = _waMap(body['reachoutTimelock']) ??
        _waMap(body['reachout_timelock']) ??
        _waMap(me?['reachoutTimelock']) ??
        _waMap(me?['reachout_timelock']);
    final cappingJson = body['messageCapping'] ??
        body['message_capping'] ??
        me?['messageCapping'] ??
        me?['message_capping'];
    final rawStatus = _waFirst(body, const [
          'status',
          'sessionStatus',
          'session_status',
        ]) ??
        _waFirst(session, const ['status', 'sessionStatus', 'session_status']);
    final sessionStatus = rawStatus?.toString().toUpperCase();
    final shared = _waMap(body['shared']);
    const pairingStatuses = {
      'SCAN_QR_CODE',
      'PASSKEY_REQUIRED',
      'PASSKEY_CONFIRMATION_REQUIRED',
    };

    final messageCapping = WhatsMessageCapping.fromJson(cappingJson);
    final metaRestricted = _waBool(_waFirst(
          body,
          const ['metaRestricted', 'meta_restricted'],
        )) ??
        false;
    final explicitReachout = _waBool(
      _waFirst(reachout, const ['isActive', 'is_active']),
    );
    final restrictionEnforcementType = (_waFirst(
              body,
              const [
                'restrictionEnforcementType',
                'restriction_enforcement_type',
              ],
            ) ??
            _waFirst(
              reachout,
              const ['enforcementType', 'enforcement_type'],
            ))
        ?.toString();

    return WhatsConnectionStatus(
      connected: body['connected'] == true || body['isConnected'] == true,
      stabilizing: body['stabilizing'] == true,
      phone: body['phone']?.toString(),
      pushname: body['pushname']?.toString(),
      platform: body['platform']?.toString(),
      sessionStatus: sessionStatus,
      needsPairing: _waBool(_waFirst(
            body,
            const ['needsPairing', 'needs_pairing'],
          )) ??
          pairingStatuses.contains(sessionStatus),
      metaRestricted: metaRestricted || explicitReachout == true,
      reachoutRestricted: explicitReachout ??
          (metaRestricted &&
              ((restrictionEnforcementType ?? '').isNotEmpty ||
                  messageCapping?.isCapped != true)),
      restrictionEndsAt: _waUnixSeconds(_waFirst(
            body,
            const ['restrictionEndsAt', 'restriction_ends_at'],
          ) ??
          _waFirst(
            reachout,
            const ['timeEnforcementEnds', 'time_enforcement_ends'],
          )),
      restrictionEnforcementType: restrictionEnforcementType,
      messageCapping: messageCapping,
      remoteLogoutAt: _waUnixSeconds(
          _waFirst(body, const ['remoteLogoutAt', 'remote_logout_at'])),
      remoteLogoutAfterPairSec: _waInt(_waFirst(body,
          const ['remoteLogoutAfterPairSec', 'remote_logout_after_pair_sec'])),
      sharedHostId: shared?['host_admin_id']?.toString(),
      sharedHostUsername: shared?['host_username']?.toString(),
      sharedHostName: shared?['host_name']?.toString(),
    );
  }
}

/// 8 toggles لكل المسارات التلقائية في واتساب. مطابق صفّ
/// whatsapp_features في الـDB.
class WhatsFeatures {
  const WhatsFeatures({
    this.notificationsEnabled = true,
    this.sendOnActivation = false,
    this.expiryReminder = false,
    this.debtReminder = false,
    this.serviceEndNotification = false,
    this.welcomeMessage = false,
    this.sendOnExtension = false,
    this.sendOnPayment = true,
  });

  /// Master switch — لو معطل، كل الإشعارات تتوقف بغض النظر عن بقية toggles.
  final bool notificationsEnabled;
  final bool sendOnActivation;
  final bool expiryReminder;
  final bool debtReminder;
  final bool serviceEndNotification;
  final bool welcomeMessage;
  final bool sendOnExtension;

  /// «تأكيد التسديد» (١٧ نوفمبر — المالك: «تمام سويها»): رسالة المشترك بعد «تسديد دين». **مفعّل افتراضيّاً** — قبله لم يكن
  /// له مفتاح (القالب المحفوظ كان المفتاح)، والخادم القديم لا يرسل الحقل ⇒ غيابه = مفعّل كما يفعل الخادم.
  final bool sendOnPayment;

  WhatsFeatures copyWith({
    bool? notificationsEnabled,
    bool? sendOnActivation,
    bool? expiryReminder,
    bool? debtReminder,
    bool? serviceEndNotification,
    bool? welcomeMessage,
    bool? sendOnExtension,
    bool? sendOnPayment,
  }) {
    return WhatsFeatures(
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      sendOnActivation: sendOnActivation ?? this.sendOnActivation,
      expiryReminder: expiryReminder ?? this.expiryReminder,
      debtReminder: debtReminder ?? this.debtReminder,
      serviceEndNotification:
          serviceEndNotification ?? this.serviceEndNotification,
      welcomeMessage: welcomeMessage ?? this.welcomeMessage,
      sendOnExtension: sendOnExtension ?? this.sendOnExtension,
      sendOnPayment: sendOnPayment ?? this.sendOnPayment,
    );
  }

  static WhatsFeatures fromJson(Map<String, dynamic> j) {
    bool b(dynamic v) =>
        v is bool ? v : (v is num ? v != 0 : v?.toString() == 'true');
    return WhatsFeatures(
      notificationsEnabled: b(j['notificationsEnabled'] ?? true),
      sendOnActivation: b(j['sendOnActivation']),
      expiryReminder: b(j['expiryReminder']),
      debtReminder: b(j['debtReminder']),
      serviceEndNotification: b(j['serviceEndNotification']),
      welcomeMessage: b(j['welcomeMessage']),
      sendOnExtension: b(j['sendOnExtension']),
      sendOnPayment: j['sendOnPayment'] == null ? true : b(j['sendOnPayment']),
    );
  }

  Map<String, dynamic> toJson() => {
        'notificationsEnabled': notificationsEnabled,
        'sendOnActivation': sendOnActivation,
        'expiryReminder': expiryReminder,
        'debtReminder': debtReminder,
        'serviceEndNotification': serviceEndNotification,
        'welcomeMessage': welcomeMessage,
        'sendOnExtension': sendOnExtension,
        'sendOnPayment': sendOnPayment,
      };
}

/// Result of a template-send round-trip — feeds the snackbar.
class WhatsSendResult {
  const WhatsSendResult({
    required this.ok,
    this.message,
    this.reason,
    this.channel,
  });
  final bool ok;

  /// Backend message when ok=false (e.g. 'واتساب غير متصل').
  final String? message;

  /// Local short reason for UI branching ('no_template' / 'no_phone' /
  /// 'inactive' / 'wa_disconnected' / 'send_failed' / 'network').
  final String? reason;

  /// 2026-08-26: القناة الفعليّة التي مرّت بها الرسالة عند النجاح —
  /// 'whatsapp' أو 'telegram'. backend يعيدها في data.channel.
  /// null على الفشل أو ردود قديمة. الـUI يستعملها لعرض "عبر تلغرام/واتساب".
  final String? channel;

  String? get channelArabic {
    switch (channel) {
      case 'telegram':
        return 'تلغرام';
      case 'whatsapp':
        return 'واتساب';
      // قناة «التطبيق» (١٩ نوفمبر): الخادم أوصلها لتطبيق المشترك (بلا رقم/ليس على واتساب/واتساب الصفحة مفصول)
      case 'app':
        return 'التطبيق';
      default:
        return null;
    }
  }
}

/// «الرقمين معاً» بالإرسال التلقائيّ (المالك ٣٠ نوفمبر: «معلم عليهم اثنيناتهم او هو يختار واحد»): رسالةٌ لكلّ رقمٍ مختار بلا سلسلة
/// الخادم (`contactsChain:false`) — وإلّا رقمه الذي ليس على واتساب يحوّلها هو للثاني فتصله مرّتين. رقمٌ واحد ⇒ [send] كما كان (بسلسلته:
/// الثاني ثمّ تلغرامه ثمّ تطبيقه). النتيجة واحدة: نجح واحدٌ على الأقلّ ⇒ ok، والنصّ يقول لمن وصلت ولمن تعذّرت.
Future<WhatsSendResult> sendToEachTarget(
  List<String> phones,
  Future<WhatsSendResult> Function(String to, bool? contactsChain) send, {
  List<String> labels = const [],
}) async {
  if (phones.length < 2) return send(phones.isEmpty ? '' : phones.first, null);
  final results = <WhatsSendResult>[];
  for (final p in phones) {
    results.add(await send(p, false));
  }
  String label(int i) => i < labels.length && labels[i].isNotEmpty ? labels[i] : 'الرقم ${i + 1}';
  final ok = [for (var i = 0; i < results.length; i++) if (results[i].ok) i];
  final bad = [for (var i = 0; i < results.length; i++) if (!results[i].ok) i];
  if (bad.isEmpty) {
    return WhatsSendResult(ok: true, channel: results.first.channel, message: 'أُرسلت للرقمين');
  }
  final why = results[bad.first].message ?? 'تعذّر الإرسال';
  if (ok.isEmpty) {
    return WhatsSendResult(ok: false, reason: results[bad.first].reason, message: why);
  }
  return WhatsSendResult(
    ok: true,
    channel: results[ok.first].channel,
    message: 'أُرسلت لـ${label(ok.first)} — وتعذّرت لـ${label(bad.first)}: $why',
  );
}

/// Mirrors v1's _sendWhatsAppFromTemplate flow in
/// mobile-app/lib/screens/subscribers/subscriber_details_screen.dart:
///   1. Load the admin's templates (cached for the session).
///   2. Pick the active row of the requested type.
///   3. Fill {variable} placeholders from the subscriber.
///   4. POST /api/whatsapp/send-message with the rendered body and a
///      matching intent tag so the backend's dedup window applies.
///
/// We intentionally skip the heavier v1 plumbing — settings provider,
/// feature flags, whatsappProvider reconnect dance — for now. The
/// backend's /api/whatsapp/send-message itself attempts a reconnect
/// when the admin's session is offline (see server.js line ~2561).
class WhatsAppApi {
  WhatsAppApi._();

  // Process-wide template cache — admins rarely change templates
  // during a session and the list is small. TTL keeps recently-edited
  // templates from going stale forever.
  //
  // «كل الشركات» (٢١ نوفمبر): المخبأ لكلّ معرّف مدير — قوالب شركة المشترك لمشترك شركةٍ أخرى، لا قوالب المفتوحة.
  static final Map<String, ({List<WhatsTemplate> list, DateTime at})> _templatesBy = {};
  static const _ttl = Duration(minutes: 10);

  /// 2026-08-28 (Google 2027 audit CRITICAL fix): يُستدعى من
  /// SessionManager.clearAllSessionData عند logout — يمسح cache
  /// القوالب حتى المدير التالي على نفس الجهاز لا يرى/يعدّل قوالب
  /// المدير السابق (تسريب PII استمرّ حتى 10 دقائق).
  static void clearCaches() {
    _templatesBy.clear();
  }

  /// معرّف مدير الشركة لمسار `/:adminId` أو حقل `adminId` في الجسم: داخل نطاق شركة صفٍّ ([CompanyRoute.pin]/[CompanyRoute.run])
  /// ⇒ مدير تلك الشركة وحدها (الخادم يطابقه: adminParam / bodyAdmin) — مجهولٌ ⇒ null فلا يُرسل شيء (لا معرّف الجلسة لطلبٍ يذهب
  /// لشركةٍ أخرى)؛ وإلّا ([CompanyRoute.adminIdFor]: قسمٌ أو المفتوحة) معرّف الجلسة كما كان حرفاً.
  static Future<String?> _scopedAdminId(String path) async {
    final key = CompanyRoute.currentKey;
    if (key != null) return CompanyRoute.adminIdOf?.call(key);
    return CompanyRoute.adminIdFor(path) ?? await AuthStorage.readAdminId();
  }

  /// سبب [WhatsSendResult] حين لا معرّف: نطاق شركة صفٍّ لم يُعرف مديرها ⇒ يقول ذلك، وإلّا «يجب تسجيل الدخول» كما كان.
  static String _noAdminText() =>
      CompanyRoute.currentKey != null ? 'تعذّر التعرّف على شركة المشترك — لم يُرسل شيء' : 'يجب تسجيل الدخول';

  /// GET /api/whatsapp/templates/:adminId — returns the cached list
  /// when warm, else round-trips. Null on auth / network failure;
  /// callers fall back to a snackbar.
  ///
  /// «كل الشركات» (٢١ نوفمبر): داخل نطاق شركة صفٍّ ⇒ قوالب تلك الشركة بمعرّف مديرها (whatsapp-templates موجَّه) — كان مشترك شركةٍ
  /// أخرى سيأخذ قوالب المفتوحة. خارجه كما كان.
  ///
  /// [refresh]: من الخادم الآن — والإرسال (اليدويّ وأزرار الكرت والتنبيهات) يطلبه دائماً (٣٠ نوفمبر — المالك عن الوكلاء: «عند القوالب
  /// من جاي نحفظ… ما جاي يتغيّر»: قالبٌ عُدّل من الموقع أو جهازٍ آخر كان يُرسل بنصّه القديم حتى ١٠ دقائق من هذا الكاش). تعذّر الجلب
  /// ومعنا نسخة ⇒ هي (أولى من لا شيء)، وإلّا null كما كان.
  static Future<List<WhatsTemplate>?> loadTemplates({
    bool refresh = false,
  }) async {
    final adminId = await _scopedAdminId('/api/whatsapp/templates');
    if (adminId == null || adminId.isEmpty) {
      _log('templates', 'missing adminId');
      return null;
    }
    final hit = _templatesBy[adminId];
    if (!refresh && hit != null && DateTime.now().difference(hit.at) < _ttl) {
      return hit.list;
    }
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/whatsapp/templates/$adminId',
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        _log('templates', 'success!=true body=$body');
        return hit?.list;
      }
      final list = (body['templates'] as List?) ?? const [];
      final out = <WhatsTemplate>[];
      for (final row in list) {
        if (row is! Map) continue;
        final type = row['template_type']?.toString();
        if (type == null || type.isEmpty) continue;
        final active = row['is_active'];
        final isActive = active is bool
            ? active
            : (active is num ? active != 0 : active?.toString() == '1');
        final content = (row['message_content'] ?? '').toString();
        final chRaw = row['default_channel']?.toString() ?? 'auto';
        final ch =
            ['auto', 'whatsapp', 'telegram'].contains(chRaw) ? chRaw : 'auto';
        out.add(WhatsTemplate(
          templateType: type,
          isActive: isActive,
          messageContent: content,
          defaultChannel: ch,
        ));
      }
      _templatesBy[adminId] = (list: out, at: DateTime.now());
      return out;
    } on DioException catch (e) {
      _log('templates', e);
      return hit?.list;
    } catch (e) {
      _log('templates', e);
      return hit?.list;
    }
  }

  /// GET /api/whatsapp/connection-status/:adminId — حالة الاتصال
  /// الحيّة. يدعم `live=true` لإعادة ربط تلقائي عند فتح الصفحة.
  static Future<WhatsConnectionStatus?> connectionStatus({
    bool live = false,
  }) async {
    final adminId = await AuthStorage.readAdminId();
    if (adminId == null) return null;
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/whatsapp/connection-status/$adminId',
        queryParameters: live ? {'live': 'true'} : null,
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        return const WhatsConnectionStatus.disconnected();
      }
      return WhatsConnectionStatus.fromJson(body);
    } on DioException catch (e) {
      _log('whatsapp/connection-status', e);
      return null;
    } catch (e) {
      _log('whatsapp/connection-status', e);
      return null;
    }
  }

  /// POST /api/whatsapp/start-session — يطلق session جديد ينتج QR.
  /// الـQR يُجلب لاحقاً عبر pending-qr / get-qr.
  ///
  /// Backend requires BOTH adminId and adminUsername (server.js line 2309).
  /// Sending adminId alone was returning 400 "Admin ID and username are required".
  static Future<({bool ok, String? message})> startSession() async {
    final adminId = await AuthStorage.readAdminId();
    final adminUsername = await AuthStorage.readAdminUsername();
    if (adminId == null || adminUsername == null) {
      return (ok: false, message: 'لا توجد جلسة دخول');
    }
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/start-session',
        data: {'adminId': adminId, 'adminUsername': adminUsername},
      );
      final body = r.data ?? const {};
      return (
        ok: body['success'] == true,
        message: body['message']?.toString(),
      );
    } on DioException catch (e) {
      _log('whatsapp/start-session', e);
      // رسالة الخادم العربيّة أوّلاً، وطلبٌ لم يصل/لم يُجَب ⇒ «تحقّق من الإنترنت» لا «تعذّر بدء الجلسة».
      return (ok: false, message: humanError(e, fallback: 'تعذّر بدء الجلسة'));
    } catch (e) {
      _log('whatsapp/start-session', e);
      return (ok: false, message: humanError(e, fallback: 'تعذّر بدء الجلسة'));
    }
  }

  /// POST /api/whatsapp/start-session-code — يطلق pair code (8 أرقام)
  /// بدل QR. ينتج رمز يكتبه المستخدم في واتساب الويب على الجهاز.
  ///
  /// ١٢ نوفمبر: الحساب مربوطٌ على رقمٍ آخر ⇒ 409 LINKED_TO_OTHER_NUMBER (يُقرأ هنا لا يُرمى) فتسأل الشاشة
  /// «تفكّه وتربط الجديد؟»؛ والرقم نفسه ⇒ «متّصل أصلاً» (كان بلا رمزٍ فيكتب «خطأ»).
  static Future<WaPairCodeStart> startSessionCode({
    required String phone,
  }) async {
    final adminId = await AuthStorage.readAdminId();
    final adminUsername = await AuthStorage.readAdminUsername();
    if (adminId == null || adminUsername == null) {
      return const WaPairCodeStart(ok: false, message: 'لا توجد جلسة دخول');
    }
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/start-session-code',
        data: {
          'adminId': adminId,
          'adminUsername': adminUsername,
          'phone': phone,
        },
      );
      return WaPairCodeStart.fromBody(r.data ?? const {});
    } on DioException catch (e) {
      _log('whatsapp/start-session-code', e);
      final data = e.response?.data;
      if (data is Map && WaPairCodeStart.isLinkedToOtherNumber(data)) {
        return WaPairCodeStart.fromBody(Map<String, dynamic>.from(data));
      }
      // ٢٣ أكتوبر (بلاغ وكيل): طلبٌ لم يصل للخادم كان يُعرض «تعذّر إنشاء الرمز» فيُظنّ عطلاً عندنا —
      // الآن «تعذّر الوصول إلى الخادم — تحقّق من الإنترنت» / «انتهت مهلة الاتصال»، ورسالة الخادم العربيّة أوّلاً.
      return WaPairCodeStart(ok: false, message: humanError(e, fallback: 'تعذّر إنشاء الرمز'));
    } catch (e) {
      _log('whatsapp/start-session-code', e);
      return WaPairCodeStart(ok: false, message: humanError(e, fallback: 'تعذّر إنشاء الرمز'));
    }
  }

  /// POST /api/whatsapp/unlink — «فكّ الربط» (١٢ نوفمبر): يُخرج الرقم المربوط من «الأجهزة المرتبطة» ويحذف
  /// الجلسة حتى يُربط رقمٌ آخر. «قطع» إيقافٌ مؤقّت يُبقي الربط، و«تهيئة كاملة» إعادة تشغيل — ولا أحدهما يبدّل الرقم.
  static Future<({bool ok, String? message})> unlink() async {
    final adminId = await AuthStorage.readAdminId();
    final adminUsername = await AuthStorage.readAdminUsername();
    if (adminId == null) return (ok: false, message: 'لا توجد جلسة دخول');
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/unlink',
        data: {
          'adminId': adminId,
          if (adminUsername != null) 'adminUsername': adminUsername,
          'confirm': true,
        },
      );
      final body = r.data ?? const {};
      return (ok: body['success'] == true, message: body['message']?.toString());
    } on DioException catch (e) {
      _log('whatsapp/unlink', e);
      return (ok: false, message: humanError(e, fallback: 'تعذّر فكّ الربط'));
    } catch (e) {
      _log('whatsapp/unlink', e);
      return (ok: false, message: humanError(e, fallback: 'تعذّر فكّ الربط'));
    }
  }

  /// GET /api/whatsapp/pending-qr/:adminId — يجلب الـQR المعلّق من الـ
  /// clientRouter الحيّ (in-memory). هذا الـendpoint الصحيح للـpolling
  /// أثناء انتظار المستخدم يمسح — مطابق v1 web (WhatsApp.tsx: startPolling).
  ///
  /// يرجّع (qr: null, connected: true) عند الاتصال بين محاولات الـpoll.
  static Future<({String? qr, bool connected})> pendingQr() async {
    final adminId = await AuthStorage.readAdminId();
    if (adminId == null) return (qr: null, connected: false);
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/whatsapp/pending-qr/$adminId',
      );
      final body = r.data ?? const {};
      if (body['alreadyConnected'] == true) {
        return (qr: null, connected: true);
      }
      if (body['success'] == true) {
        return (qr: body['qrCode']?.toString(), connected: false);
      }
      return (qr: null, connected: false);
    } catch (_) {
      return (qr: null, connected: false);
    }
  }

  /// POST /api/whatsapp/reconnect
  ///
  /// Backend accepts adminId alone, but resolveWhatsAppAdminContext needs
  /// adminUsername to route sub-admins correctly. We pass it when available.
  static Future<({bool ok, String? message})> reconnect() async {
    final adminId = await AuthStorage.readAdminId();
    final adminUsername = await AuthStorage.readAdminUsername();
    if (adminId == null) return (ok: false, message: 'لا توجد جلسة دخول');
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/reconnect',
        data: {
          'adminId': adminId,
          if (adminUsername != null) 'adminUsername': adminUsername,
        },
      );
      final body = r.data ?? const {};
      return (
        ok: body['success'] == true,
        message: body['message']?.toString(),
      );
    } catch (e) {
      _log('whatsapp/reconnect', e);
      return (ok: false, message: humanError(e, fallback: 'فشل إعادة الاتصال'));
    }
  }

  /// POST /api/whatsapp/disconnect — يقطع الجلسة لكن يبقي بيانات الـauth.
  static Future<({bool ok, String? message})> disconnect() async {
    final adminId = await AuthStorage.readAdminId();
    if (adminId == null) return (ok: false, message: 'لا توجد جلسة دخول');
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/disconnect',
        data: {'adminId': adminId},
      );
      final body = r.data ?? const {};
      return (
        ok: body['success'] == true,
        message: body['message']?.toString(),
      );
    } catch (e) {
      _log('whatsapp/disconnect', e);
      return (ok: false, message: 'فشل قطع الاتصال');
    }
  }

  /// POST /api/whatsapp/soft-reset — يعيد تشغيل اتصال الجلسة نفسها بالاعتماد المحفوظ (لا يحذف الربط ولا
  /// يطلب QR). يُستعمل لما الجلسة عالقة. تبديل الرقم = [unlink].
  static Future<({bool ok, String? message})> softReset() async {
    final adminId = await AuthStorage.readAdminId();
    if (adminId == null) return (ok: false, message: 'لا توجد جلسة دخول');
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/soft-reset',
        data: {'adminId': adminId},
      );
      final body = r.data ?? const {};
      return (
        ok: body['success'] == true,
        message: body['message']?.toString(),
      );
    } catch (e) {
      _log('whatsapp/soft-reset', e);
      return (ok: false, message: 'فشل إعادة التهيئة');
    }
  }

  /// GET /api/whatsapp/get-features/:adminId
  static Future<WhatsFeatures?> getFeatures() async {
    final adminId = await AuthStorage.readAdminId();
    if (adminId == null) return null;
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/whatsapp/get-features/$adminId',
      );
      final body = r.data ?? const {};
      if (body['success'] != true) return null;
      final f = body['features'];
      if (f is! Map) return null;
      return WhatsFeatures.fromJson(Map<String, dynamic>.from(f));
    } catch (_) {
      return null;
    }
  }

  /// POST /api/whatsapp/save-features
  static Future<({bool ok, String? message})> saveFeatures(
      WhatsFeatures features) async {
    final adminId = await AuthStorage.readAdminId();
    if (adminId == null) return (ok: false, message: 'لا توجد جلسة دخول');
    try {
      // Backend expects `{ adminId, features }` — nested. v1 web sends the
      // same shape (client-v2/src/pages/WhatsApp.tsx). Spreading toJson()
      // at the top level was returning 400 "adminId and features are required".
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/save-features',
        data: {
          'adminId': adminId,
          'features': features.toJson(),
        },
      );
      final body = r.data ?? const {};
      return (
        ok: body['success'] == true,
        message: body['message']?.toString(),
      );
    } catch (e) {
      _log('whatsapp/save-features', e);
      return (ok: false, message: 'تعذّر الحفظ');
    }
  }

  /// POST /api/whatsapp/save-template — جديد أو تعديل قالب.
  ///
  /// Backend requires `templateName` (server.js line 3445). v1 web sends
  /// it too (client-v2/src/pages/WhatsAppTemplates.tsx). Omitting it was
  /// returning 400 "جميع الحقول مطلوبة". `isActive` is passed for parity
  /// but the backend save endpoint currently ignores it.
  static Future<({bool ok, String? message})> saveTemplate({
    required String templateType,
    required String templateName,
    required String messageContent,
    required bool isActive,

    /// 2026-08-26: قناة افتراضيّة للقالب — 'auto' / 'whatsapp' / 'telegram'.
    String defaultChannel = 'auto',
  }) async {
    final adminId = await AuthStorage.readAdminId();
    if (adminId == null) return (ok: false, message: 'لا توجد جلسة دخول');
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/save-template',
        data: {
          'adminId': adminId,
          'templateType': templateType,
          'templateName': templateName,
          'messageContent': messageContent,
          'isActive': isActive,
          'defaultChannel': defaultChannel,
        },
      );
      final body = r.data ?? const {};
      return (
        ok: body['success'] == true,
        message: body['message']?.toString(),
      );
    } catch (e) {
      _log('whatsapp/save-template', e);
      return (ok: false, message: 'تعذّر الحفظ');
    }
  }

  /// DELETE /api/whatsapp/template/:adminId/:templateType
  static Future<({bool ok, String? message})> deleteTemplate(
      String templateType) async {
    final adminId = await AuthStorage.readAdminId();
    if (adminId == null) return (ok: false, message: 'لا توجد جلسة دخول');
    try {
      final r = await ApiClient.dio.delete<Map<String, dynamic>>(
        '/api/whatsapp/template/$adminId/$templateType',
      );
      final body = r.data ?? const {};
      return (
        ok: body['success'] == true,
        message: body['message']?.toString(),
      );
    } catch (e) {
      _log('whatsapp/template DELETE', e);
      return (ok: false, message: 'تعذّر الحذف');
    }
  }

  /// GET /api/v2/whatsapp/templates/agent-info — «معلومات الوكيل» للقوالب (٧ ديسمبر، الخادم e60f0fa3): ما عند الحساب (بوّابةٌ
  /// مفتوحة برمز، رقم زين كاش/ماستر، وسيلة تواصل) ونصّ كلّ كتلةٍ كما يصل المشترك. null ⇒ خادمٌ أقدم أو تعذّر — التوليد يجري
  /// بنصوصه الجاهزة وحدها كما كان.
  static Future<TemplateAgentInfo?> templateAgentInfo() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/whatsapp/templates/agent-info',
      );
      final body = r.data ?? const {};
      if (body['success'] != true) return null;
      return TemplateAgentInfo.fromJson(body['data']);
    } catch (e) {
      _log('whatsapp/templates/agent-info', e);
      return null;
    }
  }

  /// POST /api/v2/whatsapp/templates/add-info — «أضف معلوماتي للقوالب» (٧ ديسمبر): [apply] false ⇒ معاينةٌ بلا حفظ (كلّ قالبٍ
  /// يتغيّر بنصّه بعد الإضافة بعيّنةٍ وبمعلومات الحساب)، true ⇒ يُحفظ المتغيّر وحده في آخر كلّ قالبٍ له (حاله وقناته كما هما).
  /// الخادم يقاطع [include] بالمتاح؛ وتكراره لا يضيف شيئاً.
  ///
  /// ٢٠ ديسمبر (المالك: «تنضاف بس بالعكس مايكدر يمسحهن»): [remove] — الكتل التي أطفأها الوكيل تُحذف من قوالبه (سطرها الذي لا
  /// يحمل غيرها)؛ ما بقي داخل نصٍّ كتبه يعود في `kept`. خادمٌ أقدم يتجاهلها (لا تغيير يُعرض).
  static Future<({bool ok, String? message, List<TemplateInfoChange> changes, int saved, List<TemplateInfoKept> kept})>
      templatesAddInfo({
    required Map<String, bool> include,
    Map<String, bool> remove = const {},
    bool apply = false,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/whatsapp/templates/add-info',
        data: {
          'include': include,
          if (remove.values.any((v) => v)) 'remove': remove,
          if (apply) 'apply': true,
        },
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        return (
          ok: false,
          message: body['message']?.toString() ?? 'تعذّرت المعاينة',
          changes: const <TemplateInfoChange>[],
          saved: 0,
          kept: const <TemplateInfoKept>[],
        );
      }
      final data = _waMap(body['data']) ?? const <String, dynamic>{};
      final changes = <TemplateInfoChange>[];
      for (final row in (data['changes'] as List?) ?? const []) {
        final m = _waMap(row);
        final type = m?['type']?.toString() ?? '';
        if (m == null || type.isEmpty) continue;
        changes.add(TemplateInfoChange(
          type: type,
          name: m['name']?.toString() ?? type,
          active: _waBool(m['active']) ?? true,
          preview: m['preview']?.toString() ?? '',
        ));
      }
      final saved = data['saved'];
      final kept = <TemplateInfoKept>[];
      for (final row in (data['kept'] as List?) ?? const []) {
        final m = _waMap(row);
        final type = m?['type']?.toString() ?? '';
        if (m == null || type.isEmpty) continue;
        kept.add(TemplateInfoKept(
          type: type,
          name: m['name']?.toString() ?? type,
          tokens: [for (final x in (m['tokens'] as List?) ?? const []) if (x != null) '$x'],
        ));
      }
      return (
        ok: true,
        message: null,
        changes: changes,
        saved: saved is num ? saved.toInt() : int.tryParse('${saved ?? ''}') ?? 0,
        kept: kept,
      );
    } on DioException catch (e) {
      _log('whatsapp/templates/add-info', e);
      return (
        ok: false,
        message: humanError(e, fallback: apply ? 'تعذّر الحفظ' : 'تعذّرت المعاينة'),
        changes: const <TemplateInfoChange>[],
        saved: 0,
        kept: const <TemplateInfoKept>[],
      );
    } catch (e) {
      _log('whatsapp/templates/add-info', e);
      return (
        ok: false,
        message: apply ? 'تعذّر الحفظ' : 'تعذّرت المعاينة',
        changes: const <TemplateInfoChange>[],
        saved: 0,
        kept: const <TemplateInfoKept>[],
      );
    }
  }

  /// POST /api/v2/whatsapp/template/preview — «هكذا تصل» في محرّر القوالب (٢٠ ديسمبر): المسودّة مملوءةً بمشتركٍ نموذجيّ وبمعلومات
  /// الحساب ورمزه، بصيغتَي الوكيل (المبلغ والتاريخ) وسُمك خطّه — الطبقة نفسها التي يمرّ بها كلّ إرسال. خادمٌ أقدم بلا `wa` ⇒
  /// النصّ نفسه بلا علامات. null مع رسالة ⇒ تعذّرت (المحرّر يقولها ولا يمنع الحفظ).
  static Future<({TemplatePreview? preview, String? message})> templatePreview({
    required String type,
    required String content,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/whatsapp/template/preview',
        data: {'templateType': type, 'messageContent': content},
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        return (preview: null, message: body['message']?.toString() ?? 'تعذّرت المعاينة الآن');
      }
      final text = body['preview']?.toString() ?? '';
      final wa = body['wa']?.toString();
      final unknown = <String>[
        for (final x in (body['unknown'] is List ? body['unknown'] as List : const [])) if (x != null && '$x'.isNotEmpty) '$x',
      ];
      return (
        preview: TemplatePreview(wa: wa == null || wa.isEmpty ? text : wa, text: text, unknown: unknown),
        message: null,
      );
    } on DioException catch (e) {
      _log('whatsapp/template/preview', e);
      return (preview: null, message: humanError(e, fallback: 'تعذّرت المعاينة الآن'));
    } catch (e) {
      _log('whatsapp/template/preview', e);
      return (preview: null, message: 'تعذّرت المعاينة الآن');
    }
  }

  // ─────────────────────────────────────────────────────────────
  // WhatsApp Schedules (وقت/أيام إرسال التبليغات التلقائيّة)
  // منقولة من v1 mobile — نفس الـendpoints بالتحديد.
  // ─────────────────────────────────────────────────────────────

  /// GET /api/whatsapp/schedules/:adminId — يرجع قائمة WhatsAppSchedule
  /// (نوع واحد لكل schedule_type: expiry_warning + debt_reminder + service_end).
  /// نُرجع null على فشل الشبكة، [] على استجابة فارغة (مثلاً مدير جديد).
  static Future<List<WhatsAppSchedule>?> loadSchedules() async => (await loadSchedulesBundle())?.schedules;

  /// الجدولات ومعها ما يدعمه الخادم من «تحديد المدينين» لتذكير الديون (debtFilter في الردّ نفسه) — null للقدرة حين لا يعرف
  /// الخادم التحديد بعد: الشاشة كما كانت (لا لوحة، والحفظ بلا المفتاح).
  /// exactOk: الخادم يعلن «بدون وقت» لـ«قرب الانتهاء» (sendModes فيها 'exact' — ٢١ ديسمبر) — خادمٌ أقدم أو رجوعٌ أو الرافعة ⇒ false
  /// فلا يظهر الاختيار ولا يُرسل الوضع مع الحفظ.
  static Future<({List<WhatsAppSchedule> schedules, DebtFilterCapability? debtCap, bool appOn, bool exactOk})?> loadSchedulesBundle() async {
    // «الرسائل المجدولة» بـ«كل الشركات» (١٣ ديسمبر): داخل نطاق شركة ⇒ مديرها (الخادم: wa-schedules بـadminParam)؛ وإلّا كما كان
    final adminId = await _scopedAdminId('/api/whatsapp/schedules');
    if (adminId == null) return null;
    try {
      final r = await ApiClient.dio.get<dynamic>(
        '/api/whatsapp/schedules/$adminId',
      );
      final data = r.data;
      List<dynamic> rows;
      DebtFilterCapability? cap;
      // قناة «التطبيق» (١٨ نوفمبر): الخادم يقول إن كانت مفعّلة للحساب — وإلّا لا بلاطة لها والحفظ بالقناة القديمة وحدها
      var appOn = false;
      var exactOk = false;
      if (data is List) {
        rows = data;
      } else if (data is Map && data['schedules'] is List) {
        rows = data['schedules'] as List;
        final c = data['debtFilter'];
        if (c is Map) cap = DebtFilterCapability.fromJson(Map<String, dynamic>.from(c));
        final ac = data['appChannel'];
        appOn = ac is Map && ac['enabled'] == true;
        final sm = data['sendModes'];
        exactOk = sm is List && sm.contains('exact');
      } else {
        rows = const [];
      }
      final list = <WhatsAppSchedule>[];
      for (final row in rows) {
        if (row is! Map) continue;
        try {
          list.add(WhatsAppSchedule.fromJson(
            Map<String, dynamic>.from(row),
          ));
        } catch (_) {
          // صف تالف — نتخطّاه بدل إسقاط كل القائمة
        }
      }
      return (schedules: list, debtCap: cap, appOn: appOn, exactOk: exactOk);
    } catch (e) {
      _log('whatsapp/schedules GET', e);
      return null;
    }
  }

  /// GET /api/whatsapp/schedule-debt-preview/:adminId — «يطابق الآن»: مدينو تذكير الديون كما يجمعهم المجدول بعد هذا التحديد
  /// (العدد والقائمة بشكل معاينة التبليغ). قراءةٌ وحدها — لا رسالة ولا حفظ. تعذّر العدّ لا يعطّل التحديد: يُحسب عند كلّ تنفيذ.
  static Future<({BroadcastPreview? preview, String? message, String? code})> scheduleDebtPreview(DebtFilter filter) async {
    final adminId = await _scopedAdminId('/api/whatsapp/schedule-debt-preview');
    if (adminId == null) return (preview: null, message: CompanyRoute.currentKey != null ? 'تعذّر التعرّف على الشركة — لم يُنفَّذ شيء' : 'لا توجد جلسة دخول', code: null);
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/whatsapp/schedule-debt-preview/$adminId',
        queryParameters: filter.toJson(),
      );
      final data = r.data ?? const {};
      if (r.statusCode != 200 || data['success'] == false || data['dryRun'] != true) {
        return (preview: null, message: data['message']?.toString(), code: data['code']?.toString());
      }
      return (preview: BroadcastPreview.fromJson(data), message: null, code: null);
    } on DioException catch (e) {
      _log('whatsapp/schedule-debt-preview', e);
      final d = e.response?.data is Map ? (e.response!.data as Map) : null;
      return (preview: null, message: d?['message']?.toString(), code: d?['code']?.toString());
    } catch (e) {
      _log('whatsapp/schedule-debt-preview', e);
      return (preview: null, message: null, code: null);
    }
  }

  /// POST /api/whatsapp/save-schedule — upsert جدولة كاملة (وقت + أيام + وضع).
  static Future<({bool ok, String? message})> saveSchedule(
      WhatsAppSchedule schedule) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/save-schedule',
        data: schedule.toSaveJson(),
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      return (
        ok: ok,
        message: ok
            ? null
            : (body['message']?.toString() ??
                body['error']?.toString() ??
                'تعذّر حفظ الجدولة'),
      );
    } catch (e) {
      _log('whatsapp/save-schedule POST', e);
      return (ok: false, message: 'تعذّر حفظ الجدولة');
    }
  }

  /// PATCH /api/whatsapp/schedule-toggle — تبديل التفعيل بدون تغيير باقي
  /// الحقول (وقت/أيام). أسرع من saveSchedule الكامل + يعمل على جدولة
  /// موجودة (لا يُنشئ صف جديد).
  static Future<({bool ok, String? message})> toggleSchedule({
    required String scheduleType,
    required bool isEnabled,
  }) async {
    // بـ«كل الشركات» داخل نطاق شركة ⇒ مديرها (الخادم: wa-schedule-toggle بـbodyAdmin)؛ وإلّا كما كان
    final adminId = await _scopedAdminId('/api/whatsapp/schedule-toggle');
    if (adminId == null) return (ok: false, message: CompanyRoute.currentKey != null ? 'تعذّر التعرّف على الشركة — لم يُنفَّذ شيء' : 'لا توجد جلسة دخول');
    try {
      final r = await ApiClient.dio.patch<Map<String, dynamic>>(
        '/api/whatsapp/schedule-toggle',
        data: {
          'adminId': adminId,
          'scheduleType': scheduleType,
          'isEnabled': isEnabled,
        },
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      return (
        ok: ok,
        message: ok
            ? null
            : (body['message']?.toString() ??
                body['error']?.toString() ??
                'تعذّر تحديث الحالة'),
      );
    } catch (e) {
      _log('whatsapp/schedule-toggle PATCH', e);
      return (ok: false, message: 'تعذّر تحديث الحالة');
    }
  }

  /// DELETE /api/whatsapp/schedule/:adminId/:scheduleType — مسح كامل.
  static Future<({bool ok, String? message})> deleteSchedule(
      String scheduleType) async {
    final adminId = await AuthStorage.readAdminId();
    if (adminId == null) return (ok: false, message: 'لا توجد جلسة دخول');
    try {
      final r = await ApiClient.dio.delete<Map<String, dynamic>>(
        '/api/whatsapp/schedule/$adminId/$scheduleType',
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      return (
        ok: ok,
        message: ok ? null : (body['message']?.toString() ?? 'تعذّر الحذف'),
      );
    } catch (e) {
      _log('whatsapp/schedule DELETE', e);
      return (ok: false, message: 'تعذّر الحذف');
    }
  }

  /// POST /api/whatsapp/trigger-schedule — تنفيذ فوري (تجاوز الوقت المجدول).
  /// يستعملها زر "شغّل الآن" في UI.
  static Future<({bool ok, String? message})> triggerSchedule(
      String scheduleType) async {
    final adminId = await AuthStorage.readAdminId();
    if (adminId == null) return (ok: false, message: 'لا توجد جلسة دخول');
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/trigger-schedule',
        data: {
          'adminId': adminId,
          'scheduleType': scheduleType,
        },
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      return (
        ok: ok,
        message: ok ? null : (body['message']?.toString() ?? 'تعذّر التشغيل'),
      );
    } catch (e) {
      _log('whatsapp/trigger-schedule POST', e);
      return (ok: false, message: 'تعذّر التشغيل');
    }
  }

  /// POST /api/whatsapp/send-message — generic send entry. `intent`
  /// drives the backend's dedup window + log tagging.
  ///
  /// 2026-08-26 (tg parity): `sas4Idx` اختياريّ — لو موجود، backend
  /// channelRouter يفحص لو المشترك مربوط ببوت تلغرام الأدمن ويوجّه له
  /// عبر TG تلقائياً (بلا هذا الـidx، channelRouter يعود لواتساب فقط
  /// ويفشل بـconnectionError لو WA غير متصل). `forceChannel` يجبر
  /// قناة معيّنة ('auto' | 'whatsapp' | 'telegram').
  ///
  /// [contactsChain] false: نسخة التطبيق بعد إرسال الوكيل من واتسابه — الخادم لا يمرّ بـ«الرقم الثاني» (أُرسلت للرقم المختار) فلا
  /// تتكرّر له، ولا يقرأ المشترك من شركته لأجله.
  static Future<WhatsSendResult> sendMessage({
    required String to,
    required String message,
    String intent = 'manual',
    String? sas4Idx,
    String? forceChannel,
    bool? contactsChain,
  }) async {
    // «كل الشركات» (٢١ نوفمبر): داخل نطاق شركة الصفّ ⇒ مدير تلك الشركة — الخادم يطابقه (bodyAdmin) ويطلب مرجع نافذة sas4Idx
    // (CompanyRefs._bodySubject) فتخرج الرسالة من واتساب شركة المشترك نفسها. خارجه معرّف الجلسة كما كان.
    final adminId = await _scopedAdminId('/api/whatsapp/send-message');
    if (adminId == null || adminId.isEmpty) {
      return WhatsSendResult(
        ok: false,
        reason: 'no_auth',
        message: _noAdminText(),
      );
    }
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/send-message',
        data: {
          'adminId': adminId,
          'to': to,
          'message': message,
          'intent': intent,
          if (sas4Idx != null) 'sas4Idx': sas4Idx,
          if (forceChannel == 'whatsapp' || forceChannel == 'telegram')
            'forceChannel': forceChannel,
          if (contactsChain == false) 'contactsChain': false,
        },
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      // 2026-08-26: backend يعيد channel في جذر الردّ (whatsapp/telegram)
      // للرد المؤكّد، وأحياناً داخل data.channel. نقبل الاثنين.
      final rawChannel = body['channel']?.toString() ??
          (body['data'] is Map
              ? (body['data'] as Map)['channel']?.toString()
              : null);
      // «app» (١٩ نوفمبر): الخادم أوصلها لتطبيق المشترك
      final channel = (rawChannel == 'whatsapp' || rawChannel == 'telegram' || rawChannel == 'app')
          ? rawChannel
          : null;
      return WhatsSendResult(
        ok: ok,
        message: body['message']?.toString(),
        reason: ok ? null : 'send_failed',
        channel: channel,
      );
    } on DioException catch (e) {
      _log('send-message', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      return WhatsSendResult(
        ok: false,
        reason: 'network',
        message: msg ?? 'تعذّر الإرسال — تحقق من الاتصال',
      );
    } catch (e) {
      _log('send-message', e);
      return const WhatsSendResult(
        ok: false,
        reason: 'network',
        message: 'تعذّر الإرسال',
      );
    }
  }

  /// POST /api/whatsapp/send-media — صورةٌ بتعليقها من واتساب الصفحة لمشتركٍ واحد (١٩ نوفمبر — رمز دخول التطبيق يُرسَل صورةً
  /// لا رابطاً). الخادم يسأل «المستثنون من الرسائل» ويردّ سببه بالعربيّة. محلّل الجسم العامّ بالخادم 100KB ⇒ المستدعي يبقي
  /// الصورة صغيرة (≤ ~70KB قبل الترميز).
  static Future<WhatsSendResult> sendMedia({
    required String to,
    required Uint8List bytes,
    required String filename,
    String mimetype = 'image/png',
    String caption = '',
    String? sas4Idx,
  }) async {
    // «كل الشركات» (٢١ نوفمبر): داخل نطاق شركة الصفّ ⇒ مدير تلك الشركة (الخادم whatsapp-send-media bodyAdmin)، وإلّا كما كان.
    final adminId = await _scopedAdminId('/api/whatsapp/send-media');
    if (adminId == null || adminId.isEmpty) {
      return WhatsSendResult(ok: false, reason: 'no_auth', message: _noAdminText());
    }
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/send-media',
        data: {
          'adminId': adminId,
          'to': to,
          'data': base64Encode(bytes),
          'mimetype': mimetype,
          'filename': filename,
          'caption': caption,
          if (sas4Idx != null) 'sas4Idx': sas4Idx,
        },
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      final rawChannel = body['channel']?.toString();
      return WhatsSendResult(
        ok: ok,
        message: body['message']?.toString(),
        reason: ok ? null : 'send_failed',
        channel: (rawChannel == 'whatsapp' || rawChannel == 'telegram') ? rawChannel : null,
      );
    } on DioException catch (e) {
      _log('send-media', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      return WhatsSendResult(ok: false, reason: 'network', message: msg ?? 'تعذّر الإرسال — تحقق من الاتصال');
    } catch (e) {
      _log('send-media', e);
      return const WhatsSendResult(ok: false, reason: 'network', message: 'تعذّر الإرسال');
    }
  }

  /// High-level helper used by the operations grid buttons
  /// (تذكير دين / تذكير انتهاء / إرسال المعلومات). Loads templates,
  /// finds the active matching one, renders variables from `sub`,
  /// and sends. Returns a structured result so the caller can pick
  /// the right snackbar.
  static Future<WhatsSendResult> sendTemplateForSubscriber({
    required Subscriber sub,
    required String templateType,
  }) async {
    final phone = sub.displayPhone;
    if (phone.isEmpty) {
      return const WhatsSendResult(
        ok: false,
        reason: 'no_phone',
        message: 'لا يوجد رقم هاتف للمشترك',
      );
    }
    final templates = await loadTemplates();
    if (templates == null) {
      return const WhatsSendResult(
        ok: false,
        reason: 'network',
        message: 'تعذّر جلب قوالب الرسائل',
      );
    }
    final matches =
        templates.where((t) => t.templateType == templateType).toList();
    if (matches.isEmpty) {
      final arabic = _arabicForTemplate(templateType);
      return WhatsSendResult(
        ok: false,
        reason: 'no_template',
        message: 'لا يوجد قالب "$arabic" — أضفه من إعدادات الواتساب',
      );
    }
    final active = matches.where((t) => t.isActive).toList();
    if (active.isEmpty) {
      final arabic = _arabicForTemplate(templateType);
      return WhatsSendResult(
        ok: false,
        reason: 'inactive',
        message: 'قالب "$arabic" مُعطَّل — فعّله من إعدادات الواتساب',
      );
    }
    final rendered = _renderTemplate(
        active.first.messageContent, sub, await packageNamesFor(sub));
    return sendMessage(
      to: phone,
      message: rendered,
      intent: templateType,
      sas4Idx: sub.idx,
    );
  }

  /// 2026-08-26: النسخة المعتَمدة للأزرار المباشرة (تذكير دين / تحذير
  /// انتهاء / إرسال معلومات). تعرض mini-sheet بـ:
  ///  - معاينة الرسالة كاملة (يرى المدير ماذا سيرسل)
  ///  - chip يعكس الوضع الحالي (تلقائي/يدوي) — قابل للتبديل لهذه العمليّة
  ///  - زر إرسال يفتح واتساب الشخصي (يدوي) أو يمرّر عبر السيرفر (تلقائي)
  ///
  /// الوضع الافتراضي يُقرأ من ManualWaPrefs.enabled (setting المدير).
  ///
  /// يرجع WhatsSendResult مثل sendMessage — لكن reason='cancelled' إذا
  /// أغلق المدير الـsheet بلا تأكيد.
  static Future<WhatsSendResult> sendTemplateWithPreview({
    required BuildContext context,
    required Subscriber sub,
    required String templateType,
    // نوع الرسالة بالسجلّ والمستثنين حين يختلف عن نوع القالب: «إشعار التمديد» قالبه 'renewal' ورسالته extension_notice (كالخادم)
    String? intent,
  }) async {
    final sendIntent = intent ?? templateType;
    final phone = sub.displayPhone;
    // قناة «التطبيق» (١٩ نوفمبر — المالك: «إذا نقر إرسال رسالة مباشرة من داخل الكارت… ما عنده لا واتساب ولا تلي، فالخيار الأخير يروح
    // للتطبيق»): مشتركٌ بلا رقم يُكمَل له القالب ويُرسل للخادم بلا رقم — الخادم يوصله لتطبيقه إن كان عنده، وإلّا يقول السبب.
    final noPhone = phone.isEmpty;
    if (noPhone && (sub.idx == null || sub.idx!.isEmpty)) {
      return const WhatsSendResult(
        ok: false,
        reason: 'no_phone',
        message: 'لا يوجد رقم هاتف للمشترك',
      );
    }
    // «على أيّ رقمٍ يُرسل» (المالك ٣٠ نوفمبر: «بلارسال اليدوي كذلك لازم قبل لايرسل نخيره على اي رقم يرسل»): رقمه و«الواتساب الثاني» —
    // يُجلب مع القوالب لا بعدها، ولا يؤخّر الورقة أكثر من ٤ ثوانٍ ([WaTargets]).
    final targetsF = WaTargets.of(sub, phone);
    // «كل الشركات» (٢١ نوفمبر — المالك: «ابدي حبي الي تنصحه يبقى ع شركه بقي»): قوالب **شركة المشترك** (بلا مفتاح ⇒ المفتوحة
    // صراحةً)، والإرسال أدناه موجَّهٌ لها بمرجع نافذته ([MergedOps.write]) — فتخرج الرسالة من واتسابها هي. الوضع العاديّ كما كان.
    // القالب من الخادم الآن لا من كاش الـ١٠ دقائق: ما حفظه الوكيل (من أيّ جهازٍ أو من الموقع) هو ما يُرسل ([loadTemplates])
    final templates = await CompanyRoute.pin(sub.companyKey, () => loadTemplates(refresh: true));
    if (templates == null) {
      return const WhatsSendResult(
        ok: false,
        reason: 'network',
        message: 'تعذّر جلب قوالب الرسائل',
      );
    }
    final matches =
        templates.where((t) => t.templateType == templateType).toList();
    if (matches.isEmpty) {
      final arabic = _arabicForTemplate(templateType);
      return WhatsSendResult(
        ok: false,
        reason: 'no_template',
        message: MergedOps.withCompany('لا يوجد قالب "$arabic" — أضفه من إعدادات الواتساب', sub.companyKey),
      );
    }
    final active = matches.where((t) => t.isActive).toList();
    if (active.isEmpty) {
      final arabic = _arabicForTemplate(templateType);
      return WhatsSendResult(
        ok: false,
        reason: 'inactive',
        message: MergedOps.withCompany('قالب "$arabic" مُعطَّل — فعّله من إعدادات الواتساب', sub.companyKey),
      );
    }
    // {agent_code}: يُملأ هنا لا في الخادم وحده — اليدويّ يخرج من واتساب المدير
    // مباشرةً، والمعاينة تُري ما سيصل حرفيّاً (وسيط البوّابة §10).
    // رمز وكيل **شركة المشترك** صراحةً («كل الشركات»، مراجعة 179): بلا مفتاح ⇒ المفتوحة — لا رمز قسم «بوابة المشترك» الظاهر
    // لشركةٍ أخرى (كان يصل مشترك المفتوحة رمزُ غيرها).
    // «معلومات الوكيل» ({contact} {portal_info} {pay_methods}…، ١١ ديسمبر): بقيم حسابه الآن كما يملؤها الخادم — المعاينة واليدويّ
    // كانا يُريان المتغيّر حرفيّاً ([fillAgentInfo]؛ التلقائيّ يملؤه الخادم أصلاً).
    // «شكل المبالغ والتاريخ» (١٣ ديسمبر): بصيغتَي شركة المشترك ([MsgFormatStore]) — المعاينة واليدويّ (من واتساب الوكيل لا يمرّ
    // بالخادم) بما يصل، والتلقائيّ يصوغه الخادم بالصيغتين نفسيهما فلا يتغيّر ثانيةً (متساوية القوى). قبل كلمة السرّ: لا تُمسّ.
    final base = await CompanyRoute.pin(sub.companyKey,
        () async => MsgFormatStore.format(
            await fillAgentInfo(await PortalSettingsApi.fillAgentCode(
                _renderTemplate(active.first.messageContent, sub, await packageNamesFor(sub)))),
            sub.companyKey));
    // {password}: المعاينة واليدويّ بالكلمة نفسها (تُقرأ بصلاحيّة المدير — اليدويّ لا يمرّ بالخادم)؛ والتلقائيّ يُرسل المتغيّر
    // كما هو فيقرؤها الخادم لحظة الإرسال ولا تُخزَّن في سجلّ الرسائل ([base] أدناه).
    final pw = await passwordOf(base, sub);
    final rendered = applyPassword(base, pw);

    if (!context.mounted) {
      return const WhatsSendResult(
        ok: false,
        reason: 'network',
        message: 'الشاشة أُغلقت',
      );
    }
    final targets = await targetsF;
    if (!context.mounted) {
      return const WhatsSendResult(ok: false, reason: 'network', message: 'الشاشة أُغلقت');
    }
    if (targets.isEmpty) {
      // بلا رقمٍ ولا رقمٍ ثانٍ: لا واتساب يدويّ — تأكيدٌ ثمّ الخادم (التطبيق، أو «بلا رقم ولا تلغرام ولا تطبيق»)
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const ValueKey('no-phone-app-confirm'),
          title: Text(_arabicForTemplate(templateType)),
          content: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              const Text('المشترك بلا رقم واتساب — تُرسل الرسالة لتطبيق MyServices إن كان عنده'),
              const SizedBox(height: 10),
              Text(rendered, style: const TextStyle(fontSize: 13, height: 1.5)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(key: const ValueKey('no-phone-app-send'), onPressed: () => Navigator.pop(ctx, true), child: const Text('إرسال')),
          ],
        ),
      );
      if (go != true) return const WhatsSendResult(ok: false, reason: 'cancelled');
      return MergedOps.write(sub, () => sendMessage(to: '', message: base, intent: sendIntent, sas4Idx: sub.idx));
    }
    // بلا رقمٍ بالشركة وله «واتسابٌ ثانٍ» ⇒ الثاني وحده (يدويّاً من واتسابك أيضاً)؛ ولهما معاً ⇒ يختار الوكيل قبل الإرسال
    final choice = await showManualWaPreviewSheet(
      context,
      title: _arabicForTemplate(templateType),
      phone: targets.first.phone,
      messagePreview: rendered,
      targets: targets,
    );
    if (choice == null || !choice.confirmed) {
      return const WhatsSendResult(ok: false, reason: 'cancelled');
    }
    // المختارون (رقمه و/أو الثاني — «الاثنين معاً» من البداية) بترتيب الورقة
    final phones = choice.sendTo(targets.first.phone);
    final labels = WaTargets.labelsOf(targets, phones);

    if (choice.manualMode) {
      // النصّ كما عدّله الوكيل (المالك ٣٠ نوفمبر: «بوضع اليدوي اعطي الوكيل امكانيه يعدل بالرساله كتابه») — وإلّا كما عاينه
      // ما بقي من متغيّرات الخادم بلا قيمة (معلومات الوكيل تعذّرت قراءتها، رمز الوكيل) لا يخرج حرفيّاً من واتسابه ([manualText])
      final text = manualText(choice.message ?? rendered);
      final ok = context.mounted
          ? await openManualWaEach(context: context, phones: phones, message: text, labels: labels, companyKey: sub.companyKey)
          // السياق قد يكون مات أثناء انتظار اختيار المستخدم أعلاه ⇒ الأوّل وحده بلا رسائل.
          : await openManualWa(phone: phones.first, message: text, companyKey: sub.companyKey);
      // قناة «التطبيق» (١٩ نوفمبر — المالك: «تذكير الدين الزر من كارت المشترك… يرسل للتطبيق ايضا»): الوكيل يرسل من واتسابه،
      // ونسخةٌ لتطبيق المشترك من الخادم إن كان عنده (القالب نفسه بلا كلمة سرّ — [base]؛ والمعدَّل بنصّه بلا سطر كلمة السرّ). بلا
      // انتظار ولا رسالة: مشتركٌ بلا تطبيق يردّ الخادم «بلا قناة» فيُهمَل. بلا «الرقم الثاني» (contactsChain:false): الرسالة خرجت
      // للرقم المختار، فلا تتكرّر له من الخادم.
      if (ok && (sub.idx ?? '').isNotEmpty) {
        final copy = choice.message == null ? base : withoutPassword(choice.message!, pw);
        unawaited(MergedOps.write(
                sub, () => sendMessage(to: '', message: copy, intent: sendIntent, sas4Idx: sub.idx, contactsChain: false))
            .then((_) {}, onError: (_) {}));
      }
      return WhatsSendResult(
        ok: ok,
        channel: 'whatsapp',
        reason: ok ? null : 'manual_wa_failed',
        message: ok
            ? 'افتح واتساب واضغط "إرسال" لإتمام العمليّة'
            : 'تعذّر فتح واتساب',
      );
    }
    // رقمان ⇒ لكلٍّ بلا سلسلة الخادم ([sendToEachTarget])؛ رقمٌ واحد كما كان
    return sendToEachTarget(
      phones,
      (to, chain) => MergedOps.write(
        sub,
        () => sendMessage(
          to: to,
          message: base,
          intent: sendIntent,
          sas4Idx: sub.idx,
          contactsChain: chain,
        ),
      ),
      labels: labels,
    );
  }

  /// متغيّر «كلمة سر المشترك» في القوالب. الخادم يملؤه في كلّ ما يُرسَل عبره (يقرأ الكلمة من الشركة لحظة الإرسال وتصل رقم
  /// المشترك وحده، ولا تُخزَّن)؛ والتطبيق يملؤه فيما يخرج من واتساب المدير نفسه ([fillPassword]).
  static const kPasswordVariable = '{password}';

  /// يملأ `{password}` في نصٍّ يخرج من واتساب المدير (اليدويّ) أو يُعرض له معاينةً: كلمة سرّ هذا المشترك بصلاحيّة المدير
  /// نفسه — من شركة صفّه في «كل الشركات». تعذّرت (لا صلاحيّة، الشركة تمنعها) ⇒ يُحذف سطرها كما يفعل الخادم. نصٌّ بلاها لا يُمسّ.
  static Future<String> fillPassword(String text, Subscriber sub) async => applyPassword(text, await passwordOf(text, sub));

  /// كلمة سرّ [sub] لنصٍّ يحمل `{password}` — بصلاحيّة المدير ومن شركة صفّه ([fillPassword]). null: النصّ بلاها، أو تعذّرت.
  static Future<String?> passwordOf(String text, Subscriber sub) async {
    if (!text.contains(kPasswordVariable)) return null;
    final idx = sub.idx;
    if (idx == null || idx.isEmpty) return null;
    return CompanyRoute.pin(sub.companyKey, () => SubscribersApi.fetchPassword(idx));
  }

  /// نسخة تطبيق المشترك من نصٍّ عدّله الوكيل: بلا أيّ سطرٍ يحمل كلمة سرّه [password] (ولا «{password}» حرفيّاً) — نسخة الخادم لا
  /// تحمل الكلمة (لا تُخزَّن)، كالقالب نفسه بلا كلمة. دالّةٌ نقيّة.
  static String withoutPassword(String text, String? password) {
    final pw = password?.trim() ?? '';
    var out = text;
    if (pw.isNotEmpty && out.contains(pw)) {
      out = out.split('\n').where((l) => !l.contains(pw)).join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    }
    return applyPassword(out, null);
  }

  /// كلمةٌ معلومة ⇒ تدخل مكان `{password}`؛ وإلّا يُحذف كلّ سطرٍ يحملها (قاعدة الخادم نفسها — لا «{password}» حرفيّاً
  /// للمشترك ولا سطر «الباسورد:» فارغاً). دالّةٌ نقيّة.
  static String applyPassword(String text, String? password) {
    if (!text.contains(kPasswordVariable)) return text;
    final pw = password?.trim() ?? '';
    if (pw.isNotEmpty) return text.replaceAll(kPasswordVariable, pw);
    final kept = text.split('\n').where((l) => !l.contains(kPasswordVariable)).join('\n');
    final out = kept.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return out.trim().isEmpty ? '-' : out;
  }

  /// المدخل العامّ لملء متغيّرات المشترك — لقوالب تُركَّب خارج هذا
  /// الملفّ (‏«تنبيه المشترك» يركّب أسطر المشاكل أوّلاً ثمّ يملأ الباقي
  /// هنا) فتبقى قائمة المتغيّرات واحدةً لا نسختين.
  static String renderForSubscriber(String body, Subscriber sub,
          {PackageNames names = PackageNames.empty, DateTime? now}) =>
      _renderTemplate(body, sub, names, now);

  /// أسماء باقات حساب المشترك في «بوابة المشترك» — بشركة صفّه في «كل الشركات»، وصفٌّ بلا مفتاح للمفتوحة صراحةً (لا لقسم «بوابة
  /// المشترك» ظاهرٍ لشركةٍ أخرى — مراجعة 179). التعذّر ⇒ لا أسماء (اسم الساس).
  static Future<PackageNames> packageNamesFor(Subscriber sub) =>
      CompanyRoute.pin(sub.companyKey, PackageNamesApi.fetch);

  /// Replaces every {placeholder} in the template body. Mirrors v1's
  /// var set from subscriber_details_screen.dart line ~2012 — same
  /// keys so existing admin templates keep working unchanged.
  /// «اسم المستخدم/اليوزر: {subscriber_name}» — المتغيّر هنا بمعنى اليوزر (قوالب قبل ١٧ نوفمبر).
  static final RegExp _usernameLabelSubName =
      RegExp(r'((?:اسم المستخدم|اليوزر|يوزرك|يوزر)[ \t]*[:：]?[ \t]*)\{subscriber_name\}');

  static String _renderTemplate(String body, Subscriber sub,
      [PackageNames names = PackageNames.empty, DateTime? now]) {
    // الجزآن كلٌّ مشذَّب ثمّ بمسافةٍ واحدة — كالخادم حرفاً (لا مسافتان من اسمٍ ينتهي بمسافة)
    final arabicName = [sub.firstname.trim(), sub.lastname.trim()].where((p) => p.isNotEmpty).join(' ');
    // {subscriber_name} = الاسم العربيّ وإلّا اليوزر (١٧ نوفمبر بكلمة المالك — كالخادم templateHelper.subscriberDisplayName؛
    // كان اليوزر أوّلاً باتّفاق ٦ أيار).
    final subscriberName = arabicName.isNotEmpty ? arabicName : sub.username;
    final firstName = arabicName.isNotEmpty ? arabicName : sub.username;
    // السعر والخصم وما بعده من مصدرٍ واحد (١١ ديسمبر — المالك: «السعر 45,000 · وبخصم 5,000 · ليصبح 45,000»؛ كان
    // {discounted_price} = سعر الباقة نفسه). كالخادم (providerKit/fiberx/البثّ): صاحب السعر الثابت الساري ⇒ الثابت بلا خصم
    // (الخادم يلغي الخصم معه)؛ وإلّا سعر الباقة ([Subscriber.packageSalePrice] — الطبيعيّ حين تغيّرت باقة صاحب الثابت) ناقص خصمه.
    final fixedActive = sub.isFixedPrice && !sub.needsRepricing;
    final price = (fixedActive ? sub.price : sub.packageSalePrice)?.toInt() ?? 0;
    // «يخفي» (المالك ٢٦ نوفمبر): سعرٌ غير معروف (لا سعر على الصفّ، أو صفر) ⇒ يُحذف سطر السعر كلّه ([dropPriceLines]) بدل
    // «السعر: 0» للمشترك — كسطر {password} المتعذّرة.
    final priceKnown = price > 0;
    // المبالغ بصيغة رسائل الخادم («45,000 IQD» — templateHelper.fmtIQD/المجدول)، والصفر «0» كـ«إرسال المعلومات» بالموقع (١١ ديسمبر).
    final priceStr = priceKnown ? msgIQD(price) : '';
    final discountVal = fixedActive ? 0 : (sub.discount ?? 0).round();
    final saleNow = priceKnown ? (price - (discountVal > 0 ? discountVal : 0)) : 0;
    final discountedStr = priceKnown ? msgIQD(saleNow < 0 ? 0 : saleNow) : '';
    final debt = sub.balanceAmount < 0 ? sub.balanceAmount.abs().round() : 0;
    final credit = sub.balanceAmount > 0 ? sub.balanceAmount.round() : 0;
    // الانتهاء والمتبقّي كالخادم (١١ ديسمبر): بتوقيت بغداد «2027/01/06 12:24 مساءً»، والمتبقّي بالأيّام والساعات والدقائق
    // أو «منتهي» — كان رقم الأيّام وحده من الساس («-3 يوم» لمنتهٍ) وتاريخاً بثوانيه.
    final remainingDays = remainingForMessage(sub.expiration, sub.remainingDays, now ?? DateTime.now());
    final expiry = expiryForMessage(sub.expiration);
    final sasPackage = sub.profileName ?? '';
    final vars = <String, String>{
      '{subscriber_name}': subscriberName,
      '{firstname}': firstName,
      '{lastname}': sub.lastname,
      '{phone}': sub.displayPhone,
      '{remaining_days}': remainingDays,
      '{days_remaining}': remainingDays,
      '{expiration_date}': expiry,
      '{expiry_date}': expiry,
      // اسمها في «بوابة المشترك» إن كتبه الحساب، وإلّا اسم الساس — كرسائل الخادم (server/packageNames.js)
      '{package_name}': names.display(sub.profileId, sasPackage) ?? '',
      '{sas_package_name}': sasPackage,
      '{package_price}': priceStr,
      '{debt_amount}': debt > 0 ? msgIQD(debt) : '0',
      '{credit_amount}': credit > 0 ? msgIQD(credit) : '0',
      '{discount_amount}': discountVal > 0 ? msgIQD(discountVal) : '0',
      '{discounted_price}': discountedStr,
      '{has_debt}': debt > 0 ? 'نعم' : 'لا',
      // كالخادم (_v2NotifySubscriberWA والبثّ): الرصيد أو الدين بلا إشارة
      '{balance}': msgIQD(sub.balanceAmount.abs().round()),
      '{username}': sub.username,
    };
    // قوالب كتبت {subscriber_name} بمعنى اليوزر («اسم المستخدم: {subscriber_name}») ⇒ يبقى يوزراً هناك (كالخادم).
    var out = body.replaceAllMapped(_usernameLabelSubName, (m) => '${m[1]}{username}');
    if (!priceKnown) out = dropPriceLines(out);
    out = dropOpLines(out);
    // «زيادة الآجل» ({credit_fee}) يملؤها التفعيل وحده — من الكارت بلا قيمة ⇒ قاعدة _drop بالخادم (سطرها يُحذف، أو «-» إن حمل غيرها)
    out = dropUnknownLines(out, const ['{credit_fee}']);
    out = dropDaysUnit(out, remainingDays);
    vars.forEach((k, v) => out = out.replaceAll(k, v));
    // ما يفعله الخادم بعد التعبئة وعند الإرسال (templateHelper.fillTemplate + server/iqdText): عملتان متجاورتان «45,000 IQD دينار»
    // ⇒ الأولى، و«N د.ع» ⇒ «IQD N» — فيصل من واتساب الوكيل (اليدويّ) ما يصل من الخادم حرفاً.
    return iqdText(dedupeCurrency(out));
  }

  /// مبلغٌ في رسالة المشترك كالخادم (`templateHelper.fmtIQD`): «45,000 IQD» — مقرَّبٌ بلا إشارة.
  static String msgIQD(num value) => '${formatIQD(value)} IQD';

  static final RegExp _doubleCurrency = RegExp(r'(IQD|د\.ع|دينار)\s*(IQD|د\.ع|دينار)');

  /// عملتان متجاورتان بعد التعبئة (قالبٌ كتب «{package_price} دينار» والقيمة تنتهي بـIQD) ⇒ الأولى وحدها (`fillTemplate` بالخادم).
  static String dedupeCurrency(String text) => text.replaceAllMapped(_doubleCurrency, (m) => m[1]!);

  /// سطر السعر حين لا يُعرف السعر (٢٦ نوفمبر — المالك: «يخفي»): كلّ سطرٍ يحمل `{package_price}` أو `{discounted_price}` يُحذف،
  /// وتُطوى الأسطر الفارغة المتتالية (قاعدة [applyPassword] نفسها). نصٌّ بلاهما لا يُمسّ؛ ولو لم يبقَ إلّا سطر السعر يبقى النصّ كما
  /// هو (يُملأ السعر فارغاً) — لا رسالة فارغة. دالّةٌ نقيّة.
  static String dropPriceLines(String text) {
    const keys = ['{package_price}', '{discounted_price}'];
    if (!keys.any(text.contains)) return text;
    final kept = text.split('\n').where((l) => !keys.any(l.contains)).join('\n');
    final out = kept.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return out.trim().isEmpty ? text : out;
  }

  /// متغيّراتٌ تخصّ العمليّة نفسها — لا تُعرف حين يُرسل الوكيل الرسالة من الكارت بعدها (رسالة التفعيل أو التمديد من «إرسال رسالة واتساب»).
  static const _opOnlyVariables = ['{paid_amount}', '{payment_date}', '{activation_date}', '{amount}', '{unpaid_amount}', '{pay_discount}', '{debt_before}'];

  /// سطرٌ يحمل متغيّراً يخصّ العمليّة (المبلغ المدفوع، تاريخ التسديد أو التفعيل، مبلغ الحركة) يُحذف كلّه (المالك ٣٠ نوفمبر بالمقترح:
  /// «ينحذف السطر بدل ما يطلع صفر») — قاعدة [dropPriceLines] نفسها: الأسطر الفارغة تُطوى، ولو لم يبقَ غيره يبقى النصّ. دالّةٌ نقيّة.
  static String dropOpLines(String text) {
    if (!_opOnlyVariables.any(text.contains)) return text;
    final kept = text.split('\n').where((l) => !_opOnlyVariables.any(l.contains)).join('\n');
    final out = kept.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return out.trim().isEmpty ? text : out;
  }

  static final RegExp _tzSuffix = RegExp(r'[Zz]|[+-]\d{2}:\d{2}$');
  static final RegExp _dateOnly = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static final RegExp _dateTime = RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}(:\d{2})?$');

  /// لحظة الانتهاء كالخادم (`templateHelper.parseBaghdadDateTime`): نصٌّ بلا منطقة = بتوقيت بغداد (+03:00)، وبمنطقةٍ كما هو.
  /// null ⇒ لا يُقرأ. دالّةٌ نقيّة.
  static DateTime? baghdadInstant(String? raw) {
    final s = raw?.trim() ?? '';
    if (s.isEmpty) return null;
    var n = s;
    if (!_tzSuffix.hasMatch(s)) {
      if (_dateOnly.hasMatch(s)) {
        n = '${s}T00:00:00+03:00';
      } else if (_dateTime.hasMatch(s)) {
        n = '${s.replaceFirst(' ', 'T')}+03:00';
      } else {
        n = '$s+03:00';
      }
    }
    return DateTime.tryParse(n)?.toUtc();
  }

  /// تاريخ الانتهاء في رسالة المشترك كالخادم (`formatArabicDateTime` + `slashDates`، المالك ٦ ديسمبر): «2027/01/06 12:24 مساءً» —
  /// سنة/شهر/يوم بتوقيت بغداد، ساعةٌ من ١٢ بلا صفرٍ قبلها. لا يُقرأ ⇒ النصّ كما جاء (كالمجدول). دالّةٌ نقيّة.
  static String expiryForMessage(String? raw) {
    final s = raw?.trim() ?? '';
    if (s.isEmpty) return '';
    final t = baghdadInstant(s);
    if (t == null) return s;
    final b = t.add(const Duration(hours: 3)); // حقول UTC بعد +3 = ساعة بغداد (بلا توقيتٍ صيفيّ)
    String two(int n) => n.toString().padLeft(2, '0');
    final h12 = b.hour % 12 == 0 ? 12 : b.hour % 12;
    return '${b.year}/${two(b.month)}/${two(b.day)} $h12:${two(b.minute)} ${b.hour >= 12 ? 'مساءً' : 'صباحاً'}';
  }

  /// العدد بتمييزه — نصّ رسالة المشترك بالعربيّة دائماً (لا ترجمة الواجهة؛ [arCount] يتبعها): 1 «يوم» · 2 «يومين» ·
  /// 3–10 «5 أيام» · 11+ «15 يوماً».
  static String _arUnit(int n, String one, String two, String few, String many) {
    if (n == 1) return one;
    if (n == 2) return two;
    final r = n % 100;
    if (r >= 3 && r <= 10) return '$n $few';
    if (r <= 2) return '$n $one';
    return '$n $many';
  }

  /// المتبقّي حتى الانتهاء كالخادم (المجدول و`_v2NotifySubscriberWA`): أيّامٌ وساعاتٌ ودقائق بتوقيت بغداد، «منتهي» لما انتهى،
  /// «أقل من دقيقة» لما بقي أقلّ منها — والعدد بتمييزه (المالك ١٠ ديسمبر: الفصحى). بلا تاريخ انتهاء ⇒ أيّام الساس إن لم تكن
  /// سالبة؛ تاريخٌ لا يُقرأ ⇒ فارغ. دالّةٌ نقيّة.
  static String remainingForMessage(String? expiration, int? remainingDays, DateTime now) {
    final raw = expiration?.trim() ?? '';
    if (raw.isEmpty) {
      return remainingDays != null && remainingDays >= 0 ? (remainingDays == 0 ? '0 يوم' : _arUnit(remainingDays, 'يوم', 'يومين', 'أيام', 'يوماً')) : '';
    }
    final exp = baghdadInstant(raw);
    if (exp == null) return '';
    final diffMs = exp.millisecondsSinceEpoch - now.millisecondsSinceEpoch;
    if (diffMs <= 0) return 'منتهي';
    final totalMinutes = diffMs ~/ 60000;
    final days = totalMinutes ~/ (60 * 24);
    final hours = (totalMinutes % (60 * 24)) ~/ 60;
    final minutes = totalMinutes % 60;
    final parts = <String>[
      if (days > 0) _arUnit(days, 'يوم', 'يومين', 'أيام', 'يوماً'),
      if (hours > 0) _arUnit(hours, 'ساعة', 'ساعتين', 'ساعات', 'ساعة'),
      if (minutes > 0) _arUnit(minutes, 'دقيقة', 'دقيقتين', 'دقائق', 'دقيقة'),
    ];
    return parts.isEmpty ? 'أقل من دقيقة' : parts.join(' و ');
  }

  static final RegExp _daysUnitAfter =
      RegExp(r'(\{(?:days_remaining|remaining_days)\})[ \t]*(?:يوماً|يوما|يوم|أيام|ايام)(?![\u0600-\u06FF])');
  static final RegExp _onlyNumber = RegExp(r'[^\d\s.,\u0660-\u0669]');

  /// «{days_remaining} يوم» في القالب وقيمته عبارةٌ بوحداتها («5 أيام و 3 ساعات» / «منتهي») ⇒ الوحدة الملاصقة تُحذف؛ القيمة رقمٌ وحده
  /// أو فارغة ⇒ وحدة القالب تبقى (`fillTemplate` بالخادم حرفاً، ١٧ نوفمبر: كانت «… 20 دقيقة يوم»). دالّةٌ نقيّة.
  static String dropDaysUnit(String text, String value) =>
      value.isNotEmpty && _onlyNumber.hasMatch(value) ? text.replaceAllMapped(_daysUnitAfter, (m) => m[1]!) : text;

  static final RegExp _anyVar = RegExp(r'\{[a-z_]+\}');

  /// متغيّرات «معلومات الوكيل» (`AGENT_INFO_TOKENS` بالخادم): الكتل الثلاث وأجزاؤها.
  static const agentInfoTokens = <String>[
    '{portal_info}', '{portal_link}', '{pay_methods}', '{pay_zaincash}', '{pay_master}',
    '{contact}', '{support_phone}', '{whatsapp_number}', '{telegram}',
  ];

  static bool usesAgentInfo(String text) => text.contains('{') && agentInfoTokens.any(text.contains);

  /// نصٌّ جاهز + قيم «معلومات الوكيل» ⇒ المتغيّرات بقيمها؛ والفارغ منها: سطرٌ لا يحمل غيره يُحذف، وإلّا «-» — كـ`applyAgentInfoValues`
  /// بالخادم حرفاً (ومعه طيّ الأسطر الفارغة وتشذيب آخر النصّ). نصٌّ بلاها لا يُمسّ. دالّةٌ نقيّة.
  static String applyAgentInfoValues(String text, Map<String, String> values) {
    if (!usesAgentInfo(text)) return text;
    final empty = agentInfoTokens.where((t) => text.contains(t) && (values[t] ?? '').isEmpty).toList();
    var out = text;
    if (empty.isNotEmpty) {
      final kept = <String>[];
      for (final line in out.split('\n')) {
        if (!empty.any(line.contains)) {
          kept.add(line);
          continue;
        }
        final others = _anyVar.allMatches(line).map((m) => m[0]!).where((p) => !empty.contains(p));
        if (others.isNotEmpty) kept.add(empty.fold(line, (l, t) => l.split(t).join('-')));
      }
      out = kept.join('\n');
    }
    for (final t in agentInfoTokens) {
      final v = values[t] ?? '';
      if (v.isNotEmpty && out.contains(t)) out = out.split(t).join(v);
    }
    return out.replaceAll(RegExp(r'\n{3,}'), '\n\n').replaceAll(RegExp(r'\s+$'), '');
  }

  /// «معلومات الوكيل» في نصٍّ يعاينه الوكيل أو يرسله من واتسابه: قيم حسابه الآن (`GET …/templates/agent-info` — ما يملؤه الخادم
  /// لحظة الإرسال). تعذّرت قراءتها (خادمٌ أقدم، موظّفٌ بلا صلاحيّة القوالب، انقطاع) ⇒ النصّ كما هو: التلقائيّ يملؤها الخادم، واليدويّ
  /// يحذف سطورها ([manualText]). نصٌّ بلاها لا يُقرأ له شيء.
  static Future<String> fillAgentInfo(String text) async {
    if (!usesAgentInfo(text)) return text;
    final info = await templateAgentInfo();
    if (info == null) return text;
    return applyAgentInfoValues(text, info.values);
  }

  /// نصٌّ يخرج من واتساب الوكيل نفسه (لا يمرّ بالخادم): ما بقي من «معلومات الوكيل» بلا قيمة يُحذف سطره، و`{agent_code}` بلا رمزٍ
  /// فارغ — قاعدة الخادم نفسها: لا متغيّر حرفيّاً يصل المشترك. نصٌّ بلاهما لا يُمسّ. دالّةٌ نقيّة.
  static String manualText(String text) {
    var out = applyAgentInfoValues(text, const {});
    if (out.contains(kAgentCodeVariable)) out = out.split(kAgentCodeVariable).join('');
    // «بواسطة» {sent_by} (١٨ ديسمبر): يملؤه الخادم لحظة الإرسال — ومن واتساب الوكيل نفسه لا خادم ⇒ سطره يُحذف
    // (قاعدة _drop: «-» في سطرٍ يحمل متغيّراً آخر) — لا «{sent_by}» حرفيّاً للمشترك.
    return dropUnknownLines(out, const [kSentByVariable]);
  }

  /// «بواسطة» — اسم مَن نفّذ العمليّة كما في «أصدره» بالوصل (الخادم server/sentBy.js، ١٨ ديسمبر).
  static const kSentByVariable = '{sent_by}';

  /// متغيّراتٌ بلا قيمة ([tokens]) — قاعدة `_drop` في `fillTemplate` بالخادم: سطرٌ لا يحمل غيرها يُحذف، وسطرٌ يحمل معها متغيّراً آخر
  /// يبقى وقيمتها «-»، وإن لم يبقَ شيء فالنصّ كلّه بـ«-» (لا رسالة فارغة). نصٌّ بلاها لا يُمسّ. دالّةٌ نقيّة.
  static String dropUnknownLines(String text, List<String> tokens) {
    final drop = tokens.where(text.contains).toList();
    if (drop.isEmpty) return text;
    String dash(String l) => drop.fold(l, (a, t) => a.split(t).join('-'));
    final kept = <String>[];
    for (final line in text.split('\n')) {
      if (!drop.any(line.contains)) {
        kept.add(line);
        continue;
      }
      final others = _anyVar.allMatches(line).map((m) => m[0]!).where((p) => !drop.contains(p));
      if (others.isNotEmpty) kept.add(dash(line));
    }
    final out = kept.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return out.trim().isNotEmpty ? out : dash(text);
  }

  /// User-facing template names — shown in error snackbars when the
  /// template is missing or inactive.
  static String _arabicForTemplate(String type) {
    switch (type) {
      case 'debt_reminder':
        return 'تذكير الدين';
      case 'expiry_warning':
        return 'تذكير قرب الانتهاء';
      case 'subscriber_info':
        return 'معلومات المشترك';
      case 'payment_confirmation':
        return 'تأكيد الدفع';
      case 'activation_notice':
        return 'إشعار التفعيل';
      case 'extension_notice':
      case 'renewal':
        return 'إشعار التمديد';
      case 'service_end':
        return 'انتهاء الخدمة';
      case 'connection_alert':
        return 'تنبيه مشكلة الاتصال';
      default:
        return type;
    }
  }

  static void _log(String endpoint, Object err) {
    if (kReleaseMode) return;
    if (err is DioException) {
      debugPrint(
        '🔴 wa/$endpoint: status=${err.response?.statusCode} body=${err.response?.data}',
      );
    } else {
      debugPrint('🔴 wa/$endpoint: $err');
    }
  }
}

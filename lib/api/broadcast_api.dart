import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../services/auth_storage.dart';
import '../widgets/delivery_channels.dart';
import 'api_client.dart';
import 'company_route.dart';
import '../core/util/format.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// نوع رسالة (intent) — مطابق للـweb + backend.
enum MessageIntent {
  general,
  debtors,
  expired,
  expiring,

  /// «الفعّالون» (١٦ نوفمبر): من لم ينتهِ اشتراكه — الخادم يرشّح بقاعدته (`broadcastAudience.isActive`، db484d5).
  active,
}

extension MessageIntentX on MessageIntent {
  String get apiValue {
    switch (this) {
      case MessageIntent.general:
        return 'general';
      case MessageIntent.debtors:
        return 'debtors';
      case MessageIntent.expired:
        return 'expired';
      case MessageIntent.expiring:
        return 'expiring';
      case MessageIntent.active:
        return 'active';
    }
  }

  /// الرسالة اختياريّة لهذا النوع (backend يستعمل قالب افتراضي).
  bool get messageOptional =>
      this == MessageIntent.debtors || this == MessageIntent.expiring;
}

/// سجل رسالة من whatsapp_message_queue أو whatsapp_send_logs.
class MessageLog {
  const MessageLog({
    required this.id,
    required this.status,
    required this.createdAt,
    this.recipientPhone,
    this.recipientUsername,
    this.recipientName,
    this.errorMessage,
    this.messageType,
    this.messagePreview,
    this.source,
    this.channel,
  });

  final int id;

  /// sent | pending | failed | cancelled | processing
  final String status;
  final String createdAt;
  final String? recipientPhone;
  final String? recipientUsername;
  final String? recipientName;
  final String? errorMessage;
  final String? messageType;
  final String? messagePreview;

  /// queue | send_logs
  final String? source;

  /// القناة الفعليّة/المطلوبة: auto | whatsapp | telegram.
  /// send_logs يعطي القناة اللي مرّت فعلاً، queue قد يكون 'auto' لسّه ما تحدّدت.
  final String? channel;

  bool get isSent => status == 'sent';
  bool get isPending => status == 'pending' || status == 'processing';
  bool get isFailed => status == 'failed';
  bool get isCancelled => status == 'cancelled';

  static MessageLog? fromJson(Map<String, dynamic> j) {
    final id = j['id'];
    final idInt = id is int ? id : int.tryParse(id?.toString() ?? '');
    if (idInt == null) return null;
    // recipient_firstname/lastname يجيان من إثراء SAS4 على backend — نبني
    // recipientName منهما، وإلا نأخذ recipient_name المستخرَج من body.
    final fn = j['recipient_firstname']?.toString().trim();
    final ln = j['recipient_lastname']?.toString().trim();
    final arabicName = [fn, ln]
        .where((p) => p != null && p.isNotEmpty)
        .map((p) => p!)
        .join(' ');
    return MessageLog(
      id: idInt,
      status: (j['status'] ?? 'pending').toString(),
      createdAt: (j['created_at'] ?? '').toString(),
      recipientPhone: j['recipient_phone']?.toString(),
      recipientUsername: j['recipient_username']?.toString(),
      recipientName:
          arabicName.isNotEmpty ? arabicName : j['recipient_name']?.toString(),
      errorMessage: j['error_message']?.toString(),
      messageType: j['message_type']?.toString(),
      messagePreview: j['message_preview']?.toString(),
      source: j['source']?.toString(),
      channel: j['channel']?.toString(),
    );
  }
}

class LogsStats {
  const LogsStats({
    required this.total,
    required this.sent,
    required this.pending,
    required this.failed,
    this.cancelled = 0,
    this.processing = 0,
  });

  final int total;
  final int sent;
  final int pending;
  final int failed;
  final int cancelled;
  final int processing;

  static LogsStats fromJson(Map<String, dynamic> j) => LogsStats(
        total: _toInt(j['total']),
        sent: _toInt(j['sent']),
        pending: _toInt(j['pending']),
        failed: _toInt(j['failed']),
        cancelled: _toInt(j['cancelled']),
        processing: _toInt(j['processing']),
      );
}

// 2026-07-13: الـbackend (server.js:5228) يرجع stats كنصوص لأن SUM على
// tinyint في MySQL يجيء كـchar. `x as num?` يرمي TypeError على String —
// كان يخلي fromJson يفشل صامتاً في الـcatch، فتظهر الشاشة فارغة رغم أن
// الـrows موجودة. `_toInt` يقبل int/num/String/null.
int _toInt(dynamic v) {
  if (v == null) return 0;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString()) ?? 0;
}

/// Broadcast API — يستهلك backend `/api/whatsapp/*`.
class BroadcastApi {
  BroadcastApi._();

  /// أقصى حجم صورة نسمح به قبل تحويلها لـbase64. الصورة تُنسخ
  /// لكل مستقبل في `whatsapp_message_queue.media_data` (LONGTEXT)،
  /// فرفع 500 مستقبل بصورة 3MB = 1.5GB بالطابور. نضغطها للحدود
  /// ونرفض الأكبر.
  static const int maxImageBytes = 300 * 1024; // 300KB binary

  /// POST /api/whatsapp/broadcast
  /// نتيجة: عدد الرسائل التي دخلت الطابور.
  ///
  /// [imageBytes] اختياريّة — صورة تُرسل كمرفق (caption = نص الرسالة).
  /// يجب أن تكون ≤ [maxImageBytes] بعد الضغط، وإلا نرمي [ArgumentError]
  /// قبل الشبكة (توفيراً للـbandwidth). Backend عنده نفس السقف كحارس ثانٍ.
  static Future<({bool ok, int? queued, int? excludedHighRisk, String? message, String? code})>
      broadcast({
    required MessageIntent intent,
    required String message,
    List<String>? targetUsernames,
    // «تحديد المدينين» (٩ نوفمبر): يُرسَل مع بصمة معاينته وحدها — الخادم يرفض الفلتر بلا بصمة (422) أو إن تغيّرت القائمة (409).
    DebtFilter? debtFilter,
    String? audienceKey,
    int? audienceCount,
    Uint8List? imageBytes,
    String? imageMime,
    String? imageFilename,
    // «أرفق QR المشترك» (١٤ ديسمبر): صورة QR خاصّة بكلّ مشترك (يدخل بها حسابه بتطبيق MyServices) يولّدها الخادم لحظة إرسال رسالته —
    // تُرسل بدل الصورة (لا تُرفق الصورة معها).
    bool attachQr = false,
    // 2026-08-26 (tg parity): 'auto' | 'whatsapp' | 'telegram'.
    // 'auto' = يحترم ربط المشترك، 'telegram' = يفلتر المربوطين فقط، 'whatsapp' = يجبر واتساب.
    String? forceChannel,
    // ١٨ نوفمبر (القناة الثالثة «التطبيق»): «auto» أو قائمة القنوات (whatsapp/telegram/app) — الخادم الجديد يقرؤها، والقديم يقرأ
    // forceChannel وحده (قناةٌ واحدة من الاثنتين القديمتين تُرسل بهما معاً).
    DeliveryChoice? channels,
    // 2026-09-03: الخادم يستبعد الدرجة الحرجة افتراضيّاً. true يُعيدهم
    // بعد أن يكون المدير رأى عددهم في حوار التأكيد.
    bool includeHighRisk = false,
  }) async {
    try {
      final body = <String, dynamic>{
        'message': message,
        'type': intent.apiValue,
        if (includeHighRisk) 'includeHighRisk': true,
      };
      if (targetUsernames != null && targetUsernames.isNotEmpty) {
        body['targetUsernames'] = targetUsernames;
      }
      if (debtFilter != null && debtFilter.active) {
        body['debtFilter'] = debtFilter.toJson();
        if (audienceKey != null) body['audienceKey'] = audienceKey;
        if (audienceCount != null) body['audienceCount'] = audienceCount;
      }
      if (forceChannel == 'whatsapp' || forceChannel == 'telegram') {
        body['forceChannel'] = forceChannel;
      }
      if (channels != null) body['channels'] = channels.toJson();
      if (attachQr) {
        body['attachQr'] = true;
      } else if (imageBytes != null && imageBytes.isNotEmpty) {
        if (imageBytes.length > maxImageBytes) {
          return (
            ok: false,
            queued: null,
            excludedHighRisk: null,
            message:
                'الصورة أكبر من الحدّ (${(maxImageBytes / 1024).round()}KB).',
            code: null,
          );
        }
        body['imageBase64'] = base64Encode(imageBytes);
        body['imageMime'] = imageMime ?? 'image/jpeg';
        body['imageFilename'] = imageFilename ?? 'broadcast.jpg';
      }
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/broadcast',
        data: body,
      );
      final data = r.data ?? const {};
      if (data['success'] == false) {
        return (
          ok: false,
          queued: null,
          excludedHighRisk: null,
          message: data['message']?.toString() ?? 'فشل الإرسال',
          code: data['code']?.toString(),
        );
      }
      // ⚠️ الخادم يضع العدّادات في `summary` — والقراءة من الجذر وحده
      // كانت تُرجع null دائماً، فيعرض التطبيق عدد المستهدَفين بدل عدد
      // ما دخل الطابور فعلاً.
      final sum = data['summary'] is Map
          ? (data['summary'] as Map).cast<String, dynamic>()
          : const <String, dynamic>{};
      final queued = sum['queued'] ??
          data['queued'] ?? data['totalQueued'] ?? data['count'];
      final excluded = sum['excludedHighRisk'];
      // «تحديد المدينين»: من لم يُعرف عمر دينه لم يُشمل — الخادم يقوله في نصّه، فيُعرض كما هو بدل الصمت
      final df = sum['debtFilter'] is Map ? (sum['debtFilter'] as Map) : null;
      final unknownAge = df == null ? 0 : _toInt(df['unknownAge']);
      // «المستثنون من الرسائل» (١٤ نوفمبر): من استثناهم الوكيل لم يُدرَج لهم شيء — الخادم يقوله في نصّه («استُثني N»)، فيُعرض كما هو
      final byList = _toInt(sum['excludedByList']);
      return (
        ok: true,
        queued: queued == null ? null : _toInt(queued),
        excludedHighRisk: excluded == null ? null : _toInt(excluded),
        // الحساب الكبير «عام»: الخادم بدأ التجهيز في الخلفيّة (pending) — رسالته تُعرض كما هي، والنتيجة بإشعار
        message: data['pending'] == true || unknownAge > 0 || byList > 0 ? data['message']?.toString() : null,
        code: null,
      );
    } on DioException catch (e) {
      _log('broadcast', e);
      final d = e.response?.data is Map ? (e.response!.data as Map) : null;
      return (
        ok: false,
        queued: null,
        excludedHighRisk: null,
        message: d?['message']?.toString() ?? 'خطأ في الشبكة',
        code: d?['code']?.toString(),
      );
    } catch (e) {
      _log('broadcast', e);
      return (ok: false, queued: null, excludedHighRisk: null, message: e.toString(), code: null);
    }
  }

  /// «إرسال تبليغ» لمشتركٍ واحد (٩ ديسمبر — المالك: «زر ارسال اشعار … يكتب كتابة ويحدد القناة اللي يريدها»):
  /// POST /api/whatsapp/subscriber-notice { idx, username, phone, text, channels } — الخادم (f2697923) يرسله بمرسِل القنوات نفسه بلا قفل
  /// الحملات (صفٌّ يسبق التبليغات). ⇒ ok + via (القنوات التي خرج بها) أو message/code من الخادم كما هو (المستثنون، لا قناة، ضغطتان).
  static Future<({bool ok, List<String> via, String? message, String? code})> subscriberNotice({
    String? idx,
    String? username,
    String? phone,
    required String text,
    required DeliveryChoice channels,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/subscriber-notice',
        data: <String, dynamic>{
          'idx': idx,
          'username': username,
          'phone': phone,
          'text': text,
          'channels': channels.toJson(),
        },
      );
      final data = r.data ?? const {};
      if (data['success'] != true) {
        return (ok: false, via: const <String>[], message: data['message']?.toString(), code: data['code']?.toString());
      }
      final via = data['via'] is List ? [for (final v in data['via'] as List) v.toString()] : const <String>[];
      return (ok: true, via: via, message: data['message']?.toString(), code: null);
    } on DioException catch (e) {
      _log('subscriber-notice', e);
      final d = e.response?.data is Map ? (e.response!.data as Map) : null;
      return (
        ok: false,
        via: const <String>[],
        message: d?['message']?.toString() ?? tl('تعذّر إرسال التبليغ — تحقّق من الاتصال وأعد المحاولة'),
        code: d?['code']?.toString(),
      );
    } catch (e) {
      _log('subscriber-notice', e);
      return (ok: false, via: const <String>[], message: tl('تعذّر إرسال التبليغ — أعد المحاولة'), code: null);
    }
  }

  /// «أيّ قناةٍ تصل لهذا المشترك؟» قبل الكتابة (٩ ديسمبر — المالك على النافذة: «يحتاج فد هنت للوكيل انه يابوابه صالحه مثلا مجان مسجل
  /// بالتطبيق او ماعنده رقم او ماعنده تلي … او يكون زر معطل او بي موشر»): GET /api/whatsapp/subscriber-notice/channels (الخادم baaf17f8 —
  /// أحكام مرسِل القنوات نفسه وبرقم الإرسال نفسه). خادمٌ أقدم أو تعذّر ⇒ null: النافذة بلا مؤشّرات والإرسال يحكم كما كان.
  static Future<SubscriberReach?> subscriberNoticeChannels({String? idx, String? username, String? phone}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/whatsapp/subscriber-notice/channels',
        queryParameters: <String, dynamic>{'idx': idx ?? '', 'username': username ?? '', 'phone': phone ?? ''},
      );
      if (r.statusCode != 200 || r.data?['success'] != true) return null;
      return SubscriberReach.fromJson(r.data!['data']);
    } catch (e) {
      _log('subscriber-notice/channels', e);
      return null;
    }
  }

  /// GET /api/whatsapp/broadcast/debt-filter — ما يدعمه الخادم من «تحديد المدينين» لهذا الحساب. null ⇒ لا لوحة (خادمٌ أقدم أو
  /// بلا صلاحيّة أو تعذّر): الشاشة كما كانت.
  /// GET /api/whatsapp/broadcast/channels (١٨ نوفمبر) — كم مشتركاً يصله الوكيل بكلّ قناة، والقنوات المقفولة لأنّ إرسالها جارٍ.
  /// خادمٌ أقدم أو تعذّر ⇒ null (لا أعداد ولا أقفال — الاختيار يعمل كما هو).
  static Future<BroadcastChannelsInfo?> channelsInfo() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/whatsapp/broadcast/channels');
      if (r.statusCode != 200 || r.data?['success'] != true) return null;
      return BroadcastChannelsInfo.fromJson(r.data!);
    } catch (e) {
      if (kDebugMode) debugPrint('[BroadcastApi] channels: $e');
      return null;
    }
  }

  static Future<DebtFilterCapability?> debtFilterCapability() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/whatsapp/broadcast/debt-filter');
      final d = r.data?['debtFilter'];
      if (r.statusCode != 200 || d is! Map) return null;
      return DebtFilterCapability.fromJson(Map<String, dynamic>.from(d));
    } catch (e) {
      _log('debtFilterCapability', e);
      return null;
    }
  }

  /// POST /api/whatsapp/broadcast {dryRun:true} — من يطابق الطلب نفسه (بالتحديد والمختارين) بلا إرسال: العدد والقائمة والبصمة.
  static Future<({BroadcastPreview? preview, String? message, String? code})> preview({
    required MessageIntent intent,
    DebtFilter? debtFilter,
    List<String>? targetUsernames,
    BroadcastDebtSort? sort,
  }) async {
    try {
      final body = <String, dynamic>{
        'type': intent.apiValue,
        'message': '',
        'dryRun': true,
        if (debtFilter != null && debtFilter.active) 'debtFilter': debtFilter.toJson(),
        if (targetUsernames != null && targetUsernames.isNotEmpty) 'targetUsernames': targetUsernames,
        if (sort != null) 'sort': sort.wire,
      };
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/whatsapp/broadcast', data: body);
      final data = r.data ?? const {};
      // الحساب الكبير: «نحسب…» — ليست خطأً؛ الشاشة تعيد السؤال حتى تجهز
      if ((r.statusCode == 202 || data['pending'] == true) && data['success'] != false) {
        return (preview: BroadcastPreview.pendingOf(data['message']?.toString()), message: null, code: null);
      }
      if (r.statusCode != 200 || data['success'] == false || data['dryRun'] != true) {
        return (preview: null, message: data['message']?.toString() ?? 'تعذّرت المعاينة — لم يُرسَل شيء', code: data['code']?.toString());
      }
      return (preview: BroadcastPreview.fromJson(data), message: null, code: null);
    } on DioException catch (e) {
      _log('preview', e);
      final d = e.response?.data is Map ? (e.response!.data as Map) : null;
      return (preview: null, message: d?['message']?.toString() ?? 'خطأ في الشبكة', code: d?['code']?.toString());
    } catch (e) {
      _log('preview', e);
      return (preview: null, message: 'تعذّرت المعاينة', code: null);
    }
  }

  /// POST /api/telegram/broadcast {dryRun:true, debtFilter} — «إرسال عام» تلغرام بالتحديد: من يطابق من المربوطين المدينين
  /// بالاسم والدين والعمر وبصمتهم. message اختياريّة للمعاينة (الشرائح وحدها).
  static Future<({BroadcastPreview? preview, String? message, String? code})> telegramPreview({
    required String adminId,
    required DebtFilter debtFilter,
    String message = '',
    BroadcastDebtSort? sort,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/telegram/broadcast', data: {
        'adminId': adminId,
        if (message.trim().isNotEmpty) 'message': message.trim(),
        'dryRun': true,
        'debtFilter': debtFilter.toJson(),
        if (sort != null) 'sort': sort.wire,
      });
      final data = r.data ?? const {};
      if (r.statusCode != 200 || data['success'] == false || data['dryRun'] != true) {
        return (preview: null, message: data['message']?.toString() ?? 'تعذّرت المعاينة — لم يُرسَل شيء', code: data['code']?.toString());
      }
      return (preview: BroadcastPreview.fromTelegramJson(data), message: null, code: null);
    } on DioException catch (e) {
      _log('telegramPreview', e);
      final d = e.response?.data is Map ? (e.response!.data as Map) : null;
      return (preview: null, message: d?['message']?.toString() ?? 'خطأ في الشبكة', code: d?['code']?.toString());
    } catch (e) {
      _log('telegramPreview', e);
      return (preview: null, message: 'تعذّرت المعاينة', code: null);
    }
  }

  /// POST /api/telegram/broadcast بالتحديد — يحمل بصمة المعاينة؛ تغيّرت القائمة ⇒ 409 بلا إرسال (code BROADCAST_AUDIENCE_CHANGED).
  static Future<({bool ok, int enqueued, String? message, String? code})> telegramSend({
    required String adminId,
    required String message,
    required DebtFilter debtFilter,
    required String audienceKey,
    required int audienceCount,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/telegram/broadcast', data: {
        'adminId': adminId,
        'message': message.trim(),
        'debtFilter': debtFilter.toJson(),
        'audienceKey': audienceKey,
        'audienceCount': audienceCount,
      });
      final data = r.data ?? const {};
      return (
        ok: r.statusCode == 200 && data['success'] == true,
        enqueued: _toInt(data['enqueued']),
        message: data['message']?.toString(),
        code: data['code']?.toString(),
      );
    } on DioException catch (e) {
      _log('telegramSend', e);
      final d = e.response?.data is Map ? (e.response!.data as Map) : null;
      return (ok: false, enqueued: 0, message: d?['message']?.toString() ?? 'فشل الإرسال', code: d?['code']?.toString());
    } catch (e) {
      _log('telegramSend', e);
      return (ok: false, enqueued: 0, message: 'فشل الإرسال', code: null);
    }
  }

  /// POST /api/whatsapp/broadcast/retry-failed
  /// يعيد جدولة الرسائل الفاشلة من آخر [sinceHours] ساعة.
  static Future<({bool ok, String? message})> retryFailed({
    int sinceHours = 24,
    bool includeSuppressed = false,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/whatsapp/broadcast/retry-failed',
        data: {
          'sinceHours': sinceHours,
          'includeSuppressed': includeSuppressed,
        },
      );
      final data = r.data ?? const {};
      return (
        ok: data['success'] != false,
        message: data['message']?.toString(),
      );
    } on DioException catch (e) {
      _log('retryFailed', e);
      final m = e.response?.data is Map
          ? (e.response!.data as Map)['message']?.toString()
          : null;
      return (ok: false, message: m ?? 'خطأ في الشبكة');
    } catch (e) {
      _log('retryFailed', e);
      return (ok: false, message: e.toString());
    }
  }

  /// GET /api/whatsapp/message-logs/:adminId — سجل موحّد
  /// (whatsapp_message_queue + whatsapp_send_logs). يدعم:
  ///  - فلتر الحالة (all/sent/pending/processing/failed/cancelled)
  ///  - فلتر النوع (all/broadcast/debt_reminder/expiry_warning/…)
  ///  - بحث نصّي (username | phone | body)
  ///  - نافذة تاريخ (dateFrom/dateTo — YYYY-MM-DD)
  ///  - pagination عبر page/limit
  static Future<
      ({
        bool ok,
        List<MessageLog> messages,
        LogsStats? stats,
        int total,
        bool hasMore,
      })> messageLogs({
    String? statusFilter,
    String? typeFilter,
    String? search,
    String? dateFrom,
    String? dateTo,
    int page = 1,
    int limit = 50,
  }) async {
    try {
      // «كل الشركات» (٨ نوفمبر): قسمٌ مفتوحٌ بشركةٍ أخرى ⇒ مديرها (الخادم يطابق :adminId بجلستها)
      final adminId = CompanyRoute.adminIdFor('/api/whatsapp/message-logs') ?? await AuthStorage.readAdminId();
      if (adminId == null || adminId.isEmpty) {
        return (
          ok: false,
          messages: <MessageLog>[],
          stats: null,
          total: 0,
          hasMore: false,
        );
      }
      final params = <String, dynamic>{
        'page': '$page',
        'limit': '$limit',
      };
      if (statusFilter != null && statusFilter != 'all') {
        params['status'] = statusFilter;
      }
      if (typeFilter != null && typeFilter != 'all') {
        params['type'] = typeFilter;
      }
      if (search != null && search.trim().isNotEmpty) {
        params['search'] = search.trim();
      }
      if (dateFrom != null) params['dateFrom'] = dateFrom;
      if (dateTo != null) params['dateTo'] = dateTo;

      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/whatsapp/message-logs/$adminId',
        queryParameters: params,
      );
      final data = r.data ?? const {};
      final list = data['messages'];
      final statsRaw = data['stats'];
      final messages = <MessageLog>[];
      if (list is List) {
        for (final m in list) {
          if (m is Map) {
            final parsed = MessageLog.fromJson(Map<String, dynamic>.from(m));
            if (parsed != null) messages.add(parsed);
          }
        }
      }
      final stats = statsRaw is Map
          ? LogsStats.fromJson(Map<String, dynamic>.from(statsRaw))
          : null;
      final total = _toInt(data['total']) == 0
          ? (stats?.total ?? messages.length)
          : _toInt(data['total']);
      return (
        ok: data['success'] != false,
        messages: messages,
        stats: stats,
        total: total,
        hasMore: messages.length >= limit,
      );
    } on DioException catch (e) {
      _log('messageLogs', e);
      return (
        ok: false,
        messages: <MessageLog>[],
        stats: null,
        total: 0,
        hasMore: false,
      );
    } catch (e) {
      _log('messageLogs', e);
      return (
        ok: false,
        messages: <MessageLog>[],
        stats: null,
        total: 0,
        hasMore: false,
      );
    }
  }

  // ── حملات البثّ (٢٧ أكتوبر): قائمة + إيقاف/استئناف/حذف لكلّ حملة ──

  /// GET /api/whatsapp/broadcasts/:adminId — حملات الوكيل (كلّ بثٍّ أرسله، بأعداده وحالته).
  static Future<({bool ok, List<BroadcastCampaign> campaigns, String? message})> listCampaigns() async {
    try {
      final adminId = CompanyRoute.adminIdFor('/api/whatsapp/broadcasts') ?? await AuthStorage.readAdminId();
      if (adminId == null || adminId.isEmpty) {
        return (ok: false, campaigns: const <BroadcastCampaign>[], message: null);
      }
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/whatsapp/broadcasts/$adminId');
      final list = (r.data ?? const {})['campaigns'];
      final out = <BroadcastCampaign>[];
      if (list is List) {
        for (final m in list) {
          if (m is Map) {
            final c = BroadcastCampaign.fromJson(Map<String, dynamic>.from(m));
            if (c != null) out.add(c);
          }
        }
      }
      return (ok: true, campaigns: out, message: null);
    } on DioException catch (e) {
      _log('listCampaigns', e);
      final m = e.response?.data is Map ? (e.response!.data as Map)['message']?.toString() : null;
      return (ok: false, campaigns: const <BroadcastCampaign>[], message: m ?? 'تعذّر جلب الحملات');
    } catch (e) {
      _log('listCampaigns', e);
      return (ok: false, campaigns: const <BroadcastCampaign>[], message: e.toString());
    }
  }

  /// إيقاف مؤقّت / استئناف / حذف حملةٍ بمعرّفها. action ∈ {pause, resume, delete}.
  static Future<({bool ok, int affected, String? message})> campaignAction(String batchId, String action) async {
    try {
      final adminId = CompanyRoute.adminIdFor('/api/whatsapp/broadcast') ?? await AuthStorage.readAdminId();
      if (adminId == null || adminId.isEmpty) return (ok: false, affected: 0, message: null);
      final path = '/api/whatsapp/broadcast/${Uri.encodeComponent(batchId)}${action == 'delete' ? '' : '/$action'}';
      final body = {'adminId': adminId};
      final Response<Map<String, dynamic>> r = action == 'delete'
          ? await ApiClient.dio.delete<Map<String, dynamic>>(path, data: body)
          : await ApiClient.dio.post<Map<String, dynamic>>(path, data: body);
      final data = r.data ?? const {};
      return (
        ok: data['success'] != false,
        affected: (data['affected'] is num) ? (data['affected'] as num).toInt() : 0,
        message: data['message']?.toString(),
      );
    } on DioException catch (e) {
      _log('campaignAction', e);
      final m = e.response?.data is Map ? (e.response!.data as Map)['message']?.toString() : null;
      return (ok: false, affected: 0, message: m ?? 'خطأ في الشبكة');
    } catch (e) {
      _log('campaignAction', e);
      return (ok: false, affected: 0, message: e.toString());
    }
  }
}

/// حملة بثٍّ واحدة (صفوف طابورٍ تحمل نفس batch_id) — للعرض والتحكّم.
/// ما يصله الوكيل بكلّ قناة + الأقفال (إرسالٌ جارٍ لكلّ قناةٍ وحدها).
class BroadcastChannelsInfo {
  const BroadcastChannelsInfo({required this.reach, required this.locks, this.appEnabled = false, this.appOff = 0});
  final Map<DeliveryChannel, int> reach;
  final Map<DeliveryChannel, ChannelLock> locks;

  /// «إشعارات هاتفه متوقّفة» (٢ ديسمبر — الخادم 27fd823، reach.app_off): من مستخدمي التطبيق، كم واحداً إشعارات هاتفه متوقّفة
  /// (تطبيق المشترك 2.0.19+ يبلّغ حاله) — يصلهم التبليغ بصندوقهم بلا إشعار. 0 = لا أحد أو خادمٌ أقدم.
  final int appOff;

  /// قناة «التطبيق» مفعّلة لهذا الحساب (المفتاح بالخادم) — وإلّا لا بلاطة لها ويبقى الإرسال كما كان قبلها حرفاً.
  final bool appEnabled;

  /// القنوات المعروضة بشاشة الإرسال.
  List<DeliveryChannel> get available =>
      appEnabled ? DeliveryChannel.values : const [DeliveryChannel.whatsapp, DeliveryChannel.telegram];

  static BroadcastChannelsInfo fromJson(Map<String, dynamic> j) {
    int? n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');
    final reach = <DeliveryChannel, int>{};
    final locks = <DeliveryChannel, ChannelLock>{};
    final r = j['reach'];
    final l = j['locks'];
    for (final c in DeliveryChannel.values) {
      if (r is Map && n(r[c.name]) != null) reach[c] = n(r[c.name])!;
      final x = l is Map ? l[c.name] : null;
      if (x is Map && n(x['total']) != null) locks[c] = ChannelLock(sent: n(x['sent']) ?? 0, total: n(x['total'])!);
    }
    final app = j['app'];
    final off = r is Map ? (n(r['app_off']) ?? 0) : 0;
    return BroadcastChannelsInfo(
        reach: reach, locks: locks, appEnabled: app is Map && app['enabled'] == true, appOff: off > 0 ? off : 0);
  }
}

class BroadcastCampaign {
  const BroadcastCampaign({
    required this.batchId,
    required this.sample,
    required this.total,
    required this.sent,
    required this.pending,
    required this.processing,
    required this.failed,
    required this.cancelled,
    required this.paused,
    required this.telegram,
    this.createdAt,
    this.app,
    this.appOnly = false,
    this.nextAt,
    this.heldCold = 0,
    this.heldRestricted = 0,
    this.coldCap,
    this.coldWhy,
  });

  /// ١٣ ديسمبر (المالك: «سوي نص «تكمل باجر» ببطاقة الحملة»): أقرب موعدٍ لرسالةٍ معلّقة غير موقوفة (null ⇒ خادمٌ أقدم أو لا معلّق).
  final DateTime? nextAt;

  /// معلّقةٌ أجّلها حدّ الأرقام الجديدة اليوميّ (حمايةً للرقم من الحظر).
  final int heldCold;

  /// معلّقةٌ أجّلها قيدٌ مؤقّت من واتساب نفسه.
  final int heldRestricted;

  /// حدّ اليوم للأرقام الجديدة كما يحسبه الخادم (null ⇒ لم يصل) وسببه: cool (بعد إعادة الربط) · base · clean · restricted · lift (رفعٌ مؤقّت).
  final int? coldCap;
  final String? coldWhy;

  /// حالة الإرسال بالتطبيق لهذه الحملة (null ⇒ لا تطبيق فيها).
  final AppCampaignStats? app;

  /// حملةٌ بالتطبيق وحده (لا صفوف واتساب/تلغرام).
  final bool appOnly;

  final String batchId;

  /// عيّنة نصّ الرسالة (أوّل ١٦٠ حرفاً) — ليميّزها الوكيل.
  final String sample;
  final int total;
  final int sent;
  final int pending;
  final int processing;
  final int failed;
  final int cancelled;

  /// الحملة موقوفةٌ مؤقّتاً (لها معلّقٌ paused).
  final bool paused;

  /// كم من رسائلها عبر تلغرام.
  final int telegram;
  final DateTime? createdAt;

  /// ما زالت تُرسِل (فيها معلّقٌ أو قيد المعالجة) — تُعرض لها أزرار التحكّم (الواتساب/تلغرام وحدهما).
  bool get active => pending > 0 || processing > 0;

  /// التطبيق ما زال يُرسل.
  bool get appActive => (app?.pending ?? 0) > 0;

  /// الحملة تنتظر دفعتها القادمة (أجّل الحدُّ أو قيدُ واتساب باقيها، ولا شيء يُرسَل الآن) ⇒ موعد الدفعة، وإلّا null.
  DateTime? heldUntil(DateTime now) {
    if (paused || processing > 0 || pending <= 0 || (heldCold <= 0 && heldRestricted <= 0)) return null;
    final at = nextAt;
    if (at == null || !at.isAfter(now.add(const Duration(minutes: 1)))) return null;
    return at;
  }

  static int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

  static BroadcastCampaign? fromJson(Map<String, dynamic> j) {
    final id = j['batch_id']?.toString();
    if (id == null || id.isEmpty) return null;
    final cap = j['cold_cap'];
    return BroadcastCampaign(
      batchId: id,
      sample: (j['sample'] ?? '').toString(),
      total: _int(j['total']),
      sent: _int(j['sent']),
      pending: _int(j['pending']),
      processing: _int(j['processing']),
      failed: _int(j['failed']),
      cancelled: _int(j['cancelled']),
      paused: j['paused'] == true || j['paused'] == 1,
      telegram: _int(j['telegram']),
      createdAt: DateTime.tryParse('${j['created_at'] ?? ''}')?.toLocal(),
      app: j['app'] is Map ? AppCampaignStats.fromJson(Map<String, dynamic>.from(j['app'] as Map)) : null,
      appOnly: j['app_only'] == true,
      nextAt: DateTime.tryParse('${j['next_at'] ?? ''}')?.toLocal(),
      heldCold: _int(j['held_cold']),
      heldRestricted: _int(j['held_restricted']),
      coldCap: cap is Map && cap['cap'] is num && (cap['cap'] as num) > 0 ? (cap['cap'] as num).toInt() : null,
      coldWhy: cap is Map ? cap['why']?.toString() : null,
    );
  }
}

/// «تحديد المدينين» في التبليغات (المالك ٩ نوفمبر: «تحديد نطاقة جلب اليوزرية حسب اقدم مده دين وسقف من والى الدين … اما المده او
/// المبلغ او الاثنين»). العمر = عمر **أقدم دينٍ لم يُسدَّد** (قراره بمثاله: ٣٥ ألفاً منذ ٩٠ يوماً + ٣٥ ألفاً قبل يومين ⇒ ٩٠ يوماً) —
/// يحسبه الخادم وحده من دفتر حركات الدين؛ التطبيق يرسل الحدود ويعرض ما يردّه.
@immutable
class DebtFilter {
  const DebtFilter({this.minAgeDays, this.minAmount, this.maxAmount, this.paidWithinDays, this.paidMinPct});
  final int? minAgeDays;
  final int? minAmount;
  final int? maxAmount;

  /// «استثنِ من سدّد خلال N يوم» (٥ ديسمبر — المالك: «يكدر يفلتر الي سددو وبقى عليهم دين … النظام يسثنيهم») — null = لا.
  final int? paidWithinDays;

  /// «بشرط سدّد على الأقلّ» نسبةً من دينه (مع المدّة وحدها) — null = أيّ مبلغ.
  final int? paidMinPct;

  static const none = DebtFilter();

  bool get active => minAgeDays != null || minAmount != null || maxAmount != null || paidWithinDays != null;

  DebtFilter copyWith({
    int? Function()? minAgeDays,
    int? Function()? minAmount,
    int? Function()? maxAmount,
    int? Function()? paidWithinDays,
    int? Function()? paidMinPct,
  }) =>
      DebtFilter(
        minAgeDays: minAgeDays != null ? minAgeDays() : this.minAgeDays,
        minAmount: minAmount != null ? minAmount() : this.minAmount,
        maxAmount: maxAmount != null ? maxAmount() : this.maxAmount,
        paidWithinDays: paidWithinDays != null ? paidWithinDays() : this.paidWithinDays,
        paidMinPct: paidMinPct != null ? paidMinPct() : this.paidMinPct,
      );

  /// جسم الطلب: أرقامٌ وحدها، والغائب لا يُرسَل — والنسبة مع المدّة وحدها.
  Map<String, int> toJson() => {
        if (minAgeDays != null) 'minAgeDays': minAgeDays!,
        if (minAmount != null) 'minAmount': minAmount!,
        if (maxAmount != null) 'maxAmount': maxAmount!,
        if (paidWithinDays != null) 'paidWithinDays': paidWithinDays!,
        if (paidWithinDays != null && paidMinPct != null) 'paidMinPct': paidMinPct!,
      };

  /// خطأٌ يُرى قبل الإرسال (الخادم يردّه 422 أيضاً) — null حين سليم.
  String? problem({int maxAgeDays = 3650, int maxPaidDays = 60}) {
    final d = minAgeDays;
    if (d != null && (d < 1 || d > maxAgeDays)) return 'عمر الدين بين 1 و$maxAgeDays يوماً';
    if (maxAmount != null && maxAmount! <= 0) return 'الحدّ الأعلى أكبر من صفر';
    if (minAmount != null && maxAmount != null && minAmount! > maxAmount!) return 'الحدّ الأدنى أكبر من الأعلى';
    final pd = paidWithinDays;
    if (pd != null && (pd < 1 || pd > maxPaidDays)) return tl('«سدّد خلال» بين 1 و{0} يوماً', [maxPaidDays]);
    final pp = paidMinPct;
    if (pd != null && pp != null && (pp < 1 || pp > 100)) return tl('نسبة التسديد بين 1 و100');
    return null;
  }

  /// «سدّد اليوم» · «سدّد خلال آخر 3 أيام» · «سدّد 50% من دينه فأكثر خلال آخر أسبوع» — كالخادم (broadcastDebtFilter.describe).
  static String paidPhrase(int days, int? pct) {
    final span = days == 1 ? tl('اليوم') : tl('خلال آخر {0}', [arDaysCount(days)]);
    return pct != null ? tl('سدّد {0}% من دينه فأكثر {1}', [pct, span]) : tl('سدّد {0}', [span]);
  }

  /// الجملة التي يقرؤها الوكيل: «أقدم دين 30 يوماً فأكثر · من IQD 50,000 إلى 100,000».
  String describe() {
    final parts = <String>[];
    if (minAgeDays != null) parts.add('أقدم دين ${arDaysCount(minAgeDays!)} فأكثر');
    String f(int v) => _thousands(v);
    if (minAmount != null && maxAmount != null) {
      parts.add('من $kCurrencyCode ${f(minAmount!)} إلى ${f(maxAmount!)}');
    } else if (minAmount != null) {
      parts.add('$kCurrencyCode ${f(minAmount!)} فأكثر');
    } else if (maxAmount != null) {
      parts.add('حتى $kCurrencyCode ${f(maxAmount!)}');
    }
    if (paidWithinDays != null) parts.add(tl('بلا من {0}', [paidPhrase(paidWithinDays!, paidMinPct)]));
    return parts.join(' · ');
  }

  @override
  bool operator ==(Object other) =>
      other is DebtFilter &&
      other.minAgeDays == minAgeDays &&
      other.minAmount == minAmount &&
      other.maxAmount == maxAmount &&
      other.paidWithinDays == paidWithinDays &&
      other.paidMinPct == paidMinPct;

  @override
  int get hashCode => Object.hash(minAgeDays, minAmount, maxAmount, paidWithinDays, paidMinPct);
}

/// «يوم» · «يومين» · «5 أيام» · «30 يوماً» — كالويب والخادم.
String arDaysCount(int n) {
  if (n == 1) return 'يوم';
  if (n == 2) return 'يومين';
  final r = n % 100;
  if (r >= 3 && r <= 10) return '$n أيام';
  if (r <= 2) return '$n يوم';
  return '$n يوماً';
}

String _thousands(num v) {
  final s = v.round().toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}

/// ما يدعمه الخادم لهذا الحساب: المبلغ دائماً، والعمر حيث لديونه دفتر (وإلّا سببه بكلماتٍ يفهمها الوكيل).
@immutable
class DebtFilterCapability {
  const DebtFilterCapability({
    required this.age,
    required this.presets,
    this.ageNote,
    this.maxAgeDays = 3650,
    this.telegram = false,
    this.bigAsync = false,
    this.paid = false,
    this.paidPresets = const [1, 2, 3, 7, 14],
    this.paidPctPresets = const [25, 50],
    this.maxPaidDays = 60,
  });
  final bool age;

  /// «استثنِ من سدّد خلال» (٥ ديسمبر — الخادم version 4): من الدفتر نفسه الذي يعطي العمر.
  final bool paid;
  final List<int> paidPresets;
  final List<int> paidPctPresets;
  final int maxPaidDays;
  final String? ageNote;
  final List<int> presets;
  final int maxAgeDays;

  /// «إرسال عام» تلغرام يقبل التحديد (الخادم version ≥ 3).
  final bool telegram;

  /// الحساب الكبير (≥ ٥٠٠٠): المعاينة تُحسب في الخلفيّة — الخادم يردّ «نحسب…» والشاشة تعيد السؤال (bigPreview: 'async').
  final bool bigAsync;

  static DebtFilterCapability? fromJson(Map<String, dynamic> j) {
    if (j['amount'] != true || j['presets'] is! List) return null;
    return DebtFilterCapability(
      age: j['age'] == true,
      ageNote: j['ageNote']?.toString(),
      presets: [for (final p in j['presets'] as List) if (_toInt(p) > 0) _toInt(p)],
      maxAgeDays: _toInt(j['maxAgeDays']) > 0 ? _toInt(j['maxAgeDays']) : 3650,
      telegram: j['telegram'] == true,
      bigAsync: j['bigPreview'] == 'async',
      paid: j['paid'] == true,
      paidPresets: j['paidPresets'] is List && (j['paidPresets'] as List).isNotEmpty
          ? [for (final p in j['paidPresets'] as List) if (_toInt(p) > 0) _toInt(p)]
          : const [1, 2, 3, 7, 14],
      paidPctPresets: j['paidPctPresets'] is List && (j['paidPctPresets'] as List).isNotEmpty
          ? [for (final p in j['paidPctPresets'] as List) if (_toInt(p) > 0) _toInt(p)]
          : const [25, 50],
      maxPaidDays: _toInt(j['maxPaidDays']) > 0 ? _toInt(j['maxPaidDays']) : 60,
    );
  }
}

/// ترتيب قائمة المدينين بالتبليغات (٤ ديسمبر — المالك: «من يختار بس المدينون، نريد امكانية نظهر الديون ونرتبهن من اعلى دين لانصى
/// دين»). الخادم يرتّب معاينة «تحديد المدينين» به قبل القصّ عند ٥٠٠ (sort في dryRun)، والشاشة ترتّب القائمة المحلّيّة بالقاعدة نفسها.
enum BroadcastDebtSort {
  amountDesc('amount_desc'),
  amountAsc('amount_asc'),
  age('age'),

  /// «عمر الدين» معكوساً (٦ ديسمبر — المالك: «النقرة الثانية ما تعكس»): الأحدث ديناً أوّلاً؛ «دين قديم» بعد كلّ عمرٍ معروف والمجهول آخرها.
  /// الخادم (c55f78e9) يرتّب به قبل القصّ؛ خادمٌ أقدم يجهله فيرتّب «الأقدم» ويُعاد هنا ترتيب المعروض.
  ageNew('age_new');

  const BroadcastDebtSort(this.wire);
  final String wire;
}

/// نسخةٌ مرتّبة من صفوف المعاينة — قاعدة الخادم (whatsapp/broadcastDebtFilter.previewRows) حرفاً: بالمبلغ (الأعلى/الأقلّ)، أو بالعمر
/// («دين قديم» ثمّ الأقدم ثمّ الأعلى)، والتعادل باليوزر.
List<BroadcastPreviewRow> sortBroadcastRows(List<BroadcastPreviewRow> rows, BroadcastDebtSort sort) {
  int byUser(BroadcastPreviewRow a, BroadcastPreviewRow b) => a.username.compareTo(b.username);
  int rank(BroadcastPreviewRow r) => r.legacy ? 1000000000 : (r.days ?? -1);
  int rankNew(BroadcastPreviewRow r) => r.legacy ? 1000000000 : (r.days ?? 2000000000);
  final out = List<BroadcastPreviewRow>.of(rows);
  switch (sort) {
    case BroadcastDebtSort.amountAsc:
      out.sort((a, b) {
        final c = a.debt.compareTo(b.debt);
        return c != 0 ? c : byUser(a, b);
      });
    case BroadcastDebtSort.age:
      out.sort((a, b) {
        var c = rank(b).compareTo(rank(a));
        if (c == 0) c = b.debt.compareTo(a.debt);
        return c != 0 ? c : byUser(a, b);
      });
    case BroadcastDebtSort.ageNew:
      out.sort((a, b) {
        var c = rankNew(a).compareTo(rankNew(b));
        if (c == 0) c = b.debt.compareTo(a.debt);
        return c != 0 ? c : byUser(a, b);
      });
    case BroadcastDebtSort.amountDesc:
      out.sort((a, b) {
        final c = b.debt.compareTo(a.debt);
        return c != 0 ? c : byUser(a, b);
      });
  }
  return out;
}

/// مجموع الديون الموجبة.
double debtSumOf(Iterable<num> debts) {
  var s = 0.0;
  for (final d in debts) {
    if (d > 0) s += d;
  }
  return s;
}

/// من استُثني لأنّه سدّد في المدّة («عرض المستثنين» — الخادم ٥ ديسمبر): ما سدّده ونسبته من دينه، والباقي، وأحدث دفعة.
@immutable
class PaidOutRow {
  const PaidOutRow({required this.username, this.name, required this.debt, required this.paid, required this.pct, this.at});
  final String username;
  final String? name;

  /// دينه الباقي
  final num debt;
  final num paid;
  final int pct;
  final DateTime? at;

  static List<PaidOutRow> listOf(Object? raw) {
    if (raw is! List) return const [];
    final out = <PaidOutRow>[];
    for (final r in raw) {
      if (r is! Map) continue;
      final name = r['name']?.toString().trim();
      num n(Object? v) => v is num ? v : num.tryParse('$v') ?? 0;
      out.add(PaidOutRow(
        username: (r['username'] ?? '').toString(),
        name: name == null || name.isEmpty ? null : name,
        debt: n(r['debt']),
        paid: n(r['paid']),
        pct: _toInt(r['pct']),
        at: r['at'] is String ? DateTime.tryParse(r['at'] as String) : null,
      ));
    }
    return out;
  }
}

@immutable
class BroadcastPreviewRow {
  const BroadcastPreviewRow({required this.username, this.name, required this.debt, this.days, this.legacy = false});
  final String username;
  final String? name;
  final num debt;

  /// عمر أقدم دينٍ لم يُسدَّد بالأيّام — null لـ«دين قديم» أو المجهول.
  final int? days;

  /// «دين قديم»: جزءٌ من دينه أقدم من سجلّاتنا (استيراد/ترحيل/إضافةٌ من لوحة الساس) — أقدم من أيّ مدّة.
  final bool legacy;
}

/// ردّ المعاينة: من يطابق (المشمولون قبل الدمج وحارس الحظر) وكم سيصل، وبصمة القائمة التي يحملها الإرسال.
@immutable
class BroadcastPreview {
  const BroadcastPreview({
    required this.count,
    required this.audience,
    required this.excludedHighRisk,
    required this.deduped,
    required this.rows,
    required this.truncated,
    required this.audienceKey,
    this.missing = 0,
    this.partial = false,
    this.unknownAge = 0,
    this.legacy = 0,
    this.ageUnsupported = false,
    this.pending = false,
    this.pendingMessage,
    this.notFound = 0,
    this.notDebtor = 0,
    this.blocked = 0,
    this.totalBound = 0,
    this.excludedByList = 0,
    this.debtSum,
    this.paidOut = 0,
    this.paidUnknown = 0,
    this.paidList = const [],
    this.paidListTruncated = false,
  });

  /// الحساب الكبير: الخادم ما زال يحسب (202) — تُعاد المعاينة بعد ثوانٍ.
  const BroadcastPreview.pendingOf(this.pendingMessage)
      : pending = true,
        count = 0,
        audience = 0,
        excludedHighRisk = 0,
        deduped = 0,
        rows = const [],
        truncated = false,
        audienceKey = '',
        missing = 0,
        partial = false,
        unknownAge = 0,
        legacy = 0,
        ageUnsupported = false,
        notFound = 0,
        notDebtor = 0,
        blocked = 0,
        totalBound = 0,
        excludedByList = 0,
        debtSum = null,
        paidOut = 0,
        paidUnknown = 0,
        paidList = const [],
        paidListTruncated = false;

  final bool pending;
  final String? pendingMessage;

  /// تلغرام: مربوطون لم نجدهم في قائمة الشركة (لم يُشملوا) · مربوطون بلا دين · حظروا البوت · كلّ المربوطين.
  final int notFound;
  final int notDebtor;
  final int blocked;
  final int totalBound;

  /// «المستثنون من الرسائل»: من استثناهم الوكيل من هذا التبليغ — خارج [count] أصلاً (يغيب عن الردّ = صفر).
  final int excludedByList;
  final int count;
  final int audience;
  final int excludedHighRisk;
  final int deduped;
  final List<BroadcastPreviewRow> rows;
  final bool truncated;
  final String audienceKey;
  final int missing;
  final bool partial;
  final int unknownAge;
  final int legacy;
  final bool ageUnsupported;

  /// مجموع ديون المشمولين كلّهم لا المعروضين وحدهم (debt_sum — الخادم ٥ ديسمبر)؛ null من خادمٍ أقدم.
  final double? debtSum;

  /// «استثنِ من سدّد خلال» (٥ ديسمبر): كم خرج، ومن لا مفتاح له بالدفتر (يُذكَّر كما كان)، وقائمة المستثنين (الأحدث دفعاً أوّلاً).
  final int paidOut;
  final int paidUnknown;
  final List<PaidOutRow> paidList;
  final bool paidListTruncated;

  static BroadcastPreview fromJson(Map<String, dynamic> j) {
    final df = j['debtFilter'] is Map ? Map<String, dynamic>.from(j['debtFilter'] as Map) : const <String, dynamic>{};
    final rows = <BroadcastPreviewRow>[];
    if (j['rows'] is List) {
      for (final r in j['rows'] as List) {
        if (r is! Map) continue;
        final name = r['name']?.toString().trim();
        rows.add(BroadcastPreviewRow(
          username: (r['username'] ?? '').toString(),
          name: name == null || name.isEmpty ? null : name,
          debt: r['debt'] is num ? r['debt'] as num : num.tryParse('${r['debt']}') ?? 0,
          days: r['days'] is num ? (r['days'] as num).toInt() : null,
          legacy: r['legacy'] == true,
        ));
      }
    }
    return BroadcastPreview(
      count: _toInt(j['count']),
      audience: _toInt(j['audience']),
      excludedHighRisk: _toInt(j['excludedHighRisk']),
      excludedByList: _toInt(j['excludedByList']),
      deduped: _toInt(j['deduped']),
      rows: rows,
      truncated: j['truncated'] == true,
      audienceKey: (j['audienceKey'] ?? '').toString(),
      missing: _toInt(j['missing']),
      partial: j['partial'] == true,
      unknownAge: _toInt(df['unknownAge']),
      legacy: _toInt(df['legacy']),
      ageUnsupported: df['ageUnsupported'] == true,
      notFound: _toInt(df['notFound']),
      notDebtor: _toInt(df['notDebtor']),
      blocked: _toInt(j['blocked']),
      totalBound: _toInt(j['totalBound']),
      debtSum: j['debt_sum'] is num ? (j['debt_sum'] as num).toDouble() : null,
      paidOut: _toInt(df['paidOut']),
      paidUnknown: _toInt(df['paidUnknown']),
      paidList: PaidOutRow.listOf(df['paidList']),
      paidListTruncated: df['paidListTruncated'] == true,
    );
  }

  /// معاينة «إرسال عام» تلغرام: eligible = من يطابق ويصله (لا دمج أرقام ولا حارس حظر في تلغرام).
  static BroadcastPreview fromTelegramJson(Map<String, dynamic> j) {
    final eligible = _toInt(j['eligible']);
    return BroadcastPreview.fromJson({...j, 'count': eligible, 'audience': eligible, 'excludedHighRisk': 0, 'deduped': 0});
  }
}

/// المتغيّرات المتاحة في محرّر الرسالة — تُستبدَل server-side.
class BroadcastVariables {
  BroadcastVariables._();
  static const List<({String token, String label})> all = [
    (token: '{subscriber_name}', label: 'اسم المشترك'),
    (token: '{firstname}', label: 'الاسم الأول'),
    (token: '{username}', label: 'اسم المستخدم'),
    // رمز وكيل المُرسِل — الخادم يملؤه مرّةً للبثّ كلّه (وسيط البوّابة §10).
    (token: '{agent_code}', label: 'رمز الوكيل'),
    // «بواسطة» (١٨ ديسمبر): اسم مُرسِل التبليغ (الموظف أو المدير) كما في «أصدره» بالوصل — الخادم يملؤه للبثّ كلّه
    (token: '{sent_by}', label: 'بواسطة'),
    // كلمة سرّ المشترك: تُقرأ من الشركة عند إرسال رسالته هو وتصل رقمه وحده؛ تعذّرت ⇒ يُحذف سطرها (الخادم)
    (token: '{password}', label: 'كلمة المرور'),
    // «رابط دخول التطبيق» (١٤ ديسمبر): رابطٌ خاصّ بكلّ مشترك يدخل به حسابه بتطبيق MyServices بنقرة — يُولَّد لحظة إرسال رسالته (الخادم)
    (token: '{app_login}', label: 'رابط دخول التطبيق'),
    (token: '{package_name}', label: 'الباقة'),
    // اسم الساس كما هو — {package_name} يأخذ اسمها في «بوابة المشترك» إن كُتب
    (token: '{sas_package_name}', label: 'الباقة (الساس)'),
    (token: '{expiry_date}', label: 'تاريخ الانتهاء'),
    (token: '{days_remaining}', label: 'الأيام المتبقّية'),
    (token: '{debt_amount}', label: 'مبلغ الدين'),
    (token: '{phone}', label: 'الهاتف'),
  ];
}

void _log(String tag, Object e) {
  if (kDebugMode) debugPrint('[BroadcastApi] $tag: $e');
}

/// حالة حملةٍ بالتطبيق: وصل للجهاز · انفتح · بلا تطبيق · كاتم · إشعاراتهم متوقّفة · فشل · ينتظر (المالك: «حالة الإرسال لكلّ قناة»).
class AppCampaignStats {
  const AppCampaignStats({
    required this.total,
    required this.sent,
    required this.opened,
    required this.noDevice,
    required this.muted,
    required this.failed,
    required this.pending,
    required this.noApp,
    this.notifOff = 0,
  });
  final int total;
  final int sent;
  final int opened;
  final int noDevice;
  final int muted;
  final int failed;
  final int pending;
  final int noApp;

  /// من [muted]: دُفع له لكنّ إشعارات هاتفه متوقّفة (٢ ديسمبر — notif_off من الخادم، ضمن muted). خادمٌ أقدم ⇒ 0.
  final int notifOff;

  /// كاتمو التبليغات من داخل التطبيق وحدهم ([muted] بلا من إشعارات هاتفه متوقّفة).
  int get quiet => muted - notifOff;

  static int _i(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

  factory AppCampaignStats.fromJson(Map<String, dynamic> j) => AppCampaignStats(
        total: _i(j['total']),
        sent: _i(j['sent']),
        opened: _i(j['opened']),
        noDevice: _i(j['no_device']),
        muted: _i(j['muted']),
        failed: _i(j['failed']),
        pending: _i(j['pending']),
        noApp: _i(j['no_app']),
        // لا يزيد على muted ولا ينزل عن صفر — عدٌّ غريب من الخادم لا يقلب «كاتم» سالباً
        notifOff: _i(j['notif_off']).clamp(0, _i(j['muted']) < 0 ? 0 : _i(j['muted'])),
      );
}

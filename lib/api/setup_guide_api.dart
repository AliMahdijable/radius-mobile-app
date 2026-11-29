import 'package:flutter/foundation.dart';

import 'api_client.dart';

/// «جهّز حسابك» (٢٩ نوفمبر — server/setupGuide.js، `/api/v2/setup-guide`): سبع خطوات إعدادٍ لمدير الصفحة، كلّ واحدةٍ «تمّت» من حال
/// حسابه بالخادم، وتُتخطّى وترجع، والكارت يُخفى ويرجع — والحال محفوظٌ بالخادم فيتبع الهاتف والموقع.
enum SetupStepId { channel, autoMessages, prices, agentCode, devices, employees, expenses }

enum SetupStepState { todo, done, skipped }

@immutable
class SetupStep {
  const SetupStep(this.id, this.state, {this.detail});
  final SetupStepId id;
  final SetupStepState state;

  /// سطر ما تمّ: «تلغرام مربوط» · «12 جهاز».
  final String? detail;

  static SetupStep? fromJson(Object? v) {
    if (v is! Map) return null;
    final id = SetupStepId.values.where((x) => x.name == '${v['id']}').firstOrNull;
    if (id == null) return null;
    final done = v['done'] == true;
    final skipped = !done && v['skipped'] == true;
    final d = v['detail']?.toString().trim();
    return SetupStep(id, done ? SetupStepState.done : (skipped ? SetupStepState.skipped : SetupStepState.todo),
        detail: done && d != null && d.isNotEmpty ? d : null);
  }
}

@immutable
class SetupGuideData {
  const SetupGuideData(this.steps);
  final List<SetupStep> steps;

  int get total => steps.length;
  int get done => steps.where((s) => s.state == SetupStepState.done).length;
  int get skipped => steps.where((s) => s.state == SetupStepState.skipped).length;
  int get left => total - done - skipped;
  SetupStep? get next {
    for (final s in steps) {
      if (s.state == SetupStepState.todo) return s;
    }
    return null;
  }

  /// الخطوات التي ينطبق قسمها على هذه الشركة وحدها ([applies]).
  SetupGuideData only(bool Function(SetupStepId id) applies) => SetupGuideData([for (final s in steps) if (applies(s.id)) s]);
}

/// ردّ الخادم: مفتوحٌ للصفحة؟ مخفيّ؟ والخطوات (كلّها — ما ينطبق منها يقرّره العميل).
@immutable
class SetupGuideReply {
  const SetupGuideReply({required this.enabled, required this.hidden, required this.steps});
  final bool enabled;
  final bool hidden;
  final List<SetupStep> steps;

  static SetupGuideReply? fromJson(Object? v) {
    if (v is! Map) return null;
    final list = v['steps'] is List ? v['steps'] as List : const [];
    return SetupGuideReply(
      enabled: v['enabled'] == true,
      hidden: v['hidden'] == true,
      steps: [for (final x in list) SetupStep.fromJson(x)].whereType<SetupStep>().toList(),
    );
  }
}

class SetupGuideApi {
  SetupGuideApi._();

  static const path = '/api/v2/setup-guide';

  /// الحال الآن. [fresh]: رجع من شاشة خطوة ⇒ قراءةٌ من الحساب لا من ذاكرة الخادم. null = تعذّر (لا كارت، لا خطأ).
  static Future<SetupGuideReply?> fetch({bool fresh = false}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(path, queryParameters: fresh ? const {'fresh': '1'} : null);
      final body = r.data ?? const {};
      if (body['success'] != true) return null;
      return SetupGuideReply.fromJson(body['data']);
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 setup-guide: $e');
      return null;
    }
  }

  /// تخطّي خطوة / رجوعها / إخفاء الكارت أو إظهاره ⇒ الحال الجديدة، أو null (تعذّر).
  static Future<SetupGuideReply?> update(Map<String, Object> body) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>(path, data: body);
      final b = r.data ?? const {};
      if (b['success'] != true) return null;
      return SetupGuideReply.fromJson(b['data']);
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 setup-guide PUT: $e');
      return null;
    }
  }
}

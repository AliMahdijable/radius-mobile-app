import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../api/dashboard_design_api.dart';
import '../../api/view_scope_api.dart';
import 'main_traffic_store.dart';

/// ظهور «حركة المرور» بالرئيسيّة — إخفاؤها وإرجاعها من مكانٍ واحد (٢٦ ديسمبر — المالك: «من اخفي حركه مرور الترفك منين اظهرهن» ثمّ
/// «هاي غلطه لازم تصلحها هسه … ولاتنسى تضمنها بتصميم الصفحه الرئيسي»). كان «إخفاء من الرئيسيّة» مفتاحاً على الجهاز بلا ما يرجّعه.
///
/// • المدير: قسمٌ كبقيّة أقسام «تصميم الرئيسيّة» — ظهوره على الخادم معها («نطاق العرض») فيتبع صفحته إلى أجهزته وموظّفيه.
/// • الموظّف، وخادمٌ لا يعرف القسم بعد، وتعذّر الاتّصال: مفتاح هذا الجهاز ([MainTrafficStore.hidden]) كما كان.
/// • ما أُخفي بمفتاح الجهاز (٢٢١ و٢٢٢) يبقى مخفيّاً، ويظهر مطفأً بـ«تصميم الرئيسيّة» و«الإعدادات» فيُرجَع منهما.
abstract final class MainTrafficVisibility {
  /// ما يتغيّر به الظهور (وتوفّرها للصفحة).
  static final Listenable changes = Listenable.merge([DashDesignStore.state, MainTrafficStore.hidden, MainTrafficStore.status]);

  static DashDesignState? get _st => DashDesignStore.state.value;

  /// القسم ظاهرٌ بتصميم الصفحة (بلا تصميمٍ من الخادم ⇒ نعم).
  static bool get onInDesign => _st?.design.sectionOn(DashDesign.traffic) ?? true;

  static bool get shown => onInDesign && !MainTrafficStore.hidden.value;

  /// أخفاها المدير بتصميمه والموظّف لا يصمّم لنفسه ⇒ لا يرجّعها هو.
  static bool get lockedByManager {
    final st = _st;
    return st != null && !onInDesign && st.isEmployee && !st.canEdit;
  }

  /// لهذه الصفحة ما يُعرض أو يُخفى (الميزة مفتوحة، وله سيرفرٌ مضاف أو يقدر يضيفه). الحال لم تصل بعد ⇒ حين تكون مخفيّة.
  static bool get available {
    final s = MainTrafficStore.status.value;
    return s == null ? !shown : s.available && (s.config != null || s.canEdit);
  }

  /// قسمٌ مخفيّ لا تُبنى بطاقته فلا يُقرأ حالها ولا مفتاحها — تقرؤهما الشاشات التي ترجّعه.
  static Future<void> prime() => Future.wait([
        if (MainTrafficStore.status.value == null) MainTrafficStore.load(),
        MainTrafficStore.loadHidden(),
      ]);

  /// «إخفاء من الرئيسيّة» و«ليس الآن»: تختفي الآن على هذا الجهاز، والمدير تُكتب بتصميم صفحته فيرفع مفتاح الجهاز.
  static Future<void> hide() => _serial(() async {
        await MainTrafficStore.setHidden(true);
        final st = _st;
        if (st == null || st.isEmployee || !st.trafficOnServer) return;
        final page = MainTrafficStore.pageKey();
        final r = await ViewScopeApi.setSection(DashDesign.traffic, true);
        if (!r.ok || MainTrafficStore.pageKey() != page) return;
        _inDesign(false);
        await MainTrafficStore.setHidden(false);
      });

  /// إرجاعها. false = لم يُحفظ (تعذّر الخادم، أو أخفاها المدير عن موظّفيه).
  static Future<bool> show() => _serial(() async {
        final st = _st;
        final page = MainTrafficStore.pageKey();
        if (st != null && !onInDesign) {
          if (lockedByManager) return false;
          if (st.isEmployee) {
            final r = await DashboardDesignApi.save(st.design.withSection(DashDesign.traffic, true));
            if (!r.ok || r.state == null || MainTrafficStore.pageKey() != page) return false;
            DashDesignStore.set(r.state!);
          } else {
            final r = await ViewScopeApi.setSection(DashDesign.traffic, false);
            if (!r.ok || MainTrafficStore.pageKey() != page) return false;
            _inDesign(true);
          }
        }
        await MainTrafficStore.setHidden(false);
        return true;
      });

  /// التصميم كما يراه هذا الجهاز — لمحرّر «تصميم الرئيسيّة»: المخفيّة بمفتاح الجهاز تظهر فيه مطفأة.
  static DashDesign seen(DashDesign d) => MainTrafficStore.hidden.value ? d.withSection(DashDesign.traffic, false) : d;

  /// حُفظ «تصميم الرئيسيّة» وفيه القسم [on]: الخادم يحمل ظهوره ⇒ يُرفع مفتاح الجهاز؛ وخادمٌ لا يعرفه ⇒ المفتاح بما اختاره.
  static Future<void> saved(DashDesignState st, {required bool on}) => MainTrafficStore.setHidden(!st.trafficOnServer && !on);

  static void _inDesign(bool on) {
    final st = _st;
    if (st != null) DashDesignStore.set(st.withDesign(st.design.withSection(DashDesign.traffic, on)));
  }

  // واحدةً بعد واحدة: «تراجع» قبل أن يصل حفظ الإخفاء لا يسبقه إلى الخادم. بلا سابقةٍ جارية تبدأ في اللحظة نفسها.
  static Future<void>? _running;

  static Future<T> _serial<T>(Future<T> Function() op) async {
    while (_running != null) {
      await _running;
    }
    final done = Completer<void>();
    _running = done.future;
    try {
      return await op();
    } finally {
      _running = null;
      done.complete();
    }
  }

  @visibleForTesting
  static void debugReset() => _running = null;
}

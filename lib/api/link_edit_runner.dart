import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/radio_edit.dart';
import 'device_changes_api.dart';
import 'radio_edit_session.dart';

/// أين وصلت العمليّة (تعرضه الشاشة خطوةً خطوة).
enum LinkStage {
  /// الطرف البعيد يُسلَّح تراجعه ثمّ يُغيَّر.
  farApply,

  /// الطرف القريب كذلك.
  nearApply,

  /// انتظار عودة الوصلة بالإعداد الجديد.
  waitLink,
  confirmFar,
  confirmNear,

  /// «ثبّت» البعيد لم يُعرف مآله — يُقرأ ليُعرف.
  settle,

  /// رجوع الطرفين لما كانا عليه.
  undo,
}

/// كيف انتهت.
enum LinkEnding {
  /// ثُبّت الطرفان والوصلة قائمةٌ بالإعداد الجديد.
  confirmed,

  /// رفض الطرف البعيد — لم يُغيَّر شيء.
  nothingChanged,

  /// رفض الطرف القريب — وعاد البعيد لإعداده.
  nearRefused,

  /// لم تعد الوصلة بالإعداد الجديد في مهلتها — عاد الطرفان.
  linkNotBack,

  /// لم يُثبَّت الطرف البعيد (سبقته مهلته) — عاد الطرفان.
  farNotConfirmed,

  /// البعيد ثُبّت على الجديد والقريب عاد لإعداده السابق — الوصلة مقطوعةٌ حتى يُطبَّق الجديد على القريب.
  mismatch,

  /// لم يُعرف مآل الطرف البعيد.
  unknown,
}

/// المآل: كيف انتهت، ومآل كلّ طرفٍ بأسماء السجلّ ([DeviceChangesApi.confirmed] · reverted · auto_reverted · failed · lost).
@immutable
class LinkOutcome {
  const LinkOutcome(this.ending, {required this.far, required this.near, this.note = ''});
  final LinkEnding ending;
  final String far, near;

  /// نصّ الجهاز حين رفض.
  final String note;

  bool get ok => ending == LinkEnding.confirmed;
}

/// «الوصلة بطرفيها»: يغيّر البعيد أوّلاً ثمّ القريب، ينتظر عودة الوصلة بالإعداد الجديد، ثمّ يثبّت البعيد فالقريب — فوق جلستَي
/// «إعدادات الراديو» المجرَّبتين كما هما ([RadioEditSession]): كلّ طرفٍ يسلّح تراجعه على نفسه قبل أن يتغيّر.
///
/// القواعد:
/// - **كلّ شكّ ⇒ يرجع الطرفان**: لم تعد الوصلة، أو لم يُقرأ أحدهما، أو لم يعد أحدهما مسلَّحاً ⇒ يُرجَع القريب الآن (نصله) والبعيد
///   يُرجَع إن وُصل وإلّا يعود وحده عند موعده.
/// - «عادت الوصلة» لا تُقال إلّا حين: جهاز البثّ يرى من المحطّات ما كان يراه، والطرفان مقروءان، مسلَّحان، وعلى الإعداد الجديد —
///   في قراءتين متتاليتين (سطرٌ قديم في جدول المتّصلين لا يكفي).
/// - التثبيت: البعيد ثمّ القريب فوراً. مهلة القريب أطول من مهلة البعيد وهامشها، فيبقى القريب مسلَّحاً على الجديد حتى يُعرف مآل
///   البعيد — و«ثبّت» بعيدٍ ضاع ردّه يُحسم بقراءته لا بالتخمين.
///
/// ⛔ لم تُجرَّب على وصلةٍ حقيقيّة بعد ⇒ القدرتان `link:routeros` و`link:airos6` مغلقتان بالخادم حتى تنجح تجربتها.
class LinkEditRunner {
  LinkEditRunner({
    required this.far,
    required this.near,
    required this.farNow,
    required this.nearNow,
    required this.farPlan,
    required this.nearPlan,
    this.onStage,
  });

  /// الطرف الذي نصله **عبر الوصلة** (يُغيَّر أوّلاً)، والذي نصله بغيرها.
  final RadioEditSession far, near;
  final RadioEditState farNow, nearNow;
  final RadioPlan farPlan, nearPlan;
  final void Function(LinkStage stage)? onStage;

  /// مهلة تراجع البعيد حين نختارها نحن (ميكروتك)؛ يوبيكويتي يحسب مهلته بقاعدته.
  static const farWindow = Duration(minutes: 4);

  /// أقصى ما يقبله ميكروتك مهلةً.
  static const rosMaxWindow = Duration(minutes: 10);

  /// ما يُترك من مهلة البعيد قبل أن يُبدأ التثبيت.
  static const confirmMargin = Duration(seconds: 25);
  static const settleMargin = Duration(seconds: 45);

  @visibleForTesting
  static Duration pollEvery = const Duration(seconds: 3);

  /// هامشٌ بعد موعد رجوع الطرف قبل أن يُعدّ مآله مجهولاً — جهازٌ يرجع بإعادة تشغيل نفسه (يوبيكويتي) يغيب أطول.
  @visibleForTesting
  static Duration graceAfterDeadline = const Duration(seconds: 75);
  @visibleForTesting
  static Duration graceAfterRestart = const Duration(seconds: 150);

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;
  @visibleForTesting
  static Future<void> Function(Duration d) pause = _sleep;

  @visibleForTesting
  static void resetForTest() {
    pollEvery = const Duration(seconds: 3);
    graceAfterDeadline = const Duration(seconds: 75);
    graceAfterRestart = const Duration(seconds: 150);
    clock = DateTime.now;
    pause = _sleep;
  }

  static Future<void> _sleep(Duration d) => Future<void>.delayed(d);

  static Duration graceOf(RadioEditKind k) => k == RadioEditKind.airOs ? graceAfterRestart : graceAfterDeadline;

  /// مهلة تراجع البعيد.
  Duration get farUndoAfter => far.kind == RadioEditKind.routerOs ? farWindow : far.undoAfter(farNow, farPlan);

  /// مهلة تراجع القريب: أطول من مهلة البعيد وهامشه — يبقى مسلَّحاً على الجديد حتى يُعرف مآل البعيد.
  Duration get nearUndoAfter {
    if (near.kind != RadioEditKind.routerOs) return near.undoAfter(nearNow, nearPlan);
    final w = farUndoAfter + graceOf(far.kind) + settleMargin;
    return w > rosMaxWindow ? rosMaxWindow : w;
  }

  /// جلساتٌ انقطع اتّصالها — يُعاد فتحها قبل قراءتها التالية.
  final _dead = <RadioEditSession>{};

  void _stage(LinkStage s) => onStage?.call(s);

  bool get _apIsFar => farNow.isAp;
  RadioEditSession get _ap => _apIsFar ? far : near;

  /// كم محطّةً كان جهاز البثّ يرى قبل التغيير.
  int get _before => (_apIsFar ? farNow : nearNow).clients ?? 1;

  bool _sees(RadioEditState? ap) => ap != null && (ap.clients ?? 0) >= _before;

  /// هل الطرف على إعداد خطّته الآن؟ (كلّ ما كُتب يُقرأ كما كُتب)
  static bool onPlan(RadioEditState st, RadioPlan plan) => plan.set.entries.every((e) => (st.raw[e.key] ?? '').trim().toLowerCase() == e.value.trim().toLowerCase());

  Future<RadioEditState?> _read(RadioEditSession s, {bool full = false}) async {
    try {
      if (_dead.contains(s)) {
        if (!await s.reconnect()) return null;
        _dead.remove(s);
      }
      return await s.read(full: full);
    } catch (_) {
      _dead.add(s);
      return null;
    }
  }

  Future<LinkOutcome> run() async {
    const failed = DeviceChangesApi.failed;

    // ── ١) البعيد أوّلاً
    _stage(LinkStage.farApply);
    final t0 = clock();
    RadioPending pf;
    try {
      pf = await far.apply(farPlan, farNow, undoAfter: farUndoAfter);
    } on RadioLinkLost catch (e) {
      // المتوقَّع حين طريقنا إلى البعيد هو الوصلة نفسها: تغيّر فانقطع — وتراجعه مسلَّحٌ عليه
      pf = e.pending;
      _dead.add(far);
    } on RadioEditException catch (e) {
      return LinkOutcome(LinkEnding.nothingChanged, far: failed, near: failed, note: e.message);
    }
    final farDeadline = pf.deadline ?? t0.add(farUndoAfter);

    // ── ٢) القريب
    _stage(LinkStage.nearApply);
    final t1 = clock();
    RadioPending pn;
    try {
      pn = await near.apply(nearPlan, nearNow, undoAfter: nearUndoAfter);
    } on RadioLinkLost catch (e) {
      pn = e.pending;
      _dead.add(near);
    } on RadioEditException catch (e) {
      // القريب لم يتغيّر؛ البعيد على الجديد ومسلَّح: يُرجَع إن وُصل وإلّا يعود وحده
      _stage(LinkStage.undo);
      final farOut = await _farBack(pf, farDeadline.add(graceOf(far.kind)));
      return LinkOutcome(farOut == DeviceChangesApi.confirmed ? LinkEnding.mismatch : LinkEnding.nearRefused, far: farOut, near: failed, note: e.message);
    }
    final nearDeadline = pn.deadline ?? t1.add(nearUndoAfter);

    // ── ٣) انتظار الوصلة بالإعداد الجديد
    _stage(LinkStage.waitLink);
    final first = farDeadline.isBefore(nearDeadline) ? farDeadline : nearDeadline;
    final until = first.subtract(confirmMargin);
    var seen = 0;
    while (seen < 2 && clock().isBefore(until)) {
      await pause(pollEvery);
      final farSt = await _read(far), nearSt = await _read(near);
      // طرفٌ لم يعد مسلَّحاً (عاد وحده، أو حسمه غيرنا) ⇒ لا تثبيت
      if ((farSt != null && farSt.pending == null) || (nearSt != null && nearSt.pending == null)) break;
      final up = farSt != null && nearSt != null && onPlan(farSt, farPlan) && onPlan(nearSt, nearPlan) && _sees(_apIsFar ? farSt : nearSt);
      seen = up ? seen + 1 : 0;
    }
    if (seen < 2) return _rollBack(pf, pn, farDeadline, LinkEnding.linkNotBack);

    // ── ٤) التثبيت: البعيد ثمّ القريب فوراً
    _stage(LinkStage.confirmFar);
    bool? farNew; // true = مثبَّتٌ على الجديد · false = عاد للقديم · null = لم يُعرف
    try {
      await far.confirm(pf);
      farNew = true;
    } on RadioEditException catch (e) {
      if (e.code == 'expired') farNew = false;
    } catch (_) {
      _dead.add(far);
    }
    if (farNew == null) {
      _stage(LinkStage.settle);
      farNew = await _settleFar(pf, farDeadline);
    }
    if (farNew == false) return _rollBack(pf, pn, farDeadline, LinkEnding.farNotConfirmed, farIsBack: true);
    if (farNew == null) {
      // لم يُقرأ البعيد حتى بعد موعده وهامشه — وهو الآن على حالٍ ثابتة (مثبَّتٌ على الجديد أو عائدٌ للقديم). القريب يُرجَع ليكون حاله
      // معلوماً؛ فإن عادت الوصلة بالإعداد السابق وقُرئ البعيد عليه فقد عاد وحده، وإلّا لم يُعرف.
      _stage(LinkStage.undo);
      final nearOut = await _nearBack(pn);
      final farOut = await _farBack(pf, clock().add(graceOf(far.kind)));
      if (farOut == DeviceChangesApi.confirmed) {
        // قُرئ البعيد أخيراً: مثبَّتٌ على الجديد (ردّ «ثبّت» ضاع) والقريب أُرجع ⇒ تُطبَّق خطّة القريب من جديد لتعود الوصلة
        _stage(LinkStage.confirmNear);
        if (await _confirmNear(pn)) return const LinkOutcome(LinkEnding.confirmed, far: DeviceChangesApi.confirmed, near: DeviceChangesApi.confirmed);
        return LinkOutcome(LinkEnding.mismatch, far: farOut, near: nearOut);
      }
      return LinkOutcome(farOut == DeviceChangesApi.lost ? LinkEnding.unknown : LinkEnding.farNotConfirmed, far: farOut, near: nearOut);
    }

    _stage(LinkStage.confirmNear);
    if (await _confirmNear(pn)) return const LinkOutcome(LinkEnding.confirmed, far: DeviceChangesApi.confirmed, near: DeviceChangesApi.confirmed);
    return const LinkOutcome(LinkEnding.mismatch, far: DeviceChangesApi.confirmed, near: DeviceChangesApi.autoReverted);
  }

  /// «ثبّت» البعيد لم يُعرف مآله (ضاع ردّه أو تعذّر): يُقرأ حتى يُعرف — غير مسلَّحٍ وعلى الجديد = ثُبّت؛ غير مسلَّحٍ وعلى القديم = عاد؛
  /// ما زال مسلَّحاً ⇒ يُعاد «ثبّت». لم يُقرأ حتى بعد موعده وهامشه ⇒ null.
  Future<bool?> _settleFar(RadioPending pf, DateTime farDeadline) async {
    final limit = farDeadline.add(graceOf(far.kind));
    while (true) {
      final st = await _read(far);
      if (st != null) {
        if (st.pending == null) return onPlan(st, farPlan);
        try {
          await far.confirm(pf);
          return true;
        } on RadioEditException catch (e) {
          if (e.code == 'expired') return false;
        } catch (_) {
          _dead.add(far);
        }
      }
      if (!clock().isBefore(limit)) return null;
      await pause(pollEvery);
    }
  }

  /// «ثبّت» القريب بعد أن ثُبّت البعيد. تعذّر ولم يُعرف ⇒ يُقرأ؛ عاد لإعداده (سبقته مهلته) ⇒ يُعاد تطبيق خطّته مرّةً وتُنتظر الوصلة.
  Future<bool> _confirmNear(RadioPending pn) async {
    try {
      await near.confirm(pn);
      return true;
    } on RadioEditException catch (e) {
      if (e.code != 'expired') {
        // رُفض والتراجع ما زال مسلَّحاً ⇒ يُعاد «ثبّت» مرّة؛ وما ضاع ردّه يُقرأ أدناه
        final st = await _read(near);
        if (st != null && st.pending != null) {
          try {
            await near.confirm(pn);
            return true;
          } catch (_) {}
        }
      }
    } catch (_) {
      _dead.add(near);
    }
    // القريب على القديم والبعيد مثبَّتٌ على الجديد: الوصلة مقطوعة — تُطبَّق خطّة القريب من جديد (بتراجعها) وتُنتظر
    final st = await _read(near, full: true);
    if (st == null) return false;
    if (st.pending == null && onPlan(st, nearPlan)) return true;
    if (st.pending != null) return false;
    RadioPending p2;
    try {
      p2 = await near.apply(nearPlan, st, undoAfter: nearUndoAfter);
    } on RadioLinkLost catch (e) {
      p2 = e.pending;
      _dead.add(near);
    } catch (_) {
      return false;
    }
    final until = (p2.deadline ?? clock().add(nearUndoAfter)).subtract(confirmMargin);
    var seen = 0;
    while (seen < 2 && clock().isBefore(until)) {
      await pause(pollEvery);
      final ap = await _read(_ap), n = _apIsFar ? await _read(near) : ap;
      seen = _sees(ap) && n != null && n.pending != null && onPlan(n, nearPlan) ? seen + 1 : 0;
    }
    if (seen < 2) return false;
    try {
      await near.confirm(p2);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// القريب يُرجَع الآن (نصله بغير الوصلة)؛ تعذّر ⇒ يعود وحده عند موعده.
  Future<String> _nearBack(RadioPending pn) async {
    try {
      if (_dead.contains(near) && await near.reconnect()) _dead.remove(near);
      await near.revert(pn);
      return DeviceChangesApi.reverted;
    } catch (_) {
      return DeviceChangesApi.autoReverted;
    }
  }

  /// الوصلة لم تعد (أو البعيد لم يُثبَّت): القريب يُرجَع الآن، والبعيد يُرجَع إن وُصل وإلّا يعود وحده عند موعده.
  Future<LinkOutcome> _rollBack(RadioPending pf, RadioPending pn, DateTime farDeadline, LinkEnding ending, {bool farIsBack = false}) async {
    _stage(LinkStage.undo);
    final nearOut = await _nearBack(pn);
    final farOut = farIsBack ? DeviceChangesApi.autoReverted : await _farBack(pf, farDeadline.add(graceOf(far.kind)));
    final end = farOut == DeviceChangesApi.lost ? LinkEnding.unknown : (farOut == DeviceChangesApi.confirmed ? LinkEnding.mismatch : ending);
    return LinkOutcome(end, far: farOut, near: nearOut);
  }

  /// البعيد على الجديد (مسلَّحاً، أو لم يُعرف): يُرجَع إن وُصل، وإلّا يُنتظر حتى [limit] أن يُقرأ. يعود بمآله:
  /// reverted · auto_reverted (عاد لإعداده) · confirmed (قُرئ غير مسلَّحٍ **وعلى الجديد**: ثبّته ردٌّ ضاع أو غيرنا) · lost (لم يُقرأ).
  Future<String> _farBack(RadioPending pf, DateTime limit) async {
    var reverted = false;
    while (true) {
      final st = await _read(far);
      if (st != null) {
        if (st.pending == null) {
          if (onPlan(st, farPlan)) return DeviceChangesApi.confirmed;
          return reverted ? DeviceChangesApi.reverted : DeviceChangesApi.autoReverted;
        }
        if (!reverted) {
          try {
            await far.revert(pf);
            reverted = true;
            continue;
          } catch (_) {
            _dead.add(far);
          }
        }
      }
      if (!clock().isBefore(limit)) return DeviceChangesApi.lost;
      await pause(pollEvery);
    }
  }
}

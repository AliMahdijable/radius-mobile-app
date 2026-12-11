import 'package:flutter/foundation.dart';

import 'fiber_band.dart';
import 'fiber_onu.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arMinutes;

/// ما يلزم التشخيصَ من حساب المشترك بالساس (يبنيه المستدعي من `Subscriber` — المنطق هنا بلا واجهة ولا شبكة).
@immutable
class FiberSubscriberFacts {
  const FiberSubscriberFacts({
    required this.expired,
    required this.disabled,
    required this.sessionOnline,
    this.expiresAt,
    this.remainingDays,
    this.debt = 0,
  });

  final bool expired, disabled, sessionOnline;
  final DateTime? expiresAt;
  final int? remainingDays;

  /// الدين بالدينار (موجب = عليه).
  final double debt;
}

enum FiberVerdictKind {
  /// الجهاز مفصول لانطفاء الكهرباء عنده.
  power,

  /// الجهاز مفصول لفقدان الضوء — وحده (سلك البيت/الوصلة).
  fiberHome,

  /// الجهاز مفصول ضمن عطلٍ جماعيّ على صندوقه/منفذه.
  outage,

  /// الجهاز مفصول ولا يقول الأولت لماذا.
  onuDown,

  /// الاشتراك منتهٍ أو معطَّل — الساس يرفضه.
  subscription,

  /// الضوء ضعيف (قد يفصل ويرجع).
  weakLight,

  /// الضوء والجهاز والاشتراك سليمة ولا جلسة — الراوتر/كلمة سرّ الاتصال.
  router,

  /// كلّ شيءٍ سليم والاتصال قائم.
  allGood,

  /// لا جهاز ألياف مربوط بالمشترك — الحكم من الساس وحده.
  noOnu,

  /// الجهاز والضوء سليمان، وحساب المشترك غير معروف (غير مربوط أو لم يُقرأ) — لا حكم على الاشتراك والجلسة.
  onuOnly,
}

enum FiberStepState { ok, bad, warn, skip }

@immutable
class FiberDiagStep {
  const FiberDiagStep(this.title, this.state, this.detail);
  final String title;
  final FiberStepState state;
  final String detail;
}

@immutable
class FiberDiagnosis {
  const FiberDiagnosis({required this.kind, required this.title, required this.body, required this.steps});
  final FiberVerdictKind kind;
  final String title, body;
  final List<FiberDiagStep> steps;
}

class FiberDiagnose {
  FiberDiagnose._();

  static String _clock(DateTime t) {
    final l = t.toLocal();
    return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }

  static String _rx(double v) => '${v.toStringAsFixed(1)} dBm';

  /// داخل جملةٍ عربيّة: معزولةً (FSI…PDI)، وإلّا تنقلب «‎-28.1 dBm» إلى «dBm 28.1-».
  static String _rxIn(double v) => '\u2068${_rx(v)}\u2069';

  /// [inOutage] = جهازه ضمن عطلٍ جماعيّ مكتشَف الآن. [boxOnline]/[boxTotal] = جيرانه على الصندوق نفسه (بلا جهازه).
  ///
  /// [sub] = `null` حين لا نعرف حسابه (الجهاز غير مربوط، أو الساس لم يُجب): الاشتراك والجلسة «غير معروف» بسبب
  /// [subUnknown] — لا «فعّال» ولا «ماكو جلسة» بلا دليل.
  static FiberDiagnosis of({
    required FiberSubscriberFacts? sub,
    FiberOnuLive? onu,
    bool inOutage = false,
    int? boxOnline,
    int? boxTotal,
    DateTime? now,
    String subUnknown = 'غير مربوط بمشترك',
  }) {
    final t = now ?? DateTime.now();
    // ١. الاشتراك
    final FiberDiagStep subStep;
    if (sub == null) {
      subStep = FiberDiagStep(tl('الاشتراك بالساس'), FiberStepState.skip, subUnknown);
    } else if (sub.disabled) {
      subStep = FiberDiagStep(tl('الاشتراك بالساس'), FiberStepState.bad, tl('الحساب معطَّل'));
    } else if (sub.expired) {
      final when = sub.expiresAt == null ? '' : tl(' من {0} {1}', [_dayWord(sub.expiresAt!, t), _clock(sub.expiresAt!)]);
      subStep = FiberDiagStep(tl('الاشتراك بالساس'), FiberStepState.bad, tl('منتهي{0}', [when]));
    } else {
      final left = sub.remainingDays;
      final parts = <String>[tl('فعّال'), if (left != null && left >= 0) tl('باقي {0}', [_days(left)])];
      parts.add(sub.debt > 0 ? tl('عليه دين') : tl('بلا دين'));
      subStep = FiberDiagStep(tl('الاشتراك بالساس'), sub.debt > 0 ? FiberStepState.warn : FiberStepState.ok, parts.join(' · '));
    }

    // ٢. الـONU و٣. الضوء
    final FiberDiagStep onuStep;
    final FiberDiagStep lightStep;
    if (onu == null) {
      onuStep = FiberDiagStep(tl('جهاز الألياف'), FiberStepState.skip, tl('غير مربوط بجهازٍ على الأولت'));
      lightStep = FiberDiagStep(tl('الضوء'), FiberStepState.skip, tl('يحتاج ربط جهازه أوّلاً'));
    } else if (!onu.online) {
      final since = onu.changedAt == null ? '' : tl(' من {0}', [_clock(onu.changedAt!)]);
      final why = onu.reason == null ? '' : ' · ${fiberReasonLabel(onu.reason!)}';
      onuStep = FiberDiagStep(tl('جهاز الألياف'), onu.reason == FiberDropReason.power ? FiberStepState.warn : FiberStepState.bad,
          tl('مفصول{0}{1}', [since, why]));
      lightStep = FiberDiagStep(tl('الضوء'), FiberStepState.skip, tl('لا قراءة والجهاز مفصول'));
    } else {
      final since = onu.changedAt == null ? tl('متّصل') : tl('متّصل من {0}', [_since(onu.changedAt!, t)]);
      onuStep = FiberDiagStep(tl('جهاز الألياف'), FiberStepState.ok, since);
      final rx = onu.rx;
      if (rx == null) {
        lightStep = FiberDiagStep(tl('الضوء'), FiberStepState.skip, tl('الأولت لا يعطي قراءة الضوء'));
      } else {
        final band = FiberBands.of(rx)!;
        lightStep = FiberDiagStep(
          tl('الضوء'),
          switch (band) {
            FiberBand.good => FiberStepState.ok,
            FiberBand.marginal || FiberBand.strong => FiberStepState.warn,
            FiberBand.weak => FiberStepState.bad,
          },
          '${_rx(rx)} · ${FiberBands.label(band)}',
        );
      }
    }

    // ٤. الراوتر والجلسة
    final FiberDiagStep routerStep;
    if (onu != null && !onu.online) {
      routerStep = FiberDiagStep(tl('الراوتر والاتصال'), FiberStepState.skip, tl('لا يصله شيء والجهاز مفصول'));
    } else if (sub == null) {
      routerStep = FiberDiagStep(tl('الراوتر والاتصال'), FiberStepState.skip, tl('تُعرف من جلسة المشترك بالساس'));
    } else if (sub.sessionOnline) {
      routerStep = FiberDiagStep(tl('الراوتر والاتصال'), FiberStepState.ok, tl('متّصل بالساس الآن'));
    } else if (sub.expired || sub.disabled) {
      routerStep = FiberDiagStep(tl('الراوتر والاتصال'), FiberStepState.warn, tl('الراوتر يحاول والساس يرفضه'));
    } else {
      routerStep = FiberDiagStep(tl('الراوتر والاتصال'), FiberStepState.bad, tl('لا توجد جلسة في الساس'));
    }
    final steps = List<FiberDiagStep>.unmodifiable([subStep, onuStep, lightStep, routerStep]);

    // الحكم: المادّيّ أوّلاً (التجديد لا يُرجع نتّاً لجهازٍ مفصول)، ثمّ الاشتراك، ثمّ الضوء، ثمّ الراوتر.
    if (onu != null && !onu.online) {
      final since = onu.changedAt == null ? '' : tl(' الساعة {0}', [_clock(onu.changedAt!)]);
      if (inOutage) {
        return FiberDiagnosis(
          kind: FiberVerdictKind.outage,
          title: tl('عطلٌ في المنطقة، لا عنده وحده'),
          body: tl('جهازه انقطع{0} ضمن عطلٍ جماعيّ على نفس الخطّ. افتح العطل لتعرف مكانه وتبلّغ المتأثرين.', [since]),
          steps: steps,
        );
      }
      switch (onu.reason) {
        case FiberDropReason.power:
          return FiberDiagnosis(
            kind: FiberVerdictKind.power,
            title: tl('الكهرباء مقطوعة عنده'),
            body: tl('الجهاز بعث إشارة انطفاء{0}، أي أنّه انطفأ ولا يوجد عطل في الشبكة. يعود تلقائيّاً حين تعود الكهرباء.', [since]),
            steps: steps,
          );
        case FiberDropReason.fiber:
          final neighbours = boxTotal != null && boxTotal > 0 && boxOnline != null
              ? (boxOnline == boxTotal ? tl('وجيرانه على الصندوق يعملون، ') : '')
              : '';
          return FiberDiagnosis(
            kind: FiberVerdictKind.fiberHome,
            title: tl('انقطع الضوء عن بيته'),
            body: tl('الجهاز انقطع{0} بسبب «فقدان ضوء»، {1}'
                'أي أنّ الخلل في سلك البيت أو وصلته بالصندوق.', [since, neighbours]),
            steps: steps,
          );
        case FiberDropReason.other:
        case FiberDropReason.unknown:
        case null:
          return FiberDiagnosis(
            kind: FiberVerdictKind.onuDown,
            title: tl('جهاز الألياف مفصول'),
            body: tl('الجهاز انقطع{0} والأولت لا يذكر السبب. إن كانت الكهرباء عنده موجودة فالخلل في الليف أو الوصلة.', [since]),
            steps: steps,
          );
      }
    }
    if (sub == null) {
      final rx = onu?.rx;
      if (rx != null && FiberBands.of(rx) == FiberBand.weak) {
        return FiberDiagnosis(
          kind: FiberVerdictKind.weakLight,
          title: tl('الضوء ضعيف عنده'),
          body: tl('الضوء {0}، تحت حدّ الجهاز (\u2068−27\u2069)، فيفصل ويرجع أو يبطأ. نظّف الوصلة أو افحص السلك.', [_rxIn(rx)]),
          steps: steps,
        );
      }
      return FiberDiagnosis(
        kind: onu == null ? FiberVerdictKind.noOnu : FiberVerdictKind.onuOnly,
        title: onu == null ? tl('لا يوجد ما نفحصه') : tl('جهاز الألياف يعمل'),
        body: onu == null
            ? tl('لا جهاز ولا مشترك معروف — اختر الجهاز أو اربطه بمشترك.')
            : tl('الجهاز متّصل{0}. {1}، فلا نستطيع فحص الاشتراك والجلسة من هنا.', [rx == null ? '' : tl(' وضوءه {0}', [_rxIn(rx)]), subUnknown]),
        steps: steps,
      );
    }
    if (sub.disabled || sub.expired) {
      return FiberDiagnosis(
        kind: FiberVerdictKind.subscription,
        title: sub.disabled ? tl('حسابه معطَّل') : tl('اشتراكه منتهي'),
        body: onu == null
            ? tl('الساس رافض الاتصال لحين {0}.', [sub.disabled ? tl('تشغيل الحساب') : tl('التجديد')])
            : tl('الضوء والجهاز سليمان، لكنّ الساس يرفض الاتصال حتى {0}.', [sub.disabled ? tl('تشغيل الحساب') : tl('التجديد')]),
        steps: steps,
      );
    }
    final rx = onu?.rx;
    if (rx != null && FiberBands.of(rx) == FiberBand.weak) {
      return FiberDiagnosis(
        kind: FiberVerdictKind.weakLight,
        title: tl('الضوء ضعيف عنده'),
        body: tl('الضوء {0}، تحت حدّ الجهاز (\u2068−27\u2069)، فيفصل ويرجع أو يبطأ. نظّف الوصلة أو افحص السلك.', [_rxIn(rx)]),
        steps: steps,
      );
    }
    if (!sub.sessionOnline) {
      return FiberDiagnosis(
        kind: onu == null ? FiberVerdictKind.noOnu : FiberVerdictKind.router,
        title: onu == null ? tl('لا يوجد اتّصال من عنده') : tl('المشكلة بالراوتر عند المشترك'),
        body: onu == null
            ? tl('اشتراكه فعّال لكن لا توجد جلسة. اربط جهاز أليافه لنعرف إن كان الخلل في الضوء أو في الراوتر.')
            : tl('الضوء والجهاز سليمان واشتراكه فعّال، لكنّ الراوتر لم يتّصل. أطفئ الراوتر ثمّ شغّله، وتأكّد من كلمة مرور الاتصال.'),
        steps: steps,
      );
    }
    return FiberDiagnosis(
      kind: onu == null ? FiberVerdictKind.noOnu : FiberVerdictKind.allGood,
      title: tl('كلّ شيءٍ سليم'),
      body: onu == null ? tl('اشتراكه فعّال وهو متّصل الآن.') : tl('الضوء والجهاز والاشتراك سليمة، وهو متّصل الآن.'),
      steps: steps,
    );
  }

  static String _days(int n) => n == 1
      ? tl('يوم')
      : n == 2
          ? tl('يومين')
          : n >= 3 && n <= 10
              ? tl('{0} أيّام', [n])
              : tl('{0} يوماً', [n]);

  static String _since(DateTime t, DateTime now) {
    final d = now.difference(t);
    if (d.inMinutes < 1) return tl('لحظات');
    if (d.inHours < 1) return arMinutes(d.inMinutes);
    if (d.inDays < 1) {
      final h = d.inHours;
      return h == 1 ? tl('ساعة') : (h == 2 ? tl('ساعتين') : (h <= 10 ? tl('{0} ساعات', [h]) : tl('{0} ساعة', [h])));
    }
    return _days(d.inDays);
  }

  static String _dayWord(DateTime t, DateTime now) {
    final a = DateTime(now.year, now.month, now.day);
    final l = t.toLocal();
    final b = DateTime(l.year, l.month, l.day);
    final diff = a.difference(b).inDays;
    if (diff == 0) return tl('اليوم');
    if (diff == 1) return tl('أمس');
    return '${l.year}/${l.month}/${l.day}';
  }
}

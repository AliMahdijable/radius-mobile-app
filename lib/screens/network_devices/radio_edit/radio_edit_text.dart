import '../../../core/i18n/tl.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/format.dart';
import '../../../models/radio_band.dart';
import '../../../models/radio_edit.dart';

/// نصوص «إعدادات الراديو» — دوالّ صِرفة تُختبر بلا شاشة.

String radioFieldLabel(RadioField f) => switch (f) {
      RadioField.freq => tl('التردّد'),
      RadioField.width => tl('عرض القناة'),
      RadioField.txPower => tl('قدرة الإرسال'),
      RadioField.ssid => tl('اسم الشبكة'),
      RadioField.scanList => tl('قائمة المسح'),
    };

/// العرض وموضع قناة التحكّم فيه **باسمه في واجهة الجهاز نفسه** (المالك ٢٦ ديسمبر: «اللي موجودة بالمايكروتيك يوبيكيتي أفضل» —
/// كانت «40 لأعلى» و«40 لأسفل»): ميكروتك «40 Ce» · «40 eC» · «80 eeCe» — C قناة التحكّم وكلّ e امتدادٌ بعشرين، كـ`20/40mhz-Ce`
/// في Winbox؛ يوبيكويتي airOS «40 Upper» · «40 Lower» (Extension Channel). عرضٌ ليس مضاعفاً للعشرين (30 بيوبيكويتي) لا موضع له.
/// [below] null مع عرضٍ أوسع من 20 = الجهاز يختار (أو محطّةٌ تتبع نقطة الوصول).
String radioWidthLabel(int width, int? below, RadioEditKind kind) {
  final blocks = width ~/ 20;
  if (width <= 20 || below == null || width % 20 != 0 || below < 0 || below >= blocks) return iso('$width');
  if (kind == RadioEditKind.routerOs) return iso('$width ${'e' * below}C${'e' * (blocks - 1 - below)}');
  if (width == 40) return iso('40 ${below == 0 ? 'Upper' : 'Lower'}');
  return tl('{0} (الموضع {1} من {2})', [iso('$width'), iso('${below + 1}'), iso('$blocks')]);
}

/// «5385 / 20 · بثّ» — قناة الراديو المضبوطة ووضعه.
String radioNowLine(RadioEditState s) {
  final b = s.band;
  final ch = b == null ? tl('قناته لم تُقرأ') : iso('${b.controlMhz} / ${b.widthMhz}');
  return '$ch · ${s.isAp ? tl('بثّ') : tl('محطّة')}';
}

String radioPowerText(RadioEditState s) {
  if (s.txPower != null) return iso('${s.txPower} dBm');
  return s.kind == RadioEditKind.routerOs ? tl('افتراضيّ الجهاز') : tl('لم تُقرأ');
}

/// «12 متّصلاً الآن» · «بلا متّصلين الآن» · «عدد المتّصلين لم يُقرأ».
String radioClientsText(int? n) {
  if (n == null) return tl('عدد المتّصلين لم يُقرأ');
  if (n == 0) return tl('بلا متّصلين الآن');
  return tl('{0} الآن', [arCount(n, one: tl('متّصل واحد'), two: tl('متّصلان'), few: tl('متّصلين'), many: tl('متّصلاً'))]);
}

/// «دقيقة ونصف» · «3 دقائق» · «13 دقيقة» · «45 ثانية».
String radioUndoText(Duration d) {
  final s = d.inSeconds;
  if (s == 90) return tl('دقيقة ونصف');
  if (s < 60) return arCount(s, one: tl('ثانية واحدة'), two: tl('ثانيتين'), few: tl('ثوانٍ'), many: tl('ثانية'));
  if (s % 60 == 0) return arCount(s ~/ 60, one: tl('دقيقة واحدة'), two: tl('دقيقتين'), few: tl('دقائق'), many: tl('دقيقة'));
  return iso('${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}');
}

/// هل رجوع هذا النوع وحده (حين لا يُثبَّت) يكون **بإعادة تشغيل الجهاز**؟ يوبيكويتي airOS 6: نعم — عند انتهاء عدّ «وضع التجربة»
/// يعيد الجهاز تشغيل نفسه ويحمّل إعداده المحفوظ (قيس حيّاً ٢٥ ديسمبر على PowerBeam M5: غاب ٤٥ ثانية وعاد بإعداده حرفاً).
/// ميكروتك يعيد القيم وحدها بلا انقطاعٍ آخر. «أرجِع الإعداد السابق الآن» لا يعيد تشغيل أيٍّ منهما.
bool radioAutoBackRestarts(RadioEditKind k) => k == RadioEditKind.airOs;

/// سطر العدّ في بطاقة «التغيير مطبَّق»: ما بقي، وماذا يفعل الجهاز عند انتهائه.
String radioArmedLine(RadioEditKind k, Duration? left) {
  final restarts = radioAutoBackRestarts(k);
  if (left == null) {
    return restarts ? tl('يعيد الجهاز تشغيل نفسه ويعود لإعداده السابق ما لم تثبّته.') : tl('يعود الجهاز وحده لإعداده السابق ما لم تثبّته.');
  }
  if (left == Duration.zero) {
    return restarts ? tl('انتهت المهلة — الجهاز يعيد تشغيل نفسه الآن ويعود لإعداده السابق.') : tl('انتهت المهلة — الجهاز يعود الآن لإعداده السابق.');
  }
  return restarts
      ? tl('يعيد الجهاز تشغيل نفسه بعد {0} ما لم تثبّته.', [radioCountdownText(left)])
      : tl('يعود الجهاز وحده بعد {0} ما لم تثبّته.', [radioCountdownText(left)]);
}

/// تلميح زرّ «طبّق تجربةً».
String radioTrialHint(RadioEditKind k) => radioAutoBackRestarts(k)
    ? tl('يُطبَّق التغيير تجربةً، وإن لم تثبّته يعيد الجهاز تشغيل نفسه ويعود لإعداده الحاليّ.')
    : tl('يُطبَّق التغيير تجربةً، وإن لم تثبّته يعود الجهاز وحده لإعداده الحاليّ.');

/// تحت أزرار «ثبّت» و«أرجِع».
String radioKeepOpenText(RadioEditKind k) => radioAutoBackRestarts(k)
    ? tl('أبقِ الشاشة مفتوحة؛ إن أُغلقت أو انقطع الاتّصال يعيد الجهاز تشغيل نفسه عند انتهاء المهلة ويعود لإعداده السابق.')
    : tl('أبقِ الشاشة مفتوحة؛ إن أُغلقت أو انقطع الاتّصال يعود الجهاز وحده.');

/// سؤال الخروج والتغيير لم يُثبَّت.
String radioLeaveText(RadioEditKind k) => radioAutoBackRestarts(k)
    ? tl('إن خرجت الآن يعيد الجهاز تشغيل نفسه عند انتهاء المهلة ويعود لإعداده السابق.')
    : tl('إن خرجت الآن يعود الجهاز وحده لإعداده السابق عند انتهاء المهلة.');

/// تفصيل «انتهت المهلة — عاد الجهاز لإعداده السابق».
String radioTimedOutDetail(RadioEditKind k) => radioAutoBackRestarts(k)
    ? tl('لم يُثبَّت التغيير في وقته فأعاد الجهاز تشغيل نفسه وعاد لإعداده المحفوظ.')
    : tl('لم يُثبَّت التغيير في وقته فأعاد الجهاز إعداده وحده.');

/// «1:12» — ما بقي قبل أن يعود الجهاز وحده.
String radioCountdownText(Duration left) {
  final s = left.inSeconds < 0 ? 0 : left.inSeconds;
  return iso('${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}');
}

/// بنود التغيير كما تُعرض: الحقل، ومن، وإلى — العرض بوصفه المقروء لا بنصّ الجهاز.
List<({String label, String from, String to})> radioChangeLines(RadioEditState s, RadioTarget t, RadioPlan p) {
  String dash(String v) => v.trim().isEmpty ? '—' : iso(v);
  return [
    for (final l in p.lines)
      switch (l.what) {
        RadioField.width => (
            label: radioFieldLabel(l.what),
            from: s.widthMhz == null ? '—' : radioWidthLabel(s.widthMhz!, s.blocksBelow, s.kind),
            to: radioWidthLabel(t.widthMhz ?? s.widthMhz ?? 0, t.blocksBelow, s.kind),
          ),
        RadioField.txPower => (
            label: radioFieldLabel(l.what),
            from: l.from.isEmpty ? radioPowerText(s) : iso('${l.from} dBm'),
            to: iso('${l.to} dBm'),
          ),
        RadioField.scanList => (
            label: radioFieldLabel(l.what),
            from: l.from.trim().isEmpty ? tl('كلّ التردّدات') : iso(softBreakList(l.from)),
            to: l.to.trim().isEmpty ? tl('كلّ التردّدات') : iso(softBreakList(l.to)),
          ),
        _ => (label: radioFieldLabel(l.what), from: dash(l.from), to: dash(l.to)),
      },
  ];
}

/// نصّ التأكيد قبل التطبيق: ما يتغيّر، وما يحدث للمتّصلين، ومتى يعود الجهاز وحده.
String radioConfirmText(RadioEditState s, RadioTarget t, RadioPlan p, Duration undoAfter) {
  final b = StringBuffer();
  for (final l in radioChangeLines(s, t, p)) {
    b.writeln(tl('{0}: {1} ← {2}', [l.label, l.from, l.to]));
  }
  b.writeln();
  if (s.isAp) {
    final n = s.clients;
    if (p.has(RadioField.ssid)) {
      b.writeln(tl('تغيير اسم الشبكة يقطع كلّ متّصلٍ مضبوطٍ على الاسم الحاليّ حتى يُغيَّر عنده.'));
    } else if (p.dropsClients && (n == null || n > 0)) {
      b.writeln(tl('المتّصلون على هذا الراديو ينقطعون ثمّ يعودون على الإعداد الجديد — ومن لا يجد التردّد الجديد في قائمة تردّداته لا يعود.'));
    }
  } else {
    b.writeln(tl('هذا الراديو محطّة: إن كنت تصل الجهاز عبر وصلته فقد ينقطع اتّصالك به بعد التطبيق.'));
  }
  if (radioAutoBackRestarts(s.kind)) {
    b.writeln(tl('يُطبَّق التغيير تجربةً: إن لم تثبّته خلال {0} يعيد الجهاز تشغيل نفسه ويعود لإعداده الحاليّ.', [radioUndoText(undoAfter)]));
    b.write(tl('وزرّ «أرجِع الإعداد السابق الآن» يعيده قبل انتهاء المهلة بلا إعادة تشغيل.'));
  } else {
    b.write(tl('يُطبَّق التغيير تجربةً: إن لم تثبّته خلال {0} يعود الجهاز وحده لإعداده الحاليّ.', [radioUndoText(undoAfter)]));
  }
  return b.toString();
}

/// قائمةٌ طويلة بفواصل بلا فراغات (تردّدات قائمة المسح) تنكسر عند آخر العرض **وسط الرقم** — «5180,5185,51» ثمّ «90» في السطر
/// التالي. فاصلُ كسرٍ بلا عرض بعد كلّ فاصلة يجعل الكسر بين الأرقام. القصير يبقى كما هو حرفاً.
String softBreakList(String v) => v.length <= 40 ? v : v.replaceAllMapped(RegExp('[,;](?=\\S)'), (m) => '${m[0]}\u200B');

/// قيمةٌ من سجلّ الخادم: نصّ السجلّ يُقصّ هناك عند 120 حرفاً — فما بلغها يُعلَّم بـ«…» (القيمة على الجهاز كاملة)، والقوائم الطويلة
/// تُكسر بين عناصرها.
const int journalValueCap = 120;
String journalValue(String v) {
  final t = v.trim();
  return softBreakList(t.length >= journalValueCap ? '$t…' : t);
}

/// مآل التعديل كما يُقرأ في «سجلّ التعديلات».
String radioOutcomeLabel(String outcome) => switch (outcome) {
      'done' => tl('تمّ'),
      'confirmed' => tl('ثُبّت'),
      'reverted' => tl('أُرجع الإعداد السابق'),
      'auto_reverted' => tl('لم يُثبَّت — عاد الجهاز وحده'),
      'left' => tl('أُغلقت الشاشة قبل التثبيت'),
      'failed' => tl('لم يُغيَّر شيء'),
      'lost' || 'unknown' => tl('لم يُعرف المآل'),
      _ => tl('قيد التجربة'),
    };

/// بنود سطرٍ من السجلّ: الحقل بعنوانه، والقيمتان كما سجّلهما التطبيق لحظة التغيير (والفارغ بما يعنيه).
List<({String label, String from, String to})> radioJournalLines(List<({String what, String from, String to})> lines) {
  RadioField? field(String w) => switch (w) {
        'freq' => RadioField.freq,
        'width' => RadioField.width,
        'tx_power' => RadioField.txPower,
        'ssid' => RadioField.ssid,
        'scan_list' => RadioField.scanList,
        _ => null,
      };
  String val(RadioField? f, String v) {
    final t = v.trim();
    if (f == RadioField.txPower) return t.isEmpty ? tl('افتراضيّ الجهاز') : iso('$t dBm');
    if (f == RadioField.scanList) return t.isEmpty ? tl('كلّ التردّدات') : iso(journalValue(t));
    return t.isEmpty ? '—' : iso(journalValue(t));
  }

  return [
    for (final l in lines)
      (label: field(l.what) == null ? iso(l.what) : radioFieldLabel(field(l.what)!), from: val(field(l.what), l.from), to: val(field(l.what), l.to)),
  ];
}

/// سطرٌ من «سجلّ التعديلات» كما يُقرأ: لكلّ نوع عمليّةٍ صيغته (٢٦ ديسمبر — النسخة الاحتياطيّة والمنافذ والجلسات والـONU مع الراديو)،
/// وبندٌ لا يُعرف اسمه يُعرض باسمه كما جاء من الخادم — نسخةٌ أقدم من التطبيق تقرأ سجلّ نسخةٍ أحدث ولا تُسقط شيئاً.
String journalLineText(({String what, String from, String to}) l) {
  String v(String x) => x.trim().isEmpty ? '—' : iso(journalValue(x));
  String port(String x) => switch (x.trim()) {
        'enabled' => tl('مفعّل'),
        'disabled' => tl('معطّل'),
        _ => v(x),
      };
  switch (l.what) {
    case 'wifi_key':
      // القيمتان لا تُسجَّلان أصلاً (الخادم يخزّنهما «•••»)
      return tl('كلمة سرّ الشبكة: غُيّرت');
    case 'backup':
      return tl('نسخة احتياطيّة على الجهاز: {0}', [v(l.to)]);
    case 'backup_delete':
      return tl('حذف نسخة احتياطيّة: {0}', [v(l.from)]);
    case 'port_poe':
      return tl('تغذية المنفذ (PoE): أُعيد تشغيلها');
    case 'port_state':
      return tl('{0}: {1} ← {2}', [tl('المنفذ'), port(l.from), port(l.to)]);
    case 'ppp_disconnect':
      return tl('فصل جلسة: {0}', [v(l.from)]);
    case 'onu_restart':
      return tl('إعادة تشغيل الـONU');
    case 'onu_name':
      return tl('{0}: {1} ← {2}', [tl('اسم الـONU'), v(l.from), v(l.to)]);
  }
  final r = radioJournalLines([l]).single;
  return tl('{0}: {1} ← {2}', [r.label, r.from, r.to]);
}

/// «قبل 5 د» لما دون أسبوع، وبعده التاريخ والساعة.
String radioChangeWhen(DateTime at, DateTime now) {
  final d = now.difference(at);
  if (d.isNegative) return humanMinutesAgo(0);
  if (d.inDays < 7) return humanMinutesAgo(d.inMinutes);
  String two(int n) => n.toString().padLeft(2, '0');
  return iso('${at.year}-${two(at.month)}-${two(at.day)} ${two(at.hour)}:${two(at.minute)}');
}

/// «بواسطة أحمد (موظّف) · wlan1» — من غيّر، وعلى أيّ واجهة.
String radioChangeBy({required String actor, required bool byEmployee, required String iface}) {
  final name = actor.trim();
  final who = name.isEmpty ? (byEmployee ? tl('موظّف') : tl('صاحب الحساب')) : (byEmployee ? tl('{0} (موظّف)', [iso(name)]) : iso(name));
  final by = tl('بواسطة {0}', [who]);
  return iface.trim().isEmpty ? by : '$by · ${iso(iface.trim())}';
}

/// «الراديو على 5700 / 40» حين انتقل، وإلّا ما هو عليه الآن.
({String text, bool ok}) radioOnBandText(RadioBand? want, RadioBand? live) {
  if (live == null) return (text: tl('حال الراديو لم يُقرأ بعد'), ok: false);
  final now = iso('${live.controlMhz} / ${live.widthMhz}');
  if (want == null) return (text: tl('الراديو على {0}', [now]), ok: true);
  final same = live.controlMhz == want.controlMhz && live.widthMhz == want.widthMhz;
  return same ? (text: tl('الراديو انتقل إلى {0}', [now]), ok: true) : (text: tl('الراديو لم ينتقل بعد — ما زال على {0}', [now]), ok: false);
}

/// «عاد 9 من 12 متّصلاً» · «عاد المتّصلون كلّهم (12)» · «لم يعد أحدٌ بعد من 12».
({String text, bool ok})? radioReturnedText(int? before, int? now) {
  if (before == null || before == 0) return null;
  if (now == null) return (text: tl('عدد المتّصلين لم يُقرأ بعد'), ok: false);
  if (now >= before) return (text: tl('عاد المتّصلون كلّهم ({0})', [iso('$now')]), ok: true);
  if (now == 0) return (text: tl('لم يعد أحدٌ بعد من {0}', [iso('$before')]), ok: false);
  return (text: tl('عاد {0} من {1}', [iso('$now'), iso('$before')]), ok: false);
}

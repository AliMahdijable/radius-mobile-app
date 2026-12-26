import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_changes_api.dart';
import 'package:rad_mysvcs/api/link_edit_runner.dart';
import 'package:rad_mysvcs/models/link_edit.dart';
import 'package:rad_mysvcs/models/radio_edit.dart';

import 'support/link_sim.dart';

/// «الوصلة بطرفيها» (٢٦ ديسمبر): المخطِّط (هل الحالان طرفا وصلةٍ واحدة، وما خطّة كلّ طرف) والمشغّل (البعيد أوّلاً ثمّ القريب، انتظار
/// الوصلة، التثبيت، وكلّ شكّ ⇒ يرجع الطرفان) أمام محاكي وصلةٍ بقواعده هو: طرفٌ يُوصَل عبر الوصلة يُفقد ما دامت مقطوعة، وتراجعٌ
/// مسلَّح يعمل عند موعده بلا أحد.
void main() {
  Matcher fails(String part, {String? code}) => throwsA(isA<RadioEditException>()
      .having((e) => e.message, 'message', contains(part))
      .having((e) => e.code, 'code', code ?? anything));

  group('المخطِّط', () {
    test('قائمة مسح المحطّة: «default» والفارغة تغطّيان، والمدى والقائمة يُحسبان، وما لا يُقرأ يُقال', () {
      expect(LinkEditPlanner.scanCovers('default', 5700), isTrue);
      expect(LinkEditPlanner.scanCovers('', 5700), isTrue);
      expect(LinkEditPlanner.scanCovers('5400-5600', 5500), isTrue);
      expect(LinkEditPlanner.scanCovers('5400-5600', 5600), isTrue);
      expect(LinkEditPlanner.scanCovers('5400-5600', 5700), isFalse);
      expect(LinkEditPlanner.scanCovers('5180,5200, 5300-5400', 5350), isTrue);
      expect(LinkEditPlanner.scanCovers('5180,5200,5300-5400', 5220), isFalse);
      expect(LinkEditPlanner.scanCovers('my-channels', 5500), isNull);
      expect(LinkEditPlanner.scanCovers('5180,abc', 5500), isNull);
    });

    test('اسم الشبكة يُغيَّر على الطرفين؛ والعرض كذلك بنصّه عند كلٍّ', () {
      final w = rosLink();
      final p = LinkEditPlanner.plan(w.ap.state, w.sta.state, const LinkTarget(ssid: 'link-2'));
      expect([p.ap.set, p.ap.undo], [{'ssid': 'link-2'}, {'ssid': 'link-1'}]);
      expect([p.sta.set, p.sta.undo], [{'ssid': 'link-2'}, {'ssid': 'link-1'}]);
      final q = LinkEditPlanner.plan(w.ap.state, w.sta.state, const LinkTarget(widthMhz: 40, blocksBelow: 0));
      expect([q.ap.set, q.sta.set], [{'channel-width': '20/40mhz-Ce'}, {'channel-width': '20/40mhz-Ce'}]);
    });

    test('🚨 تردّدٌ خارج قائمة مسح المحطّة: تُوسَّع القائمة به على المحطّة (وإلّا لا تجد نقطة وصولها) — وداخلها لا يلزم المحطّة شيء', () {
      final w = rosLink();
      final p = LinkEditPlanner.plan(w.ap.state, w.sta.state, const LinkTarget(freqMhz: 5700));
      expect(p.ap.set, {'frequency': '5700'});
      expect([p.sta.set, p.sta.undo], [{'scan-list': '5400-5600,5700'}, {'scan-list': '5400-5600'}]);
      // داخل القائمة: المحطّة تتبع وحدها ⇒ ليس تغييراً بطرفين
      expect(() => LinkEditPlanner.plan(w.ap.state, w.sta.state, const LinkTarget(freqMhz: 5560)), fails('تتبع جهاز البثّ وحدها', code: 'refused'));
      // قائمةٌ لا تُقرأ
      final x = rosLink(staScan: 'my-list');
      expect(() => LinkEditPlanner.plan(x.ap.state, x.sta.state, const LinkTarget(freqMhz: 5700)), fails('بصيغةٍ لا تُقرأ', code: 'unsupported'));
    });

    test('⛔ ليسا طرفَي وصلةٍ قائمة ⇒ يُرفض قبل أيّ شيء: دوران، اسمان مختلفان، تغييرٌ معلّق، أو لا محطّة متّصلة', () {
      final w = rosLink();
      const t = LinkTarget(ssid: 'link-2');
      expect(() => LinkEditPlanner.plan(w.sta.state, w.ap.state, t), fails('جهاز بثٍّ ومحطّته'));
      expect(() => LinkEditPlanner.plan(w.ap.state, w.ap.state, t), fails('جهاز بثٍّ ومحطّته'));
      expect(() => LinkEditPlanner.plan(w.ap.state, w.sta.state, const LinkTarget()), fails('لا تغيير يُطبَّق'));
      expect(() => LinkEditPlanner.plan(w.ap.state, w.sta.state, const LinkTarget(ssid: 'link-1')), fails('على هذا الإعداد أصلاً'));
      w.sta.cfg['ssid'] = 'other';
      w.recompute();
      expect(() => LinkEditPlanner.plan(w.ap.state, w.sta.state, t), fails('اسم الشبكة على الطرفين مختلف'));
      final v = rosLink();
      v.sta.cfg['channel-width'] = '10mhz'; // الوصلة مقطوعة الآن
      v.recompute();
      expect(() => LinkEditPlanner.plan(v.ap.state, v.sta.state, t), fails('لا يرى محطّةً متّصلة'));
      final u = rosLink();
      u.sta.armed = (undo: const {'ssid': 'old'}, deadline: u.now.add(const Duration(seconds: 50)), token: 'x');
      expect(() => LinkEditPlanner.plan(u.ap.state, u.sta.state, t), fails('لم يُثبَّت'));
    });

    test('جهاز البثّ على الإعداد المطلوب والمحطّة وحدها تختلف ⇒ ليس تغييراً بطرفين: يُقال أن تُعدَّل المحطّة وحدها', () {
      final w = rosLink();
      // المحطّة مضبوطةٌ بعرضٍ مركَّب يقبل 20 (الوصلة قائمة)، وجهاز البثّ على 20
      final s = w.sta.state;
      final sta = RadioEditState(kind: s.kind, iface: s.iface, isAp: false, raw: {...s.raw, 'channel-width': '20/40mhz-Ce'}, widthMhz: 40, blocksBelow: 0, ssid: s.ssid, scanList: s.scanList);
      expect(() => LinkEditPlanner.plan(w.ap.state, sta, const LinkTarget(widthMhz: 20)), fails('عدّل المحطّة وحدها', code: 'refused'));
    });

    test('يوبيكويتي: مفاتيح كلّ طرفٍ بقواعده (العرض 40 على المحطّة بلا جهة امتداد)', () {
      final w = airLink();
      final p = LinkEditPlanner.plan(w.ap.state, w.sta.state, const LinkTarget(widthMhz: 40, blocksBelow: 0));
      expect(p.ap.set[RadioEditPlanner.airIeee], '11naht40plus');
      expect(p.sta.set[RadioEditPlanner.airIeee], '11naht40');
      expect([p.ap.set[RadioEditPlanner.airChanbw], p.sta.set[RadioEditPlanner.airChanbw]], ['40', '40']);
    });
  });

  group('المشغّل', () {
    late LinkWorld w;
    late List<LinkStage> stages;

    /// ما يُحقن في لحظةٍ بعينها من عمر العمليّة.
    final at = <int, void Function()>{};
    late DateTime t0;

    void use(LinkWorld world) {
      w = world;
      t0 = w.now;
      stages = [];
      at.clear();
      LinkEditRunner.clock = () => w.now;
      LinkEditRunner.pause = (d) async {
        w.tick(d);
        final s = w.now.difference(t0).inSeconds;
        for (final k in at.keys.toList()) {
          if (k <= s) at.remove(k)!();
        }
      };
    }

    tearDown(LinkEditRunner.resetForTest);

    LinkEditRunner mk({required SimEnd far, required SimEnd near, LinkTarget t = const LinkTarget(ssid: 'link-2')}) {
      final plan = LinkEditPlanner.plan(w.ap.state, w.sta.state, t);
      return LinkEditRunner(
        far: far,
        near: near,
        farNow: far.state,
        nearNow: near.state,
        farPlan: far.isAp ? plan.ap : plan.sta,
        nearPlan: near.isAp ? plan.ap : plan.sta,
        onStage: stages.add,
      );
    }

    int elapsed() => w.now.difference(t0).inSeconds;
    List<String?> ssids() => [w.ap.cfg[w.ap.ssidKey], w.sta.cfg[w.sta.ssidKey]];

    test('🚨 الطريق السليم: البعيد يُغيَّر أوّلاً (فنفقده)، ثمّ القريب، فتعود الوصلة بالإعداد الجديد، فيُثبَّت البعيد ثمّ القريب', () async {
      use(rosLink());
      final r = mk(far: w.sta, near: w.ap);
      final out = await r.run();
      expect([out.ending, out.far, out.near, out.ok], [LinkEnding.confirmed, DeviceChangesApi.confirmed, DeviceChangesApi.confirmed, true]);
      expect(w.log, ['sta apply', 'ap apply', 'sta confirm', 'ap confirm']);
      expect(stages, [LinkStage.farApply, LinkStage.nearApply, LinkStage.waitLink, LinkStage.confirmFar, LinkStage.confirmNear]);
      expect(ssids(), ['link-2', 'link-2']);
      expect([w.ap.armed, w.sta.armed, w.linkUp], [null, null, true]);
      // المهل: البعيد ٤ دقائق، والقريب أطول منه بهامشه — يبقى مسلَّحاً حتى يُعرف مآل البعيد
      expect(w.sta.windows, [const Duration(minutes: 4)]);
      expect(w.ap.windows, [const Duration(seconds: 240 + 75 + 45)]);
      // لم يُثبَّت قبل أن تُرى الوصلة قائمةً مرّتين (ارتباطٌ بعد ١٢ ث ⇒ القراءة الخامسة)
      expect(elapsed(), 15);
    });

    test('جهاز البثّ هو البعيد (الوكيل عند المحطّة): الترتيب نفسه بالأدوار معكوسة', () async {
      use(rosLink(staViaLink: false, apViaLink: true));
      final out = await mk(far: w.ap, near: w.sta).run();
      expect(out.ending, LinkEnding.confirmed);
      expect(w.log, ['ap apply', 'sta apply', 'ap confirm', 'sta confirm']);
      expect(ssids(), ['link-2', 'link-2']);
    });

    test('تردّدٌ خارج قائمة مسح المحطّة: المحطّة (البعيدة) تُوسَّع قائمتها أوّلاً — والوصلة لا تنقطع عندها — ثمّ ينتقل جهاز البثّ', () async {
      use(rosLink());
      final out = await mk(far: w.sta, near: w.ap, t: const LinkTarget(freqMhz: 5700)).run();
      expect(out.ending, LinkEnding.confirmed);
      expect([w.ap.cfg['frequency'], w.sta.cfg['scan-list']], ['5700', '5400-5600,5700']);
      expect(w.linkUp, isTrue);
    });

    test('رفض الطرف البعيد ⇒ لم يُغيَّر شيء، والقريب لم يُلمس', () async {
      use(rosLink());
      w.sta.applyFails = RadioEditException('رفض الجهاز التعديل — لم يُغيَّر شيء: bad value', code: 'refused');
      final out = await mk(far: w.sta, near: w.ap).run();
      expect([out.ending, out.far, out.near], [LinkEnding.nothingChanged, DeviceChangesApi.failed, DeviceChangesApi.failed]);
      expect(out.note, contains('bad value'));
      expect(w.ap.log, isEmpty);
      expect(ssids(), ['link-1', 'link-1']);
    });

    test('🚨 رفض الطرف القريب والبعيد تغيّر: لا يُوصَل (الوصلة مقطوعة) ⇒ يعود وحده عند موعده، ويُتحقّق بقراءته', () async {
      use(rosLink());
      w.ap.applyFails = RadioEditException('رفض الجهاز التعديل — لم يُغيَّر شيء: no', code: 'refused');
      final out = await mk(far: w.sta, near: w.ap).run();
      expect([out.ending, out.far, out.near], [LinkEnding.nearRefused, DeviceChangesApi.autoReverted, DeviceChangesApi.failed]);
      expect(w.log, ['sta apply', 'ap apply', 'sta auto-revert']);
      expect(ssids(), ['link-1', 'link-1']);
      expect(w.linkUp, isTrue);
      expect(elapsed(), inInclusiveRange(240 + 12, 240 + 18), reason: 'موعد البعيد ثمّ زمن الارتباط');
    });

    test('رفض القريب والبعيد يُوصَل بغير الوصلة ⇒ يُرجَع فوراً ولا يُنتظر موعده', () async {
      use(rosLink(staViaLink: false));
      w.ap.applyFails = RadioEditException('رفض', code: 'refused');
      final out = await mk(far: w.sta, near: w.ap).run();
      expect([out.ending, out.far, out.near], [LinkEnding.nearRefused, DeviceChangesApi.reverted, DeviceChangesApi.failed]);
      expect(w.log, ['sta apply', 'ap apply', 'sta revert']);
      expect(elapsed(), lessThan(10));
      expect(ssids(), ['link-1', 'link-1']);
    });

    test('🚨 لم تعد الوصلة بالإعداد الجديد ⇒ لا تثبيت: القريب يُرجَع الآن، والبعيد يعود وحده، فتعود الوصلة كما كانت', () async {
      use(rosLink());
      w.blocked = (a, s) => a['ssid'] == 'link-2'; // الإعداد الجديد لا تقوم به وصلة
      final out = await mk(far: w.sta, near: w.ap).run();
      expect([out.ending, out.far, out.near], [LinkEnding.linkNotBack, DeviceChangesApi.autoReverted, DeviceChangesApi.reverted]);
      expect(w.log, ['sta apply', 'ap apply', 'ap revert', 'sta auto-revert']);
      expect(w.log.where((l) => l.contains('confirm')), isEmpty);
      expect(ssids(), ['link-1', 'link-1']);
      expect(w.linkUp, isTrue);
      // أُرجع القريب قبل موعد البعيد بهامش التثبيت — لا بعده
      expect(stages, [LinkStage.farApply, LinkStage.nearApply, LinkStage.waitLink, LinkStage.undo]);
    });

    test('🚨 الطرفان يُوصَلان بغير الوصلة (سلكيّاً): قراءتهما لا تعني أنّ الوصلة قامت — لا تثبيت قبل أن يرى جهاز البثّ محطّته', () async {
      use(rosLink(staViaLink: false));
      final out = await mk(far: w.sta, near: w.ap).run();
      expect(out.ending, LinkEnding.confirmed);
      expect(elapsed(), 15, reason: 'الارتباط بعد ١٢ ث — لا عند أوّل قراءةٍ للطرفين');
      // ووصلةٌ لا تقوم بالإعداد الجديد: يُرجَع الطرفان فوراً (كلاهما يُوصَل) ولا يُثبَّت شيء
      use(rosLink(staViaLink: false));
      final r = mk(far: w.sta, near: w.ap);
      w.blocked = (a, s) => a['ssid'] == 'link-2';
      final bad = await r.run();
      expect([bad.ending, bad.far, bad.near], [LinkEnding.linkNotBack, DeviceChangesApi.reverted, DeviceChangesApi.reverted]);
      expect(w.log.where((l) => l.contains('confirm')), isEmpty);
      expect(ssids(), ['link-1', 'link-1']);
    });

    test('طرفٌ لم يعد مسلَّحاً والآخر يُوصَل ⇒ لا يُنتظر آخر المهلة: يُرجَع الآخر حالاً', () async {
      use(rosLink(staViaLink: false));
      final r = mk(far: w.sta, near: w.ap);
      w.blocked = (a, s) => a['ssid'] == 'link-2';
      at[6] = () {
        w.ap.cfg.addAll(w.ap.armed!.undo);
        w.ap.armed = null;
        w.recompute();
      };
      final out = await r.run();
      expect([out.ending, out.far], [LinkEnding.linkNotBack, DeviceChangesApi.reverted]);
      expect(elapsed(), lessThan(20));
    });

    test('ارتباطٌ بطيء لكنّه قبل نهاية المهلة ⇒ يُثبَّت', () async {
      use(rosLink());
      final r = mk(far: w.sta, near: w.ap);
      w.assocSeconds = 150;
      final out = await r.run();
      expect(out.ending, LinkEnding.confirmed);
      expect(elapsed(), inInclusiveRange(150, 160));
    });

    test('طرفٌ لم يعد مسلَّحاً أثناء الانتظار (أرجعه غيرنا) ⇒ لا تثبيت، ويرجع الآخر', () async {
      use(rosLink());
      final r = mk(far: w.sta, near: w.ap);
      w.blocked = (a, s) => a['ssid'] == 'link-2'; // لا وصلة بالإعداد الجديد في الأثناء
      at[6] = () {
        w.ap.cfg.addAll(w.ap.armed!.undo);
        w.ap.armed = null;
        w.recompute();
      };
      final out = await r.run();
      expect(out.ending, LinkEnding.linkNotBack);
      expect(w.log.where((l) => l.contains('confirm')), isEmpty);
      expect(ssids(), ['link-1', 'link-1']);
      expect(elapsed(), lessThan(240 + 20));
    });

    test('🚨 «ثبّت» البعيد سبقته مهلته ⇒ القريب يُرجَع ولا يبقى على الجديد وحده', () async {
      use(rosLink());
      w.sta.confirmExpires = true;
      final out = await mk(far: w.sta, near: w.ap).run();
      expect([out.ending, out.far, out.near], [LinkEnding.farNotConfirmed, DeviceChangesApi.autoReverted, DeviceChangesApi.reverted]);
      expect(w.log, ['sta apply', 'ap apply', 'sta confirm', 'ap revert']);
      expect(ssids(), ['link-1', 'link-1']);
    });

    test('🚨 «ثبّت» البعيد وصله وضاع ردّه ⇒ يُقرأ: غير مسلَّحٍ وعلى الجديد = ثُبّت ⇒ يُثبَّت القريب', () async {
      use(rosLink());
      w.sta.confirmReplyLost = true;
      final out = await mk(far: w.sta, near: w.ap).run();
      expect(out.ending, LinkEnding.confirmed);
      expect(stages.contains(LinkStage.settle), isTrue);
      expect(w.log, ['sta apply', 'ap apply', 'sta confirm', 'ap confirm']);
      expect(ssids(), ['link-2', 'link-2']);
      expect([w.ap.armed, w.sta.armed], [null, null]);
    });

    test('«ثبّت» البعيد تعذّر والبعيد ما زال مسلَّحاً حين عاد ⇒ يُعاد «ثبّت» وينجح', () async {
      use(rosLink());
      w.sta.onConfirm = () => w.sta.down = true;
      at[30] = () => w.sta.down = false;
      final out = await mk(far: w.sta, near: w.ap).run();
      expect(out.ending, LinkEnding.confirmed);
      expect(w.log, ['sta apply', 'ap apply', 'sta confirm', 'sta confirm', 'ap confirm']);
    });

    test('«ثبّت» البعيد تعذّر ثمّ عاد البعيد بعد موعده على القديم ⇒ القريب يُرجَع', () async {
      use(rosLink());
      w.sta.onConfirm = () => w.sta.down = true;
      at[250] = () => w.sta.down = false; // بعد موعده (٢٤٠ ث): رجع وحده
      final out = await mk(far: w.sta, near: w.ap).run();
      expect([out.ending, out.far, out.near], [LinkEnding.farNotConfirmed, DeviceChangesApi.autoReverted, DeviceChangesApi.reverted]);
      expect(ssids(), ['link-1', 'link-1']);
    });

    test('🚨 «ثبّت» البعيد تعذّر والبعيد يُوصَل بغير الوصلة ثمّ قُرئ بعد موعده على القديم ⇒ لا يُثبَّت القريب على الجديد وحده', () async {
      use(rosLink(staViaLink: false));
      w.sta.onConfirm = () => w.sta.down = true;
      at[245] = () => w.sta.down = false; // بعد موعده (٢٤٠ ث): رجع وحده، ويُقرأ مباشرةً
      final out = await mk(far: w.sta, near: w.ap).run();
      expect([out.ending, out.far, out.near], [LinkEnding.farNotConfirmed, DeviceChangesApi.autoReverted, DeviceChangesApi.reverted]);
      expect(ssids(), ['link-1', 'link-1']);
      expect(w.log.where((l) => l == 'ap confirm'), isEmpty);
    });

    test('🚨 «ثبّت» البعيد وصله وضاع ردّه ثمّ غاب البعيد حتى فات هامشه: القريب أُرجع — ثمّ قُرئ البعيد مثبَّتاً على الجديد ⇒ تُطبَّق خطّة القريب من جديد فتعود الوصلة', () async {
      use(rosLink(staViaLink: false));
      w.sta.confirmReplyLost = true;
      at[18] = () => w.sta.down = true;
      at[330] = () => w.sta.down = false;
      final out = await mk(far: w.sta, near: w.ap).run();
      expect([out.ending, out.far, out.near], [LinkEnding.confirmed, DeviceChangesApi.confirmed, DeviceChangesApi.confirmed]);
      expect(w.log, ['sta apply', 'ap apply', 'sta confirm', 'ap revert', 'ap confirm', 'ap apply', 'ap confirm']);
      expect(ssids(), ['link-2', 'link-2']);
      expect([w.ap.armed, w.sta.armed, w.linkUp], [null, null, true]);
    });

    test('البعيد وُجد مثبَّتاً على الجديد (ثبّته غيرنا) والقريب رفض خطّته ⇒ «mismatch» لا «عاد البعيد»', () async {
      use(rosLink(staViaLink: false));
      w.ap.applyFails = RadioEditException('رفض', code: 'refused');
      // إرجاع البعيد يتعذّر أوّل مرّة، وقبل المحاولة التالية يثبّته غيرنا (هاتفٌ آخر): تسليحه يزول وإعداده الجديد باقٍ
      w.sta.revertFails = RadioEditException('تعذّر', code: 'net');
      at[3] = () => w.sta.armed = null;
      final out = await mk(far: w.sta, near: w.ap).run();
      expect([out.ending, out.far, out.near], [LinkEnding.mismatch, DeviceChangesApi.confirmed, DeviceChangesApi.failed]);
      expect(ssids(), ['link-1', 'link-2']);
    });

    test('🚨 لم يُعرف مآل البعيد (لم يُقرأ حتى بعد موعده وهامشه) ⇒ «unknown»: القريب يُرجَع ليكون حاله معلوماً، والبعيد «lost»', () async {
      use(rosLink());
      w.sta.onConfirm = () => w.sta.down = true;
      final out = await mk(far: w.sta, near: w.ap).run();
      expect([out.ending, out.far, out.near], [LinkEnding.unknown, DeviceChangesApi.lost, DeviceChangesApi.reverted]);
      expect(w.ap.cfg['ssid'], 'link-1');
      // انتُظر موعد البعيد وهامشه، ثمّ — بعد إرجاع القريب — هامشٌ آخر لتعود الوصلة بالإعداد السابق
      expect(elapsed(), inInclusiveRange(240 + 75 + 75, 240 + 75 + 75 + 9));
    });

    test('🚨 البعيد ثُبّت و«ثبّت» القريب سبقته مهلته ⇒ تُطبَّق خطّة القريب من جديد وتُنتظر الوصلة ثمّ يُثبَّت', () async {
      use(rosLink());
      w.ap.confirmExpires = true;
      final out = await mk(far: w.sta, near: w.ap).run();
      expect(out.ending, LinkEnding.confirmed);
      expect(w.log, ['sta apply', 'ap apply', 'sta confirm', 'ap confirm', 'ap apply', 'ap confirm']);
      expect(ssids(), ['link-2', 'link-2']);
      expect([w.ap.armed, w.linkUp], [null, true]);
    });

    test('البعيد ثُبّت والقريب عاد لقديمه ولم يقبل الخطّة من جديد ⇒ «mismatch» يُقال كما هو: البعيد «confirmed» والقريب «auto_reverted»', () async {
      use(rosLink());
      w.ap.confirmExpires = true;
      w.ap.onConfirm = () => w.ap.applyFails = RadioEditException('رفض', code: 'refused');
      final out = await mk(far: w.sta, near: w.ap).run();
      expect([out.ending, out.far, out.near, out.ok], [LinkEnding.mismatch, DeviceChangesApi.confirmed, DeviceChangesApi.autoReverted, false]);
      expect(ssids(), ['link-1', 'link-2']);
    });

    test('«ثبّت» القريب وصله وضاع ردّه ⇒ يُقرأ: على الجديد وغير مسلَّح = ثُبّت', () async {
      use(rosLink());
      w.ap.confirmReplyLost = true;
      final out = await mk(far: w.sta, near: w.ap).run();
      expect(out.ending, LinkEnding.confirmed);
      expect(w.ap.log, ['apply', 'confirm'], reason: 'لا تطبيق ثانٍ');
    });

    test('يوبيكويتي: كلّ طرفٍ بمهلة جهازه؛ والقريب ميكروتك أمام بعيدٍ يوبيكويتي يأخذ مهلة البعيد وهامش إعادة تشغيله', () async {
      use(airLink());
      final out = await mk(far: w.sta, near: w.ap).run();
      expect(out.ending, LinkEnding.confirmed);
      expect(w.sta.windows, [const Duration(seconds: 180)]);
      expect(w.ap.windows, [const Duration(seconds: 180)]);
      // مختلط: المحطّة البعيدة يوبيكويتي والقريب ميكروتك
      final x = rosLink();
      x.sta = SimEnd(x, 'sta', isAp: false, viaLink: true, kind: RadioEditKind.airOs, cfg: {
        RadioEditPlanner.airSsid: 'link-1',
        RadioEditPlanner.airChanbw: '20',
        RadioEditPlanner.airFreq: '5500',
        RadioEditPlanner.airScanStatus: 'disabled',
        RadioEditPlanner.airScanChannels: '',
      });
      final r = LinkEditRunner(
        far: x.sta,
        near: x.ap,
        farNow: x.sta.state,
        nearNow: x.ap.state,
        farPlan: const RadioPlan(kind: RadioEditKind.airOs, iface: 'ath0', set: {}, undo: {}, lines: []),
        nearPlan: const RadioPlan(kind: RadioEditKind.routerOs, iface: 'wlan1', set: {}, undo: {}, lines: []),
      );
      expect([r.farUndoAfter, r.nearUndoAfter], [const Duration(seconds: 180), const Duration(seconds: 180 + 150 + 45)]);
    });

    test('«على خطّته» يُقارن ما كُتب بما يُقرأ بلا اعتبارٍ لحالة الحرف ولا للفراغ', () {
      final w2 = rosLink();
      const plan = RadioPlan(kind: RadioEditKind.routerOs, iface: 'wlan1', set: {'channel-width': '20/40mhz-Ce', 'ssid': 'x'}, undo: {}, lines: []);
      w2.ap.cfg.addAll({'channel-width': '20/40MHz-ce ', 'ssid': 'x'});
      expect(LinkEditRunner.onPlan(w2.ap.state, plan), isTrue);
      w2.ap.cfg['ssid'] = 'y';
      expect(LinkEditRunner.onPlan(w2.ap.state, plan), isFalse);
    });
  });
}

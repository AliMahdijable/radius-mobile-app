import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'device_image_bdcom_catalog.dart';
import 'device_image_bounds.dart';
import 'device_image_cdata_catalog.dart';
import 'device_image_hsgq_catalog.dart';
import 'device_image_huawei_catalog.dart';
import 'device_image_olt_catalog.dart';
import 'device_image_ruijie_catalog.dart';
import 'device_image_ubnt_catalog.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';

import '../../../api/olt_profile.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import 'brand_badge.dart';

/// صورة الجهاز الفعليّة بدل شارة العلامة التجاريّة.
///
/// الأسماء في `assets/devices-images/` غير منتظمة: مسافات و`+`
/// وشرطات وحالات أحرف مختلطة («CCR2116-12G-4S+.webp» · «rocket m5.png»
/// · «LHG 60G.webp»). والموديل الذي يكتبه المدير في النموذج حرّ تماماً.
/// لذلك المطابقة تجري على مفتاح **مُطبَّع**: حروف وأرقام فقط، بلا
/// حالة ولا فواصل.
///
/// ⚠️ الترتيب من الأطول إلى الأقصر مقصود: «CCR2004-16G-2S+PC» يحوي
/// «CCR2004-16G-2S+» كسابقة، فالبحث من الأقصر كان سيلتقط الخطأ ويُظهر
/// صورة جهاز آخر — وهي أسوأ من لا صورة، لأنّها تبدو صحيحة.
class DeviceImage extends StatelessWidget {
  const DeviceImage({
    super.key,
    required this.brand,
    required this.model,
    this.size = 44,
  });

  final String brand;
  final String? model;
  final double size;

  /// الاسم التجاري ← اسم اللوحة.
  ///
  /// ⚠️ ميكروتك تُسمّي الجهاز الواحد باسمين: **اسم لوحة** (RB912UAG-5HPnD-OUT)
  /// و**اسم تجاري** (BaseBox 5). و`board-name` في RouterOS يُرجع أحدهما
  /// بحسب الطراز والإصدار — فالجهاز نفسه قد يُبلّغ باسم لا يُطابق ملفّ
  /// الصورة رغم أنّه هو هو. (أكّده المستخدم: BaseBox 5 = RB912)
  ///
  /// الأسماء هنا مقتصرة على ما يقابل صورةً موجودة فعلاً — لا نُضيف
  /// مرادفاً لطراز لا صورة له، فذلك يُوهم بالتغطية.
  static const Map<String, String> _aliases = {
    // ميكروتك — لاسلكيّات
    'basebox5': 'rb912uag5hpndout',
    'basebox': 'rb912uag5hpndout',
    'sxtsq5ac': 'rbsxtsqg5acd',
    'sxtsqlite5': 'rbsxtsq5nd',
    'sxtsqlite2': 'rbsxtsq2nd',
    'sxtsq5nd': 'rbsxtsq5nd',
    'sxtsq2nd': 'rbsxtsq2nd',
    'sxt5achpsa': 'rbsxtg5hpacdsa',
    // أكّده المستخدم: SXT SA5 = RBSXTG-5HPacD-SA
    'sxtsa5': 'rbsxtg5hpacdsa',
    'sxtsa5ac': 'rbsxtg5hpacdsa',
    'sxtg5hpacdsa': 'rbsxtg5hpacdsa',
    'lhg5': 'rblhg5nd',
    'lhgxl5': 'rblhg5hpndxl',
    'ldf5': 'rbldf5nd',
    'groove52ac': 'rbgroovega52hpacn',
    'groovea52hpn': 'rbgroovea52hpn',
    'groove52hpn': 'rbgroove52hpn',
    'omnitik5poeac': 'rbomnitikpg5hacd',
    'mantbox212s': 'rb911g2hpnd12s',
    'hexpoe': 'rb960pgspb',
    // يوبيكويتي — `platform` في mca-status يُرجع الاسم التجاري.
    //
    // ⚠️ عائلات M2 وM5 تشترك في الهيكل نفسه (أكّده المستخدم: «nano m2,
    // m5 نفس الشكل»)، فتُشير إلى الصورة ذاتها. الفرق نطاق التردّد لا
    // الشكل، والصورة تُعرّف الجهاز بصريّاً لا تُوثّق مواصفاته.
    'nanostationm5': 'nanom52',
    'nanostationm2': 'nanom52',
    'nanostationloco m5': 'nanom52',
    'nanostationlocom5': 'nanom52',
    'nanostationlocom2': 'nanom52',
    'locom5': 'nanom52',
    'locom2': 'nanom52',
    'nano5': 'nanom52',
    'nanom5': 'nanom52',
    'nanom2': 'nanom52',
    'nanobridgem5': 'nanobridgem5',
    'nanobridgem2': 'nanobridgem5',
    'nanobridge': 'nanobridgem5',
    'rocketm2': 'rocketm5',
    'rocket5': 'rocketm5',
    'rocketm5': 'rocketm5',
    'powerbeam': 'powerbeamm5',
    'powerbeam5ac': 'powerbeamm5',
    'powerbeamm2': 'powerbeamm5',
    'pb5ac': 'powerbeamm5',
    // الكشف التلقائيّ يكتب `sysDescr` كما هي: «MIMOSA C5c».
    'mimosac5c': 'c5cptmphero',
    'airspanc5c': 'c5cptmphero',
    'c5c': 'c5cptmphero',
    // ٢٤ أكتوبر (المالك: «912 6GH هواي اجهزه موجوده صورها») — أسماءٌ يكتبها الوكلاء فعلاً (admin_devices)
    // لصورٍ موجودة. ميكروتك:
    // BaseBox 6 / RB912UAG-6HPnD = لوحة RB912 نفسها بنطاق 6GHz وبالهيكل نفسه تماماً كـBaseBox 5.
    'rb912uag6hpnd': 'rb912uag5hpndout',
    'rb912uag6hpndout': 'rb912uag5hpndout',
    'basebox6': 'rb912uag5hpndout',
    'rb912basebox5': 'rb912uag5hpndout',
    'r912': 'rb912uag5hpndout',
    'rb3011uias': 'rb3011uiasrm',
    'rb3011': 'rb3011uiasrm',
    '3011': 'rb3011uiasrm',
    'rb2011uias': 'rb2011uiasrm',
    'rb2011il': 'rb2011ilrm',
    'rb2011': 'rb2011uiasrm',
    '2011': 'rb2011uiasrm',
    'crs12524g1s': 'crs12524g1sin',
    'ccr10098g1s1s': 'ccr10098g1s',
    'powerboxpro': 'rb960pgspb',
    'rb5009': 'rb5009ugsin',
    '5009': 'rb5009ugsin',
    // أرقامٌ وحدها: أكثر طرازٍ يحملها عند الوكلاء.
    '2004': 'ccr200416g2s',
    '1036': 'ccr103612g4s',
    '1016': 'ccr101612g',
    'crs326': 'crs32624g2sin',
    '326': 'crs32624g2sin',
    // يوبيكويتي:
    'liteapac': 'lap120',
    'lightapac': 'lap120',
    'liteap': 'lap120',
    'nanobeamm5': 'nanobeamm516',
    'nanobeam': 'nanobeam5ac',
    'litebeam': 'litebeam5ac',
    'lbe': 'litebeam5ac',
    'nanostation': 'nanom52',
    'airbiber4x': 'ubiquitiairfiber4x',
    'airfiber4x': 'ubiquitiairfiber4x',
    'airfibre11x': 'af11fx',
    'airfiber11x': 'af11fx',
    // ٢٧ أكتوبر (المالك: «صور ٩٢١gs و صور بور بوكس ماكو واصدارات اجهزه لنكات مال ٦ جي هم ماكو») — الرموز من
    // صفحة كلّ طرازٍ في mikrotik.com (حقل Product code)، والمكتوب عند الوكلاء من admin_devices.
    // PowerBox = RB750P-PBr2 (لا PowerBox Pro = RB960PGS-PB).
    'powerbox': 'rb750ppbr2',
    'rb750ppb': 'rb750ppbr2',
    // لوحة RB921GS-5HPacD لا تأتي إلّا في mANTBox 15s/19s، وهما بالهيكل القطاعيّ نفسه؛ «r2» والرقم وحده كما يكتبهما
    // الوكلاء ⇒ 19s.
    'rb921gs5hpacdr2': 'rb921gs5hpacd19s',
    'rb921gs5hpacd': 'rb921gs5hpacd19s',
    'rb921gs': 'rb921gs5hpacd19s',
    '921': 'rb921gs5hpacd19s',
    'mantbox19s': 'rb921gs5hpacd19s',
    'mantbox19': 'rb921gs5hpacd19s',
    'mantbox': 'rb921gs5hpacd19s',
    'mantbox15s': 'rb921gs5hpacd15s',
    'mantbox15': 'rb921gs5hpacd15s',
    // 60 GHz: كلّ «Wireless Wire» زوجٌ من وحدةٍ لها صورة — Dish = LHG 60G، Cube = Cube 60G ac، Cube Pro = Cube 60Pro ac،
    // وWireless Wire وحده = وحدتا wAP 60G. وwAP 60G AP بصورة wAP 60G نفسها (الصورتان الرسميّتان متطابقتان بكسلاً).
    'lhg60': 'lhg60g',
    'rblhgg60ad': 'lhg60g',
    'rblhgg60adkit': 'lhg60g',
    'wirelesswiredish': 'lhg60g',
    'cube60pro': 'cube60proac',
    'cubeg5ac60ay': 'cube60proac',
    'cubeg5ac60aypair': 'cube60proac',
    'wirelesswirecubepro': 'cube60proac',
    'cube60g': 'cube60gac',
    'cubeg5ac60ad': 'cube60gac',
    'cubeg5ac60adpair': 'cube60gac',
    'wirelesswirecube': 'cube60gac',
    'rbwapg60ad': 'wap60g',
    'rbwapg60ada': 'wap60g',
    'wap60gap': 'wap60g',
    'rbwapg60adkit': 'wap60g',
    'wirelesswire': 'wap60g',
    'rbwapg60adsa': 'wap60gx3ap',
    'nray': 'wirelesswirenray',
    'nray60g': 'wirelesswirenray',
    'nrayg60ad': 'wirelesswirenray',
    'nrayg60adpair': 'wirelesswirenray',
    // SwOS يُبلّغ «CSS610-1Gi-7R-2S+» بلا OUT، واسمه التجاريّ netPower Lite 7R (صفحة mikrotik.com: Product code
    // CSS610-1Gi-7R-2S+OUT · SwitchOS Lite).
    'css6101gi7r2s': 'css6101gi7r2sout',
    'netpowerlite7r': 'css6101gi7r2sout',
  };

  /// أسماءٌ عربيّة يكتبها الوكلاء للطراز («بوربيم»، «لايت بيم») — تُترجَم قبل التطبيع، وإلّا سقطت حروفها كلّها
  /// (المفتاح لاتينيّ) فلا صورة. الأطول أوّلاً.
  static const List<(String, String)> _arabicNames = [
    ('نانو ستيشن', 'nanostation'),
    ('نانوستيشن', 'nanostation'),
    ('نانو بيم', 'nanobeam'),
    ('نانوبيم', 'nanobeam'),
    ('لايت بيم', 'litebeam'),
    ('لايتبيم', 'litebeam'),
    ('باور بيم', 'powerbeam'),
    ('باوربيم', 'powerbeam'),
    ('بور بيم', 'powerbeam'),
    ('بوربيم', 'powerbeam'),
    ('لايت اب', 'liteap'),
    ('لايت آب', 'liteap'),
    ('باور بوكس برو', 'powerboxpro'),
    ('بور بوكس برو', 'powerboxpro'),
    ('باور بوكس', 'powerbox'),
    ('باوربوكس', 'powerbox'),
    ('بور بوكس', 'powerbox'),
    ('بوربوكس', 'powerbox'),
    ('مانت بوكس', 'mantbox'),
    ('مانتبوكس', 'mantbox'),
    ('روكيت', 'rocket'),
    ('روكت', 'rocket'),
    ('الشعار', 'loco'),
  ];

  static String _latinName(String model) {
    // «CSS610-1Gi-7R-2S+ SwOS v2.21» (وصف SNMP لـSwOS يُحفظ طرازاً) — الإصدار ليس من الطراز.
    var m = model.replaceAll(RegExp(r'\s+'), ' ').replaceFirst(RegExp(r' SwOS\b.*$', caseSensitive: false), '').trim();
    for (final (ar, en) in _arabicNames) {
      m = m.replaceAll(ar, en);
    }
    return m;
  }

  /// مفتاح مُطبَّع: حروف وأرقام لاتينيّة فقط.
  /// مدخلات الكتالوج مرتّبةً تنازليّاً بالطول — تُبنى مرّةً عند أوّل
  /// استعمال. بلا الترتيب يفوز `af24` على `af24hd` فتظهر صورة الجهاز
  /// المجاور وهي تبدو صحيحة.
  /// كتالوج روجي مرتّباً بالطول — للسبب نفسه: بلا الترتيب يفوز
  /// `nbs3200` على `nbs320024gt4xs`.
  static final List<MapEntry<String, String>> _ruijieByLength =
      kRuijieCatalog.entries.toList()
        ..sort((a, b) => b.key.length.compareTo(a.key.length));

  /// وكتالوج الأولتيات كذلك: بلا الترتيب يفوز `fd1608s` على
  /// `fd1608sb1` فتظهر مراجعةٌ أخرى من العتاد نفسه.
  static final List<MapEntry<String, String>> _oltByLength =
      kOltCatalog.entries.toList()
        ..sort((a, b) => b.key.length.compareTo(a.key.length));

  static final List<MapEntry<String, String>> _catByLength =
      kUbntCatalog.entries.toList()
        ..sort((a, b) => b.key.length.compareTo(a.key.length));

  static String _key(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// اسم ملفّ الصورة الموافق للموديل، أو null.
  ///
  /// مكشوفة للاختبار: المطابقة بالسابقة سهلة الانزلاق إلى جهاز مجاور.
  /// ملفّات علامة Ubiquiti — **تعداد صريح لا تخمين ببادئة**.
  ///
  /// ⚠️ كانت البوّابة تخمّن العلامة من بادئة اسم الملفّ (ccr/crs/rb/…)،
  /// فأسقطت ما لا يبدأ بها: صور LHG الثلاث (LHG 60G · LHG-5axD ·
  /// LHG-5axD-XL) وهي ميكروتك، فرُفضت على أجهزة ميكروتك ولم تظهر رغم
  /// وجودها. (بلاغ المستخدم: «LHG لا تأخذ صورة»)
  ///
  /// التعداد أطول لكنّه لا يكذب: ما ليس هنا فهو ميكروتك، والمجموعة
  /// تُراجَع مع أيّ صورة جديدة تُضاف.
  static const _ubntFiles = <String>{
    // ٢٠٢٦-٠٩-٢٨ — سويتشات EdgeSwitch. بلا إدراجها هنا تُرفض الصورة
    // على جهازٍ علامته `ubnt` رغم وجود الملفّ، كما حدث مع LHG وC5c.
    'ES-24-250W.png',
    '5x airfiber.png',
    'AirFIBER 5 af-5.png',
    'nanobridge m5.png',
    'nano m5-2.png',
    'powerbeam M5.webp',
    'rocket m5.png',
    'ubiquiti-airfiber-4x.png',
    'ubiquiti-airfiber-af24hd.png',
    // ٢٧ أكتوبر — Wave Long-Range غائبٌ عن قاعدة بصمات Ubiquiti فلا يحصده المولِّد: الصورة من صفحته الرسميّة
    // (techspecs.ui.com/uisp/wireless/wave-lr، خدمة صورهم).
    'Wave-LR.png',
  };

  /// ملفّات ميموزا.
  ///
  /// 🐛 بلاغ ٢٠٢٦-٠٩-٠٢: «الصورة ما تظهر، وهي موجودة ضمن الصور».
  /// و`c5c-ptmp-hero.png` كان مُدرَجاً في تعداد Ubiquiti — والـC5c
  /// منتَج **ميموزا**. فالبوّابة تطلب علامة `ubnt` وتجد `mimosa`
  /// فتُسقط الصورة، والملفّ موجودٌ طوال الوقت.
  static const _mimosaFiles = <String>{
    'c5c-ptmp-hero.png',
  };

  // صور عائلات Catalyst الرسمية؛ أطول اسم أولاً لمنع خلط CX وC.
  static const _ciscoFiles = <String>{
    'WS-C2960-24TC-L.png',
    'WS-C2960-24TT-L.png',
    'WS-C2960-48TC-L.webp',
    'WS-C2960-48TT-L.webp',
    'WS-C2960G-24TC-L.webp',
    'WS-C2960G-48TC-L.png',
    'WS-C3750G-16TD.webp',
    // ١١ ديسمبر — طرازاتٌ مسجَّلةٌ عند الوكلاء بلا صورة (المصادر: docs/cisco-images.md).
    'WS-C2960-24TC-S.jpg',
    'WS-C2960-48TT-S.jpg',
    'WS-C2960-24LT-L.jpg',
    'WS-C3750G-48TS.webp',
    'WS-C3750E-24TD.webp',
    'WS-C3850-48T.webp',
    'WS-C2950T-24.webp',
    'Catalyst 2960-S.webp',
    'Catalyst 2960-CX.png',
    'Catalyst 2960-L.png',
    'Catalyst 2960-X.png',
    'Catalyst 3560-CX.png',
    'Catalyst 9200.png',
    'Catalyst 9300.png',
  };

  static String? _ciscoFamily(String model) {
    final m = model.toUpperCase();
    for (final family in [
      '2960-CX',
      '3560-CX',
      '2960-L',
      '2960-X',
      '2960-S',
      '9200',
      '9300'
    ]) {
      final pattern = family.replaceAll('-', r'[- ]?');
      // رقم الطراز يجب أن ينتهي هنا؛ 93000 ليس 9300، و2960XR عائلة أخرى.
      final suffix = family == '9200' || family == '9300'
          ? r'(?:L|X)?(?=[- /]|$)'
          : r'(?=[- /]|$)';
      if (RegExp(r'(?:^|[^A-Z0-9]|C)' + pattern + suffix).hasMatch(m)) {
        return family == '2960-S'
            ? 'Catalyst 2960-S.webp'
            : 'Catalyst $family.png';
      }
    }
    return null;
  }

  /// رمز طراز BDCOM كلمةً كاملة: ‏`G?P` وأربعة أرقام، ثمّ أجزاءٌ يحمل كلٌّ
  /// منها رقماً، بفاصلٍ (شرطة/مسافة/شرطة سفليّة) يُوحَّد شرطة. فـ«BDCOM
  /// P3600-04 router» ← `P3600-04`، و`GP3600-04D` يبقى `GP3600-04D` (لا
  /// يُلتقط `P3600-04` من داخله)، و`P3600-08E` لا يصير `P3600-08`.
  static final _bdcomBase = RegExp(r'G?P\d{4}');
  static final _bdcomPart = RegExp(r'^[-_ ]([A-Z0-9]*\d[A-Z0-9]*)');

  static List<String> bdcomTokens(String model) {
    final m = model.toUpperCase();
    final out = <String>[];
    for (final hit in _bdcomBase.allMatches(m)) {
      final start = hit.start;
      if (start > 0 && RegExp(r'[A-Z0-9]').hasMatch(m[start - 1])) continue;
      var end = hit.end;
      if (end < m.length && RegExp(r'[A-Z0-9]').hasMatch(m[end])) continue;
      final buf = StringBuffer(hit.group(0)!);
      while (true) {
        final p = _bdcomPart.firstMatch(m.substring(end));
        if (p == null) break;
        buf.write('-${p.group(1)}');
        end += p.group(0)!.length;
        if (end < m.length && RegExp(r'[A-Z0-9]').hasMatch(m[end])) break;
      }
      out.add(buf.toString());
    }
    return out;
  }

  /// صورة أولت BDCOM — لسجلٍّ مصنّعه BDCOM وحده (العلامة، أو سجلٌّ قديمٌ
  /// علامته vsol/other وطرازه يقول BDCOM)، وبمطابقةٍ تامّةٍ للرمز. لا صورة
  /// BDCOM لأيّ VSOL لمجرّد تشابه النصّ.
  static String? bdcomAssetFor(String? model, {String? brand}) {
    if (model == null || model.trim().isEmpty) return null;
    final b = (brand == null || brand.trim().isEmpty) ? 'other' : brand;
    if (OltProfile.fromRecord(brand: b, model: model).vendor != OltVendor.bdcom) {
      return null;
    }
    for (final t in bdcomTokens(model)) {
      final f = kBdcomCatalog[t];
      if (f != null) return f;
    }
    return null;
  }

  /// رموز طراز HSGQ من نصٍّ حرّ: كلماتٌ تجمع حرفاً ورقماً بعد إسقاط «HSGQ» (بادئةً أو كلمة) — «HSGQ-XE04R» و«HSGQ
  /// XE04R» و«HSGQXE04R» ← `XE04R`. والمطابقة بعدها تامّةٌ في الكتالوج: ‏`XE04RD` لا يصير `XE04R`.
  static List<String> hsgqTokens(String model) {
    final out = <String>[];
    for (final w in model.toUpperCase().split(RegExp(r'[^A-Z0-9]+'))) {
      final t = w.startsWith('HSGQ') ? w.substring(4) : w;
      if (t.length >= 3 && RegExp(r'\d').hasMatch(t) && RegExp(r'[A-Z]').hasMatch(t)) out.add(t);
    }
    return out;
  }

  /// صورة أولت HSGQ — لسجلٍّ مصنّعه HSGQ وحده (العلامة، أو vsol/other وطرازه يقول HSGQ)، وبمطابقةٍ تامّةٍ للرمز.
  static String? hsgqAssetFor(String? model, {String? brand}) {
    if (model == null || model.trim().isEmpty) return null;
    final b = (brand == null || brand.trim().isEmpty) ? 'other' : brand;
    if (OltProfile.fromRecord(brand: b, model: model).vendor != OltVendor.hsgq) return null;
    for (final t in hsgqTokens(model)) {
      final f = kHsgqCatalog[t];
      if (f != null) return f;
    }
    return null;
  }

  /// صورة أولت C-Data — لسجلٍّ مصنّعه C-Data وحده (العلامة `cdata`، أو vsol/other وطرازه أو اسمه يقول C-Data/FD1xxx):
  /// طرازٌ له صورةٌ رسميّة في كتالوج الأولتيات (‏FD1304S-B2 …) أو في [kCdataCatalog] بمطابقةٍ تامّةٍ لكلمة، وإلّا صورة
  /// العائلة المقاربة [kCdataFamilyPhoto] — بقرار المالك (٢٩ أكتوبر: «الصورة اي شي شبيه او مقارب اله»)، لأنّ الأولت لا
  /// يُبلّغ طرازه.
  static String? cdataAssetFor(String? model, {String? brand}) {
    final b = (brand == null || brand.trim().isEmpty) ? 'other' : brand;
    if (OltProfile.fromRecord(brand: b, model: model).vendor != OltVendor.cdata) return null;
    for (final w in (model ?? '').split(RegExp(r'[\s,;()]+'))) {
      final k = _key(w).replaceFirst(RegExp(r'^cdata'), '');
      if (k.isEmpty) continue;
      final official = kOltCatalog[k];
      if (official != null && official.startsWith('olt/FD')) return official;
      final own = kCdataCatalog[k.toUpperCase()];
      if (own != null) return own;
    }
    return kCdataFamilyPhoto;
  }

  /// رمز طراز هواوي كلمةً كاملة: ‏`MA56xxT` و`MA5800-Xn` (الفاصل شرطةٌ أو مسافةٌ أو شرطةٌ سفليّة أو لا شيء) —
  /// «SmartAX MA5608T R017» ← `MA5608T`، و«MA5800 X2» و«MA5800X2» ← `MA5800-X2`. لا يُلتقط من داخل كلمةٍ أطول
  /// (‏EA5800-X2 ليس MA5800-X2)، ولا يصير MA5600T (اسم العائلة) طرازاً منها.
  static final _huaweiModel = RegExp(r'(?<![A-Z0-9])(MA\d{4}T|MA5800[-_ ]?X\d{1,2})(?![A-Z0-9])');

  static List<String> huaweiTokens(String model) => [
        for (final m in _huaweiModel.allMatches(model.toUpperCase()))
          m.group(1)!.replaceFirst(RegExp(r'^MA5800[-_ ]?X'), 'MA5800-X'),
      ];

  /// صورة بدالة هواوي — لسجلٍّ مصنّعه هواوي وحده (العلامة، أو other وطرازه أو اسمه يقول هواوي)، وبمطابقةٍ تامّةٍ للرمز
  /// كـ[bdcomAssetFor]. ما ليس في [kHuaweiCatalog] يبقى بشارة «HW».
  static String? huaweiAssetFor(String? model, {String? brand}) {
    if (model == null || model.trim().isEmpty) return null;
    final b = (brand == null || brand.trim().isEmpty) ? 'other' : brand;
    if (OltProfile.fromRecord(brand: b, model: model).vendor != OltVendor.huawei) return null;
    for (final t in huaweiTokens(model)) {
      final f = kHuaweiCatalog[t];
      if (f != null) return f;
    }
    return null;
  }

  static String? assetFor(String? model, {String? brand}) {
    // C-Data أوّلاً: صورة طرازه أو صورة العائلة — ولو بلا طراز (الأولت لا يُبلّغه).
    final cd = cdataAssetFor(model, brand: brand);
    if (cd != null) return cd;
    if (model == null) return null;
    final bd = bdcomAssetFor(model, brand: brand);
    if (bd != null) return bd;
    final hs = hsgqAssetFor(model, brand: brand);
    if (hs != null) return hs;
    final hw = huaweiAssetFor(model, brand: brand);
    if (hw != null) return hw;
    if (brand == null || brand.isEmpty || brand.toLowerCase() == 'cisco') {
      final cisco = _ciscoFamily(model);
      if (cisco != null) return cisco;
    }
    final k = _key(_latinName(model));
    if (k.isEmpty) return null;
    // المرادف أوّلاً: يُترجم الاسم التجاري إلى اسم اللوحة ثمّ يُطابَق
    // كما لو كُتب اسم اللوحة مباشرةً.
    final k2 = _aliases[k] ?? k;

    // مطابقة تامّة — أدقّ ما يمكن.
    final exact = _byKey[k2];
    if (exact != null) return _gate(exact, brand);
    // ثمّ كتالوج Ubiquiti المولَّد. مطابقةٌ تامّةٌ على رمز SKU رسميّ
    // أوثق من أيّ احتواءٍ تخمينيّ، فتسبق الجولة التالية.
    //
    // ⚠️ وهو **بعد** `_byKey` عمداً: خمسة مفاتيح تتقاطع بينهما
    // (rocketm5 · rocketm2 · locom5 · locom2 · es24250w) واختيار
    // المستخدم في المنسَّقة يدويّاً مقصود فلا يُطغى عليه.
    final cat = kUbntCatalog[k2] ?? kRuijieCatalog[k2] ?? kOltCatalog[k2];
    if (cat != null) return _gate(cat, brand);
    // ثمّ احتواء: المدير قد يكتب «Mikrotik CCR2116-12G-4S+ router».
    // المفاتيح مرتّبة تنازليّاً بالطول فيفوز الأطول = الأدقّ.
    for (final e in _byKey.entries) {
      if (e.key.length >= 6 && k2.contains(e.key)) return _gate(e.value, brand);
    }
    // واحتواءٌ في الكتالوج كذلك — «Ubiquiti NanoStation LocoM5 outdoor».
    // الأطول أوّلاً وإلّا التقط `af24` ما هو `af24hd`.
    for (final e in _catByLength) {
      if (e.key.length >= 6 && k2.contains(e.key)) return _gate(e.value, brand);
    }
    for (final e in _ruijieByLength) {
      if (e.key.length >= 6 && k2.contains(e.key)) return _gate(e.value, brand);
    }
    for (final e in _oltByLength) {
      if (e.key.length >= 6 && k2.contains(e.key)) return _gate(e.value, brand);
    }
    // وأخيراً: المكتوب سابقةٌ لاسم ملفّ — «912» لـRB912UAG-5HPnD-OUT.
    final partial = <MapEntry<String, String>>[];
    for (final e in _byKey.entries) {
      if (e.key.contains(k2)) partial.add(e);
    }
    if (partial.length == 1 && k2.length >= 3) {
      return _gate(partial.first.value, brand);
    }
    if (partial.length > 1) {
      // ⚠️ التعدّد: عتبتان لا قاعدة واحدة.
      //
      // مفتاح قصير («208» من اسم عربيّ بعد حذف حروفه) لا يميّز جهازاً،
      // وعرض أحد مطابقاته اعتباطاً أسوأ من الشارة — يبدو صحيحاً فيُبنى
      // عليه قرار في الميدان. يبقى مرفوضاً.
      //
      // أمّا المفتاح الطويل فتعدّده لاحقةٌ لا جهاز آخر: «CRS326-24G-2S+»
      // يُطابق نسختَي IN وRM — وهما الجهاز نفسه بتثبيت مختلف. رفضُهما
      // يترك المستخدم بشارة عامّة بينما صورة إحداهما تُعرّفه فوراً.
      // (طلب المستخدم 2026-08-30: «مو لازم 100% الاسم».)
      if (k2.length < 8) return null;
      // اختيار حتميّ لا اعتباطيّ: الأقرب طولاً للمكتوب (أقلّ لاحقة)،
      // ثمّ أبجديّاً — فلا تتبدّل الصورة بين تشغيل وآخر.
      partial.sort((a, b) {
        final c = a.key.length.compareTo(b.key.length);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
      return _gate(partial.first.value, brand);
    }
    return null;
  }

  /// علامة الشعار حين لا صورة للطراز: العلامة المسجّلة — وأولتٌ مسجّلٌ `other`/`vsol` وطرازه أو اسمه يقول مصنّعه (HSGQ ·
  /// C-Data · BDCOM) بشعار مصنّعه، لا بثلاث نقاطٍ عامّة (المالك ١ نوفمبر: «ويظهر شعار الجهاز» ولو أُضيف بلا طراز).
  static String badgeBrandFor(String brand, String? model) {
    final b = brand.toLowerCase().trim();
    if (b.isNotEmpty && b != 'other' && b != 'vsol') return b;
    return switch (OltProfile.fromRecord(brand: b.isEmpty ? 'other' : b, model: model).vendor) {
      OltVendor.bdcom => 'bdcom',
      OltVendor.hsgq => 'hsgq',
      OltVendor.cdata => 'cdata',
      OltVendor.vsol => 'vsol',
      // NSCRTV معيارٌ لا علامة (لا يأتي من السجلّ أصلاً) — العلامة المسجّلة كما هي.
      OltVendor.huawei => 'huawei',
      OltVendor.nscrtv || OltVendor.unknown => b.isEmpty ? 'other' : b,
    };
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final file = assetFor(model, brand: brand);
    // لا صورة لطرازه (مجهولٌ أو مكتوبٌ خطأ) ⇒ شعار علامته — لا صندوقٌ فارغ.
    if (file == null) return BrandBadge(brand: badgeBrandFor(brand, model), size: size);
    final cisco = brand.toLowerCase() == 'cisco';
    // «تملي المربّع بلا تشويه» (المالك ١٨ ديسمبر — اختارها من ثلاثة): كانت الصورة بهامش ٨٪ و`contain`، فجهازٌ عريضٌ
    // شريطٌ رفيع وسط فراغ. الآن الجهاز مقصوصٌ إلى حدوده ([kDeviceImageBounds]) ويملأ المربّع، والحدّ فوق الصورة.
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cisco ? Colors.transparent : tileColor,
        borderRadius: BorderRadius.circular(R.icon),
      ),
      foregroundDecoration: cisco
          ? null
          : BoxDecoration(
              borderRadius: BorderRadius.circular(R.icon),
              border: Border.all(color: AppColors.borderSoft),
            ),
      child: DeviceImageFill(
        file: file,
        size: size,
        // ملفّ مفقود أو تالف لا يُسقط الشاشة — نعود للشارة.
        fallback: BrandBadge(brand: badgeBrandFor(brand, model), size: size),
      ),
    );
  }

  /// لون مربّع الصورة. خلفيّات الصور كلّها شفّافة منذ ١٨ ديسمبر (البيضاء والفاتحة شُفّفت، و٣٦٢ صورة يوبيكويتي استعادت
  /// شفافيّةً فقدتها في تصغير ٤ أكتوبر فكانت مربّعاً فيروزيّاً)، فالجهاز يقف على هذا اللون مباشرة: بالنهاري رماديٌّ هادئ
  /// أغمق قليلاً من السطح (borderSoft) لأنّ أجهزةً كثيرة بيضاء (يوبيكويتي، Ruijie) تكاد تختفي على السطح الفاتح؛ وبالليليّ
  /// السطح الغائر كما كان — الأبيض عليه واضح.
  static Color get tileColor => AppColors.isDark ? AppColors.surfaceSunken : AppColors.borderSoft;

  /// بوّابة العلامة: تمنع صورة طراز من علامة أخرى.
  ///
  /// ⚠️ ليست تجميلاً. فحص قاعدة الإنتاج أظهر أنّ المطابقة بلا هذه
  /// البوّابة تعرض **سويتشات مراكز بيانات على هوائيّات قطاعيّة**:
  /// «سكتر 208» المسجَّل ubnt يُطابق CRS320-8P-8B لأنّ مفتاحه بعد حذف
  /// العربيّة يصير «208». عمود `brand` مملوء 100% في الأسطول بينما
  /// `model` فارغ في 55% — فهو المصدر الأوثق، ونُحكّمه.
  static String? _gate(String file, String? brand) {
    if (brand == null || brand.isEmpty) return file;
    final b = brand.toLowerCase();
    // ما ليس في تعدادٍ فهو ميكروتك. وكلّ علامة تُقصر على صورها، لأنّ
    // صورة سويتش ميكروتك على سكتور Mimosa تبدو صحيحة فيُبنى عليها
    // قرار.
    //
    // ⚠️ كلّ صورةٍ تُضاف لعلامةٍ غير ميكروتك **يجب** أن تُدرَج في
    // تعدادها، وإلّا حُسبت ميكروتك وسقطت صامتةً عن أجهزتها.
    // كلّ ما في `ubnt/` من الكتالوج المولَّد — فحصٌ بالمسار لا بحثٌ
    // في ٣٦٤ قيمة، والمجلّد نفسه يوثّق العلامة.
    // المجلّدان المولَّدان يوثّقان علامتهما بالمسار — فحصٌ فوريّ بدل
    // بحثٍ في ألفٍ وستّمئة قيمة.
    // ⚠️ **الأولتيات استثناءٌ مقصود: تُقبل على «أخرى» كذلك.**
    //
    // الخادم لم يكن يعرف براند `vsol` حين سُجّلت أولتيات المستخدم،
    // فحُفظت `other` — و`_isVsolOlt` تعتمد على ذلك صراحةً. فبوّابةٌ
    // تقصرها على `vsol` كانت ستُخفي الصورة عن الأجهزة نفسها التي
    // جُلبت لها. وC-Data وFiberHome بلا براندٍ أصلاً فليس لها غيره.
    //
    // وهذا لا يفتح الباب الذي أُغلق على ميكروتك: مفاتيح الأولتيات
    // رموزٌ لا تشبه شيئاً آخر (`V1600D8` · `FD1608S-B1` · `AN6000-17`)
    // فلا تُلتقط صدفةً على سويتشٍ أو سكتور.
    // صور BDCOM لا تمرّ من هنا: مطابقتها تامّةٌ وبوّابتها المصنّع
    // (`bdcomAssetFor`) — لا احتواءٌ ولا علامةٌ وحدها.
    if (file.startsWith('bdcom/')) return null;
    // وصور HSGQ كذلك: بوّابتها المصنّع والرمز التامّ (`hsgqAssetFor`).
    if (file.startsWith('hsgq/')) return null;
    // وصور هواوي كذلك: بوّابتها المصنّع والرمز التامّ (`huaweiAssetFor`).
    if (file.startsWith('huawei/')) return null;
    // وصورة C-Data المقاربة: بوّابتها المصنّع وحده (`cdataAssetFor`).
    if (file.startsWith('cdata/')) return null;
    if (file.startsWith('vsol/')) {
      return (b == 'vsol' || b == 'other') ? file : null;
    }
    if (file.startsWith('olt/')) {
      return b == 'other' ? file : null;
    }

    final want = file.startsWith('ruijie/')
        ? 'ruijie'
        : (file.startsWith('ubnt/') || _ubntFiles.contains(file))
            ? 'ubnt'
        : _mimosaFiles.contains(file)
            ? 'mimosa'
            : _ciscoFiles.contains(file)
                ? 'cisco'
            : 'mikrotik';
    return b == want ? file : null;
  }

  /// كلّ الصور المتاحة، مرتّبة أبجديّاً — للمنتقي اليدوي.
  ///
  /// ⚠️ الكتالوجات كلّها لا المنسَّقة يدويّاً وحدها (كانت صور الأولتيات وروجي
  /// وUbiquiti المولَّدة غائبةً عن المنتقي)، وكلّ مسارٍ مرّةً واحدة — لا
  /// تتكرّر الصورة بعدد مرادفاتها.
  static List<String> get allAssets {
    final v = <String>{
      ..._byKey.values,
      ...kUbntCatalog.values,
      ...kRuijieCatalog.values,
      ...kOltCatalog.values,
      ...kBdcomCatalog.values,
      ...kHsgqCatalog.values,
      ...kHuaweiCatalog.values,
      ...kCdataCatalog.values,
    }.toList()
      ..sort();
    return v;
  }

  /// اسم اللوحة (بلا مجلّدٍ ولا امتداد) الذي يُطابق ملفّاً — يُكتب في
  /// `model` عند الاختيار اليدوي، فيصير الجهاز مُطابَقاً للأبد بالمسار العادي.
  /// (`bdcom/P3600-04.webp` ← `P3600-04` — كان اسم المجلّد يُكتب في الطراز.)
  static String boardNameOf(String file) {
    final base = file.substring(file.lastIndexOf('/') + 1);
    final i = base.lastIndexOf('.');
    return i > 0 ? base.substring(0, i) : base;
  }

  /// مفتاح مُطبَّع ← اسم الملفّ. مرتّب تنازليّاً بطول المفتاح.
  static const Map<String, String> _byKey = {
    // ٢٠٢٦-٠٩-٢٨ — أُضيف يدويّاً بعد أن كشف جهازٌ حقيقيّ غيابه عن
    // الحصاد. وموضعه هنا لا في الكتالوج المولَّد عمداً: أيّ حصادٍ
    // لاحقٍ يُعيد توليد ذاك الملفّ فيمحو ما أُضيف فيه.
    'eg1510xs': 'ruijie/RG-EG1510XS.png',
    // ٢٧ أكتوبر (المالك: «صورته ما تظهر») — Wave Long-Range (UBNT، 60 GHz) وnetPower Lite 7R (CSS610، SwOS).
    'wavelongrange': 'Wave-LR.png',
    'wavelr': 'Wave-LR.png',
    'css6101gi7r2sout': 'CSS610-1Gi-7R-2S+OUT.webp',
    'rgeg1510xs': 'ruijie/RG-EG1510XS.png',
    'es24250w': 'ES-24-250W.png',
    'wsc296024tcl': 'WS-C2960-24TC-L.png',
    'wsc296024ttl': 'WS-C2960-24TT-L.png',
    'wsc296048tcl': 'WS-C2960-48TC-L.webp',
    'wsc296048ttl': 'WS-C2960-48TT-L.webp',
    'wsc2960g24tcl': 'WS-C2960G-24TC-L.webp',
    'wsc2960g48tcl': 'WS-C2960G-48TC-L.png',
    'wsc3750g16td': 'WS-C3750G-16TD.webp',
    // ١١ ديسمبر. «+» يسقط من المفتاح، فـWS-C2960+24TC-S (‏2960-Plus) يأخذ صورة
    // 24TC-S، كما يأخذ +24TC-L صورة 24TC-L — والصورة الرسميّة الواحدة تسمّي الاثنين.
    'wsc296024tcs': 'WS-C2960-24TC-S.jpg',
    'wsc296048tts': 'WS-C2960-48TT-S.jpg',
    'wsc296024ltl': 'WS-C2960-24LT-L.jpg',
    // بلا لاحقة الترخيص (-S/-E/-L عتادٌ واحد): الاحتواء يلتقط WS-C3750E-24TD-S وأخواتها.
    'wsc3750g48ts': 'WS-C3750G-48TS.webp',
    'wsc3750e24td': 'WS-C3750E-24TD.webp',
    'wsc385048t': 'WS-C3850-48T.webp',
    'wsc2950t24': 'WS-C2950T-24.webp',
    'catalyst2960s': 'Catalyst 2960-S.webp',
    'catalyst2960cx': 'Catalyst 2960-CX.png',
    'catalyst3560cx': 'Catalyst 3560-CX.png',
    'catalyst2960l': 'Catalyst 2960-L.png',
    'catalyst2960x': 'Catalyst 2960-X.png',
    'catalyst9200': 'Catalyst 9200.png',
    'catalyst9300': 'Catalyst 9300.png',
  'ubiquitiairfiberaf24hd': 'ubiquiti-airfiber-af24hd.png',
  'rb1100ahx4dudeedition': 'RB1100AHx4 Dude Edition.webp',
  'l23ugsr5haxd2haxdnm': 'L23UGSR-5HaxD2HaxD-NM.webp',
  'ubiquitiairfiber4x': 'ubiquiti-airfiber-4x.png',
  'rbgroovega52hpacn': 'RBGrooveGA-52HPacn.webp',
  'ccr22161g12xs2xq': 'CCR2216-1G-12XS-2XQ.webp',
  'rb912uag5hpndout': 'RB912UAG-5HPnD-OUT.webp',
  'rbomnitikpg5hacd': 'RBOmniTikPG-5HacD.webp',
  'rb921gs5hpacd19s': 'RB921GS-5HPacD-19S.webp',
  'rb921gs5hpacd15s': 'RB921GS-5HPacD-15S.webp',
  'wirelesswirenray': 'Wireless Wire nRAY.webp',
  'ccr10097g1c1spc': 'CCR1009-7G-1C-1S+PC.webp',
  'ccr20041g12s2xs': 'CCR2004-1G-12S+2XS.webp',
  'crs3101g5s4sout': 'CRS310-1G-5S-4S+OUT.webp',
  'crs3264c20g2qrm': 'CRS326-4C+20G+2Q+RM.webp',
  'crs3284c20s4srm': 'CRS328-4C-20S-4S+RM.webp',
  'crs35448g4s2qrm': 'CRS354-48G-4S+2Q+RM.webp',
  'crs35448p4s2qrm': 'CRS354-48P-4S+2Q+RM.webp',
  'crs51816xs2xqrm': 'CRS518-16XS-2XQ-RM.webp',
  'crs5204xs16xqrm': 'CRS520-4XS-16XQ-RM.webp',
  'ccr103612g4sem': 'CCR1036-12G-4S-EM.webp',
  'ccr200416g2spc': 'CCR2004-16G-2S+PC.webp',
  'crs3101g5s4sin': 'CRS310-1G-5S-4S+IN.webp',
  'crs31816p2sout': 'CRS318-16P-2S+OUT.webp',
  'crs3208p8b4srm': 'CRS320-8P-8B-4S+RM.webp',
  'rb911g2hpnd12s': 'RB911G-2HPnD-12S.webp',
  'rbgroovea52hpn': 'RBGrooveA-52HPn.webp',
  'rbsxtg5hpacdsa': 'RBSXTG-5HPacD-SA.webp',
  'ccr10097g1c1s': 'CCR1009-7G-1C-1S+.webp',
  'ccr10368g2sem': 'CCR1036-8G-2S+EM.webp',
  'crs3124c8xgrm': 'CRS312-4C+8XG-RM.webp',
  'crs3171g16srm': 'CRS317-1G-16S+RM.webp',
  'crs32624g2sin': 'CRS326-24G-2S+IN.webp',
  'crs32624g2srm': 'CRS326-24G-2S+RM.webp',
  'crs32624s2qrm': 'CRS326-24S+2Q+RM.webp',
  'crs32824p4srm': 'CRS328-24P-4S+RM.webp',
  'css31816g2sin': 'CSS318-16G-2S+IN.webp',
  'css32624g2srm': 'CSS326-24G-2S+RM.webp',
  'rbgroove52hpn': 'RBGroove52HPn.webp',
  'crs12524g1sin': 'CRS125-24G-1S-IN.webp',
  'airfiber5af5': 'AirFIBER 5 af-5.png',
  'ccr101612s1s': 'CCR1016-12S-1S+.webp',
  'ccr103612g4s': 'CCR1036-12G-4S.webp',
  'ccr200416g2s': 'CCR2004-16G-2S+.webp',
  'ccr211612g4s': 'CCR2116-12G-4S+.webp',
  'crs3091g8sin': 'CRS309-1G-8S+IN.webp',
  'crs3108g2sin': 'CRS310-8G+2S+IN.webp',
  'l11ug5haxdnb': 'L11UG-5HaxD-NB.webp',
  'nanobridgem5': 'nanobridge m5.png',
  'rb5009uprsin': 'RB5009UPr+S+IN.webp',
  'rblhg5hpndxl': 'RBLHG-5HPnD-XL.webp',
  'rbsxtsqg5acd': 'RBSXTsqG-5acD.png',
  'rb3011uiasrm': 'RB3011UiAS-RM.webp',
  'rb2011uiasrm': 'RB2011UiAS-RM.webp',
  'rb2011uiasin': 'RB2011UiAS-IN.webp',
  'c5cptmphero': 'c5c-ptmp-hero.png',
  'ccr10368g2s': 'CCR1036-8G-2S+.webp',
  'powerbeamm5': 'powerbeam M5.webp',
  'cube60proac': 'Cube 60Pro ac.webp',
  'rb4011igsrm': 'RB4011iGS+RM.webp',
  'rb5009ugsin': 'RB5009UG+S+IN.webp',
  'netpower16p': 'netPower 16P.webp',
  'ccr10098g1s': 'CCR1009-8G-1S.webp',
  '5xairfiber': '5x airfiber.png',
  'ccr101612g': 'CCR1016-12G.webp',
  'l009uigsrm': 'L009UiGS-RM.webp',
  'rb1100ahx4': 'RB1100AHx4.webp',
  'rb960pgspb': 'RB960PGS-PB.webp',
  'rb750ppbr2': 'RB750P-PBr2.webp',
  'wap60gx3ap': 'wAP 60Gx3 AP.webp',
  'rbsxtsq2nd': 'RBSXTsq2nD.webp',
  'rbsxtsq5nd': 'RBSXTsq5nD.webp',
  'rb2011ilrm': 'RB2011iL-RM.webp',
  'rb2011ilin': 'RB2011iL-IN.webp',
  'rb1100ahx2': 'RB1100AHx2.webp',
  'lhg5axdxl': 'LHG-5axD-XL.webp',
  'cube60gac': 'Cube 60G ac.webp',
  'rbldf5nd': 'RBLDF-5nD.webp',
  'rblhg5nd': 'RBLHG-5nD.webp',
  'rocketm5': 'rocket m5.png',
  'lhg5axd': 'LHG-5axD.webp',
  'nanom52': 'nano m5-2.png',
  'lhg60g': 'LHG 60G.webp',
  'wap60g': 'wAP 60G.webp',
  };
}

/// صورة الجهاز تملأ مربّعها بلا تشويه (١٨ ديسمبر — اختيار المالك من ثلاثة: «تمطيطٌ حرفيّ» يشوّه ٣١٠ صورةً عريضةً أو
/// طويلة، و«قصّ الأطراف» يُبقي وسط السويتش وحده):
/// - الجهاز مقصوصٌ إلى مستطيله داخل الصورة ([kDeviceImageBounds]) — لا هامش أبيض ولا شفّاف.
/// - مستطيلٌ مربّعٌ تقريباً (النسبة 0.8–1.25) ⇒ يغطّي المربّع كلّه (يُقصّ منه ٢٠٪ على الأكثر).
/// - عريضٌ أو طويل (سويتش، أولت، راك، هوائيّ) ⇒ بعرض المربّع أو طوله كاملاً، وخلفه الصورة نفسها تغطّي المربّع مضبّبةً
///   تحت طبقةٍ من لون السطح (هادئة لا مشبعة) — فلا فراغ ولا تمطيط. «المضبّبة» = [DeviceImageBlur]: معدّل ألوانها ٣×٣
///   محسوبٌ بالمولِّد ممدودٌ على المربّع — لا `ImageFiltered` (طبقةٌ خارج الشاشة + تمريرتا تغبيش لكلّ صورةٍ بكلّ إطار
///   تمرير؛ بقائمة الأجهزة عشراتٌ منها — ثقيلةٌ على وحدات الرسم الضعيفة، وسرعة القسم أولويّة المالك).
/// - صورةٌ بلا حدودٍ محسوبة (أُضيفت ولم يُعَد المولِّد) ⇒ `contain` بلا هامش.
class DeviceImageFill extends StatelessWidget {
  const DeviceImageFill({super.key, required this.file, required this.size, required this.fallback});

  final String file;
  final double size;
  final Widget fallback;

  /// مربّعٌ تقريباً ⇒ يغطّي المربّع (القصّ ٢٠٪ على الأكثر).
  static bool squareish(double aspect) => aspect >= 0.8 && aspect <= 1.25;

  @override
  Widget build(BuildContext context) {
    final path = 'assets/devices-images/$file';
    final b = kDeviceImageBounds[file];
    if (b == null) {
      return Image.asset(path,
          fit: BoxFit.contain, filterQuality: FilterQuality.medium, errorBuilder: (_, __, ___) => fallback);
    }
    final w = b[0].toDouble(), h = b[1].toDouble();
    final l = b[2].toDouble(), t = b[3].toDouble();
    final cw = math.max(1.0, b[4] - l), ch = math.max(1.0, b[5] - t);
    final cover = math.max(size / cw, size / ch);
    final contain = math.min(size / cw, size / ch);

    Widget placed(double scale) => Positioned(
          left: (size - cw * scale) / 2 - l * scale,
          top: (size - ch * scale) / 2 - t * scale,
          width: w * scale,
          height: h * scale,
          child: Image.asset(
            path,
            fit: BoxFit.fill,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, __, ___) => fallback,
          ),
        );

    if (squareish(cw / ch)) {
      return SizedBox.square(
          dimension: size, child: Stack(clipBehavior: Clip.hardEdge, children: [placed(cover)]));
    }
    return SizedBox.square(
      dimension: size,
      child: Stack(clipBehavior: Clip.hardEdge, children: [
        if (kDeviceImageBlur.containsKey(file))
          Positioned.fill(
            child: Image(
              image: DeviceImageBlur(file),
              fit: BoxFit.fill,
              // ٣×٣ ممدودةٌ بتنعيمٍ خطّيّ = تدرّجٌ ناعم كالتغبيش (none ⇒ مربّعاتٌ ظاهرة).
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
              excludeFromSemantics: true,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        Positioned.fill(child: ColoredBox(color: DeviceImage.tileColor.withValues(alpha: 0.72))),
        placed(contain),
      ]),
    );
  }
}

/// خلفيّة الصورة العريضة/الطويلة «مضبّبةً» بلا تغبيشٍ حيّ: ألوان [kDeviceImageBlur] (٣×٣، مضروبةٌ بالشفافيّة — كما يطلبها
/// `ImageDescriptor.raw(rgba8888)`) صورةٌ صغيرة تُمدّ على المربّع. لا فكّ لملفّ الصورة ثانيةً ولا يعتمد على طريقة تصغير
/// المحرّك (تصغير `cacheWidth` لصورة PNG بخطّيٍّ بلا تدرّج دقّة يلتقط نقاطاً متفرّقة فتظهر بقعٌ داكنة — رُئيت بالمقارنة).
/// تُخزَّن بذاكرة الصور مرّةً لكلّ ملفّ (المفتاح = اسمه).
@immutable
class DeviceImageBlur extends ImageProvider<DeviceImageBlur> {
  const DeviceImageBlur(this.file);

  final String file;

  /// ضلع الشبكة — يطابق `K` في tool/device_image_bounds.py.
  static const int side = 3;

  /// بايتات RGBA (مضروبةٌ بالشفافيّة) صفّاً صفّاً، أو null إن لم تُحسب لهذا الملفّ.
  static Uint8List? pixels(String file) {
    final v = kDeviceImageBlur[file];
    if (v == null || v.length != side * side) return null;
    final bytes = ByteData(side * side * 4);
    for (var i = 0; i < v.length; i++) {
      bytes.setUint32(i * 4, v[i]); // 0xRRGGBBAA ⇒ R,G,B,A
    }
    return bytes.buffer.asUint8List();
  }

  @override
  Future<DeviceImageBlur> obtainKey(ImageConfiguration configuration) => SynchronousFuture<DeviceImageBlur>(this);

  @override
  ImageStreamCompleter loadImage(DeviceImageBlur key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_load(key.file));

  static Future<ImageInfo> _load(String file) async {
    final px = pixels(file);
    if (px == null) throw StateError('لا ألوان خلفيّةٍ محسوبة لـ$file');
    final buffer = await ui.ImmutableBuffer.fromUint8List(px);
    final descriptor =
        ui.ImageDescriptor.raw(buffer, width: side, height: side, pixelFormat: ui.PixelFormat.rgba8888);
    try {
      final codec = await descriptor.instantiateCodec();
      final frame = await codec.getNextFrame();
      codec.dispose();
      return ImageInfo(image: frame.image, debugLabel: 'DeviceImageBlur($file)');
    } finally {
      buffer.dispose();
      descriptor.dispose();
    }
  }

  @override
  bool operator ==(Object other) => other is DeviceImageBlur && other.file == file;

  @override
  int get hashCode => Object.hash(DeviceImageBlur, file);

  @override
  String toString() => 'DeviceImageBlur($file)';
}

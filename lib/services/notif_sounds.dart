import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «أصوات الإشعارات» (٢٥ نوفمبر — اقتراح وكيل عبر المالك: «نفس فكرة الواتساب… نغمة خاصة لكل تنبيه حتى نميز كل تنبيه من صوته»).
///
/// نغمةٌ لكلّ نوع إشعار، وصوت كلّ نوعٍ يشتغل ويطفأ، و«صوتٌ ينطق النوع» («طلب رصيد»…) يعرّف الوكيل بما وصله بلا نظرة.
/// الاختيار لكلّ جهاز كالواتساب (الموظّف يختار نغماته بجهازه): يُحفظ هنا، ثمّ يُرسل مع توكن الإشعارات ليختار الخادم
/// قناة أندرويد / نغمة الآيفون لكلّ دفعٍ إلى هذا الجهاز. ما لا يعرفه الجهاز (نسخةٌ قديمة) يبقى بصوته الحاليّ.

/// العائلة = لون مربّع الأيقونة وعنوان المجموعة.
enum SoundFamily { requests, devices, money, reminders }

/// فئة صوت: نوعٌ (أو أنواع) من إشعارات الخادم تشترك بنغمةٍ واحدة ومفتاح صوتٍ واحد.
@immutable
class SoundCategory {
  const SoundCategory({
    required this.id,
    required this.family,
    required this.title,
    required this.desc,
    required this.icon,
    required this.phrase,
    required this.types,
    required this.defaultTone,
  });

  /// مفتاحٌ ثابت يُحفظ ويُرسل للخادم — لا يتغيّر بعد النشر.
  final String id;
  final SoundFamily family;
  final String title;

  /// ما يشمله — يُعرض تحت العنوان حين لا نغمة بعد، وفي رأس نافذة النغمة.
  final String desc;
  final IconData icon;

  /// ما ينطقه «صوت ينطق النوع».
  final String phrase;

  /// أنواع `data.type` من الخادم (و`type:kind` حين يفرّق النوع بنوعه الفرعيّ).
  final List<String> types;
  final String defaultTone;
}

/// الفئات بترتيب العرض. الطلبات أوّلاً (شخصٌ ينتظر الوكيل)، ثمّ الأعطال، ثمّ المال والإدارة، ثمّ التذكيرات.
List<SoundCategory> get kSoundCategories => _kSoundCategoriesTl.value;
final _kSoundCategoriesTl = TlMemo(() => <SoundCategory>[
  SoundCategory(
    id: 'renew',
    family: SoundFamily.requests,
    title: tl('طلبات التجديد'),
    desc: tl('مشترك يطلب تجديد اشتراكه من التطبيق'),
    icon: LucideIcons.refreshCw300,
    phrase: tl('طلب تجديد'),
    types: ['renew_request'],
    defaultTone: 'voice',
  ),
  SoundCategory(
    id: 'debt_pay',
    family: SoundFamily.requests,
    title: tl('طلبات تسديد الدين'),
    desc: tl('مشترك يطلب يسدّد دينه'),
    icon: LucideIcons.handCoins300,
    phrase: tl('تسديد دين'),
    types: ['renew_request:debt'],
    defaultTone: 'voice',
  ),
  SoundCategory(
    id: 'balance',
    family: SoundFamily.requests,
    title: tl('طلبات الرصيد'),
    desc: tl('مدير فرعي يطلب رصيداً، ومعه وصل التحويل'),
    icon: LucideIcons.wallet300,
    phrase: tl('طلب رصيد'),
    types: ['balance_request'],
    defaultTone: 'voice',
  ),
  SoundCategory(
    id: 'ticket',
    family: SoundFamily.requests,
    title: tl('التذاكر'),
    desc: tl('تذكرة أو استفسار جديد من مشترك'),
    icon: LucideIcons.ticket300,
    phrase: tl('تذكرة جديدة'),
    types: ['portal_ticket', 'watani_ticket'],
    defaultTone: 'voice',
  ),
  SoundCategory(
    id: 'store',
    family: SoundFamily.requests,
    title: tl('طلبات المتجر'),
    desc: tl('مشترك يطلب مادّة من متجرك'),
    icon: LucideIcons.shoppingBag300,
    phrase: tl('طلب من المتجر'),
    types: ['store_order'],
    defaultTone: 'voice',
  ),
  SoundCategory(
    id: 'field',
    family: SoundFamily.requests,
    title: tl('مهامّ الفريق'),
    desc: tl('كلّ تحديثٍ من الفنّي على مهامّه'),
    icon: LucideIcons.wrench300,
    phrase: tl('تحديث من الفريق'),
    types: ['field_task'],
    defaultTone: 'voice',
  ),
  SoundCategory(
    id: 'devices',
    family: SoundFamily.devices,
    title: tl('انطفاء أجهزتي ورجوعها'),
    desc: tl('الأبراج والسكترات واللينكات والأولتات، والحرارة والفولتيّة'),
    icon: LucideIcons.router300,
    phrase: tl('تنبيه من أجهزتك'),
    types: ['agent_alert', 'fiber_outage'],
    defaultTone: 'alert',
  ),
  SoundCategory(
    id: 'sub_devices',
    family: SoundFamily.devices,
    title: tl('أجهزة المشتركين'),
    desc: tl('الكيبل والإشارة والـCCQ'),
    icon: LucideIcons.signal300,
    phrase: tl('تنبيه أجهزة المشتركين'),
    types: ['conn_alert_pending', 'conn_alert_sent'],
    defaultTone: 'soft',
  ),
  SoundCategory(
    id: 'money',
    family: SoundFamily.money,
    title: tl('تنبيهات المال'),
    desc: tl('الرصيد، سقف الديون، المديونين، ديون المدراء'),
    icon: LucideIcons.banknote300,
    phrase: tl('تنبيه مالي'),
    types: ['agent_money', 'manager_debt'],
    defaultTone: 'rise',
  ),
  SoundCategory(
    id: 'employees',
    family: SoundFamily.money,
    title: tl('عمليّات الموظّفين'),
    desc: tl('كلّ عمليّةٍ يُجريها موظّفوك'),
    icon: LucideIcons.userCog300,
    phrase: tl('عمليّة موظّف'),
    types: ['employee_ops'],
    defaultTone: 'tap',
  ),
  SoundCategory(
    id: 'expiry',
    family: SoundFamily.reminders,
    title: tl('الانتهاءات'),
    desc: tl('قرب الانتهاء، وانتهى اليوم'),
    icon: LucideIcons.calendarClock300,
    phrase: tl('تذكير الانتهاءات'),
    types: ['near_expiry_digest', 'expired_today_digest'],
    defaultTone: 'phone',
  ),
  SoundCategory(
    id: 'system',
    family: SoundFamily.reminders,
    title: tl('النظام'),
    desc: tl('انفصال الواتساب، جلسة الساس، والإعلانات'),
    icon: LucideIcons.info300,
    phrase: tl('تنبيه النظام'),
    types: ['whatsapp_session_failed', 'sas_session_dead', 'system_alert', 'owner_broadcast'],
    defaultTone: 'phone',
  ),
]);

/// عنوان كلّ عائلة بالشاشة.
Map<SoundFamily, String> get kSoundFamilyTitles => _kSoundFamilyTitlesTl.value;
final _kSoundFamilyTitlesTl = TlMemo(() => <SoundFamily, String>{
  SoundFamily.requests: tl('الطلبات'),
  SoundFamily.devices: tl('الأجهزة'),
  SoundFamily.money: tl('المال والإدارة'),
  SoundFamily.reminders: tl('التذكيرات والنظام'),
});

enum ToneKind { voice, builtin, phone, device }

/// نغمة: «صوتٌ ينطق النوع» أو نغمةٌ من صنعنا أو صوت الهاتف أو نغمةٌ من الجهاز (أندرويد).
@immutable
class NotifTone {
  const NotifTone(this.id, this.name, this.kind, this.hint);
  final String id;
  final String name;
  final ToneKind kind;
  final String hint;
}

/// النغمات من صنعنا (لا منسوخة) — ملفّاتها `assets/sounds/<id>.*` وفي حزمة الآيفون `<id>.caf` وفي `res/raw` لأندرويد.
List<NotifTone> get kTones => _kTonesTl.value;
final _kTonesTl = TlMemo(() => <NotifTone>[
  NotifTone('voice', tl('صوت ينطق النوع'), ToneKind.voice, ''),
  NotifTone('bell', tl('جرس'), ToneKind.builtin, tl('رنّة جرس واضحة')),
  NotifTone('chime', tl('رنّة مزدوجة'), ToneKind.builtin, tl('نغمتان متتاليتان')),
  NotifTone('alert', tl('إنذار'), ToneKind.builtin, tl('ثلاث نبضات سريعة، للأعطال')),
  NotifTone('urgent', tl('عاجل'), ToneKind.builtin, tl('صافرة بنغمتين، أقوى من الإنذار')),
  NotifTone('rise', tl('صاعدة'), ToneKind.builtin, tl('ثلاث نغمات صاعدة')),
  NotifTone('harp', tl('قيثارة'), ToneKind.builtin, tl('أربع نغمات متتابعة')),
  NotifTone('marimba', tl('ماريمبا'), ToneKind.builtin, tl('لحن خشبي قصير')),
  NotifTone('crystal', tl('كريستال'), ToneKind.builtin, tl('نغمتين زجاجيّة عالية')),
  NotifTone('bubble', tl('فقّاعة'), ToneKind.builtin, tl('صعود سريع مرّتين')),
  NotifTone('pulse', tl('نبض'), ToneKind.builtin, tl('نبضتين ناعمة مثل دقّة القلب')),
  NotifTone('tap', tl('نقرة'), ToneKind.builtin, tl('خفيفة وقصيرة')),
  NotifTone('soft', tl('هادئة'), ToneKind.builtin, tl('نغمة ناعمة وحدة')),
  NotifTone('phone', tl('صوت الهاتف'), ToneKind.phone, tl('نغمة الإشعارات العاديّة بهاتفك')),
]);

/// نوع إشعار الخادم ⇒ الفئة (مرآة server/notifSounds.js TYPE_CAT). «طلب تسديد دين» = renew_request بـkind=debt،
/// والإشعار التجريبيّ sound_test بفئته في cat.
const kTypeCategory = <String, String>{
  'renew_request': 'renew',
  'balance_request': 'balance',
  'balance_request_update': 'balance',
  'portal_ticket': 'ticket',
  'watani_ticket': 'ticket',
  'store_order': 'store',
  'field_task': 'field',
  'agent_alert': 'devices',
  'fiber_outage': 'devices',
  'conn_alert_pending': 'sub_devices',
  'conn_alert_sent': 'sub_devices',
  'agent_money': 'money',
  'manager_debt': 'money',
  'employee_ops': 'employees',
  'near_expiry_digest': 'expiry',
  'expired_today_digest': 'expiry',
  'whatsapp_session_failed': 'system',
  'sas_session_dead': 'system',
  'system_alert': 'system',
  'owner_broadcast': 'system',
  'admin_announcement': 'system',
};

/// نوع الإشعار التجريبيّ («إشعار تجريبي على هاتفي») — لا يدخل الجرس ولا يفتح شيئاً.
const kSoundTestType = 'sound_test';

/// فئة إشعارٍ من بياناته (FCM data) — null لما لا فئة له.
SoundCategory? categoryOfData(Map<String, dynamic> data) {
  final type = (data['type'] ?? '').toString();
  String? id;
  if (type == kSoundTestType) {
    id = (data['cat'] ?? '').toString();
  } else if (type == 'renew_request' && (data['kind'] ?? '').toString() == 'debt') {
    id = 'debt_pay';
  } else {
    id = kTypeCategory[type];
  }
  if (id == null || id.isEmpty) return null;
  for (final c in kSoundCategories) {
    if (c.id == id) return c;
  }
  return null;
}

/// اسم ملفّ النغمة بلا امتداد: `v_<فئة>` لـ«صوت ينطق النوع» و`t_<نغمة>` لنغمات البرنامج — res/raw بأندرويد، و`.caf` بالآيفون.
/// null ⇒ صوت الهاتف (أو نغمة الجهاز).
String? soundFileOf(SoundCategory c, String tone) {
  if (tone == 'voice') return 'v_${c.id}';
  for (final t in kTones) {
    if (t.id == tone && t.kind == ToneKind.builtin) return 't_$tone';
  }
  return null;
}

/// كلّ ملفّات الأصوات (لنسخها إلى Library/Sounds بالآيفون، وللفحص).
List<String> allSoundFiles() => [
      for (final c in kSoundCategories) 'v_${c.id}',
      for (final t in kTones)
        if (t.kind == ToneKind.builtin) 't_${t.id}',
    ];

NotifTone toneById(String id) =>
    kTones.firstWhere((t) => t.id == id, orElse: () => kTones.last);

/// نغمةٌ اختارها من هاتفه (أندرويد) — العنوان كما يعطيه النظام والاسم كما يعرضه.
@immutable
class DeviceTone {
  const DeviceTone({required this.uri, required this.name});
  final String uri;
  final String name;

  Map<String, Object?> toJson() => {'uri': uri, 'name': name};
  static DeviceTone? fromJson(Object? j) {
    if (j is! Map) return null;
    final uri = j['uri'];
    final name = j['name'];
    if (uri is! String || uri.isEmpty) return null;
    return DeviceTone(uri: uri, name: name is String && name.isNotEmpty ? name : 'نغمة من جهازك');
  }
}

/// منفذ الاختبار والمنصّة: الآيفون بلا «من جهازك» ولا «يرنّ والموبايل صامت».
class SoundPlatform {
  SoundPlatform._();
  static bool Function() isIos = () => !kIsWeb && Platform.isIOS;
}

/// تفضيلات هذا الجهاز.
@immutable
class NotifSoundPrefs {
  const NotifSoundPrefs({
    this.tones = const {},
    this.muted = const {},
    this.deviceTones = const {},
    this.loudRequests = false,
  });

  /// فئة ⇒ نغمة (`voice`، `bell`…، `phone`، `device`). ما ليس هنا = الافتراضيّ.
  final Map<String, String> tones;

  /// فئاتٌ صوتها مطفأ (الإشعار يصل بصمت).
  final Set<String> muted;
  final Map<String, DeviceTone> deviceTones;

  /// أندرويد: الطلبات ترنّ ولو الهاتف على الصامت (صوت المنبّه) — يشغّله الوكيل بنفسه.
  final bool loudRequests;

  static const defaults = NotifSoundPrefs();

  String toneOf(SoundCategory c) {
    final t = tones[c.id] ?? c.defaultTone;
    if (t == 'device' && deviceTones[c.id] == null) return c.defaultTone;
    return t;
  }

  bool isOn(SoundCategory c) => !muted.contains(c.id);

  NotifSoundPrefs withTone(String catId, String tone, {DeviceTone? device}) {
    final t = Map<String, String>.from(tones)..[catId] = tone;
    final d = Map<String, DeviceTone>.from(deviceTones);
    if (device != null) d[catId] = device;
    return NotifSoundPrefs(tones: t, muted: muted, deviceTones: d, loudRequests: loudRequests);
  }

  NotifSoundPrefs withOn(String catId, bool on) {
    final m = Set<String>.from(muted);
    on ? m.remove(catId) : m.add(catId);
    return NotifSoundPrefs(tones: tones, muted: m, deviceTones: deviceTones, loudRequests: loudRequests);
  }

  NotifSoundPrefs withLoud(bool v) =>
      NotifSoundPrefs(tones: tones, muted: muted, deviceTones: deviceTones, loudRequests: v);

  Map<String, Object?> toJson() => {
        'v': 1,
        'tones': tones,
        'muted': muted.toList()..sort(),
        'device': {for (final e in deviceTones.entries) e.key: e.value.toJson()},
        'loud': loudRequests,
      };

  static NotifSoundPrefs fromJson(Object? j) {
    if (j is! Map) return defaults;
    final ids = {for (final c in kSoundCategories) c.id};
    final toneIds = {for (final t in kTones) t.id, 'device'};
    final tones = <String, String>{};
    final rawT = j['tones'];
    if (rawT is Map) {
      for (final e in rawT.entries) {
        if (ids.contains(e.key) && e.value is String && toneIds.contains(e.value)) {
          tones[e.key as String] = e.value as String;
        }
      }
    }
    final muted = <String>{};
    final rawM = j['muted'];
    if (rawM is List) {
      for (final v in rawM) {
        if (v is String && ids.contains(v)) muted.add(v);
      }
    }
    final device = <String, DeviceTone>{};
    final rawD = j['device'];
    if (rawD is Map) {
      for (final e in rawD.entries) {
        final d = DeviceTone.fromJson(e.value);
        if (d != null && ids.contains(e.key)) device[e.key as String] = d;
      }
    }
    return NotifSoundPrefs(tones: tones, muted: muted, deviceTones: device, loudRequests: j['loud'] == true);
  }
}

/// حفظ التفضيلات على الجهاز.
class NotifSoundStore {
  NotifSoundStore._();
  static const _key = 'notif_sounds.v1';

  static Future<NotifSoundPrefs> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_key);
      if (raw == null || raw.isEmpty) return NotifSoundPrefs.defaults;
      return NotifSoundPrefs.fromJson(jsonDecode(raw));
    } catch (_) {
      return NotifSoundPrefs.defaults;
    }
  }

  static Future<void> save(NotifSoundPrefs p) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_key, jsonEncode(p.toJson()));
    } catch (_) {
      /* الحفظ المحلّيّ لا يُفشل الشاشة */
    }
  }
}

/// الجملة المنطوقة لا تنقسم على سطرين بالعرض الضيّق — مسافاتها غير قابلة للكسر، فينزل السطر كلّه قبلها.
String keepTogether(String s) => s.replaceAll(' ', String.fromCharCode(0xA0));

/// وصف النغمة الحاليّة بسطر الصفّ.
String toneLine(SoundCategory c, NotifSoundPrefs p) {
  if (!p.isOn(c)) return tl('بلا صوت — يوصل الإشعار بصمت');
  final t = p.toneOf(c);
  if (t == 'voice') return tl('ينطق: «{0}»', [keepTogether(c.phrase)]);
  if (t == 'device') return p.deviceTones[c.id]?.name ?? tl('نغمة من جهازك');
  return toneById(t).name;
}

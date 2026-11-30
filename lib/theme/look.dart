import 'package:flutter/material.dart';

import 'app_look.dart';
import 'colors.dart';

/// «ملوّن» — لكلّ قسمٍ لونه (تصميم V4، المالك ٣٠ نوفمبر بعد أوّل لقطة: «الملوون حسيته بس ملون خضار فقط وين التلوين بالموضوع»).
///
/// العائلة = معنى ثابت يتكرّر في كلّ الشاشات: المال أخضر، الدين برتقاليّ، الخطر أحمر، المشتركون أزرق، الأجهزة فيروزيّ، التقارير
/// بنفسجيّ، اليوميّ/الإيرادات سماويّ، الإعدادات رماديٌّ أزرق، التواصل ورديّ. كلّ نغمة: [FamTone.fill] (الأيقونة والرقم الكبير)،
/// [FamTone.soft] (أرضيّة الكرت)، [FamTone.border] (حدّه)، [FamTone.on] (نصوصه على الأرضيّة).
///
/// تُستعمل **في «ملوّن» وحده** ([Look.colorful]) — كلاسيك وعصري يرسمان كما كانا. العتبات مفحوصة بـtest/look_test.dart
/// (الرقم الكبير على أرضيّته ≥ 3:1، والنصّ ≥ 4.5:1، الوضعان).
enum Fam { money, debt, danger, subscribers, devices, reports, daily, settings, comms }

@immutable
class FamTone {
  const FamTone(this.fill, this.soft, this.border, this.on);

  final Color fill;
  final Color soft;
  final Color border;
  final Color on;
}

class Look {
  Look._();

  /// النمط المختار «ملوّن»؟
  static bool get colorful => AppColors.style == AppStyle.colorful;

  static FamTone tone(Fam f) => (AppColors.isDark ? _dark : _light)[f]!;

  /// لون الأيقونة على المربّع الممتلئ بلون العائلة: أبيض نهاراً، وأرضيّة العائلة الداكنة ليلاً (التعبئة الليليّة فاتحة فالأبيض
  /// عليها باهت).
  static Color onFill(FamTone t) => AppColors.isDark ? t.soft : AppColors.onBrand;

  static const Map<Fam, FamTone> _light = {
    Fam.money: FamTone(Color(0xFF0B8A5E), Color(0xFFE3F8EE), Color(0xFFB4E8CF), Color(0xFF065F46)),
    Fam.debt: FamTone(Color(0xFFC2620A), Color(0xFFFFF3DF), Color(0xFFF6D39C), Color(0xFF8A3B05)),
    Fam.danger: FamTone(Color(0xFFD12B23), Color(0xFFFEEAE8), Color(0xFFF8C2BC), Color(0xFF991B1B)),
    Fam.subscribers: FamTone(Color(0xFF2459D6), Color(0xFFE8EFFF), Color(0xFFBFD0FA), Color(0xFF1E3FA0)),
    Fam.devices: FamTone(Color(0xFF0A7F9C), Color(0xFFE1F6FA), Color(0xFFA9DFEC), Color(0xFF0E5468)),
    Fam.reports: FamTone(Color(0xFF7234DE), Color(0xFFF2ECFE), Color(0xFFD6C6FA), Color(0xFF5420B0)),
    Fam.daily: FamTone(Color(0xFF0874B4), Color(0xFFE3F2FC), Color(0xFFB0D8F2), Color(0xFF07537F)),
    Fam.settings: FamTone(Color(0xFF475569), Color(0xFFEEF2F6), Color(0xFFD3DAE3), Color(0xFF334155)),
    Fam.comms: FamTone(Color(0xFFC21F6B), Color(0xFFFDECF4), Color(0xFFF4C0D9), Color(0xFF8C1350)),
  };

  static const Map<Fam, FamTone> _dark = {
    Fam.money: FamTone(Color(0xFF3DD39B), Color(0xFF102E23), Color(0xFF1E4D3A), Color(0xFF7BE6BC)),
    Fam.debt: FamTone(Color(0xFFF7B23B), Color(0xFF33260D), Color(0xFF5A4214), Color(0xFFFCD176)),
    Fam.danger: FamTone(Color(0xFFF77A72), Color(0xFF3A1716), Color(0xFF5E2523), Color(0xFFFCA9A2)),
    Fam.subscribers: FamTone(Color(0xFF6BA6FA), Color(0xFF142544), Color(0xFF223D6E), Color(0xFF9CC4FC)),
    Fam.devices: FamTone(Color(0xFF2CCCE6), Color(0xFF0D2C33), Color(0xFF164B57), Color(0xFF79E2F2)),
    Fam.reports: FamTone(Color(0xFFAB8EFA), Color(0xFF251A42), Color(0xFF3B2A69), Color(0xFFC9B8FD)),
    Fam.daily: FamTone(Color(0xFF45BDF5), Color(0xFF0E2A3B), Color(0xFF17465F), Color(0xFF8AD3FA)),
    Fam.settings: FamTone(Color(0xFF9AA8BC), Color(0xFF1E2530), Color(0xFF333D4B), Color(0xFFCBD5E1)),
    Fam.comms: FamTone(Color(0xFFF47AB6), Color(0xFF36162A), Color(0xFF5A2346), Color(0xFFF9ADD3)),
  };
}

/// عائلة كلّ قسمٍ في «قوائم أخرى» — بالمعنى لا بالمجموعة: المال أخضر، المصاريف والديون برتقاليّ، التقارير بنفسجيّ، الكارتات والخرائط
/// فيروزيّ، الفريق والمدراء أزرق، التواصل ورديّ، اليوميّ والوصولات سماويّ.
Fam famForModule(String id) => switch (id) {
      'reports' || 'national_reports' || 'free_users' => Fam.reports,
      'expenses' || 'debts_import' => Fam.debt,
      'settlements' || 'sales' || 'topup' || 'jtpay' || 'national_wallet' || 'national_money' || 'el_transfer' => Fam.money,
      'receipts' || 'packages' || 'subscriber_prices' || 'renew_requests' || 'national_tickets' || 'tickets' => Fam.daily,
      'cards' || 'el_required_cards' || 'national_map' || 'national_sessions' || 'sas_ftth' => Fam.devices,
      'comms' || 'discounts' || 'national_notes' || 'portal' => Fam.comms,
      'managers' || 'employees' || 'field_team' || 'national_team' || 'national_work' || 'balance_request' => Fam.subscribers,
      _ => Fam.settings,
    };

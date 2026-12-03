import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/pill_tabs.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_kit.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/theme/app_look.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/theme/look.dart';
import 'package:rad_mysvcs/theme/spacing.dart';
import 'package:rad_mysvcs/theme/typography.dart';
import 'package:rad_mysvcs/widgets/list_kit.dart';

import 'support/app_fonts.dart';
import 'visual_perm/visual_perm_harness.dart';

/// «دليل الهويّة» لكلّ نمط (تصميم V4، ١ ديسمبر — المالك: «اهم شي تعتني بادق التفاصيل وبالتصاميم والهويه البصرية»).
///
/// صفحةٌ واحدة لكلّ نمط × فاتح/داكن تُرسم **من رموز التطبيق نفسها** (AppColors · AppType · Look · R) ومكوّناته الحقيقيّة
/// (كرت المشترك، تبويبات الفترة، حقل البحث، أزرار الثيم) — فما يُرى هنا هو ما يُرسم بالتطبيق، لا رسماً موازياً له.
///
///   VISUAL_OUT=<مجلّد> flutter test test/design_v4_identity_test.dart
const _board = VisualDevice('_identity', Size(560, 3000), 2);
const _boardDark = VisualDevice('_identity_dark', Size(560, 3000), 2, dark: true);

const _styleName = {AppStyle.classic: 'أساسي', AppStyle.glass: 'زجاجي', AppStyle.modern: 'مودرن'};
const _styleIdea = {
  AppStyle.classic: 'التطبيق كما هو اليوم: هادئ، العلامة الخضراء على الأيقونات والأرقام، كروتٌ بحدٍّ رفيع.',
  AppStyle.glass: 'زجاجٌ للتنقّل والأزرار فوق شفقٍ ناعم، والمحتوى طبقةٌ مقروءة بحافّةٍ مضيئة وظلٍّ بالأهمّيّة.',
  AppStyle.modern: 'هواءٌ ومساحة: كروتٌ بيضاء بلا حدود يحدّدها الظلّ، زوايا أوسع، وأرقامٌ أكبر.',
};
const _fontName = {
  AppFont.ibmPlex: 'IBM Plex Sans Arabic',
  AppFont.cairo: 'Cairo',
  AppFont.tajawal: 'Tajawal',
  AppFont.almarai: 'Almarai',
  AppFont.notoKufi: 'Noto Kufi Arabic',
  AppFont.alexandria: 'Alexandria',
};

String _hex(Color c) => '#${c.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase().substring(c.a >= 1 ? 2 : 0)}';

void main() {
  final out = Platform.environment['VISUAL_OUT'];
  final skip = out == null || out.isEmpty;

  setUpAll(() async {
    await loadAllAppFonts();
    await visualSetUpAll();
  });

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  tearDown(() {
    AppLookPref.style.value = AppStyle.classic;
    AppColors.setStyle(AppStyle.classic);
  });

  for (final style in AppStyle.values) {
    for (final d in const [_board, _boardDark]) {
      testWidgets('دليل الهويّة: ${style.name}${d.tag}', (t) async {
        debugDisableShadows = false; // الظلّ الناعم الحقيقيّ لا كتلةٌ صلبة (يُعاد بالنهاية)
        final server = await visualSetUp(s1bSasOwner);
        AppLookPref.style.value = style;
        AppColors.setStyle(style);
        try {
          await pumpVisual(t, d, home: (_) => _IdentityBoard(style: style), wrap: (c) => AppLookScope(child: c));
          await settle(t, seconds: 2);
          await shoot(t, s1bSasOwner, 'identity_${AppStyle.values.indexOf(style) + 1}_${style.name}', d, server);
        } finally {
          await t.pumpWidget(const SizedBox.shrink());
          await t.pump(const Duration(seconds: 6));
          await visualTearDown();
          debugDisableShadows = true;
        }
      }, skip: skip);
    }
  }
}

class _IdentityBoard extends StatelessWidget {
  const _IdentityBoard({required this.style});
  final AppStyle style;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final sub = Subscriber.fromJson({
      'idx': '9001',
      'username': 'ali1@najaf',
      'firstname': 'علي حسن',
      'lastname': 'الموسوي',
      'profile_name': 'Business',
      'package_price': 25000,
      'expiration': '2027-01-14 10:00:00',
      'remaining_days': 44,
      'online_status': 1,
      'enabled': 1,
    });
    return Scaffold(
      backgroundColor: AppColors.pageSurface,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.lg, Sp.lg, Sp.huge),
          children: [
            Text('دليل الهويّة — ${_styleName[style]}', style: AppType.title().copyWith(fontSize: 28, height: 1.2)),
            const SizedBox(height: Sp.xs),
            Text(_styleIdea[style]!, style: AppType.body(color: AppColors.textMid).copyWith(height: 1.6)),
            _section('الألوان'),
            _swatches(),
            _section('الخطّ والأحجام'),
            _type(),
            _section('الشكل: الزوايا والظلّ بالأهمّيّة'),
            _shapes(),
            _section('المكوّنات'),
            _components(context, sub),
            _section('الحالة الفارغة'),
            _card(
              child: const ListEmptyNote(
                icon: LucideIcons.inbox300,
                title: 'لا يوجد مشترك في هذا الفلتر',
                hint: 'غيّر الفلتر أو ابحث باسمٍ آخر',
              ),
            ),
            _section('الخطوط الستّة'),
            _fonts(),
          ],
        ),
      ),
    );
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(top: Sp.xxl, bottom: Sp.md),
        child: Row(children: [
          Container(width: 4, height: 18, decoration: BoxDecoration(color: AppColors.brand, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: Sp.sm),
          Text(title, style: AppType.cardTitle()),
        ]),
      );

  Widget _card({required Widget child, double radius = R.card, EdgeInsets padding = const EdgeInsets.all(Sp.lg)}) => Container(
        padding: padding,
        decoration: Look.decor(BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: AppColors.border),
        )),
        child: child,
      );

  Widget _swatches() {
    final rows = <(String, Color)>[
      ('الخلفيّة', AppColors.bgSolid),
      ('السطح', AppColors.surface),
      ('الورقة', AppColors.surfaceSheet),
      ('الغاطس', AppColors.surfaceSunken),
      ('الحدّ', AppColors.border),
      ('العلامة', AppColors.brand),
      ('العلامة الناعمة', AppColors.brandSoftBg),
      ('نجاح', AppColors.success),
      ('تحذير', AppColors.warning),
      ('خطر', AppColors.error),
      ('معلومة', AppColors.info),
      ('النصّ الأعلى', AppColors.textHi),
      ('النصّ', AppColors.textBody),
      ('النصّ الثانويّ', AppColors.textMid),
      ('النصّ الخافت', AppColors.textLow),
    ];
    return _card(
      child: Wrap(
        spacing: Sp.sm,
        runSpacing: Sp.md,
        children: [
          for (final (name, c) in rows)
            SizedBox(
              width: 96,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 44,
                    decoration: BoxDecoration(
                      color: c,
                      borderRadius: BorderRadius.circular(Look.radius(R.md)),
                      border: Border.all(color: AppColors.borderStrong.withValues(alpha: 0.35)),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(name, style: AppType.label().copyWith(fontSize: 12)),
                  Text(_hex(c), textDirection: TextDirection.ltr, style: AppType.micro(color: AppColors.textLow)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _type() => _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('لوحة التحكّم', style: AppType.title()),
            const SizedBox(height: Sp.sm),
            Text('المشتركون — عنوان الكرت', style: AppType.cardTitle()),
            const SizedBox(height: Sp.sm),
            Text('رصيد المدير', style: AppType.label(color: AppColors.textMid)),
            Text('${'2,450,000'} د.ع',
                style: AppType.title(color: AppColors.brand).copyWith(fontSize: Look.num(26), fontWeight: FontWeight.w700)),
            const SizedBox(height: Sp.sm),
            Text('نصٌّ عاديّ: فُعِّل المشترك على باقة Business وينتهي 2027/01/14 · باقي 44 يوم.',
                style: AppType.body(color: AppColors.textBody).copyWith(height: 1.6)),
            const SizedBox(height: Sp.xs),
            Text('نصٌّ خافت للتفاصيل والوقت — قبل 3 س', style: AppType.muted(color: AppColors.textLow)),
            const SizedBox(height: Sp.md),
            Text('الخطّ: ${_fontName[AppLookPref.font.value]} · الأرقام ${Look.modern ? '×1.18' : 'بحجمها'}',
                style: AppType.micro(color: AppColors.textLow)),
          ],
        ),
      );

  Widget _shapes() {
    Widget tile(String title, String note, double r) => Expanded(
          child: Container(
            height: 92,
            padding: const EdgeInsets.all(Sp.md),
            decoration: Look.decor(BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(r),
              border: Border.all(color: AppColors.border),
            )),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppType.label()),
                const Spacer(),
                Text(note, style: AppType.micro(color: AppColors.textLow)),
                Text('زاوية ${Look.radius(r).toInt()}', style: AppType.micro(color: AppColors.textMid)),
              ],
            ),
          ),
        );
    return Row(children: [
      tile('كرت رئيسيّ', 'الأعمق ظلّاً', R.card),
      const SizedBox(width: Sp.sm),
      tile('كرت', 'ظلٌّ ناعم', R.lg),
      const SizedBox(width: Sp.sm),
      tile('صفّ', 'أخفّ', R.md),
    ]);
  }

  Widget _components(BuildContext context, Subscriber sub) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // البطاقة الخضراء — العنصر الأبرز بالهويّة (Look.brandFill: تدرّجٌ ولمعةٌ وظلٌّ أخضر بالزجاجي والمودرن).
          Container(
            padding: const EdgeInsets.all(Sp.xl),
            decoration: Look.brandFill(BoxDecoration(color: AppColors.brandSurface, borderRadius: BorderRadius.circular(R.hero))),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('حسين عبد الأمير', style: AppType.title(color: AppColors.onBrand).copyWith(fontSize: 22)),
                Text('بيانات الدخول', style: AppType.muted(color: AppColors.onBrandSecondary)),
                const SizedBox(height: Sp.md),
                Row(children: [
                  Text('35,000', style: AppType.title(color: AppColors.onBrandDanger).copyWith(fontSize: Look.num(20))),
                  const SizedBox(width: Sp.xs),
                  Text('الدين', style: AppType.muted(color: AppColors.onBrandSecondary)),
                  const Spacer(),
                  Text('Plus · الباقة', style: AppType.label(color: AppColors.onBrandStrong)),
                ]),
              ],
            ),
          ),
          const SizedBox(height: Sp.lg),
          SubscriberCardV3(sub: sub, selected: false, onTap: () {}, onLongPress: () {}),
          const SizedBox(height: Sp.lg),
          const RpSearchBox(query: '', hint: 'ابحث باسم المستخدم أو الاسم…'),
          const SizedBox(height: Sp.lg),
          Row(children: [
            PillTabs<int>(options: const [(0, 'يومي'), (1, 'أسبوعي'), (2, 'شهري')], current: 0, onSelect: (_) {}),
            const Spacer(),
            Switch(value: true, onChanged: (_) {}),
          ]),
          const SizedBox(height: Sp.lg),
          Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
            _chip('متصل', AppColors.successSoftBg, AppColors.success),
            _chip('قارب الانتهاء', AppColors.warningSoftBg, AppColors.warningOnSoft),
            _chip('مدين', AppColors.dangerSoftBg, AppColors.dangerOnSoft),
            _chip('معلومة', AppColors.infoSoftBg, AppColors.info),
          ]),
          const SizedBox(height: Sp.lg),
          ClipRRect(
            borderRadius: BorderRadius.circular(R.pill),
            child: LinearProgressIndicator(value: 0.62, minHeight: 6, backgroundColor: AppColors.border, color: AppColors.brand),
          ),
          const SizedBox(height: Sp.lg),
          Row(children: [
            Expanded(
              child: Container(
                height: H.button,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: AppColors.brand, borderRadius: BorderRadius.circular(Look.radius(R.button))),
                child: Text('تمديد الآن', style: AppType.button(color: AppColors.onBrand)),
              ),
            ),
            const SizedBox(width: Sp.sm),
            FilledButton(onPressed: () {}, child: const Text('حفظ')),
            const SizedBox(width: Sp.xs),
            TextButton(onPressed: () {}, child: const Text('تراجع')),
          ]),
        ],
      );

  Widget _chip(String text, Color bg, Color fg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(R.pill)),
        child: Text(text, style: AppType.pillLabel(color: fg)),
      );

  Widget _fonts() => _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final f in AppFont.values) ...[
              Text(_fontName[f]!, textDirection: TextDirection.ltr, style: AppType.micro(color: AppColors.textLow)),
              Text(
                'اشتراك Business · 25,000 د.ع · باقي 44 يوم',
                style: TextStyle(fontFamily: f.family, fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.textHi, height: 1.5),
              ),
              if (f != AppFont.values.last) Divider(height: Sp.lg, color: AppColors.divider),
            ],
          ],
        ),
      );
}

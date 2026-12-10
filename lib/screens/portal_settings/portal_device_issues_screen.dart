import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/portal_device_issues_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/permission_locked.dart';
import '../../services/merged_mode.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../desktop/desk_widgets.dart';
import '../subscribers/sheets/device_config_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arDays;

/// «أجهزة مشتركيك بتطبيق المشترك» (٧ ديسمبر — المالك: «راوتر يتّصل بالاشتراك + نانو جسر: الإشارة ما تظهر للمشترك… شوف لي وين
/// المشاكل بالضبط» ثمّ «بلش بيهن كلهن»). التشخيص: النانو الجسر خلف راوترٍ لا يُرى بالمسار، فيقرؤه «جهازي» من «IP مخصّص» عند الوكيل
/// وحده — و١٧٧ من ١٧٨ مشتركاً بلا عنوان. هنا القائمة بالسبب، و«إعدادات الجهاز» تفتح نافذة إعداد جهاز المشترك نفسها.
class DeviceIssueText {
  const DeviceIssueText(this.title, this.hint, this.icon, {this.fixHere = true});
  final String title;
  final String hint;
  final IconData icon;

  /// يصلحه الوكيل من «إعدادات الجهاز» (وإلّا فمعلومة).
  final bool fixHere;

  static DeviceIssueText of(DeviceIssue i) => switch (i.kind) {
        'no_address' => DeviceIssueText(tl('لم نجد جهازه — بلا عنوان'),
            tl('راوتره يتّصل بالاشتراك والنانو خلفه جسر، فلا يظهر لموبايله. اكتب «IP مخصّص» للنانو ويوزره وكلمته.'), LucideIcons.searchX300),
        'port_only' => DeviceIssueText(tl('العنوان منفذٌ وحده'),
            tl('«:منفذ» يعني آيبي الساس — لا يصل إليه هاتف المشترك من بيته. اكتب عنوان النانو كاملاً (مثل 10.0.0.5:8080).'), LucideIcons.hash300),
        'address_dead' => DeviceIssueText(
            tl('عنوان النانو لا يردّ'),
            i.vpn == 'dead'
                ? tl('لا يردّ حتى من شبكتك — تغيّر العنوان أو الجهاز مطفأ. صحّح العنوان.')
                : tl('لا يردّ على عنوانه — تأكّد من العنوان ومن أنّ الجهاز يعمل.'),
            LucideIcons.unplug300),
        'wrong_password' => DeviceIssueText(
            tl('كلمة الجهاز غلط'), tl('الجهاز رفض اليوزر والكلمة المحفوظين — صحّحهما.'), LucideIcons.keyRound300),
        'need_password' => DeviceIssueText(tl('ليست لدينا كلمة الجهاز'),
            tl('أضف يوزر الجهاز وكلمته هنا، أو لنوعه بـ«الاعتمادات».'), LucideIcons.keyRound300),
        'phone_cant_reach' => DeviceIssueText(tl('يردّ من شبكتك لكنّ هاتف المشترك لم يصل إليه'),
            tl('إذا فحص من بيته: شبكتك لا توصل المشتركين إلى عناوين الإدارة. وإذا فحص من خارجها، يعود حين يعود إلى البيت.'), LucideIcons.route300,
            fixHere: false),
        'subscriber_entry' => DeviceIssueText(tl('المشترك كاتب بيانات بنفسه وفشلت'),
            tl('اطلب منه «رجوع لبيانات وكيلك» من زرّ الضبط بتطبيقه.'), LucideIcons.userPen300,
            fixHere: false),
        'locked' => DeviceIssueText(tl('الجهاز قفل الدخول مؤقّتاً'), tl('محاولاتٌ خاطئة سابقة — يرجع بعد دقائق.'), LucideIcons.lock300,
            fixHere: false),
        'unsupported' => DeviceIssueText(tl('دخلنا لكن لم نقرأ'), tl('لا نعرف قراءة هذا النوع من الأجهزة بعد.'), LucideIcons.circleHelp300,
            fixHere: false),
        'wifi_password' => DeviceIssueText(tl('كلمة واي فاي الراوتر لا تظهر'),
            tl('كلمة إدارة الراوتر ناقصة أو غلط — أضفها بـ«الجهاز الثاني» هنا أو بكلمات الراوتر بـ«الاعتمادات».'), LucideIcons.wifiOff300),
        'wifi_router' => DeviceIssueText(tl('لا ندعم راوتره لكلمة الواي فاي'),
            tl('الكلمة تظهر لراوترات TP-Link وTenda.'), LucideIcons.router300,
            fixHere: false),
        _ => DeviceIssueText(tl('لا يُقرأ جهازه'), '', LucideIcons.circleAlert300, fixHere: false),
      };
}

String _ago(DateTime? t) {
  if (t == null) return '';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return tl('قبل لحظات');
  if (d.inMinutes < 60) return tl('قبل {0} د', [d.inMinutes]);
  if (d.inHours < 24) return tl('قبل {0} س', [d.inHours]);
  return tl('قبل {0}', [arDays(d.inDays)]);
}

/// البطاقة بـ«بوّابة المشترك» (تبويب الوكيل): كم مشتركاً لا يُقرأ جهازه ⇒ القائمة. خادمٌ أقدم ⇒ لا بطاقة؛ بلا صلاحيّة «الأجهزة» ⇒ مقفلة.
class PortalDeviceIssuesCard extends StatefulWidget {
  const PortalDeviceIssuesCard({super.key, this.load = PortalDeviceIssuesApi.fetch});

  /// للاختبار.
  final Future<DeviceIssuesReply> Function({int days}) load;

  @override
  State<PortalDeviceIssuesCard> createState() => _PortalDeviceIssuesCardState();
}

class _PortalDeviceIssuesCardState extends State<PortalDeviceIssuesCard> {
  DeviceIssuesReply? _r;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    final r = await widget.load(days: 30);
    if (mounted) setState(() => _r = r);
  }

  Future<void> _open() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PortalDeviceIssuesScreen(load: widget.load)));
    if (mounted) _fetch();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final r = _r;
    if (r != null && r.state == DeviceIssuesState.unavailable) return const SizedBox.shrink();
    if (r != null && r.state == DeviceIssuesState.locked) {
      return Padding(
        padding: const EdgeInsets.only(top: Sp.xl),
        child: LockedCard(
            key: const ValueKey('dev-issues-locked'), title: tl('أجهزة مشتركيك بتطبيق المشترك'), icon: LucideIcons.satelliteDish300, block: true),
      );
    }
    final problems = r?.problems ?? 0;
    final sub = r == null
        ? tl('نحسب…')
        : r.state == DeviceIssuesState.error
            ? tl('تعذّر الحساب الآن — اضغط للمحاولة')
            : problems == 0
                ? (r.checked == 0 ? tl('ما فحص أحدٌ من مشتركيك جهازه خلال ٣٠ يوماً') : tl('كلّ أجهزة مشتركيك تنقرأ ✓'))
                : tl('{0} مشتركاً لا يُقرأ جهازهم أو كلمة راوترهم — السبب والإصلاح', [problems]);
    final bad = problems > 0;
    return Padding(
      padding: const EdgeInsets.only(top: Sp.xl),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('dev-issues-card'),
          borderRadius: BorderRadius.circular(R.card),
          onTap: r == null ? null : (r.state == DeviceIssuesState.error ? _fetch : _open),
          child: Container(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.md, Sp.md),
            decoration: Look.decor(BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.card),
              border: Border.all(color: AppColors.border),
            )),
            child: Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: bad ? AppColors.warningSoftBg : AppColors.surfaceSunken,
                  borderRadius: BorderRadius.circular(R.icon),
                ),
                child: Icon(LucideIcons.satelliteDish300, size: 20, color: bad ? AppColors.warning : AppColors.textMid),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tl('أجهزة مشتركيك بتطبيق المشترك'), style: AppType.bodyBold(color: AppColors.textHi)),
                  const SizedBox(height: 2),
                  Text(sub, key: const ValueKey('dev-issues-sub'), style: AppType.muted(color: bad ? AppColors.warning : AppColors.textMid)),
                ]),
              ),
              const SizedBox(width: Sp.sm),
              Icon(tlChevronFwd, size: 18, color: AppColors.textLow),
            ]),
          ),
        ),
      ),
    );
  }
}

class PortalDeviceIssuesScreen extends StatefulWidget {
  const PortalDeviceIssuesScreen({super.key, this.load = PortalDeviceIssuesApi.fetch, this.openDevice});

  final Future<DeviceIssuesReply> Function({int days}) load;

  /// للاختبار: فتح «إعدادات الجهاز» (الافتراضيّ نافذة إعداد جهاز المشترك نفسها).
  final Future<bool?> Function(BuildContext context, DeviceIssue i)? openDevice;

  @override
  State<PortalDeviceIssuesScreen> createState() => _PortalDeviceIssuesScreenState();
}

class _PortalDeviceIssuesScreenState extends State<PortalDeviceIssuesScreen> {
  DeviceIssuesReply? _r;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    final r = await widget.load(days: 30);
    if (mounted) {
      setState(() {
        _r = r;
        _loading = false;
      });
    }
  }

  Future<void> _fix(DeviceIssue i) async {
    final u = i.username;
    if (u == null || u.isEmpty) return;
    // كإعداد الجهاز من كارت الجهاز: صفحة موظّفٍ مقفلة (أو شركةٌ للعرض) ⇒ سببها لا ورقة. القائمة لشركة الجلسة المفتوحة (companyKey null).
    final locked = MergedOps.writeLockAt(null);
    if (locked != null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(locked), backgroundColor: AppColors.errorFill));
      return;
    }
    final changed = widget.openDevice != null
        ? await widget.openDevice!(context, i)
        : await showAppSheet<bool>(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            barrierColor: AppColors.scrim,
            builder: (_) => DeviceConfigSheet(
              username: u,
              subscriberIdx: i.idx,
            ),
          );
    if (changed == true && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(tl('حُفظ — يقرؤه «جهازي» بتطبيق المشترك بالفتحة الجاية')),
        backgroundColor: AppColors.brand,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final title = tl('أجهزة مشتركيك بتطبيق المشترك');
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          iconTheme: IconThemeData(color: AppColors.textHi),
          title: Text(title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        ),
        title: title,
      ),
      body: _loading && _r == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _fetch,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
                children: _body(),
              ),
            ),
    );
  }

  List<Widget> _body() {
    final r = _r;
    if (r == null || r.state == DeviceIssuesState.error) {
      return [_center(LucideIcons.wifiOff300, tl('تعذّر جلب القائمة الآن'), tl('اسحب للأسفل لإعادة المحاولة'))];
    }
    if (r.state == DeviceIssuesState.locked) {
      return [_center(LucideIcons.lock300, tl('لا صلاحيّة'), tl('اطلبها من مديرك (صلاحيّات «الأجهزة»).'))];
    }
    if (r.state == DeviceIssuesState.unavailable) {
      return [_center(LucideIcons.clock300, tl('القائمة غير متاحة بعد'), tl('تتاح بعد تحديث الخادم'))];
    }
    final out = <Widget>[
      _Summary(r: r),
      if (!r.wifiOn) ...[
        const SizedBox(height: Sp.md),
        _Note(
          key: const ValueKey('dev-issues-wifi-off'),
          icon: LucideIcons.wifi300,
          text: tl('مفتاح «كلمة الواي فاي» مطفأ بـ«ما يراه مشتركوك» — لا يرى مشتركوك كلمة واي فاي راوترهم.'),
        ),
      ],
      const SizedBox(height: Sp.md),
    ];
    if (r.items.isEmpty) {
      out.add(_center(LucideIcons.circleCheck300, tl('ما في مشاكل'),
          r.checked == 0 ? tl('ما فحص أحدٌ من مشتركيك جهازه خلال ٣٠ يوماً') : tl('كلّ من فحص جهازه خلال ٣٠ يوماً انقرأ جهازه')));
      return out;
    }
    for (final (n, i) in r.items.indexed) {
      if (n > 0) out.add(const SizedBox(height: Sp.sm));
      out.add(_IssueRow(key: ValueKey('dev-issue-${i.idx}'), i: i, onFix: () => _fix(i)));
    }
    return out;
  }

  Widget _center(IconData icon, String title, String sub) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Sp.huge),
        child: Column(children: [
          Icon(icon, size: 34, color: AppColors.textLow),
          const SizedBox(height: Sp.md),
          Text(title, textAlign: TextAlign.center, style: AppType.bodyBold(color: AppColors.textHi)),
          if (sub.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(sub, textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
          ],
        ]),
      );
}

class _Summary extends StatelessWidget {
  const _Summary({required this.r});
  final DeviceIssuesReply r;

  @override
  Widget build(BuildContext context) {
    Widget cell(String label, int v, Color c, Key key) => Expanded(
          child: Column(key: key, children: [
            Text('$v', style: AppType.title(color: c).copyWith(fontSize: 20)),
            const SizedBox(height: 2),
            Text(label, textAlign: TextAlign.center, maxLines: 2, style: AppType.muted(color: AppColors.textMid)),
          ]),
        );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Sp.md, horizontal: Sp.sm),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tl('آخر {0} يوماً — آخر فحصٍ لكلّ مشترك', [r.days]), textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textLow)),
        const SizedBox(height: Sp.sm),
        Row(children: [
          cell(tl('فحصوا'), r.checked, AppColors.textHi, const ValueKey('dev-sum-checked')),
          cell(tl('ينقرأ'), r.okCount, AppColors.success, const ValueKey('dev-sum-ok')),
          cell(tl('بمشكلة'), r.problems, r.problems > 0 ? AppColors.warning : AppColors.textMid, const ValueKey('dev-sum-problems')),
          cell(tl('فحصوا من خارج البيت'), r.away, AppColors.textMid, const ValueKey('dev-sum-away')),
        ]),
      ]),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({super.key, required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.card)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: AppColors.textMid),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(text, style: AppType.muted(color: AppColors.textMid))),
        ]),
      );
}

class _IssueRow extends StatelessWidget {
  const _IssueRow({super.key, required this.i, required this.onFix});
  final DeviceIssue i;
  final VoidCallback onFix;

  @override
  Widget build(BuildContext context) {
    final t = DeviceIssueText.of(i);
    final when = _ago(i.lastAt);
    return Container(
      padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, Sp.sm),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: AppColors.warningSoftBg, borderRadius: BorderRadius.circular(R.icon)),
            child: Icon(t.icon, size: 18, color: AppColors.warning),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.title, style: AppType.bodyBold(color: AppColors.textHi)),
              const SizedBox(height: 2),
              Wrap(spacing: 6, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (i.username != null)
                  Directionality(
                      textDirection: TextDirection.ltr, child: Text(i.username!, style: AppType.muted(color: AppColors.textHi))),
                if (when.isNotEmpty) Text('· ${tl('آخر فحص')} $when', style: AppType.muted(color: AppColors.textLow)),
              ]),
              if (t.hint.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(t.hint, style: AppType.muted(color: AppColors.textMid)),
              ],
            ]),
          ),
        ]),
        if (t.fixHere && i.username != null)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              key: ValueKey('dev-issue-fix-${i.idx}'),
              onPressed: onFix,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.brand,
                padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 4),
                minimumSize: const Size(0, 34),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(LucideIcons.settings300, size: 15, color: AppColors.brand),
              label: Text(tl('إعدادات الجهاز'), style: AppType.bodyBold(color: AppColors.brand)),
            ),
          ),
      ]),
    );
  }
}

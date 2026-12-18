import 'dart:io' show Platform;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/conn_vpn_api.dart';
import '../../core/util/bidi.dart';
import '../../core/util/server_time.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «ربط VPN» بالتطبيق (٣ نوفمبر — كالويب /v2/connection-alerts): نفق الشركة أو الربط التلقائيّ أو ملفّ الوكيل، و«فحص الاتصال»،
/// و«الاتصال العكسي عند الخروج من الشبكة». الأسرار تُرسل للخادم مرّةً وتُحفظ مشفّرة هناك — لا تبقى في التطبيق.
/// فورتي (١٠ ديسمبر — المالك: «… شركه هوايزين … نعم هو الوكيل يخلي يوزر باسورد»): بدل الملفّ عنوان خادم فورتي ومنفذه ويوزره وكلمة
/// مروره كما في FortiClient (الخادم يثبّت شهادته ويحفظه كملفّ الوكيل).
/// WireGuard (١٠ ديسمبر — المالك: «ونريد نسوي نظام ثاني وهو wirgraud هم»): نصّ ملفّ ‎.conf يُلصق أو يُختار ملفّه، حين يقبله الخادم.
class ConnVpnScreen extends StatefulWidget {
  const ConnVpnScreen({super.key});

  @override
  State<ConnVpnScreen> createState() => _ConnVpnScreenState();
}

class _ConnVpnScreenState extends State<ConnVpnScreen> {
  ConnVpnStatus? _st;
  bool _loading = true;
  String? _busy; // analyze | save | delete | test | reverse | forti | wg
  ConnVpnTest? _test;
  String? _ovpn;
  String _fileName = '';
  ConnVpnAnalysis? _analysis;
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _keyPass = TextEditingController();
  // فورتي: النموذج مفتوحٌ بدل الملفّ
  bool _fortiOpen = false;
  final _fHost = TextEditingController();
  final _fPort = TextEditingController();
  final _fUser = TextEditingController();
  final _fPass = TextEditingController();
  // WireGuard: نموذج اللصق مفتوحٌ بدل الملفّ — المحفوظ لا يُعرض (فيه المفتاح الخاصّ) فالاستبدال لصقٌ كامل
  bool _wgOpen = false;
  final _wgConf = TextEditingController();

  /// سبب رفض الحفظ (ملفّ OpenVPN أو فورتي) بنصّ الخادم — يبقى ظاهراً بالأحمر داخل النموذج حتى المحاولة التالية أو إغلاقه (المالك ١٠ ديسمبر:
  /// «خلّي السبب يبقى ظاهر» — كان إشعاراً يختفي فلا يُعرف لماذا لم يُحفظ: منفذ 443 بدل 4433).
  String? _saveErr;

  /// بعد حفظ VPN جديد: نتيجة الفحص المحفوظة بالخادم تخصّ الطريق القديم ⇒ لا تُعرض حتى فحصٍ جديد (المالك ١٠ ديسمبر: ظهرت «لم يتّصل
  /// حسابك على سوبرنت الثالث» بعد حفظ فورتي فظُنّت نتيجته).
  bool _hideLast = false;

  /// سبب تعذّر «فحص الاتصال» (مثل «انتظر دقيقة بين فحصٍ وآخر») — يبقى مكان النتيجة حتى الفحص التالي بدل إشعارٍ يختفي.
  String? _testErr;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    _keyPass.dispose();
    _fHost.dispose();
    _fPort.dispose();
    _fUser.dispose();
    _fPass.dispose();
    _wgConf.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final st = await ConnVpnApi.status();
    if (!mounted) return;
    setState(() {
      _st = st;
      _loading = false;
    });
  }

  void _say(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _pick() async {
    // الهاتف: أيّ ملفّ (امتداد .ovpn لا نوع MIME ثابتاً له)؛ الحاسبة: ملفّات OpenVPN
    final desktop = !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    final f = await openFile(acceptedTypeGroups: [
      if (desktop) const XTypeGroup(label: 'OpenVPN', extensions: ['ovpn', 'conf', 'txt']),
    ]);
    if (f == null) return;
    if (await f.length() > ConnVpnApi.maxFileBytes) {
      _say(tl('الملفّ أكبر من المعقول'));
      return;
    }
    final String text;
    try {
      text = await f.readAsString();
    } catch (_) {
      _say(tl('تعذّرت قراءة الملفّ — اختر ملفّ ‎.ovpn'));
      return;
    }
    _fPass.clear();
    _wgConf.clear();
    setState(() {
      _fortiOpen = false;
      _wgOpen = false;
      _saveErr = null;
      _busy = 'analyze';
      _ovpn = text;
      _fileName = f.name;
      _analysis = null;
    });
    final r = await ConnVpnApi.analyze(text);
    if (!mounted) return;
    // ملفّ WireGuard من زرّ OpenVPN ⇒ نموذج WireGuard بنصّه مباشرةً (لا «مرفوض» يحيّر الوكيل)
    if (r.analysis?.isWg == true && _st?.wgSupported == true) {
      _wgConf.text = text;
      setState(() {
        _busy = null;
        _ovpn = null;
        _fileName = '';
        _analysis = null;
        _wgOpen = true;
      });
      return;
    }
    setState(() {
      _busy = null;
      _analysis = r.analysis;
      if (r.analysis == null) _ovpn = null;
    });
    if (r.analysis == null) _say(r.message ?? tl('تعذّر فحص الملفّ'));
  }

  bool get _canSave {
    final a = _analysis;
    if (a == null || !a.ok || _busy != null) return false;
    if (a.needsAuth && (_user.text.trim().isEmpty || _pass.text.isEmpty)) return false;
    if (a.needsKeyPassword && _keyPass.text.isEmpty) return false;
    return true;
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() {
      _busy = 'save';
      _saveErr = null;
    });
    final r = await ConnVpnApi.save(
      ovpn: _ovpn!,
      username: _user.text.trim(),
      password: _pass.text,
      keyPassword: _keyPass.text,
    );
    if (!mounted) return;
    setState(() {
      _busy = null;
      if (!r.ok) _saveErr = r.message ?? tl('تعذّر الحفظ');
    });
    if (r.ok) _say(r.message ?? tl('حُفظ الملفّ مشفّراً'));
    if (r.ok) {
      _cancel();
      setState(() {
        _test = null;
        _testErr = null;
        _hideLast = true;
      });
      await _load();
    }
  }

  void _cancel() {
    setState(() {
      _ovpn = null;
      _analysis = null;
      _fileName = '';
      _saveErr = null;
    });
    _pass.clear();
    _keyPass.clear();
  }

  /// فورتي: يُفتح النموذج (المحفوظ فورتي ⇒ بعنوانه ويوزره، والباسورد فارغٌ = يبقى المحفوظ).
  void _openForti(ConnVpnStatus st) {
    _cancel();
    final realm = st.fortiRealm ?? '';
    _fHost.text = st.isForti ? '${st.fortiHost ?? ''}${realm.isEmpty ? '' : '/$realm'}' : '';
    _fPort.text = st.isForti && st.fortiPort != null ? '${st.fortiPort}' : '';
    _fUser.text = st.isForti ? (st.profileUser ?? '') : '';
    _fPass.clear();
    _wgConf.clear();
    setState(() {
      _fortiOpen = true;
      _wgOpen = false;
      _saveErr = null;
    });
  }

  void _closeForti() {
    _fPass.clear();
    setState(() {
      _fortiOpen = false;
      _saveErr = null;
    });
  }

  bool _canSaveForti(ConnVpnStatus st) =>
      _busy == null && _fHost.text.trim().isNotEmpty && _fUser.text.trim().isNotEmpty && (st.isForti || _fPass.text.isNotEmpty);

  Future<void> _saveForti(ConnVpnStatus st) async {
    if (!_canSaveForti(st)) return;
    setState(() {
      _busy = 'forti';
      _saveErr = null;
    });
    final r = await ConnVpnApi.saveForti(host: _fHost.text, port: _fPort.text, username: _fUser.text, password: _fPass.text);
    if (!mounted) return;
    setState(() {
      _busy = null;
      if (!r.ok) _saveErr = r.message ?? tl('تعذّر الحفظ');
    });
    if (r.ok) _say(r.message ?? tl('حُفظ مشفّراً — جرّب «فحص الاتصال»'));
    if (r.ok) {
      _closeForti();
      setState(() {
        _test = null;
        _testErr = null;
        _hideLast = true;
      });
      await _load();
    }
  }

  /// WireGuard: يُفتح نموذج اللصق فارغاً (المحفوظ لا يُعرض لأنّ فيه المفتاح الخاصّ — الاستبدال لصقٌ كامل).
  void _openWg() {
    _cancel();
    _fPass.clear();
    _wgConf.clear();
    setState(() {
      _fortiOpen = false;
      _wgOpen = true;
      _saveErr = null;
    });
  }

  void _closeWg() {
    _wgConf.clear();
    setState(() {
      _wgOpen = false;
      _saveErr = null;
    });
  }

  /// «اختر ملفّ ‎.conf» داخل النموذج: نصّه في الحقل ليُرى قبل الحفظ — لا تحليل هنا، الحفظ يتحقّق.
  Future<void> _pickWg() async {
    final desktop = !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    final f = await openFile(acceptedTypeGroups: [
      if (desktop) const XTypeGroup(label: 'WireGuard', extensions: ['conf', 'txt']),
    ]);
    if (f == null || !mounted) return;
    if (await f.length() > ConnVpnApi.maxWgBytes) {
      if (mounted) setState(() => _saveErr = tl('الملفّ أكبر من المعقول لإعداد WireGuard'));
      return;
    }
    final String text;
    try {
      text = await f.readAsString();
    } catch (_) {
      if (mounted) setState(() => _saveErr = tl('تعذّرت قراءة الملفّ — اختر ملفّ ‎.conf'));
      return;
    }
    if (!mounted) return;
    _wgConf.text = text;
    setState(() => _saveErr = null);
  }

  bool get _canSaveWg => _busy == null && _wgConf.text.trim().isNotEmpty;

  Future<void> _saveWg() async {
    if (!_canSaveWg) return;
    setState(() {
      _busy = 'wg';
      _saveErr = null;
    });
    final r = await ConnVpnApi.saveWg(conf: _wgConf.text);
    if (!mounted) return;
    setState(() {
      _busy = null;
      if (!r.ok) _saveErr = r.message ?? tl('تعذّر الحفظ');
    });
    if (r.ok) _say(r.message ?? tl('حُفظ مشفّراً — جرّب «فحص الاتصال»'));
    if (r.ok) {
      _closeWg();
      setState(() {
        _test = null;
        _testErr = null;
        _hideLast = true;
      });
      await _load();
    }
  }

  Future<void> _remove() async {
    final forti = _st?.isForti == true;
    final wg = _st?.isWg == true;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(forti ? tl('حذف إعداد فورتي؟') : wg ? tl('حذف إعداد WireGuard؟') : tl('حذف ملفّ الـVPN؟')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tl('إلغاء'))),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tl('حذف'))),
        ],
      ),
    );
    if (yes != true) return;
    setState(() => _busy = 'delete');
    final r = await ConnVpnApi.remove();
    if (!mounted) return;
    setState(() {
      _busy = null;
      _test = null;
      _testErr = null;
      // حُذف الطريق ⇒ آخر نتيجةٍ محفوظة تخصّ المحذوف
      if (r.ok) _hideLast = true;
    });
    if (!r.ok) _say(r.message ?? tl('تعذّر الحذف'));
    await _load();
  }

  Future<void> _runTest() async {
    setState(() {
      _busy = 'test';
      _test = null;
      _testErr = null;
    });
    final r = await ConnVpnApi.test();
    if (!mounted) return;
    setState(() {
      _busy = null;
      _test = r.result;
      if (r.result != null) _hideLast = false;
      // تعذّر الفحص نفسه (رفضٌ أو انقطاع) ⇒ السبب مكان النتيجة — لا نتيجةٌ قديمة توهم أنّها الجديدة
      if (r.result == null) _testErr = r.message ?? tl('تعذّر الفحص');
    });
    await _load();
  }

  /// «تعديل اليوزر والباسورد» بلا رفع الملفّ من جديد (٥ نوفمبر) — نافذةٌ ثمّ «حفظ وفحص الاتصال».
  Future<void> _editCredentials(ConnVpnStatus st) async {
    final user = TextEditingController(text: st.profileUser ?? '');
    final pass = TextEditingController();
    final keyPass = TextEditingController();
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      barrierColor: AppColors.scrim,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(R.sheet))),
      builder: (c) => Padding(
        padding: EdgeInsets.fromLTRB(Sp.lg, Sp.lg, Sp.lg, MediaQuery.of(c).viewInsets.bottom + Sp.xl),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tl('تعديل بيانات الـVPN'), style: AppType.sheetTitle()),
          const SizedBox(height: 2),
          Text(tl('الملفّ نفسه يبقى — تغيّر اليوزر وكلمة المرور وحدهما. كلمة المرور الفارغة تبقى كما هي.'),
              style: AppType.micro(color: AppColors.textMid)),
          const SizedBox(height: Sp.md),
          _field(user, tl('يوزر الـVPN')),
          const SizedBox(height: Sp.sm),
          _field(pass, tl('كلمة مرور الـVPN الجديدة'), secret: true),
          const SizedBox(height: Sp.sm),
          _field(keyPass, tl('كلمة مرور المفتاح (إن وُجدت)'), secret: true),
          const SizedBox(height: Sp.md),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), backgroundColor: AppColors.brand),
            child: Text(tl('حفظ وفحص الاتصال')),
          ),
        ]),
      ),
    );
    final u = user.text.trim();
    final p = pass.text;
    final k = keyPass.text;
    user.dispose();
    pass.dispose();
    keyPass.dispose();
    if (saved != true || !mounted) return;
    setState(() => _busy = 'save');
    final r = await ConnVpnApi.updateCredentials(
        username: u != (st.profileUser ?? '') ? u : null, password: p, keyPassword: k);
    if (!mounted) return;
    setState(() => _busy = null);
    _say(r.message ?? (r.ok ? tl('حُفظ') : tl('تعذّر الحفظ')));
    if (r.ok) await _runTest();
  }

  Future<void> _reverse(bool on) async {
    setState(() => _busy = 'reverse');
    final r = await ConnVpnApi.reverse(on);
    if (!mounted) return;
    setState(() => _busy = null);
    _say(r.message ?? (r.ok ? tl('تم') : tl('تعذّر الحفظ')));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.appBar,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: IconThemeData(color: AppColors.textHi),
        title: Text(tl('ربط VPN'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _st == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(Sp.xl),
                    child: Text(tl('«ربط VPN» غير متاحٍ لحسابك بعد — لصاحب الحساب حين يُفتح له «تنبيه المشترك».'),
                        textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
                    children: _body(_st!),
                  ),
                ),
    );
  }

  List<Widget> _body(ConnVpnStatus st) {
    final shown = _test ?? (_hideLast ? null : st.lastTest);
    // ملفٌّ يُحلَّل أو نموذج فورتي أو WireGuard مفتوح ⇒ تختفي الملاحظات وسطر المحفوظ وأزرار الإضافة
    final editing = _analysis != null || _fortiOpen || _wgOpen;
    return [
      Text(
        tl('ملفٌّ واحد يفحص مشتركينك وأجهزتك وأنت خارج شبكتك — حين تضغط «فحص الآن» بقسم المشتركين أو الأجهزة. '
        'وعلى شبكتك يفحص هاتفك بنفسه.'
        // صفحةٌ تمرّ من VPN رئيسيّتها لا مفتاح «اتصال عكسي» لها أدناه (يتبع الرئيسيّة)
        '{0}', [st.viaMain ? '' : tl(' وإن فعّلت «الاتصال العكسي» أدناه يقيس النظام وحده للتنبيهات كلّ نصف ساعة نهاراً وساعة ليلاً.')]),
        style: AppType.muted(color: AppColors.textMid),
      ),
      const SizedBox(height: Sp.sm),
      Wrap(spacing: Sp.sm, children: [
        for (final t in const ['المشتركين', 'الأجهزة'])
          Container(
            padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.brandSoftBg,
              borderRadius: BorderRadius.circular(R.pill),
              border: Border.all(color: AppColors.brandSoftBorder),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(LucideIcons.check300, size: 13, color: AppColors.brandOnSoft),
              const SizedBox(width: 3),
              Text(t, style: AppType.micro(color: AppColors.brandOnSoft).copyWith(fontWeight: FontWeight.w700)),
            ]),
          ),
      ]),
      const SizedBox(height: Sp.sm),
      // ⛔ المالك ٤ نوفمبر: النظام يفحص من ربط VPN وفعّل «الاتصال العكسي» وحده — الحال بكلمةٍ واحدة.
      // ١١ نوفمبر: صفحةٌ تمرّ من VPN صفحتها الرئيسيّة ⇒ حالها هذا (لا «من موبايلك فقط»)
      _box(
        color: st.remoteScan || st.viaMain ? AppColors.successSoftBg : null,
        border: st.remoteScan || st.viaMain ? AppColors.successSoftBorder : null,
        child: Row(children: [
          Icon(st.remoteScan || st.viaMain ? LucideIcons.shieldCheck300 : LucideIcons.smartphone300, size: 18,
              color: st.remoteScan || st.viaMain ? AppColors.success : AppColors.textMid),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              st.viaMain
                  ? tl('تمرّ من VPN {0}{1}', [st.viaManager ? tl('مديرك الرئيسيّ') : tl('صفحتك الرئيسيّة'), st.mainLabel!.isEmpty ? '' : ' ${iso(st.mainLabel!)}'])
                  : st.remoteScan
                      ? tl('النظام يفحص شبكتك عبر الـVPN وأنت بعيد')
                      : tl('الفحص الآن من هاتفك وأنت على شبكتك فقط'),
              style: AppType.bodyStrong(color: AppColors.textHi),
            ),
          ),
        ]),
      ),
      const SizedBox(height: Sp.md),
      if (st.covered && !st.profileSaved && !editing) ...[
        _note(
          text: tl('شركتك ({0}) متاحة عبر نفق النظام — لا تحتاج ملفّاً. {1}', [st.companyLabel, st.companyHealthy ? tl('النفق قائم') : tl('النفق يعيد الاتّصال')]),
          hint: tl('نفق الشركة لا يصل إلى أجهزتك؟ أضف ملفّك ويُستعمل هو أوّلاً.'),
        ),
        const SizedBox(height: Sp.sm),
        OutlinedButton.icon(
          onPressed: _busy == null ? _pick : null,
          icon: _busy == 'analyze'
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(LucideIcons.upload300, size: 18),
          label: Text(tl('أضف ملفّك (اختياريّ)')),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        ),
        _switchKind(tl('أو فورتي (FortiClient)'), () => _openForti(st)),
        if (st.wgSupported) _switchKind(tl('أو WireGuard'), _openWg),
      ] else ...[
        if (st.covered && st.profileSaved && !editing) ...[
          _note(text: tl('ملفّك يُستعمل أوّلاً، ونفق شركتك ({0}) احتياط.', [st.companyLabel])),
          const SizedBox(height: Sp.sm),
        ],
        if (st.autoLinked && !editing) ...[
          _note(
            text: tl('متاحٌ ربطك عبر {0} بحسابك {1} بلا ملف — جرّب «فحص الاتصال» ثمّ فعّل «الاتصال العكسي».', [st.autoLabel, iso(st.autoUser ?? '')]),
            hint: tl('يوزرك هناك مختلف؟ ارفع ملفّك بيوزرك وكلمة مرورك.'),
          ),
          const SizedBox(height: Sp.sm),
        ],
        if (st.viaMain && !editing) ...[
          // المدير الفرعيّ الداخل بحسابه هو: مشتركوه وتنبيههم وحدهما عبر VPN مديره — أجهزته تحتاج ملفّاً لها
          if (st.viaManager)
            _note(
              text: tl('فحص مشتركي هذه الصفحة وتنبيههم يمرّ من VPN مديرك الرئيسيّ بلا ملفٍّ هنا، والفحص التلقائيّ وأنت بعيد يتبع «الاتصال العكسي» عنده.'),
              hint: tl('أجهزة هذه الصفحة تحتاج ملفّ VPN لها — ارفعه ويُستعمل هو لكلّ شيء.'),
            )
          else
            _note(
              text: tl('فحص مشتركي هذه الصفحة وأجهزتها يمرّ من VPN صفحتك الرئيسيّة بلا ملفٍّ هنا، والفحص التلقائيّ وأنت بعيد يتبع «الاتصال العكسي» فيها.'),
              hint: tl('شبكة هذه الصفحة غير شبكة الرئيسيّة؟ ارفع ملفّ VPN لها ويُستعمل هو.'),
            ),
          const SizedBox(height: Sp.sm),
        ],
        if (st.profileSaved && !editing) ...[
          if (st.isForti) _fortiSavedBox(st) else if (st.isWg) _wgSavedBox(st) else _box(
            child: Row(children: [
              Icon(LucideIcons.fileLock300, size: 18, color: AppColors.brand),
              const SizedBox(width: Sp.sm),
              // ١٠ ديسمبر (المالك: «صلحه حبي ابحث وين تنقص الشاشات»): كان سطراً بـ«…» يُقصّ على ٣٢٠ («ملفّك محفو…») — الاسم سطرٌ واليوزر
              // تحته، يلتفّان ولا يُقصّان، و«استبدال» أيقونةٌ بتلميحها كفورتي وWireGuard
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tl('ملفّك محفوظ مشفّراً'), style: AppType.body(color: AppColors.textHi)),
                  if (st.profileUser != null)
                    Text(tl('اليوزر {0}', [iso(st.profileUser!)]), style: AppType.micro(color: AppColors.textMid))
                  else if (st.profileHasAuth)
                    Text(tl('مع اليوزر وكلمة المرور'), style: AppType.micro(color: AppColors.textMid)),
                ]),
              ),
              if (st.profileHasAuth)
                IconButton(
                  tooltip: tl('تعديل اليوزر وكلمة المرور'),
                  onPressed: _busy == null ? () => _editCredentials(st) : null,
                  icon: Icon(LucideIcons.pencil300, size: 18, color: AppColors.textMid),
                ),
              IconButton(
                tooltip: tl('استبدال'),
                onPressed: _busy == null ? _pick : null,
                icon: Icon(LucideIcons.upload300, size: 18, color: AppColors.textMid),
              ),
              IconButton(
                tooltip: tl('حذف'),
                onPressed: _busy == null ? _remove : null,
                icon: Icon(LucideIcons.trash2300, size: 18, color: AppColors.dangerOnSoft),
              ),
            ]),
          ),
          _switchRow(st),
          const SizedBox(height: Sp.sm),
          _userWarn(),
        ] else if (!editing) ...[
          OutlinedButton.icon(
            onPressed: _busy == null ? _pick : null,
            icon: _busy == 'analyze'
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(LucideIcons.upload300, size: 18),
            label: Text(st.autoLinked
                ? tl('ارفع ملفّك بيوزرك (اختياريّ)')
                : st.viaMain
                    ? tl('ارفع ملفّ VPN لهذه الصفحة (اختياريّ)')
                    : tl('ارفع ملفّ VPN (‎.ovpn)')),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          ),
          const SizedBox(height: Sp.sm),
          OutlinedButton.icon(
            onPressed: _busy == null ? () => _openForti(st) : null,
            icon: const Icon(LucideIcons.shieldCheck300, size: 18),
            label: Text(tl('فورتي (FortiClient)')),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          ),
          if (st.wgSupported) ...[
            const SizedBox(height: Sp.sm),
            OutlinedButton.icon(
              onPressed: _busy == null ? _openWg : null,
              icon: const Icon(LucideIcons.shieldCheck300, size: 18),
              label: const Text('WireGuard'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            ),
          ],
          if (!st.viaMain) ...[const SizedBox(height: Sp.sm), _userWarn()],
        ],
        if (_analysis != null) ...[const SizedBox(height: Sp.sm), _analysisBox(_analysis!)],
        if (_fortiOpen) ...[const SizedBox(height: Sp.sm), _fortiBox(st)],
        if (_wgOpen) ...[const SizedBox(height: Sp.sm), _wgBox(st)],
      ],
      if (st.canTest) ...[
        const SizedBox(height: Sp.md),
        OutlinedButton.icon(
          onPressed: _busy == null ? _runTest : null,
          icon: _busy == 'test'
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(LucideIcons.refreshCw300, size: 18),
          label: Text(_busy == 'test' ? tl('يفحص… (قد يأخذ دقيقة)') : tl('فحص الاتصال')),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        ),
        if (_testErr != null && _busy != 'test') ...[
          const SizedBox(height: Sp.sm),
          _saveErrBox(_testErr!, key: const ValueKey('vpn-test-error')),
        ] else if (shown != null && _busy != 'test') ...[
          const SizedBox(height: Sp.sm),
          _box(
            color: shown.connected ? AppColors.successSoftBg : AppColors.dangerSoftBg,
            border: shown.connected ? AppColors.successSoftBorder : AppColors.dangerSoftBorder,
            child: Text(
              '${shown.message}${shown.atMs != null ? ' · ${timeAgoAr(DateTime.fromMillisecondsSinceEpoch(shown.atMs!))}' : ''}',
              style: AppType.body(color: shown.connected ? AppColors.textHi : AppColors.dangerOnSoft),
            ),
          ),
        ],
        // صفحةٌ تمرّ من VPN رئيسيّتها: فحصها التلقائيّ يتبع «الاتصال العكسي» بالرئيسيّة — لا مفتاح هنا يوهم بغير ذلك
        if (!st.viaMain) ...[
          const SizedBox(height: Sp.md),
          _box(
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tl('الاتصال العكسي عند الخروج من الشبكة'), style: AppType.bodyStrong(color: AppColors.textHi)),
                  const SizedBox(height: 2),
                  Text(tl('مفعّلاً: حين لا يقيس تطبيقك من شبكتك ٢٠ دقيقة، يقيس النظام عبر الـVPN. مطفأً: الفحص من هاتفك وأنت على شبكتك فقط.'),
                      style: AppType.micro(color: AppColors.textMid)),
                ]),
              ),
              Switch.adaptive(
                value: st.reverse,
                activeTrackColor: AppColors.brand,
                onChanged: _busy == null ? _reverse : null,
              ),
            ]),
          ),
        ],
        if (st.sweepAtMs != null) ...[
          const SizedBox(height: Sp.sm),
          Text(
            tl('آخر جولة {0}: {1} متّصلاً، '
            'وصل {2}، وقُرئ {3}.', [timeAgoAr(DateTime.fromMillisecondsSinceEpoch(st.sweepAtMs!)), st.sweepOnline, st.sweepReachable, st.sweepReadable]),
            style: AppType.micro(color: AppColors.textMid),
          ),
        ],
      ],
    ];
  }

  /// تنبيه اليوزر (المالك ١٨ ديسمبر: «حطها تنبيه للوكيل من يربط الملف ويفعل وضع الvpn»): النظام يبقى متّصلاً بيوزر هذا الربط —
  /// «الاتصال العكسي» (فحص الأجهزة كلّ دقيقة والتطبيق مغلق) و«وضع VPN» — فيوزرٌ يستعمله الوكيل بنفسه قد يُقطع اتّصاله.
  Widget _userWarn() => Container(
        key: const ValueKey('vpn-user-warn'),
        padding: const EdgeInsets.all(Sp.md),
        decoration: BoxDecoration(
          color: AppColors.warningSoftBg,
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: AppColors.warningSoftBorder),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(LucideIcons.triangleAlert300, size: 18, color: AppColors.warning),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              tl('اجعل لهذا الربط يوزر VPN خاصّاً بنظامنا: مع «الاتصال العكسي» و«وضع VPN» يبقى النظام متّصلاً به ليفحص '
                  'أجهزتك وينبّهك والتطبيق مغلق، فإن استعملتَ اليوزر نفسه بجهازك أو راوترك فقد ينقطع اتّصالك.'),
              style: AppType.body(color: AppColors.warningOnSoft),
            ),
          ),
        ]),
      );

  /// سطرٌ صغير لإضافة نوعٍ آخر (فورتي أو WireGuard) بجانب نفق الشركة
  Widget _switchKind(String label, VoidCallback onTap) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
          onPressed: _busy == null ? onTap : null,
          child: Text(label, style: AppType.micro(color: AppColors.textMid)),
        ),
      );

  /// «أو بدلاً منه:» — الأنواع الأخرى التي يقبلها الخادم (ملفّ OpenVPN · فورتي · WireGuard)، كالموقع
  Widget _switchRow(ConnVpnStatus st) => Padding(
        padding: const EdgeInsetsDirectional.only(start: Sp.xs),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(tl('أو بدلاً منه:'), style: AppType.micro(color: AppColors.textMid)),
            if (st.isForti || st.isWg) _switchLink(tl('ملفّ OpenVPN'), _pick),
            if (!st.isForti) _switchLink(tl('فورتي (FortiClient)'), () => _openForti(st)),
            if (!st.isWg && st.wgSupported) _switchLink('WireGuard', _openWg),
          ],
        ),
      );

  Widget _switchLink(String label, VoidCallback onTap) => TextButton(
        onPressed: _busy == null ? onTap : null,
        style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: Sp.sm), minimumSize: const Size(0, 40)),
        child: Text(label, style: AppType.micro(color: AppColors.brand).copyWith(fontWeight: FontWeight.w700)),
      );

  /// WireGuard المحفوظ: نقطة خادمه، «استبدال» (لصقٌ كامل — المفتاح الخاصّ لا يُعرض) و«حذف»
  Widget _wgSavedBox(ConnVpnStatus st) => _box(
        child: Row(children: [
          Icon(LucideIcons.shieldCheck300, size: 18, color: AppColors.brand),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tl('WireGuard محفوظ مشفّراً'), style: AppType.body(color: AppColors.textHi)),
              if (st.wgWhere.isNotEmpty) Text(iso(st.wgWhere), style: AppType.micro(color: AppColors.textMid)),
            ]),
          ),
          IconButton(
            tooltip: tl('استبدال إعداد WireGuard'),
            onPressed: _busy == null ? _openWg : null,
            icon: Icon(LucideIcons.upload300, size: 18, color: AppColors.textMid),
          ),
          IconButton(
            tooltip: tl('حذف'),
            onPressed: _busy == null ? _remove : null,
            icon: Icon(LucideIcons.trash2300, size: 18, color: AppColors.dangerOnSoft),
          ),
        ]),
      );

  /// نموذج WireGuard: نصّ ملفّ ‎.conf يُلصق أو يُختار ملفّه
  Widget _wgBox(ConnVpnStatus st) => _box(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(LucideIcons.shieldCheck300, size: 18, color: AppColors.brand),
            const SizedBox(width: Sp.xs),
            Expanded(
              child: Text('WireGuard', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyStrong(color: AppColors.textHi)),
            ),
          ]),
          const SizedBox(height: 2),
          Text(tl('الصق نصّ ملفّ الإعداد (‎.conf) كما يصدّره تطبيق WireGuard أو راوترك، أو اختر الملفّ.'),
              style: AppType.micro(color: AppColors.textMid)),
          const SizedBox(height: Sp.sm),
          TextField(
            key: const ValueKey('wg-conf'),
            controller: _wgConf,
            minLines: 6,
            maxLines: 12,
            keyboardType: TextInputType.multiline,
            enableSuggestions: false,
            autocorrect: false,
            textDirection: TextDirection.ltr,
            onChanged: (_) => setState(() {}),
            style: AppType.input(color: AppColors.textHi).copyWith(fontSize: 13, height: 1.35),
            decoration: InputDecoration(
              labelText: tl('إعداد WireGuard'),
              alignLabelWithHint: true,
              hintText: '[Interface]\nPrivateKey = …\nAddress = 10.66.66.2/32\n\n[Peer]\nPublicKey = …\nEndpoint = vpn.example.com:51820\nAllowedIPs = 10.0.0.0/8',
              hintTextDirection: TextDirection.ltr,
              filled: true,
              fillColor: AppColors.surfaceInput,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(R.sm),
                borderSide: BorderSide(color: AppColors.borderSoft),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(R.sm),
                borderSide: BorderSide(color: AppColors.borderSoft),
              ),
              isDense: true,
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _busy == null ? _pickWg : null,
              icon: const Icon(LucideIcons.upload300, size: 16),
              label: Text(tl('اختر ملفّ ‎.conf')),
            ),
          ),
          Text(
            [
              if (st.isWg) tl('المحفوظ لا يُعرض لأنّ فيه المفتاح الخاصّ — الصق الإعداد كاملاً لاستبداله.'),
              tl('يُحفظ مشفّراً ونمرّ منه إلى شبكاتك الداخليّة وحدها. اعمل له Peer خاصّاً بالفحص — المفتاح نفسه لا يعمل من جهازين معاً.'),
            ].join(' '),
            style: AppType.micro(color: AppColors.textMid),
          ),
          if (_saveErr != null) ...[const SizedBox(height: Sp.sm), _saveErrBox(_saveErr!)],
          const SizedBox(height: Sp.md),
          Row(children: [
            Expanded(
              child: SheetFooterBar(label: tl('احفظ'), icon: LucideIcons.check300, busy: _busy == 'wg', enabled: _canSaveWg, onPressed: _saveWg),
            ),
          ]),
          Align(alignment: AlignmentDirectional.centerStart, child: TextButton(onPressed: _closeWg, child: Text(tl('إلغاء')))),
        ]),
      );

  /// فورتي المحفوظ: عنوانه ويوزره، «تعديل» (النموذج نفسه) و«حذف»
  Widget _fortiSavedBox(ConnVpnStatus st) => _box(
        child: Row(children: [
          Icon(LucideIcons.shieldCheck300, size: 18, color: AppColors.brand),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // يلتفّ ولا يُقصّ (عنوانٌ أو يوزرٌ طويل على ٣٢٠ بخطٍّ مكبّر)
              Text(tl('فورتي محفوظ مشفّراً'), style: AppType.body(color: AppColors.textHi)),
              if (st.fortiWhere.isNotEmpty) Text(iso(st.fortiWhere), style: AppType.micro(color: AppColors.textMid)),
              if (st.profileUser != null && st.profileUser!.isNotEmpty)
                Text(tl('اليوزر {0}', [iso(st.profileUser!)]), style: AppType.micro(color: AppColors.textMid)),
            ]),
          ),
          IconButton(
            tooltip: tl('تعديل إعداد فورتي'),
            onPressed: _busy == null ? () => _openForti(st) : null,
            icon: Icon(LucideIcons.pencil300, size: 18, color: AppColors.textMid),
          ),
          IconButton(
            tooltip: tl('حذف'),
            onPressed: _busy == null ? _remove : null,
            icon: Icon(LucideIcons.trash2300, size: 18, color: AppColors.dangerOnSoft),
          ),
        ]),
      );

  /// نموذج فورتي كما في FortiClient: عنوان الخادم (Remote Gateway)، المنفذ، اليوزر، كلمة المرور
  Widget _fortiBox(ConnVpnStatus st) => _box(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(LucideIcons.shieldCheck300, size: 18, color: AppColors.brand),
            const SizedBox(width: Sp.xs),
            Expanded(
              child: Text(tl('فورتي (FortiClient)'),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyStrong(color: AppColors.textHi)),
            ),
          ]),
          const SizedBox(height: 2),
          Text(tl('اكتبها كما في FortiClient: عنوان الخادم (Remote Gateway) والمنفذ، ويوزرك وكلمة مرورك.'),
              style: AppType.micro(color: AppColors.textMid)),
          const SizedBox(height: Sp.sm),
          _field(_fHost, tl('عنوان الخادم'), hint: '199.74.190.100', keyboard: TextInputType.url),
          const SizedBox(height: Sp.sm),
          _field(_fPort, tl('المنفذ'), hint: '443', keyboard: TextInputType.number, digits: true),
          const SizedBox(height: Sp.sm),
          _field(_fUser, tl('اليوزر')),
          const SizedBox(height: Sp.sm),
          _field(_fPass, tl('كلمة المرور'), secret: true),
          const SizedBox(height: 2),
          Text(
            [
              if (st.isForti) tl('اترك كلمة المرور فارغة لتبقى المحفوظة.'),
              tl('نتحقّق من الخادم ونثبّت شهادته عند الحفظ. إن كانت شركتك لا تسمح بجلستين لليوزر نفسه فاستعمل يوزراً خاصّاً بالفحص.'),
            ].join(' '),
            style: AppType.micro(color: AppColors.textMid),
          ),
          if (_saveErr != null) ...[const SizedBox(height: Sp.sm), _saveErrBox(_saveErr!)],
          const SizedBox(height: Sp.md),
          Row(children: [
            Expanded(
              child: SheetFooterBar(
                  label: tl('احفظ'), icon: LucideIcons.check300, busy: _busy == 'forti', enabled: _canSaveForti(st), onPressed: () => _saveForti(st)),
            ),
          ]),
          Align(alignment: AlignmentDirectional.centerStart, child: TextButton(onPressed: _closeForti, child: Text(tl('إلغاء')))),
        ]),
      );

  Widget _analysisBox(ConnVpnAnalysis a) {
    return _box(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_fileName, textDirection: TextDirection.ltr, style: AppType.micro(color: AppColors.textMid)),
        const SizedBox(height: Sp.xs),
        if (!a.ok) ...[
          Text(tl('الملفّ مرفوض:'), style: AppType.bodyStrong(color: AppColors.dangerOnSoft)),
          for (final e in a.errors) Text('• $e', style: AppType.body(color: AppColors.dangerOnSoft)),
          const SizedBox(height: Sp.sm),
          Align(alignment: AlignmentDirectional.centerStart, child: TextButton(onPressed: _cancel, child: Text(tl('إغلاق')))),
        ] else ...[
          Text(tl('✓ الملفّ سليم — {0} خادم{1}', [a.servers, a.embeddedAuth ? tl('، وبيانات الدخول داخله') : '']),
              style: AppType.bodyStrong(color: AppColors.success)),
          if (a.needsAuth) ...[
            const SizedBox(height: Sp.sm),
            _field(_user, tl('يوزر الـVPN')),
            const SizedBox(height: Sp.sm),
            _field(_pass, tl('كلمة مرور الـVPN'), secret: true),
          ],
          if (a.needsKeyPassword) ...[
            const SizedBox(height: Sp.sm),
            _field(_keyPass, tl('كلمة مرور المفتاح'), secret: true),
            const SizedBox(height: 2),
            Text(tl('مفتاح هذا الملفّ مشفّر — غير كلمة مرور الدخول (تعطيك إيّاها شركتك مع الملفّ).'),
                style: AppType.micro(color: AppColors.textMid)),
          ],
          if (_saveErr != null) ...[const SizedBox(height: Sp.sm), _saveErrBox(_saveErr!)],
          const SizedBox(height: Sp.md),
          Row(children: [
            Expanded(
              child: SheetFooterBar(label: tl('احفظ'), icon: LucideIcons.check300, busy: _busy == 'save', enabled: _canSave, onPressed: _save),
            ),
          ]),
          Align(alignment: AlignmentDirectional.centerStart, child: TextButton(onPressed: _cancel, child: Text(tl('إلغاء')))),
        ],
      ]),
    );
  }

  Widget _field(TextEditingController c, String label,
          {bool secret = false, String? hint, TextInputType? keyboard, bool digits = false}) =>
      TextField(
        controller: c,
        obscureText: secret,
        enableSuggestions: false,
        autocorrect: false,
        keyboardType: keyboard,
        inputFormatters: digits ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)] : null,
        textDirection: TextDirection.ltr,
        onChanged: (_) => setState(() {}),
        style: AppType.input(color: AppColors.textHi),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          hintTextDirection: TextDirection.ltr,
          filled: true,
          fillColor: AppColors.surfaceInput,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(R.sm),
            borderSide: BorderSide(color: AppColors.borderSoft),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(R.sm),
            borderSide: BorderSide(color: AppColors.borderSoft),
          ),
          isDense: true,
        ),
      );

  /// سبب رفض الحفظ — أحمر فوق «احفظ»، يبقى حتى المحاولة التالية (قارئ الشاشة يقرؤه حين يظهر).
  Widget _saveErrBox(String msg, {Key key = const ValueKey('vpn-save-error')}) => Semantics(
        liveRegion: true,
        child: _box(
          color: AppColors.dangerSoftBg,
          border: AppColors.dangerSoftBorder,
          child: Row(
            key: key,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(LucideIcons.circleAlert300, size: 16, color: AppColors.dangerOnSoft),
              ),
              const SizedBox(width: Sp.xs),
              Expanded(child: Text(msg, style: AppType.body(color: AppColors.dangerOnSoft))),
            ],
          ),
        ),
      );

  // بلا أيقونةٍ ولا لون (المالك ٣ نوفمبر: «التنبيه الاعلى ايقونه اللون الاخضر الغيها»)
  Widget _note({required String text, String? hint}) => _box(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(text, style: AppType.body(color: AppColors.textHi)),
          if (hint != null) ...[
            const SizedBox(height: 2),
            Text(hint, style: AppType.micro(color: AppColors.textMid)),
          ],
        ]),
      );

  Widget _box({required Widget child, Color? color, Color? border}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
        decoration: Look.decor(BoxDecoration(
          color: color ?? AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: border ?? AppColors.border),
        )),
        child: child,
      );
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/olt_profile.dart';
import '../../api/device_identity.dart';
import '../../api/network_devices_api.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../models/device_region.dart';
import '../../models/network_device.dart';
import '../../services/device_read_health.dart';
import 'device_check_text.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import 'regions_screen.dart';
import '../../theme/typography.dart';
import '../../core/util/ip_input.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// bottom sheet لإضافة/تعديل جهاز شبكة — مع اختيار protocol + credentials.
class NetworkDeviceFormSheet extends StatefulWidget {
  final NetworkDevice? existing;

  /// بعد الحفظ: فحص الاتصال (ping والخدمة ومنافذ الإدارة الشائعة) ونتيجته في الإشعار، والجهاز يعود بحالته — جهازٌ أُضيف
  /// بإعداداتٍ خطأ يردّ على ping فوراً (المالك ١ نوفمبر). شاشة الجهاز تُطفئه وتفحص بنفسها (تعرض النتيجة كاملة).
  final bool checkAfterSave;
  const NetworkDeviceFormSheet({super.key, this.existing, this.checkAfterSave = true});

  @override
  State<NetworkDeviceFormSheet> createState() => _NetworkDeviceFormSheetState();
}

class _NetworkDeviceFormSheetState extends State<NetworkDeviceFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _ipCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _apiPortCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _macCtrl;
  late final TextEditingController _locationCtrl;
  late final TextEditingController _notesCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  late final TextEditingController _communityCtrl;

  /// دخول صفحة أولت HSGQ (لبرمجيّته القديمة: قائمة الـONU من الصفحة لا من SNMP — [HsgqWeb]).
  late final TextEditingController _webUserCtrl;
  late final TextEditingController _webPassCtrl;
  bool _obscureWebPassword = true;

  late String _type;
  late String _brand;
  String? _protocol;

  /// بيانات الدخول المحفوظة كما قرأها التعديل — ما لا تكتبه خانات البروتوكول الظاهر يُعاد كما هو عند الحفظ ([_buildCredentials]).
  Map<String, dynamic> _storedCreds = const {};
  String _snmpVersion = 'v2c';
  int? _regionId;
  List<DeviceRegion> _regions = const [];
  bool _regionsLoaded = false;

  bool _obscurePassword = true;
  bool _submitting = false;

  /// الحفظ تمّ والفحص جارٍ — نصّ الزرّ «يفحص الاتصال…».
  bool _checking = false;

  /// مهلة فحص ما بعد الحفظ كلّه — الحفظ تمّ، والفحص لا يحبس الشيت أكثر منها.
  static const _checkBudget = Duration(seconds: 5);

  // ── اسم الجهاز من الجهاز (١٣ ديسمبر، المالك: «سويها لإضافة جهاز هم» — كـ«اكتشاف أجهزة الشبكة») ──
  /// بعد كتابة العنوان يُسأل الجهاز بلا دخول (رسالتا UDP — [DeviceIdentityProbe.quick])؛ وبالدخول ببيانات الخانات عند الإضافة
  /// والاسم فارغ أو بزرّ «من الجهاز» وحدهما — لا دخول أثناء كتابة كلمة السرّ (كلمةٌ ناقصة = دخولٌ مرفوض يُحسب على العنوان).
  bool get _adding => widget.existing == null;

  /// سؤالٌ جارٍ (الزرّ دوّار).
  bool _naming = false;

  /// سؤالٌ يسبق الحفظ (الاسم فارغ) — زرّ الإضافة «يقرأ اسم الجهاز…».
  bool _namingForSubmit = false;

  /// سؤالٌ أحدث يُبطل جواب الأقدم (عنوانٌ تغيّر في الأثناء).
  int _nameGen = 0;

  /// آخر اسمٍ كتبناه نحن — ما لم يغيّره المستخدم يُستبدل بجوابٍ أحدث؛ ما كتبه هو لا يُمسّ تلقائيّاً.
  String? _autoName;

  /// آخر ما قاله الجهاز، وحال السؤال تحت خانة العنوان.
  DeviceIdentity? _identity;
  _NameNote? _note;
  Timer? _ipDebounce;

  /// نصّ العنوان عند آخر تغيير — المتحكّم يُخطر بحركة المؤشّر أيضاً، وهي ليست تغييراً.
  String _lastIp = '';

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _ipCtrl = TextEditingController(text: e?.ip ?? '');
    _portCtrl = TextEditingController(text: e?.port.toString() ?? '80');
    _apiPortCtrl = TextEditingController(text: e?.apiPort?.toString() ?? '');
    _modelCtrl = TextEditingController(text: e?.model ?? '');
    _macCtrl = TextEditingController(text: e?.mac ?? '');
    _locationCtrl = TextEditingController(text: e?.location ?? '');
    _notesCtrl = TextEditingController(text: e?.notes ?? '');
    _userCtrl = TextEditingController();
    _passCtrl = TextEditingController();
    _communityCtrl = TextEditingController(text: 'public');
    _webUserCtrl = TextEditingController();
    _webPassCtrl = TextEditingController();
    _type = e?.type ?? 'router';
    _brand = e?.brand ?? 'mikrotik';
    _protocol = e?.protocol;
    _regionId = e?.regionId;

    if (e != null && e.hasCredentials) _loadCredentials(e.id);
    _loadRegions();
    if (_adding) _ipCtrl.addListener(_onIpChanged);
  }

  Future<void> _loadRegions() async {
    try {
      final list = await NetworkDevicesApi.listRegions();
      if (!mounted) return;
      setState(() {
        _regions = list;
        _regionsLoaded = true;
      });
    } catch (_) {
      // silent — dropdown يبقى فاضي، المستخدم يضيف يدوياً من شاشة المناطق
      if (mounted) setState(() => _regionsLoaded = true);
    }
  }

  /// يفتح شاشة إدارة المناطق ثم يُعيد تحميل القائمة عند العودة.
  Future<void> _openRegionsAndReload() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const RegionsScreen()),
    );
    if (mounted) await _loadRegions();
  }

  Future<void> _loadCredentials(int deviceId) async {
    try {
      final creds = await NetworkDevicesApi.getCredentials(deviceId);
      if (!mounted) return;
      _storedCreds = Map<String, dynamic>.from(creds);
      setState(() {
        _userCtrl.text = (creds['user'] ?? '').toString();
        _passCtrl.text = (creds['pass'] ?? '').toString();
        _communityCtrl.text = (creds['community'] ?? 'public').toString();
        _snmpVersion = (creds['version'] ?? 'v2c').toString();
        _webUserCtrl.text = (creds['web_user'] ?? '').toString();
        _webPassCtrl.text = (creds['web_pass'] ?? '').toString();
        // أولت هواوي: دخول الأوامر (SSH) — في الخانتين نفسيهما، ومفتاحاه cli_user/cli_pass.
        if ((creds['cli_user'] ?? '').toString().isNotEmpty) {
          _webUserCtrl.text = (creds['cli_user'] ?? '').toString();
          _webPassCtrl.text = (creds['cli_pass'] ?? '').toString();
        }
      });
    } catch (_) {
      // فشل جلب بيانات الدخول: الحقول تبقى فارغة والمستخدم يملؤها يدويّاً.
    }
  }

  @override
  void dispose() {
    _ipDebounce?.cancel();
    _nameCtrl.dispose();
    _ipCtrl.dispose();
    _portCtrl.dispose();
    _apiPortCtrl.dispose();
    _modelCtrl.dispose();
    _macCtrl.dispose();
    _locationCtrl.dispose();
    _notesCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _communityCtrl.dispose();
    _webUserCtrl.dispose();
    _webPassCtrl.dispose();
    super.dispose();
  }

  static bool _validIp(String v) => RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(v.trim());

  /// الخانة لنا: فارغة، أو فيها ما كتبناه نحن.
  bool get _nameFree {
    final n = _nameCtrl.text.trim();
    return n.isEmpty || n == _autoName;
  }

  /// العنوان تغيّر: اسمٌ كتبناه لعنوانٍ آخر يُمسح (اسم جهازٍ آخر)، ثمّ يُسأل الجديد بلا دخول بعد توقّف الكتابة.
  void _onIpChanged() {
    final ip = _ipCtrl.text.trim();
    if (ip == _lastIp) return;
    _lastIp = ip;
    _ipDebounce?.cancel();
    if (_autoName != null && _nameCtrl.text.trim() == _autoName) {
      _nameCtrl.text = '';
      _autoName = null;
    }
    if (_identity != null || _note != null) {
      _nameGen++;
      setState(() {
        _identity = null;
        _note = null;
        _naming = false;
      });
    }
    if (!_validIp(ip) || !_nameFree) return;
    _ipDebounce = Timer(const Duration(milliseconds: 900), () {
      if (mounted && _nameFree && _ipCtrl.text.trim() == ip) _readName(withLogin: false);
    });
  }

  /// الجهاز بالدخول ببيانات الخانات — مايكروتك (API/الويب/SSH)، يوبيكويتي (SSH)، SNMP بالـcommunity؛ وغيرها لا.
  LoginTarget? _loginTarget(String ip) {
    final p = _protocol;
    if (p == null) return null;
    final port = int.tryParse(_apiPortCtrl.text.trim()) ?? NetworkDeviceLabels.portForBrandProtocol(_brand, p);
    if (p == 'snmp') {
      final c = _communityCtrl.text.trim();
      return c.isEmpty ? null : LoginTarget(ip: ip, brand: _brand, protocol: 'snmp', port: port, community: c);
    }
    final u = _userCtrl.text.trim();
    if (u.isEmpty || p == 'telnet') return null;
    return switch (_brand) {
      'mikrotik' => LoginTarget(ip: ip, brand: 'mikrotik', protocol: p, port: port, user: u, pass: _passCtrl.text),
      'ubnt' => LoginTarget(ip: ip, brand: 'ubnt', protocol: 'ssh', port: port, user: u, pass: _passCtrl.text),
      _ => null,
    };
  }

  /// يسأل الجهاز عن اسمه: بلا دخول أوّلاً، ثمّ بالدخول ([withLogin]) إن لم يُرسله. يكتبه في الخانة حين تكون لنا، أو دائماً
  /// ([force] — زرّ «من الجهاز» وسؤال ما قبل الحفظ). والطراز والماك حين تكون خانتاهما فارغتين.
  Future<void> _readName({bool withLogin = true, bool force = false}) async {
    final ip = _ipCtrl.text.trim();
    if (!_validIp(ip)) return;
    _ipDebounce?.cancel();
    final gen = ++_nameGen;
    setState(() {
      _naming = true;
      _note = _NameNote.reading;
    });
    DeviceIdentity? id;
    var refused = false;
    var loginTried = false;
    try {
      id = await DeviceIdentityProbe.quick(ip,
          brandGuess: _brand, community: _protocol == 'snmp' ? _communityCtrl.text.trim() : 'public');
      final t = withLogin && id?.reported == null ? _loginTarget(ip) : null;
      if (t != null && mounted && gen == _nameGen) {
        loginTried = true;
        try {
          final byLogin = await DeviceIdentityProbe.byLogin(t);
          id = byLogin?.merge(id) ?? id;
        } on DeviceAuthException {
          refused = true;
        }
      }
    } catch (_) {/* لا جواب — يُقال تحت الخانة */}
    if (!mounted || gen != _nameGen) return;
    setState(() {
      _naming = false;
      _identity = id;
      final reported = id?.reported;
      final name = id?.name ?? (reported == null ? null : '$reported ${DeviceNames.lastOctet(ip)}');
      if (name != null && (force || _nameFree)) {
        _nameCtrl.text = name;
        _autoName = name;
      }
      final model = id?.model;
      if (model != null && _modelCtrl.text.trim().isEmpty) _modelCtrl.text = model;
      final mac = id?.mac;
      if (mac != null && _macCtrl.text.trim().isEmpty) _macCtrl.text = mac.toUpperCase();
      _note = id?.name != null
          ? _NameNote.fromDevice
          : reported != null
              ? _NameNote.factory
              : refused
                  ? _NameNote.refused
                  : loginTried
                      ? _NameNote.failed
                      : _NameNote.needLogin;
    });
  }

  /// ٢٠ ديسمبر: الخادم يستبدل بيانات الدخول كلّها بما يُرسل — فما لا تكتبه خانات هذا البروتوكول من المحفوظ يُعاد كما هو. كانت بدّالة
  /// هواوي المسجّلة بـSSH (وكلمة SNMP محفوظةٌ لها لقراءتها ومراقبتها) تفقد الكلمة بأوّل حفظ ({user, pass} وحدهما) فتسقط القراءة
  /// والمراقبة بصمت. [owned]: مفاتيح الخانات الظاهرة — ما تُفرغه الخانة يُحذف، وغيرها يبقى.
  Map<String, dynamic> _keepUnshown(Map<String, dynamic> shown, Set<String> owned) => {
        for (final e in _storedCreds.entries)
          if (!owned.contains(e.key) && !shown.containsKey(e.key)) e.key: e.value,
        ...shown,
      };

  Map<String, dynamic>? _buildCredentials() {
    if (_protocol == null) return null;
    if (_protocol == 'snmp') {
      final community = _communityCtrl.text.trim();
      if (community.isEmpty) return null;
      final wu = _webUserCtrl.text.trim();
      final wp = _webPassCtrl.text;
      return _keepUnshown({
        'community': community,
        'version': _snmpVersion,
        // أولت HSGQ وحده: دخول صفحته يُحفظ مع الـcommunity (مشفّراً على الخادم كبقيّة بيانات الجهاز)
        if (_brand == 'hsgq' && wu.isNotEmpty && wp.isNotEmpty) ...{'web_user': wu, 'web_pass': wp},
        // أولت هواوي وحده: دخول سطر الأوامر للتعديلات (إعادة تشغيل الـONT وتعطيله) — مشفّراً على الخادم كالبقيّة.
        if (_isHuaweiOlt && wu.isNotEmpty && wp.isNotEmpty) ...{'cli_user': wu, 'cli_pass': wp},
      }, {
        'community', 'version',
        if (_brand == 'hsgq') ...{'web_user', 'web_pass'},
        if (_isHuaweiOlt) ...{'cli_user', 'cli_pass'},
      });
    }
    final u = _userCtrl.text.trim();
    final p = _passCtrl.text;
    // نحفظ حتى لو user فارغ (بعض UBNT airFiber بلا user) — يكفي password
    if (u.isEmpty && p.isEmpty) return null;
    return _keepUnshown({'user': u, 'pass': p}, const {'user', 'pass'});
  }

  Future<void> _submit() async {
    if (_submitting || _namingForSubmit) return;
    // الاسم فارغ والعنوان صالح ⇒ من الجهاز (بلا دخول ثمّ ببيانات الخانات) قبل التحقّق — «إضافة» بلا اسمٍ مكتوب تعمل.
    if (_adding && _nameCtrl.text.trim().isEmpty && _validIp(_ipCtrl.text)) {
      setState(() => _namingForSubmit = true);
      try {
        await _readName(force: true);
      } finally {
        if (mounted) setState(() => _namingForSubmit = false);
      }
      if (!mounted) return;
    }
    // ⚠️ الشيت قائمةٌ كسولة: خانة الاسم أعلاه تُزال حين يُمرَّر إلى زرّ الإضافة، فلا يراها `validate` — وكان الخادم يردّ
    // «الاسم مطلوب» بعد الإرسال. الاسم يُفحص هنا صراحةً.
    if (_nameCtrl.text.trim().isEmpty) {
      showSheetSnack(
          context,
          _adding && _note != null && _note != _NameNote.reading
              ? tl('اكتب اسم الجهاز — لم يُقرأ من الجهاز')
              : tl('اكتب اسم الجهاز'),
          isError: true);
      _formKey.currentState!.validate();
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    setState(() => _submitting = true);
    try {
      final body = <String, dynamic>{
        'name': _nameCtrl.text.trim(),
        'type': _type,
        'brand': _brand,
        'ip': _ipCtrl.text.trim(),
        'port': int.tryParse(_portCtrl.text.trim()) ?? 80,
        'api_port': int.tryParse(_apiPortCtrl.text.trim()),
        'protocol': _protocol,
        'region_id': _regionId,
        'model': _modelCtrl.text.trim().isEmpty ? null : _modelCtrl.text.trim(),
        'mac': _macCtrl.text.trim().isEmpty ? null : _macCtrl.text.trim(),
        'location': _locationCtrl.text.trim().isEmpty
            ? null
            : _locationCtrl.text.trim(),
        'notes': _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
        'credentials': _buildCredentials(),
      };
      final saved = widget.existing == null
          ? await NetworkDevicesApi.create(body)
          : await NetworkDevicesApi.update(widget.existing!.id, body);
      // 2026-08-18: invalidate credentials cache — قد يكون المستخدم غيّرها
      if (widget.existing != null) {
        NetworkDevicesApi.invalidateCredentialsCache(widget.existing!.id);
      }
      // إعداداتٌ جديدة: خطأ قراءةٍ بالقديمة لا يُقال عنها.
      DeviceReadHealth.instance.forget(saved.id);
      if (!mounted) return;
      var result = saved;
      var message = widget.existing == null ? tl('تم إضافة الجهاز') : tl('تم الحفظ');
      var long = false;
      if (widget.checkAfterSave) {
        // ١ نوفمبر (المالك): «حتى لو ما مضيوف صح… يرد بنك» — حزمة ping والخدمة ومنافذ الإدارة معاً، فيعرف الوكيل في الحال
        // أنّ الجهاز يردّ وأنّ إعداداته هي الخطأ (أو أنّ العنوان/الشبكة لا يصل).
        setState(() => _checking = true);
        try {
          final c = await NetworkDevicesApi.checkDevice(saved, pings: 1).timeout(_checkBudget);
          unawaited(NetworkDevicesApi.saveProbeResult(deviceId: saved.id, status: c.status, responseMs: c.latencyMs));
          result = saved.copyWith(lastProbedAt: DateTime.now(), lastStatus: c.status, lastResponseMs: c.latencyMs);
          message = DeviceCheckText.afterSave(saved, c, created: widget.existing == null);
          // التحذير يبقى أطول ليُقرأ: لا يردّ، أو يردّ وخدمته المسجّلة لا (لجهاز «ICMP فقط» لا خدمة تُراجَع).
          long = !c.reachable || (c.serviceOk == false && saved.protocol != null);
        } catch (_) {
          // الفحص ثانويّ — الحفظ تمّ، والقائمة تفحصه في جولتها.
        }
        if (!mounted) return;
      }
      showSheetSnack(context, message, duration: Duration(seconds: long ? 7 : 3));
      Navigator.of(context).pop(result);
    } catch (e) {
      if (!mounted) return;
      showSheetSnack(context, e.toString().replaceFirst('Exception: ', ''),
          isError: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _onProtocolChanged(String? v) {
    setState(() {
      _protocol = v;
      if (v != null) {
        // المنفذ يعتمد على البراند + البروتوكول (Mikrotik≠UBNT للـapi)
        _apiPortCtrl.text =
            NetworkDeviceLabels.portForBrandProtocol(_brand, v).toString();
      }
    });
  }

  /// عند تغيير البراند: نحدّث المنفذ الافتراضي **فقط** لو المستخدم لم يعدّله
  /// يدوياً. لو الحقل فاضي أو يحمل قيمة default معروفة → نُحدّثها.
  /// وإلا نحترم اختيار المستخدم (كان يمسحه بلا سؤال — طلب مستخدم 2026-08-13).
  static const _defaultApiPorts = {'8728', '22', '443', '80', '161', '23'};

  void _onBrandChanged(String v) {
    setState(() {
      _brand = v;
      // OLT من VSOL أو BDCOM لا يُراقَب إلّا بـSNMP — نختاره بدل أن نتركه
      // للمشغّل يكتشفه من لوحةٍ فارغة. ولا نمسّ بروتوكولاً اختاره هو.
      if ((v == 'vsol' || v == 'bdcom' || v == 'hsgq' || v == 'cdata' || v == 'huawei') && _protocol == null) {
        _protocol = 'snmp';
        _apiPortCtrl.text =
            NetworkDeviceLabels.portForBrandProtocol(v, 'snmp').toString();
        return;
      }
      if (_protocol == 'api') {
        final current = _apiPortCtrl.text.trim();
        final isDefault = current.isEmpty || _defaultApiPorts.contains(current);
        if (isDefault) {
          _apiPortCtrl.text =
              NetworkDeviceLabels.portForBrandProtocol(v, _protocol).toString();
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return DesignSheet(
      header: SheetHeaderBar(
        icon: widget.existing == null ? LucideIcons.plus300 : LucideIcons.pencil300,
        title: widget.existing == null ? tl('إضافة جهاز جديد') : tl('تعديل الجهاز'),
        subtitle: '',
        onClose: _submitting ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _namingForSubmit
            ? tl('يقرأ اسم الجهاز…')
            : (_checking ? tl('يفحص الاتصال…') : (widget.existing == null ? tl('إضافة الجهاز') : tl('حفظ التعديلات'))),
        icon: LucideIcons.check300,
        busy: _submitting || _namingForSubmit,
        onPressed: _submit,
      ),
      maxHeightFactor: 0.95,
      scrollable: false,
      bodyPadding: EdgeInsets.zero,
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.lg, Sp.xl, Sp.xxl),
          children: [
            _sectionTitle(tl('المعلومات الأساسيّة')),
            const SizedBox(height: 8),
            _nameField(),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                  child: _dropdown(
                      tl('النوع *'),
                      _type,
                      NetworkDeviceLabels.types.entries.toList(),
                      (v) => setState(() => _type = v))),
              const SizedBox(width: 10),
              Expanded(
                  child: _dropdown(
                      tl('الشركة المصنّعة *'),
                      _brand,
                      NetworkDeviceLabels.brands.entries.toList(),
                      _onBrandChanged)),
            ]),
            const SizedBox(height: 10),
            // 2026-08-18: dropdown مخصّص لأجهزة UBNT — يحدّد الموديل
            // بشكل حاسم فيحدّد أي Live Panel نعرض (AF60 vs classic).
            // الأنواع الأخرى تبقى بحقل نصّي حرّ كما كانت.
            if (_brand == 'ubnt')
              _ubntModelPicker()
            else
              _textField(_modelCtrl, tl('الطراز'),
                  hint: tl('مثلاً: RB4011، PBE-5AC، A5c'), icon: LucideIcons.info300),
            const SizedBox(height: 10),
            _textField(_locationCtrl, tl('الموقع (اختياري)'),
                hint: tl('مثلاً: البرج الشمالي - قطاع 3'),
                icon: LucideIcons.mapPin300),
            const SizedBox(height: 10),
            _regionDropdown(),

            const SizedBox(height: Sp.xl),
            _sectionTitle(tl('الشبكة')),
            const SizedBox(height: 8),
            _textField(_ipCtrl, tl('عنوان IP *'),
                hint: '192.168.1.1',
                icon: LucideIcons.globe300,
                // 2026-08-25: numberWithOptions(decimal:true) يُظهر نقطة
                // على iOS numeric keypad — TextInputType.number لا يُظهرها
                // (يظهر فقط 0-9 كأنّه رقم تلفون). ٩ نوفمبر: الفاصل «٫/،» بلغة
                // الجهاز العربيّة والأرقام العربيّة ⇒ نقطة وأرقام لاتينيّة.
                keyboardType: ipKeyboard,
                formatters: const [IpInputFormatter()], validator: (v) {
              if (v == null || v.trim().isEmpty) return tl('مطلوب');
              if (!RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(v.trim())) {
                return tl('IP غير صالح');
              }
              return null;
            }),
            if (_adding && _note != null) _nameNoteLine(),
            const SizedBox(height: 10),
            _textField(_macCtrl, tl('MAC (اختياري)'),
                hint: 'AA:BB:CC:DD:EE:FF', icon: LucideIcons.fingerprint300),

            const SizedBox(height: Sp.xl),
            _sectionTitle(tl('بروتوكول الإدارة (اختياري — للمرحلة القادمة)')),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.brandSoftBg,
                borderRadius: BorderRadius.circular(R.sm),
                border: Border.all(color: AppColors.brandSoftBorder),
              ),
              child: Row(children: [
                Icon(LucideIcons.info300, size: 14, color: AppColors.info),
                const SizedBox(width: 6),
                Expanded(
                    child: Text(
                  tl('الفحص (ICMP ping) يعمل تلقائيّاً بدون credentials. هذا القسم فقط لإدارة الجهاز في المرحلة القادمة (interfaces / traffic / reboot).'),
                  style: TextStyle(
                      fontSize: 11, color: AppColors.textMid, height: 1.4),
                )),
              ]),
            ),
            const SizedBox(height: 10),
            _protocolSelector(),
            const SizedBox(height: 12),
            if (_protocol != null) _credentialsSection(),

            const SizedBox(height: Sp.xl),
            _sectionTitle(tl('ملاحظات (اختياري)')),
            const SizedBox(height: 8),
            _textField(_notesCtrl, tl('ملاحظات'), maxLines: 3),
          ],
        ),
      ),
    );
  }

  /// خانة الاسم: بالإضافة زرّ «من الجهاز» في طرفها، وسطرٌ يقول إنّ الفارغ يُؤخذ من الجهاز.
  Widget _nameField() {
    final ipOk = _validIp(_ipCtrl.text);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextFormField(
        key: const ValueKey('device-form-name'),
        controller: _nameCtrl,
        onChanged: (_) => setState(() {}),
        validator: (v) => (v == null || v.trim().isEmpty) ? tl('مطلوب') : null,
        decoration: _inputDecoration(tl('اسم الجهاز *'), hint: tl('مثلاً: راوتر الطابق الثاني'), icon: LucideIcons.tag300).copyWith(
          suffixIcon: !_adding
              ? null
              : (_naming
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : IconButton(
                      key: const ValueKey('device-form-name-fetch'),
                      tooltip: tl('اسم الجهاز من الجهاز'),
                      icon: Icon(LucideIcons.cpu300, size: 18, color: ipOk ? AppColors.brand : AppColors.textLow),
                      onPressed: ipOk && !_submitting ? () => _readName(force: true) : null,
                    )),
        ),
      ),
      if (_adding && _nameCtrl.text.trim().isEmpty)
        Padding(
          padding: const EdgeInsetsDirectional.only(top: Sp.xs, start: Sp.xs),
          child: Text(
            tl('اتركه فارغاً ليُؤخذ من الجهاز بعد كتابة عنوانه (وبيانات الدخول إن لزم).'),
            style: AppType.micro(color: AppColors.textMid),
          ),
        ),
    ]);
  }

  /// حال السؤال تحت خانة العنوان — حيث يكتب المستخدم: ما قاله الجهاز، أو لماذا لم يقل.
  Widget _nameNoteLine() {
    final id = _identity;
    final (IconData icon, Color color, String text) = switch (_note!) {
      _NameNote.reading => (LucideIcons.loader300, AppColors.textMid, tl('يقرأ اسم الجهاز…')),
      _NameNote.fromDevice => (LucideIcons.circleCheck300, AppColors.success, tl('اسمه من الجهاز: {0}', [id?.name ?? ''])),
      _NameNote.factory => (LucideIcons.info300, AppColors.textMid,
          tl('في الجهاز اسم المصنع ({0}) — كُتب معه رقمه الأخير.', [id?.reported ?? ''])),
      _NameNote.needLogin => (LucideIcons.info300, AppColors.textMid,
          tl('لم يُرسل الجهاز اسمه بلا دخول — اختر البروتوكول واكتب بيانات الدخول، أو اكتب الاسم.')),
      _NameNote.refused => (LucideIcons.triangleAlert300, AppColors.warning,
          tl('اسم المستخدم أو كلمة المرور غير صحيحة — لم يُقرأ الاسم.')),
      _NameNote.failed => (LucideIcons.info300, AppColors.textMid, tl('تعذّرت قراءة الاسم من الجهاز — اكتبه.')),
    };
    final otherBrand = id?.brand != null && id!.brand != _brand && NetworkDeviceLabels.brands.containsKey(id.brand);
    return Padding(
      key: const ValueKey('device-form-name-note'),
      padding: const EdgeInsetsDirectional.only(top: Sp.x6, start: Sp.xs),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 14, color: color)),
          const SizedBox(width: Sp.x6),
          Expanded(child: Text(text, style: AppType.muted(color: color).copyWith(height: 1.45))),
        ]),
        if (otherBrand)
          Padding(
            padding: const EdgeInsets.only(top: Sp.xs),
            child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: Sp.sm, children: [
              Text(tl('الجهاز يقول إنّه {0}', [NetworkDeviceLabels.brandLabel(id.brand!)]),
                  style: AppType.muted(color: AppColors.warning)),
              TextButton(
                key: const ValueKey('device-form-brand-apply'),
                onPressed: () => _onBrandChanged(id.brand!),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(tl('اعتمده'), style: AppType.bodyBold(color: AppColors.brand)),
              ),
            ]),
          ),
      ]),
    );
  }

  Widget _sectionTitle(String text) => Row(children: [
        Container(
            width: 3,
            height: 14,
            decoration: BoxDecoration(
              color: AppColors.brand,
              borderRadius: BorderRadius.circular(R.pill),
            )),
        const SizedBox(width: 8),
        // مرنٌ يلتفّ: «بروتوكول الإدارة (اختياري — للمرحلة القادمة)» فاض نقطةً على ٣٢٠ بخطّ ١٫٢.
        Flexible(child: Text(text, style: AppType.rowLabelBold())),
      ]);

  Widget _protocolSelector() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _protoOption(null, tl('ICMP فقط (افتراضي)'), LucideIcons.zap300),
        _protoOption('api', 'API', LucideIcons.globe300),
        _protoOption('ssh', 'SSH', LucideIcons.terminal300),
        _protoOption('telnet', 'Telnet', LucideIcons.monitor300),
        _protoOption('snmp', 'SNMP', LucideIcons.activity300),
      ],
    );
  }

  Widget _protoOption(String? value, String label, IconData icon) {
    final active = _protocol == value;
    return InkWell(
      onTap: () => _onProtocolChanged(value),
      borderRadius: BorderRadius.circular(R.sm),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: active ? AppColors.brand : AppColors.surfaceInput,
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(
            color: active ? AppColors.brand : AppColors.controlBorder,
          ),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon,
              size: 14, color: active ? AppColors.onBrand : AppColors.textMid),
          const SizedBox(width: 6),
          Text(label,
              style: AppType.bodyStrong(color: active ? AppColors.onBrand : AppColors.textHi)),
        ]),
      ),
    );
  }

  Widget _credentialsSection() {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(LucideIcons.keyRound300, size: 14, color: AppColors.brand),
          const SizedBox(width: 6),
          Text(
            tl('بيانات الاتصال ({0})', [NetworkDeviceLabels.protocolLabel(_protocol!)]),
            style: AppType.pillBold(color: AppColors.textHi),
          ),
        ]),
        const SizedBox(height: 10),
        _textField(_apiPortCtrl, tl('المنفذ'),
            icon: LucideIcons.plug300,
            keyboardType: TextInputType.number,
            formatters: [FilteringTextInputFormatter.digitsOnly]),
        if (_protocol == 'api') ...[
          const SizedBox(height: 4),
          Text(
            switch (_brand) {
              'mikrotik' =>
                tl('💡 Mikrotik API الافتراضي 8728 — فعّله بـ/ip service enable api'),
              'ubnt' =>
                tl('💡 UBNT يستعمل SSH (port 22) — يعمل على airOS 5/6/7/8 كلها. نفس user/pass للـweb.'),
              'mimosa' => tl('💡 Mimosa يستعمل HTTPS 443 — أدخل admin credentials'),
              _ => tl('💡 تأكّد من تفعيل API service على الجهاز'),
            },
            style:
                TextStyle(fontSize: 9.5, height: 1.2, color: AppColors.textLow),
          ),
        ],
        if (_brand == 'cisco') ...[
          const SizedBox(height: 8),
          Text(
            _protocol == 'telnet'
                ? tl('Cisco عبر Telnet: الاتصال غير مشفّر. استخدمه داخل الشبكة الموثوقة فقط؛ SSH هو المفضّل عند توفره.')
                : tl('مراقبة Cisco تدعم SSH (22) أو Telnet (23)، ببيانات حساب يستطيع قراءة أوامر show.'),
            style: AppType.micro(color: AppColors.textMid),
          ),
        ],
        const SizedBox(height: 10),
        if (_protocol == 'snmp') ..._snmpFields() else ..._userPassFields(),
      ]),
    );
  }

  List<Widget> _userPassFields() => [
        _textField(_userCtrl, tl('اسم المستخدم (اختياري لبعض UBNT)'),
            hint: tl('admin أو ubnt'), icon: LucideIcons.user300),
        const SizedBox(height: 10),
        TextFormField(
          controller: _passCtrl,
          obscureText: _obscurePassword,
          decoration:
              _inputDecoration(tl('كلمة المرور'), icon: LucideIcons.lock300).copyWith(
            suffixIcon: IconButton(
              icon: Icon(
                  _obscurePassword ? LucideIcons.eye300 : LucideIcons.eyeOff300,
                  size: 18),
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
            ),
          ),
        ),
      ];

  List<Widget> _snmpFields() => [
        Row(children: [
          Text('SNMP version:',
              style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textMid)),
          const SizedBox(width: 8),
          ChoiceChip(
            label: const Text('v2c', style: TextStyle(fontSize: 11, height: 1.35)),
            selected: _snmpVersion == 'v2c',
            onSelected: (_) => setState(() => _snmpVersion = 'v2c'),
          ),
          // ⚠️ v3 لا يُعرض خياراً جديداً: القارئ v2c وحده (بلا مستخدمٍ ولا
          // مصادقةٍ ولا تشفير) — فاختياره كان دعماً وهميّاً. سجلٌّ قديمٌ
          // محفوظٌ v3 يبقى كما هو ويُقال له ذلك صراحةً؛ لا تبديل صامت.
          if (_snmpVersion == 'v3') ...[
            const SizedBox(width: 6),
            ChoiceChip(
              label: const Text('v3', style: TextStyle(fontSize: 11, height: 1.35)),
              selected: true,
              onSelected: (_) {},
            ),
          ],
        ]),
        if (_snmpVersion == 'v3') ...[
          const SizedBox(height: 6),
          Text(tl('SNMP v3 غير مدعوم بعد — التطبيق يقرأ بـv2c والـcommunity. اختر v2c.'),
              style: TextStyle(fontSize: 11.5, height: 1.4, color: AppColors.warning)),
        ],
        const SizedBox(height: 10),
        _textField(_communityCtrl, 'Community string',
            hint: 'public', icon: LucideIcons.key300),
        if (_brand == 'hsgq') ..._hsgqWebFields(),
        if (_isHuaweiOlt) ..._huaweiCliFields(),
      ];

  /// أولت هواوي: بالعلامة، أو `other` بطراز/اسمٍ يقول MA5608T أو «Huawei OLT».
  bool get _isHuaweiOlt =>
      OltProfile.fromRecord(brand: _brand, model: _modelCtrl.text, name: _nameCtrl.text).vendor == OltVendor.huawei;

  /// دخول سطر أوامر أولت هواوي — اختياريّ: القراءة بالـSNMP وحدها؛ وهذا الحساب لأوامر الـONT (إعادة التشغيل والتعطيل
  /// والتشغيل) من لوحة الأولت، عبر SSH.
  List<Widget> _huaweiCliFields() => [
        const SizedBox(height: 14),
        Row(children: [
          Icon(LucideIcons.terminal300, size: 14, color: AppColors.brand),
          const SizedBox(width: 6),
          Text(tl('دخول الأوامر (اختياريّ)'), style: AppType.pillBold(color: AppColors.textHi)),
        ]),
        const SizedBox(height: 4),
        Text(
          tl('يوزر وباسورد دخول الأولت (SSH) — لأوامر الـONT (إعادة التشغيل والتعطيل والتشغيل) وتفاصيل المشترك وإنذارات البدالة. القراءة الأساسيّة لا تحتاجه.'),
          style: AppType.micro(color: AppColors.textMid),
        ),
        const SizedBox(height: 10),
        _textField(_webUserCtrl, tl('اسم مستخدم الأولت'), hint: 'root', icon: LucideIcons.user300),
        const SizedBox(height: 10),
        TextFormField(
          key: const ValueKey('huawei-cli-pass'),
          controller: _webPassCtrl,
          obscureText: _obscureWebPassword,
          decoration: _inputDecoration(tl('كلمة مرور الأولت'), icon: LucideIcons.lock300).copyWith(
            suffixIcon: IconButton(
              icon: Icon(_obscureWebPassword ? LucideIcons.eye300 : LucideIcons.eyeOff300, size: 18),
              onPressed: () => setState(() => _obscureWebPassword = !_obscureWebPassword),
            ),
          ),
        ),
      ];

  /// دخول صفحة أولت HSGQ — اختياريّ. برمجيّاته القديمة (مثل E04 بـV3.0) لا تكشف قائمة الـONU عبر SNMP، فيقرؤها التطبيق من
  /// صفحته بهذا الحساب (قراءة وحدها). الأحدث لا يحتاجه.
  List<Widget> _hsgqWebFields() => [
        const SizedBox(height: 14),
        Row(children: [
          Icon(LucideIcons.globe300, size: 14, color: AppColors.brand),
          const SizedBox(width: 6),
          Text(tl('دخول صفحة الأولت (اختياريّ)'), style: AppType.pillBold(color: AppColors.textHi)),
        ]),
        const SizedBox(height: 4),
        Text(
          tl('لأولتات HSGQ ببرمجيّةٍ قديمة لا تُظهر قائمة الـONU عبر SNMP — يقرؤها التطبيق من صفحة الأولت بهذا الحساب، للعرض فقط.'),
          style: AppType.micro(color: AppColors.textMid),
        ),
        const SizedBox(height: 10),
        _textField(_webUserCtrl, tl('اسم مستخدم الصفحة'), hint: 'root', icon: LucideIcons.user300),
        const SizedBox(height: 10),
        TextFormField(
          controller: _webPassCtrl,
          obscureText: _obscureWebPassword,
          decoration: _inputDecoration(tl('كلمة مرور الصفحة'), icon: LucideIcons.lock300).copyWith(
            suffixIcon: IconButton(
              icon: Icon(_obscureWebPassword ? LucideIcons.eye300 : LucideIcons.eyeOff300, size: 18),
              onPressed: () => setState(() => _obscureWebPassword = !_obscureWebPassword),
            ),
          ),
        ),
      ];

  Widget _textField(
    TextEditingController ctrl,
    String label, {
    String? hint,
    IconData? icon,
    TextInputType? keyboardType,
    List<TextInputFormatter>? formatters,
    int? maxLines = 1,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: ctrl,
      keyboardType: keyboardType,
      inputFormatters: formatters,
      maxLines: maxLines,
      validator: validator,
      decoration: _inputDecoration(label, hint: hint, icon: icon),
    );
  }

  InputDecoration _inputDecoration(String label,
      {String? hint, IconData? icon}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon:
          icon != null ? Icon(icon, size: 18, color: AppColors.textLow) : null,
      isDense: true,
      filled: true,
      fillColor: AppColors.surfaceInput,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(R.sm),
        borderSide: BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(R.sm),
        borderSide: BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(R.sm),
        borderSide: BorderSide(color: AppColors.brand, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    );
  }

  Widget _dropdown(
    String label,
    String value,
    List<MapEntry<String, String>> items,
    ValueChanged<String> onChanged,
  ) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: _inputDecoration(label),
      items: items
          .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
          .toList(),
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
  }

  /// UBNT model picker — يحدّد الموديل بشكل حاسم فيقرّر أي Live Panel نعرض.
  /// - "airFiber 60 LR/XR/GP/Lite" → AirFiber60LivePanel (بانل 60 GHz)
  /// - "AF-60-XG" → UbntLivePanel (رغم اسمه — لأنه 5 GHz backhaul!)
  /// - "AirMax classic" أو "أخرى" → UbntLivePanel (airOS العادي)
  ///
  /// 2026-08-18: أُضيف لأنّ اسم الجهاز وحده (مثل "لنك 12") لا يكفي للتخمين.
  Widget _ubntModelPicker() {
    // خيارات موحّدة — key = القيمة الي تُحفظ في model field
    // (كلها تحوي "AF-60" أو "airMax" الي يفهمها _isAirFiber60)
    final presets = <MapEntry<String, String>>[
      MapEntry('', tl('لم يُحدَّد — اكتب أدناه')),
      MapEntry('AF-60-LR', 'AirFiber 60 LR (60 GHz — Long Range)'),
      MapEntry('AF-60-XR', 'AirFiber 60 XR (60 GHz — Extreme Range)'),
      MapEntry('AF-60-GP', 'AirFiber 60 GP (60 GHz)'),
      MapEntry('AF-60-Lite', 'AirFiber 60 Lite (60 GHz)'),
      MapEntry('AF-60-XG', tl('AF-60-XG (5 GHz backhaul ⚠️ ليس 60 GHz)')),
      MapEntry('AirMax', 'AirMax classic (PBE / NanoBeam / LiteBeam ...)'),
    ];
    // القيمة الحاليّة — نطابقها مع presets، وإلا نعتبرها "أخرى/مخصّص"
    // 2026-08-18: normalization مهم — items تستعمل null للـempty (لأن
    // Flutter DropdownButton يرفض قيمتَين متطابقتَين). لذا نضمن أن
    // matchedKey null للفارغ + للـcustom text (الي مو في presets).
    final current = _modelCtrl.text.trim();
    final String? matchedKey = current.isEmpty
        ? null
        : (presets.skip(1).any((p) => p.key == current) ? current : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String?>(
          initialValue: matchedKey,
          isExpanded: true,
          decoration: _inputDecoration(tl('طراز UBNT')),
          hint: current.isEmpty
              ? Text(tl('اختر الطراز'))
              : Text(tl('مخصّص: {0}', [current]), overflow: TextOverflow.ellipsis),
          items: [
            for (final p in presets)
              DropdownMenuItem<String?>(
                value: p.key.isEmpty ? null : p.key,
                child: Text(p.value,
                    style: const TextStyle(fontSize: 13, height: 1.45),
                    overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) => setState(() {
            _modelCtrl.text = v ?? '';
          }),
        ),
        // حقل نصّي حرّ للـmodels غير المدرجة
        const SizedBox(height: 8),
        _textField(_modelCtrl, tl('أو اكتب الطراز يدوياً'),
            hint: tl('مثلاً: PBE-5AC-500، NBE-5AC-Gen2'), icon: LucideIcons.info300),
      ],
    );
  }

  /// dropdown المنطقة — null = بدون منطقة. القائمة تُحمَّل asynchronously من backend.
  ///
  /// 3 حالات:
  /// 1. قيد التحميل → dropdown مبسّط ("بدون منطقة" فقط)
  /// 2. مُحمَّلة وفارغة → CTA card "أنشئ منطقة أوّلاً" بدل الـdropdown
  /// 3. مُحمَّلة وفيها مناطق → dropdown كامل + item "+ إدارة المناطق" بالنهاية
  Widget _regionDropdown() {
    // Empty state — لا مناطق موجودة
    if (_regionsLoaded && _regions.isEmpty) {
      return InkWell(
        onTap: _openRegionsAndReload,
        borderRadius: BorderRadius.circular(R.sm),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.brandSoftBg,
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(
              color: AppColors.brandSoftBorder,
              style: BorderStyle.solid,
            ),
          ),
          child: Row(children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppColors.brandSoftBg,
                shape: BoxShape.circle,
              ),
              child: Icon(LucideIcons.mapPinPlus300,
                  size: 18, color: AppColors.brand),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tl('لا توجد مناطق بعد'),
                      style: AppType.bodyBold()),
                  const SizedBox(height: 2),
                  Text(tl('اضغط لإنشاء منطقة (مثل: كرخ / رصافة / ...)'),
                      style: AppType.muted(color: AppColors.textMid)),
                ],
              ),
            ),
            Icon(tlChevronFwd, size: 16, color: AppColors.brand),
          ]),
        ),
      );
    }

    // Dropdown عادي
    final items = <DropdownMenuItem<int?>>[
      DropdownMenuItem<int?>(
        value: null,
        child: Row(children: [
          Icon(LucideIcons.slash300, size: 14, color: AppColors.textLow),
          const SizedBox(width: 6),
          Text(tl('بدون منطقة'),
              style: AppType.subtitle()),
        ]),
      ),
      for (final r in _regions)
        DropdownMenuItem<int?>(
          value: r.id,
          child: Row(children: [
            Icon(LucideIcons.mapPin300,
                size: 14, color: _parseRegionColor(r.color) ?? AppColors.brand),
            const SizedBox(width: 6),
            Expanded(child: Text(r.name, overflow: TextOverflow.ellipsis)),
            if (r.deviceCount > 0)
              Text(' (${r.deviceCount})',
                  style: AppType.muted()),
          ]),
        ),
    ];
    // لو الجهاز الحالي عنده region_id ما موجود في القائمة (لسّه تُحمَّل، أو
    // المستخدم حذف منطقة من شاشة أخرى) → أضف item مؤقّت بنفس الـid لتفادي assertion.
    // 2026-08-18: نميّز بين "قيد التحميل" و"محذوفة" — لو التحميل تمّ ولم نجدها
    // فهي محذوفة فعلاً، نعرض label واضح مع لون تحذيري.
    if (_regionId != null && !_regions.any((r) => r.id == _regionId)) {
      items.add(DropdownMenuItem<int?>(
        value: _regionId,
        child: Row(children: [
          Icon(
            _regionsLoaded ? LucideIcons.triangleAlert300 : LucideIcons.loader300,
            size: 14,
            color: _regionsLoaded ? AppColors.warning : AppColors.textLow,
          ),
          const SizedBox(width: 6),
          Text(
            _regionsLoaded ? tl('منطقة محذوفة') : tl('قيد التحميل...'),
            style: AppType.subtitle(color: _regionsLoaded ? AppColors.warning : AppColors.textLow),
          ),
        ]),
      ));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<int?>(
          initialValue: _regionId,
          isExpanded: true,
          decoration: _inputDecoration(tl('المنطقة')),
          items: items,
          onChanged: (v) => setState(() => _regionId = v),
        ),
        // زرّ صغير أسفل الـdropdown لإدارة المناطق (إضافة/تعديل/حذف)
        if (_regionsLoaded && _regions.isNotEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _openRegionsAndReload,
              icon:
                  Icon(LucideIcons.settings2300, size: 14, color: AppColors.brand),
              label: Text(tl('إدارة المناطق'),
                  style: TextStyle(color: AppColors.brand, fontSize: 12.5, height: 1.4)),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
      ],
    );
  }
}

Color? _parseRegionColor(String? hex) {
  if (hex == null || hex.isEmpty) return null;
  final s = hex.startsWith('#') ? hex.substring(1) : hex;
  final n = int.tryParse(s, radix: 16);
  if (n == null) return null;
  return Color(0xFF000000 | n);
}

/// حال سؤال الجهاز عن اسمه في «إضافة جهاز».
enum _NameNote { reading, fromDevice, factory, needLogin, refused, failed }

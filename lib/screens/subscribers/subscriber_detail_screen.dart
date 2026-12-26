import 'dart:async';
import 'dart:ui' as ui;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/auto_activate_api.dart';
import '../../api/debt_due_api.dart';
import '../../api/disable_schedule_api.dart';
import '../../api/conn_refresh_api.dart';
import '../../api/device_probe_api.dart';
import '../auto_activate/auto_activate_sheet.dart';
import '../disable_schedule/disable_schedule_sheet.dart';
import '../conn_refresh/conn_refresh_sheet.dart';
import '../../api/field_team_api.dart' show FieldCheckProblem, FieldOpenTask, FieldOpenTasks, FieldTeamCompanies, FieldTeamState;
import '../../api/big_subscribers_api.dart';
import '../../api/sales_api.dart';
import '../../api/subscriber_contacts_api.dart';
import '../../api/message_exclusions_api.dart';
import '../../api/subscribers_api.dart';
import '../../api/whatsapp_api.dart';
import '../../core/platform/app_platform.dart';
import '../../core/util/clipboard_helper.dart';
import '../../core/util/format.dart';
import '../../core/util/phone.dart';
import '../../core/util/server_time.dart';
import '../../core/widgets/copyable.dart';
import '../../core/widgets/permission_locked.dart';
import '../../api/free_users_api.dart';
import '../../services/permissions_service.dart';
import '../free_users/free_users_screen.dart' show showFreeSellSheet;
import '../../core/widgets/sheet_scaffold.dart';
import '../../models/subscriber.dart';
import '../../models/merged_company.dart' show MergedProvider;
import '../../services/merged_mode.dart';
import '../../services/app_resumed_signal.dart';
import '../../services/connection_alerts.dart';
import '../../services/provider_service.dart';
import '../../services/provider_limits.dart';
import '../../services/subscriber_events.dart';
import '../../services/subscribers_check.dart' show SubsReading;
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../network_devices/device_web_logins.dart';
import '../network_devices/widgets/device_ip_link.dart';
import '../reports/v2/account_statement_v2_screen.dart';
import '../reports/v2/sessions_v2_screen.dart';
import 'sheets/activate_sheet.dart';
import 'sheets/add_debt_sheet.dart';
import 'sheets/add_credit_sheet.dart';
import 'sheets/subscriber_notice_sheet.dart';
import '../../api/debt_cutoff_api.dart';
import '../reports/debt_cutoff_exempt_sheet.dart';
import '../reports/debt_cutoff_manual_sheet.dart';
import '../../api/debt_cutoff_manual_api.dart';
import 'widgets/dc_timer_pill.dart';
import 'sheets/location_sheets.dart';
import 'sheets/edit_subscriber_sheet.dart';
import 'sheets/extend_sheet.dart';
import 'sheets/fiberx_extend_flow.dart';
import 'sheets/movements_sheet.dart';
import 'sheets/edits_sheet.dart';
import 'sheets/consumption_sheet.dart';
import 'sheets/pay_debt_sheet.dart';
import 'sheets/qr_login_sheet.dart';
import 'sheets/wa_message_picker_sheet.dart';
import 'sheets/quick_discount_sheet.dart';
import 'sheets/subscriber_price_sheet.dart';
import 'widgets/balance_card.dart';
import '../../api/device_config_api.dart';
import 'widgets/device_chip_micro.dart';
import '../../services/subscriber_refresh_signal.dart';
import '../sales/sales_screen.dart' show showSellToSubscriber;
import 'widgets/device_probe_card.dart';
import 'widgets/second_device_slot.dart';
import 'widgets/last_seen_card.dart';
import 'widgets/subscriber_actions.dart';
import 'widgets/kit_fiber_card.dart';
import 'widgets/private_note_card.dart';
import 'widgets/subscriber_contacts_card.dart';
import 'widgets/message_exclusion_card.dart';
import 'connection_alert_flow.dart';
import '../field_team/field_check_send.dart' show FieldOpenTaskBadge, fieldCheckProblems, fieldSubscriberOf, showFieldCheckSendSheet;
import '../field_team/field_row_gate.dart';
import '../field_team/field_task_screen.dart' show FieldTaskScreen;
import '../../widgets/app_status.dart';
import '../../widgets/company_tag.dart';
import '../../widgets/merged_section.dart';
import '../../services/receipt_service.dart';
import '../../core/widgets/print_feedback.dart';
import '../network_devices/fiber/fiber_subscriber_card.dart';
import '../national/national_subscriber_extras.dart';
import 'widgets/foldable_section.dart';
import '../../core/util/bytes_format.dart';
import '../../services/employee_visibility.dart';
import '../../core/widgets/fit_line.dart';
import '../../core/widgets/width_switch.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import '../../core/util/msg_format.dart';
import '../../services/msg_format_store.dart';

/// Subscriber details — v2 visual shell over v1's structure. Layout
/// top→bottom (info → operations):
///   1. Header — avatar + status + name + username + close.
///   2. Live session card (when online) — IP / MAC / duration + DL/UL.
///   3. Subscription card — package + price + expiry + parent + phone.
///   4. Balance hero card (when non-zero).
///   5. Operations card AT THE BOTTOM — every action v1 surfaces in
///      its FAB sheet, in a single 3-column grid: تعديل / تفعيل /
///      تمديد / إضافة دين / تسديد دين / خصم سريع / سجل الحركات /
///      تذكير دين / تذكير انتهاء / إرسال المعلومات /
///      حذف / تعطيل-تفعيل حساب / اتصال / واتساب / فصل المستخدم.
///
/// Info cards are intentionally tight (smaller padding, 4px row gaps)
/// so the operations grid has room to breathe without scrolling on
/// most phones.
/// ما يفتحه «الأمر الصوتيّ» فوق صفحة المشترك لحظة فتحها (٧ نوفمبر) — نافذة العمليّة نفسها بأقفالها وتأكيدها؛ لا تنفيذ بلا ضغطة.
/// ما يفتحه الأمر الصوتيّ فور فتح الصفحة — نافذة العمليّة نفسها بأقفالها (٦–٧ نوفمبر).
enum SubscriberAutoAction {
  activate,

  /// «مدّد فلان» — شاشة التمديد (ومن لا تمديد عنده ⇒ شاشة التجديد، ويُقال).
  extend,

  /// «غيّر باقة فلان» — شاشة التعديل وما قيل تذكيرٌ أعلاها (ومن باقته تُغيَّر من التجديد ⇒ شاشته).
  changePackage,
  edit,
  disable,
  enable,

  /// «افصل فلان» — تأكيد فصل جلسته.
  disconnect,
  usage,
  location,
  sessions,

  /// «سعر فلان» — نافذة السعر الثابت.
  price,

  /// «بيع لفلان» — «بيع مادّة» والمشترك مختار.
  sell,

  /// «ملاحظة على فلان» — ملاحظته الخاصّة.
  note,

  /// «احذف فلان» — لا نافذة حذف بالصوت: سطرٌ يدلّ على مكانه بالصفحة.
  deleteHint,
  payDebt,
  addDebt,
  addCredit,
  discount,
  debtReminder,
  expiryWarning,
  sendInfo,
  printReceipt,
  qr,
  statement,
  movements,
  call,
  whatsapp,
}

class SubscriberDetailScreen extends StatefulWidget {
  const SubscriberDetailScreen({
    super.key,
    required this.sub,
    this.autoAction,
    this.autoAmount,
    this.autoFullDebt = false,
    this.autoPrefill,
    this.autoHint,
  });
  final Subscriber sub;

  /// «فعّل علي جزئي ١٠ الاف» — ما قيل عن الدفع والمدّة والطريقة يظهر مختاراً بشاشة التفعيل (التنفيذ بضغطته هناك).
  final ActivatePrefill? autoPrefill;

  /// «غيّر باقة علي الى فايبر ٥٠» — الباقة كما قيلت، تذكيراً بشاشة التعديل.
  final String? autoHint;

  /// «فعّل/طفّي/شغّل/سدّد… فلان» من الأمر الصوتيّ ⇒ الصفحة تُفتح ثمّ نافذة العمليّة كما لو ضغط زرّها.
  final SubscriberAutoAction? autoAction;

  /// المبلغ كما فُهم («سدّد دينه ٢٥ الف») — يظهر بخانة النافذة، والتنفيذ بضغطة الوكيل.
  final int? autoAmount;

  /// «سدّد دينه كله» ⇒ الدين كاملاً بخانة التسديد.
  final bool autoFullDebt;

  @override
  State<SubscriberDetailScreen> createState() => _SubscriberDetailScreenState();
}

class _SubscriberDetailScreenState extends State<SubscriberDetailScreen> {
  late Subscriber sub = widget.sub;

  /// «شكل المبالغ والتاريخ» لشركة المشترك — يُقرأ عند الفتح ([initState]) وبعد كلّ حفظٍ جديد؛ null = لم يختر أو لم يُقرأ بعد.
  MsgFormat? _msgFormat;
  int _msgFormatSeq = 0;

  /// آخر قراءةٍ تغلب: ردٌّ أقدم يصل بعد الأحدث لا يعيد القديم.
  void _readMsgFormat() {
    final seq = ++_msgFormatSeq;
    MsgFormatStore.of(widget.sub.companyKey, wait: null).then((f) {
      if (seq == _msgFormatSeq) _msgFormat = f;
    }, onError: (_) {});
  }

  /// ملاحظة المشترك الخاصّة: حالها هنا لا في كرتها — القائمة تطوي الكرت خارج الشاشة، و«المزيد» يقرأ منها «إضافة» أو «تعديل».
  /// متحكّمٌ لكلّ مشترك (شركته + رقمه).
  PrivateNoteController? _note;
  String? _noteId;
  PrivateNoteController get _privateNote {
    final id = '${sub.companyKey ?? ''}-${sub.idx}';
    if (_note == null || _noteId != id) {
      _note?.dispose();
      _noteId = id;
      _note = PrivateNoteController(sub)..load();
    }
    return _note!;
  }

  /// «أرقام تواصل إضافيّة» (المالك ١٤ نوفمبر: واتساب ثانٍ وتلغرام على خادمنا — حين لا يصل رقمه): حالها هنا كالملاحظة — الكرت
  /// للأرقام القائمة، و«المزيد» يضيف أو يعدّل. «كل الشركات» (الدفعة ب، ٢١ نوفمبر): أرقام مشترك الصفّ من شركته وحفظها لها.
  SubscriberContactsController? _contacts;
  String? _contactsId;
  SubscriberContactsController get _subContacts {
    final id = '${sub.companyKey ?? ''}-${sub.username}';
    if (_contacts == null || _contactsId != id) {
      _contacts?.dispose();
      _contactsId = id;
      _contacts = SubscriberContactsController(sub)..load();
    }
    return _contacts!;
  }
  /// ما تعرضه بطاقة الهويّة: الأرقام القائمة و«الموقع المكتوب» (ولو وحده بلا رقمٍ إضافيّ) بعد جلبٍ ناجح والمفتاح مفتوح — وإلّا
  /// لا شيء (لا صفّ «تعذّر»).
  SubscriberContacts? get _heroContacts {
    final c = _subContacts;
    if (!c.ready || !c.enabled) return null;
    final v = c.contact;
    return v == null || (v.isEmpty && !v.hasAddress) ? null : v;
  }

  bool _disconnecting = false;
  bool _alerting = false;
  bool _toggling = false;

  /// «مهامّ الفحص» (٩ ديسمبر): مهمّة صيانةٍ مفتوحة للمشترك — شارة «بالصيانة» تحت الأزرار، و«أرسل للصيانة» في «المزيد». للمدير
  /// ومن عنده «الصيانة والمبيعات»؛ القسم مطفأ للصفحة أو صفّ «كل الشركات» من شركةٍ أخرى ⇒ لا شيء.
  FieldOpenTask? _fieldOpen;

  /// «تعذّر تحديث بيانات المشترك» (مراجعة 179): جلبُ صفّه وحده (حسابٌ كبير بلا قائمةٍ كاملة، أو «كل الشركات» من شركته) لم يجده
  /// أو تعذّر — الدين المعروض قد يكون قبل تسديدٍ تمّ للتوّ، فـ«تسديد» و«إضافة دين» مقفلان بهذا السبب حتى ينجح تحديث (السحب،
  /// أو العودة للتطبيق، أو عمليّةٌ أخرى). null = الأرقام من آخر تحديثٍ ناجح.
  String? _staleLock;

  static String get _staleText => tl('تعذّر تحديث بيانات المشترك — الأرقام قد تكون قديمة');
  static String get _staleLockText => tl('{0}. اسحب الصفحة للتحديث', [_staleText]);

  /// Currently in-flight template send, or null. Drives the tile
  /// 'جاري...' label so the admin sees activity for the right chip
  /// (the operations grid has 3 template chips — debt reminder /
  /// expiry warning / subscriber info).
  String? _sendingTemplate;
  /// «إرسال رسالة واتساب» يرسل الآن (زرّه يدور).
  bool _pickerSending = false;

  /// True while the generate-info-link round-trip + WhatsApp send
  /// are in flight. Same single-flight pattern as the toggle and
  /// disconnect — the chip label flips and the busy guard locks
  /// the rest of the grid.

  /// True while the DELETE round-trip is in flight.
  bool _deleting = false;

  /// Password المشترك — يُحمَّل asynchronously من backend عند فتح الشاشة
  /// (SAS4 يحجبه في list endpoint، يرجعه فقط في /user/overview/{idx}).
  /// null = قيد التحميل أو فشل. non-null = جاهز للعرض في _HeroPassword.
  String? _subscriberPassword;

  /// كلمة السرّ ظاهرةٌ الآن (العين مفتوحة). تعيش هنا لا في صفّها: «نسخ كلّ
  /// المعلومات» يضمّها **حين تظهر وحدها** — من يرى النقاط لا يتوقّع أن
  /// يلصق كلمة السرّ في محادثةٍ مع غيره.
  bool _passwordVisible = false;

  /// كارت الجهاز — منه يقرأ «نسخ كلّ المعلومات» ما يرسمه الآن
  /// ([DeviceProbeCard.shownBy])، لا ما بقي في مخزن الفحص.
  final _deviceCardKey = GlobalKey();

  /// إعداد الجهاز الذي رُسم به كارت الاتّصال آخر مرّة (عنوانه المثبَّت).
  /// يكتبه بانيه بلا `setState` — لا يُرسم منه شيء، يُقرأ لحظة النسخ وحدها.
  DeviceConfig? _drawnConfig;

  /// Any operation (toggle / disconnect / template send / link gen)
  /// currently awaiting a server response. Drives the operations
  /// card's progress bar + chip-disable overlay so the admin can't
  /// fire a second action while the first is mid-flight — مطلب
  /// المستخدم 2026-06-09: لا شيء يدل على التحميل وكل الأزرار تبقى
  /// فعّالة.
  bool get _isBusy =>
      _disconnecting ||
      _toggling ||
      _sendingTemplate != null ||
      _deleting ||
      _alerting;

  @override
  void initState() {
    super.initState();
    // «شكل المبالغ والتاريخ» (١٣ ديسمبر): يُقرأ عند فتح الصفحة فيبقى «نسخ كلّ المعلومات» فوريّاً بلا جلبٍ عند الضغط (مخبّأٌ لكلّ شركة)،
    // ويُعاد بعد حفظ اختيارٍ جديد والصفحة مفتوحة (١٤ ديسمبر) — لا يلزم إعادة فتحها
    _readMsgFormat();
    MsgFormatStore.changes.addListener(_readMsgFormat);
    final auto = widget.autoAction;
    if (auto != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_runAutoAction(auto));
      });
    }
    // حدود «تنبيه المشترك» وتفعيله — الكارت قد يُفتح من البحث لا من
    // القائمة، فلا نفترض أنّ أحداً جلبها قبلنا.
    ConnectionAlertSettings.ensureLoaded();
    // «بيع مادّة» يظهر حين تكون «المبيعات» مفعّلةً للحساب (مفتاحٌ بالخادم) — حالتها قد لم تُسأل بعد إن فُتح المشترك أوّلاً.
    unawaited(SalesState.ensureFresh());
    // «المستثنون من الرسائل»: قائمة شركة الصفّ (لكرت «لا تصله» وزرّ «إيقاف الرسائل») — بمفتاحه في «كل الشركات»، وبلا مفتاح الصفحة
    // المفتوحة. قد يُفتح المشترك من البحث لا القائمة فلا نفترض أنّ أحداً قرأها — وحين تصل يُعاد رسم الزرّ في «المزيد».
    MessageExclusionsState.changes.addListener(_onMessageExclusions);
    unawaited(MessageExclusionsState.ensureFreshFor(sub.companyKey));
    // «لا يطفى» («إيقاف المدينين»): حاله حين الميزة مفتوحةٌ لصفحة الجلسة — زرّه في «المال» بحاله.
    unawaited(_loadDcExempt());
    // «إيقاف بتاريخ»: موعده المعلّق (إن وُجد) — زرّه في «المال» وشارة المؤقّت بكرت الدين.
    unawaited(_loadDcManual());
    // «التفعيل التلقائي»: حال الميزة للصفحة وقاعدة هذا المشترك — زرّه في «المال» بموعده.
    unawaited(_loadAutoActivate());
    unawaited(_loadConnRefresh());
    // «التعطيل المجدول»: حال الميزة للصفحة وجدول هذا المشترك — زرّه في «الاتصال» بحاله.
    unawaited(_loadDisableSchedule());
    // «مهامّ الفحص»: حال القسم (الإضافة تجلبه إن قدُم) ثمّ مهمّته المفتوحة. صفّ «كل الشركات»: حال القسم في **شركته** (ملخّصها
    // الموجَّه) — الفريق فريق صفحته والمهمّة عنده (١١ ديسمبر)
    FieldTeamState.gate.addListener(_onFieldGate);
    FieldTeamCompanies.tick.addListener(_onFieldGate);
    final fieldCo = widget.sub.companyKey;
    if (fieldCo != null) unawaited(FieldTeamCompanies.ensure(fieldCo));
    unawaited(_loadFieldOpen());
    // Keep the open detail screen in sync with backend state. Any
    // mutation done from the operations grid (activate / extend /
    // pay-debt / add-debt / discount / disconnect / toggle / …)
    // fires SubscriberEvents.notifyChange, which we use here to
    // re-locate this subscriber in the refreshed cache and rebuild
    // with the new debt / discount / expiry / online flags. Without
    // this, the screen sits on its widget.sub copy and shows stale
    // numbers until the admin closes and re-opens it.
    SubscriberEvents.dataChanged.addListener(_onDataChanged);
    // إعادة الجلب لمّا التطبيق يرجع من الخلفيّة — نفس _onDataChanged،
    // لأن الشاشة تبقى مركّبة في stack الـnavigation حتى بعد resume
    // فما تنطلق initState ثانية.
    AppResumedSignal.tick.addListener(_onDataChanged);
    // 2026-08-18: جلب password (non-blocking) — لعرضه في هيرو الكارت مع
    // زرّ copy.
    // 2026-08-25: أُزيلت صلاحيّة الحجب (app-level) لأنّها شلّت مساعدة المشترك.
    // Pro: أُعيدت البوّابة لكن بصلاحيّة **الساس** (subscribers.show_password):
    // أغلب الشركات العراقيّة لا تسمح بعرض الباسورد، ومن تسمح (=true) يبقى
    // متاحاً للدعم. لا نجلبه أصلاً إن مُنع — فلا يبقى في الذاكرة بلا داعٍ.
    // ١٢ ديسمبر: الموظّف بصلاحيّته «عرض كلمة مرور المشترك» (subscribers.view_credentials) — كان يُسأل عن قدرة الشركة فلا تُجلب له
    // أبداً ([subscriberPasswordAllowed]).
    if (subscriberPasswordAllowed(sub.companyKey)) {
      _loadPassword();
    }
    // رقم مشترك الوطني طازجاً (١٨ نوفمبر): القائمة من مخبّأ الخادم (يتجدّد كلّ ٣ أيّام) — بدّله الزبون عند البوّابة ⇒ يُعرض
    // الجديد هنا فوراً، والخادم يحدّث مخبّأه للقائمة والواتساب. «كل الشركات» خارجه (لا مدخل للمسار بجدول التوجيه).
    if (ProviderService.phoneOnOpen && sub.companyKey == null) unawaited(_loadFreshPhone());
    // «كل الشركات»: هويّته من ساس شركته **كلّ فتحة** — يسكّ عليها الخادم مرجع النافذة الذي تطلبه كلّ كتابة، أو يجدّد مهلة الحيّ
    // (٢١ ديسمبر: كان يتخطّاها إن وُجد مرجعٌ محفوظ ولو مات بالخادم، فلا تنفع «أغلقها وافتحها من جديد»)
    if (sub.companyKey != null) unawaited(MergedOps.refreshSubject(sub));
    // جلب حالة الاتّصال مرّةً عند الفتح حين يكون المشترك متّصلاً بلا
    // عنوان في الصفّ — كالسحب للتحديث تماماً.
    //
    // 🐛 على الحاسبة (والفتح من البحث) يصل الصفّ أحياناً من
    // `/api/v2/subscribers` بلا طبقة الجلسة (العنوان/المدّة/التحميل)،
    // فتبقى بلاطة الاتّصال مخفيّة وكارت الجهاز بلا عنوانٍ يفحص عليه —
    // ولا onu/نانو ولا «ضمن الشبكة». المدير يراها على الهاتف من القائمة
    // (تدمجها بالخلفيّة) ويفتقدها على الحاسبة. نجعل الكارت يجلبها بنفسه.
    // المتّصل ذو العنوان أصلاً (قائمة الهاتف المدموجة) لا يُجبَر فلا جولة
    // زائدة، والمفصول لا شيء يُعرَض له.
    if (!AppPlatform.isUnderTest && sub.isOnline && (sub.ipAddress ?? '').trim().isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await _onDataChanged(force: true);
        // وصل العنوان الآن ⇒ كارت الجهاز يفحص عليه (لا didUpdateWidget فيه).
        if (mounted && (sub.ipAddress ?? '').trim().isNotEmpty) {
          SubscriberRefreshSignal.bump();
        }
      });
    }
  }

  /// الرقم كما تقوله البوّابة الآن — لا يتغيّر شيء حين لم يُقرأ (null) أو هو نفسه، ولا يُمسح رقمٌ بفراغ.
  Future<void> _loadFreshPhone() async {
    final idx = sub.idx;
    if (idx == null || idx.isEmpty) return;
    final p = await SubscribersApi.freshContact(idx);
    if (!mounted || p == null || p.isEmpty || p == (sub.phone ?? '').trim()) return;
    setState(() => sub = sub.copyWithPhone(p));
  }

  /// كلمة السرّ لم تُقرأ (٢٩ نوفمبر): نصّ الخادم حين لم يُجب ساس الشركة، وإلّا «تعذّر جلب كلمة المرور» — البطاقة تعرضه مع
  /// «إعادة» مكان مؤشّرٍ كان يدور بلا نهاية. null أثناء الجلب وبعد نجاحه.
  String? _passwordError;

  /// كلمة المرور لا تُعرض عند شركته لهذا الحساب — ردّ الخادم فارغ (ساسٌ يحجبها عن مديره، أو صلاحيّةٌ لم تُمنح) أو المزوّد لا يخدمها
  /// (`unsupported`): خانتها تختفي، لا مؤشّرٌ يدور بلا نهاية ولا خطأ يُعاد.
  bool _passwordNone = false;

  /// خانة كلمة المرور ظاهرةٌ بالبطاقة: مسموحةٌ له ([subscriberPasswordAllowed]) ولم يقل الخادم «لا شيء».
  bool get _passwordShown => subscriberPasswordAllowed(sub.companyKey) && !_passwordNone;

  Future<void> _loadPassword() async {
    final idx = sub.idx;
    if (idx == null) return;
    if (_passwordError != null) setState(() => _passwordError = null);
    final res = await MergedOps.run(sub, () => SubscribersApi.fetchPasswordDetailed(idx.toString()));
    if (!mounted) return;
    if (!res.ok) {
      if (res.unsupported) {
        setState(() => _passwordNone = true);
        return;
      }
      final m = res.message;
      setState(() => _passwordError = m == null ? tl('تعذّر جلب كلمة المرور') : tl('لم تُقرأ كلمة المرور: {0}', [m]));
      return;
    }
    final pass = res.password;
    if (pass == null || pass.isEmpty) {
      setState(() => _passwordNone = true);
      return;
    }
    setState(() {
      _passwordNone = false;
      _subscriberPassword = pass;
    });
  }

  @override
  void dispose() {
    MsgFormatStore.changes.removeListener(_readMsgFormat);
    FieldTeamState.gate.removeListener(_onFieldGate);
    FieldTeamCompanies.tick.removeListener(_onFieldGate);
    MessageExclusionsState.changes.removeListener(_onMessageExclusions);
    SubscriberEvents.dataChanged.removeListener(_onDataChanged);
    AppResumedSignal.tick.removeListener(_onDataChanged);
    _note?.dispose();
    _contacts?.dispose();
    super.dispose();
  }

  /// [force] يتجاوز مخزن القائمة ويجلب حالة الاتّصال معها — للسحب
  /// اليدويّ. المستمعون (حدث تغيّر البيانات، والعودة من الخلفيّة)
  /// يتركونه `false`: مخزنهم مُبطَلٌ أصلاً، فالإجبار جولةٌ زائدة.
  Future<void> _onDataChanged({bool force = false}) async {
    if (!mounted) return;
    // «الموقع المكتوب» وأرقامه الإضافيّة بعد أيّ حفظ (ورقة الموقع تقول التغيير بـSubscriberEvents)
    unawaited(_contacts?.load());
    // Safety timeout — لمّا نُستدعى من AppResumedSignal بعد فترة
    // غياب طويلة، الـbackend ممكن يتأخّر (SubscribersApi.loadAll
    // يحمّل قائمة ثقيلة). بدون timeout، الـFuture يعلق ويبقى الصف
    // stale بلا مؤشّر بصري.
    // السحب للتحديث في «كل الشركات»: مرجع النافذة يتجدّد معه (صفحةٌ مفتوحة أكثر من ٢٠ دقيقة — ٢١ ديسمبر)
    if (force && sub.companyKey != null) unawaited(MergedOps.refreshSubject(sub));
    List<Subscriber>? list;
    // صفّه وحده (لا قائمةٌ كاملة): ما لم يُوجد ⇒ الأرقام المعروضة قد تكون قديمة
    var targeted = false;
    try {
      // السحب اليدويّ يتجاوز المخزن **ويجلب حالة الاتّصال معها**.
      //
      // 🐛 الجلب العاديّ يأتي من `/api/v2/subscribers` وهو لا يحمل
      // بيانات الجلسة، فكان الكود أدناه يُرجّع القديمة إلى مكانها —
      // فتتحدّث الباقة والانتهاء والدين، وتبقى مدّة الجلسة والتحميل
      // والرفع مجمَّدةً على ما كانت لحظة فتح الشاشة. وهي بالضبط
      // الأرقام التي يسحب المدير ليراها.
      // الحساب الكبير: صفّه وحده من الساس بيوزره — لا قائمة كاملة.
      // «كل الشركات»: صفّه من قائمة شركته الطازجة (لا قائمة الشركة المفتوحة)
      if (sub.companyKey != null) {
        targeted = true;
        final one = await MergedOps.refetch(sub).timeout(const Duration(seconds: 30));
        list = one == null ? null : [one];
      } else if (await BigSubscribersApi.probe() > 0) {
        targeted = true;
        // صفحات بحثٍ حتى يُوجد (BigSubscribersApi.findMaxPages) — مهلةٌ تتّسع لها
        final one = await BigSubscribersApi.findOne(idx: sub.idx, username: sub.username)
            .timeout(const Duration(seconds: 30));
        list = one == null ? null : [one];
      } else {
        list = await (force
                ? SubscribersApi.loadAllWithOnline()
                : SubscribersApi.loadAll())
            .timeout(const Duration(seconds: 20));
      }
    } catch (_) {
      list = null;
    }
    if (!mounted) return;
    // Match by idx first (canonical, survives username renames),
    // then fall back to username for any rows where idx didn't land.
    Subscriber? fresh;
    for (final s in list ?? const <Subscriber>[]) {
      if (s.idx != null && s.idx == sub.idx) {
        fresh = s;
        break;
      }
    }
    fresh ??= (list ?? const <Subscriber>[]).cast<Subscriber?>().firstWhere(
          (s) => s?.username == sub.username,
          orElse: () => null,
        );
    if (fresh == null) {
      // صفّه لم يُوجد: لا تُعرض أرقامٌ قد تكون قبل تسديدٍ للتوّ على أنّها حيّة — يُقال، ويُقفل المال حتى ينجح تحديث
      if (targeted) {
        final first = _staleLock == null;
        setState(() => _staleLock = _staleLockText);
        if (first || force) showSheetSnack(context, _staleText, isError: true);
      }
      return;
    }
    // Preserve the live online overlay (IP / DL/UL / session time)
    // — the refreshed row comes from /api/v2/subscribers and doesn't
    // carry online state. Without this, an open detail screen of a
    // currently-connected subscriber would lose its session card.
    setState(() {
      _staleLock = null;
      // عند الجلب المُجبَر يحمل الصفّ حالة اتّصالٍ حقيقيّة فنأخذها؛
      // وإلّا نحفظ القديمة كي لا يفقد المتّصل كرت جلسته.
      sub = force
          ? fresh!
          : fresh!.copyWithOnline(
              online: sub.isOnline,
              ip: sub.ipAddress,
              session: sub.sessionTime,
              dl: sub.downloadBytes,
              ul: sub.uploadBytes,
            );
    });
  }

  /// «تحديث المعلومات» بكرت الاتصال (٢٦ ديسمبر — المالك): التحميل والرفع والعنوان ومدّة الاتصال **الآن** من المتّصلين بشركته، بلا
  /// قائمة المشتركين الثقيلة. الحساب الكبير بلا قائمة متّصلين ⇒ صفّه وحده كالسحب للتحديث. false = لم تُقرأ (وقيل السبب).
  Future<bool> _refreshSession() async {
    Map<String, OnlineSessionInfo>? online;
    try {
      final key = sub.companyKey;
      if (key != null) {
        final c = MergedMode.companyOf(key);
        final list = c == null ? null : await MergedSubscribers.fetchCompany(c).timeout(_sessionTimeout);
        if (list != null && list.rows == null && list.bigTotal != null) return _refreshBigRow();
        if (c != null) online = await MergedSubscribers.fetchOnline(c, fresh: true).timeout(_sessionTimeout);
      } else if (await BigSubscribersApi.probe() > 0) {
        return _refreshBigRow();
      } else {
        online = await SubscribersApi.loadOnline().timeout(_sessionTimeout);
      }
    } catch (_) {
      online = null;
    }
    if (!mounted) return false;
    if (online == null) {
      unawaited(showSheetSnack(context, tl('تعذّر تحديث المعلومات — أعد المحاولة'), isError: true));
      return false;
    }
    final x = online[sub.username.trim().toLowerCase()];
    if (x == null) {
      setState(() => sub = sub.copyWithOnline(online: false));
      unawaited(showSheetSnack(context, tl('غير متّصل الآن')));
      return false;
    }
    final before = (sub.ipAddress ?? '').trim();
    setState(() => sub = sub.copyWithOnline(
          online: true,
          ip: x.ip,
          session: x.sessionTime,
          dl: x.downloadBytes,
          ul: x.uploadBytes,
          device: x.device,
          mac: x.mac,
        ));
    // اتّصل بعنوانٍ آخر ⇒ كرت الجهاز يفحص عليه
    if ((sub.ipAddress ?? '').trim() != before) SubscriberRefreshSignal.bump();
    return true;
  }

  static const _sessionTimeout = Duration(seconds: 30);

  /// صفّه وحده من الساس — وحين يتعذّر يقول ذلك [_onDataChanged] نفسه ويقفل المال.
  Future<bool> _refreshBigRow() async {
    await _onDataChanged(force: true);
    return mounted && _staleLock == null;
  }

  /// «كل الشركات» (٩ نوفمبر — مراجعة 179): مشتركٌ بلا مفتاح شركة (من إشعارٍ أو الجرس أو طلبٍ أو تذكرة — صفٌّ من قائمة الشركة
  /// المفتوحة) ⇒ صفحته للمفتوحة صراحةً ([OpenCompanyScope]): لا تتبع قراءاتها ولا نوافذها («تابع إلى»، رمز الوكيل، خطر الرقم…)
  /// قسماً ظاهراً لشركةٍ أخرى تحتها. صفّ شركةٍ بمفتاحها كما كان (كلّ نداءٍ بـMergedOps لشركته).
  @override
  Widget build(BuildContext context) =>
      OpenCompanyScope(enabled: sub.companyKey == null, child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Column(
          children: [
            // مطلب 2026-06-12: AppBar نظيف بالاسم العربي (مطابق screenshot v1)
            _SimpleAppBar(
              title: 'subscribers.detail_title'.tr(),
              companyKey: sub.companyKey,
              onClose: () => Navigator.of(context).pop(),
              onCopyAll: _copyAll,
              onPrint: _printReceipt,
              printing: _printingReceipt,
            ),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.brand,
                onRefresh: () async {
                  // الإشارة **أوّلاً**: كرت الجهاز يفحص بنفسه، فإطلاقها
                  // قبل `await` يجعل الجلبين متوازيين ولا يُطيل المؤشّر
                  // بانتظار فحص CPE بطيء. نفس ترتيب اللوحة.
                  SubscriberRefreshSignal.bump();
                  await _onDataChanged(force: true);
                },
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    Sp.lg,
                    Sp.sm,
                    Sp.lg,
                    Sp.huge,
                  ),
                  children: [
                    // الهيرو الجديد — كرت teal كبير مع 3 إحصاءات.
                    // «أرقام تواصل إضافيّة» داخل البطاقة (المالك ١٤ نوفمبر) — تُرسم حين تصل وحين تُعدَّل من «المزيد».
                    // «كل الشركات» (الدفعة ب، ٢١ نوفمبر): أرقام مشترك الصفّ من شركته — تُرسم حين تصل كالوضع العاديّ
                    // «الفري بكل النظام» (١٥ ديسمبر): يوزر الفري بـ«مدفوع حتى» لا بتاريخ شركته البعيد (نسخةٌ للعرض وحده)
                    ListenableBuilder(
                      listenable: Listenable.merge([_subContacts, FreeUsersState.gate]),
                      builder: (context, _) => _SubscriberHero(
                        sub: FreeUsersState.displayOf(sub).sub,
                        password: _subscriberPassword,
                        showPassword: _passwordShown,
                        passwordError: _passwordError,
                        onRetryPassword: _loadPassword,
                        passwordVisible: _passwordVisible,
                        onTogglePassword: () =>
                            setState(() => _passwordVisible = !_passwordVisible),
                        contacts: _heroContacts,
                      ),
                    ),
                    // بلوك الدين مباشرةً تحت بطاقة الهويّة كما في المخطّط
                    // (كان أسفل الصفحة بعد كارت الجهاز).
                    // ⚠️ تظهر دائماً — حتّى عند الصفر.
                    //
                    // 🐛 طلب المستخدم ٢٠٢٦-٠٩-٠٢: «بدل حقّ دين على
                    // المشترك يظهر رصيده إن كان عنده رصيد، ويصير إضافة
                    // دين».
                    //
                    // وكانت تختفي عند الصفر كلّيّاً، فيبقى المدير بلا
                    // جواب عن سؤالٍ يسأله في كلّ زيارة: «كم له وكم
                    // عليه؟». والصفر جوابٌ لا فراغ.
                    //
                    // ومعها مدخل «إضافة دين» على البطاقة نفسها بدل أن
                    // يبقى مدفوناً في «إجراءات أخرى».
                    const SizedBox(height: Sp.md),
                    BalanceCard(
                      sub: sub,
                      // «إيقاف بتاريخ»: «⏱ ينطفي 2026/12/15 · 10:00» بسطر أيّام الدين — نقرةٌ تفتح موعده
                      debtNote: _dcManual == null
                          ? null
                          : DcmTimerPill(
                              item: _dcManual!,
                              onTap: _locked('subscribers.toggle') || _dcManualLock != null ? null : _openDcManual,
                            ),
                      // الصلاحيّة: إرسال قالب واتساب للمشترك مبوّبٌ بـ
                      // `subscribers.send_whatsapp` (مطابقةً لنظيره في شيت
                      // «المزيد»). بدونها كان زرّ التذكير يظهر لمديرٍ مُنِع
                      // المراسلة — فجوةُ تسرّبٍ أغلقها تدقيق ٢٠٢٦-١٠-٠٨.
                      //
                      // بلاغ ٢٠٢٦-١٠-١٤: الحالة (لا دين/لا هاتف/إرسال جارٍ)
                      // تُخفي الزرّ كما كانت؛ أمّا نقص المفتاح وحده فيُبقيه
                      // **مقفلاً** في مكانه — لا يختفي ولا يرسل شيئاً.
                      onRemind: _remindState &&
                              _has('subscribers.send_whatsapp') &&
                              _pageLock == null
                          ? () => _sendTemplate('debt_reminder')
                          : null,
                      remindLocked: _remindState &&
                          (_locked('subscribers.send_whatsapp') ||
                              (_pageLock != null && _has('subscribers.send_whatsapp'))),
                      // 2026-09-05: كان الشرط `balanceAmount != 0` فيفتح
                      // «تسديد» لصاحب الرصيد الدائن أيضاً — والتسديد يجمع
                      // على الرصيد لا يطرح منه، فمشتركٌ له ٣٠٬٠٠٠ يصير له
                      // ٦٠٬٠٠٠. ومَن أراد استهلاك رصيدٍ دائن فبابه «إضافة
                      // دين» وهو ظاهرٌ له أصلاً.
                      // «ما يراه الموظّف»: الدين مخفيّ (لا يصل) ⇒ «تسديد» قائمٌ دائماً — المالك: «اي يسدّد»
                      onPay: (sub.hasDebt || !Sees.debts) && _has('subscribers.pay_debt') && _debtLock('subscribers.pay_debt') == null
                          ? () => showPayDebtSheet(context, sub)
                          : null,
                      payLocked: (sub.hasDebt || !Sees.debts) &&
                          (_locked('subscribers.pay_debt') ||
                              (_debtLock('subscribers.pay_debt') != null && _has('subscribers.pay_debt'))),
                      payLockedMessage: _debtLock('subscribers.pay_debt'),
                      onAddDebt: _has('subscribers.add_debt') && _debtLock('subscribers.add_debt') == null
                          ? () => showAddDebtSheet(context, sub)
                          : null,
                      addDebtLocked: _locked('subscribers.add_debt') ||
                          (_debtLock('subscribers.add_debt') != null && _has('subscribers.add_debt')),
                      addDebtLockedMessage: _debtLock('subscribers.add_debt'),
                      lockedMessage: _pageLock,
                    ),
                    // صفّ الإجراءات الأربعة — المخطّط يضعه مباشرةً تحت
                    // بلوك الدين وفوق كارت الاتصال. الباقي انتقل إلى شيت
                    // «إجراءات أخرى» خلف بلاطة «المزيد».
                    const SizedBox(height: Sp.md),
                    // يُعاد بناؤه مع كلّ قراءةٍ للجهاز ومع وصول حدود المدير:
                    // بلاطة «تنبيه» تظهر وتختفي بحسبهما.
                    AnimatedBuilder(
                      animation: Listenable.merge([
                        DeviceProbeBus.tick,
                        ConnectionAlertSettings.current,
                        // «كل الشركات»: حدود شركة الصفّ وصلت
                        ConnectionAlertSettings.companyTick,
                        // «وقفل التمديد» (١٦ ديسمبر): قائمة الفري وصلت ⇒ بلاطة «تمديد» بقفلها
                        FreeUsersState.gate,
                      ]),
                      builder: (context, _) =>
                          SubscriberActionTiles(actions: _quickActions()),
                    ),
                    // «مهامّ الفحص» (٩ ديسمبر): عنده مهمّة صيانةٍ مفتوحة ⇒ شارتها (رقمها وحالها) — تفتح المهمّة
                    if (_fieldOpen != null) ...[
                      const SizedBox(height: Sp.sm),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: FieldOpenTaskBadge(
                          key: const ValueKey('sub-field-open'),
                          task: _fieldOpen!,
                          onTap: () => unawaited(_openFieldTask(_fieldOpen!.id)),
                        ),
                      ),
                    ],
                    // مقترح ١٥ ديسمبر: «تجديد الاشتراك» قبل كارت الاتصال — ظاهرٌ بأوّل شاشةٍ بلا تمرير.
                    // «الفري بكل النظام» (١٥ ديسمبر): يوزر الفري ⇒ «تجديد فري» (بيعٌ بسعر الفري من قسمه، بصلاحيّة «بيع اليوزرات
                    // الفري») بدل تفعيل الشركة — يتبدّل حين تصل قائمة الفري.
                    ValueListenableBuilder<FreeList?>(
                      valueListenable: FreeUsersState.gate,
                      builder: (context, _, __) {
                        final free = FreeUsersState.itemFor(sub);
                        if (free != null) {
                          final can = Perms.has('free.sell');
                          return Padding(
                            padding: const EdgeInsets.only(top: Sp.md),
                            child: SubscriberPrimaryAction(
                              key: const ValueKey('sub-free-renew'),
                              icon: LucideIcons.gift300,
                              label: free.state == FreeState.pending ? tl('بيع فري') : tl('تجديد فري'),
                              busy: _isBusy,
                              locked: !can || _pageLock != null,
                              lockedMessage: can ? _pageLock : null,
                              onTap: !can || _pageLock != null ? null : () => showFreeSellSheet(context, free),
                            ),
                          );
                        }
                        if (!permShown(const ['subscribers.activate']) || _providerHides('subscribers.activate')) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(top: Sp.md),
                          child: SubscriberPrimaryAction(
                            icon: LucideIcons.refreshCw300,
                            label: 'subscribers.renew_subscription'.tr(),
                            busy: _isBusy,
                            locked: _locked('subscribers.activate') || _moneyLock != null,
                            lockedMessage: _locked('subscribers.activate') ? null : _moneyLock,
                            onTap: _locked('subscribers.activate') || _moneyLock != null
                                ? null
                                : () => showActivateSheet(context, sub),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: Sp.md),
                    // كرتُ الاتّصال يقرّر ظهوره بنفسه: يظهر عند جلسةٍ
                    // قائمة، **أو** حين يوجد IP مثبَّت وإن كان مفصولاً —
                    // فالعنوان المثبَّت لا يزول بزوال الجلسة. وكان
                    // بطاقةً مستقلّة فأكل مساحةً لا يستحقّها لسطرٍ واحد.
                    _LiveSessionCard(
                      sub: sub,
                      onDrawn: (cfg) => _drawnConfig = cfg,
                      onRefresh: _refreshSession,
                    ),
                    // «حالة تطبيق المشترك» صارت رمزاً ببطاقة الهويّة (سطر الهاتف) لا بطاقةً هنا — المالك ١٠ ديسمبر: «حاول تقلها اكثر حتى
                    // لو تسويها برمز ليش هيج مستهلك مساحه» (كانت تلتصق بـ«معلومات الجهاز»).
                    // «ملاحظة» خاصّة على خادمنا (المالك ٣١ أكتوبر: «تنعرض بكارت المشترك فقط، لكل الساسات») — القائمة وحدها
                    // هنا؛ «إضافة ملاحظة» في «المزيد» (المالك ١ نوفمبر: «اضافة الملاحظة حولها بالمزيد»).
                    // صفّ فايبر اكس في «كل الشركات» (١٧ ديسمبر): ملاحظته برقمه (uuid) لا تُوجَّه بعد ⇒ لا تُطلب
                    if (!_providerHides('subscribers.private_note'))
                      PrivateNoteCard(
                        key: ValueKey('private-note-${sub.companyKey ?? ''}-${sub.idx}'),
                        sub: sub,
                        controller: _privateNote,
                      ),
                    // «أرقام تواصل إضافيّة» صارت داخل بطاقة الهويّة تحت الهاتف (المالك ١٤ نوفمبر: «يظهرهن هنا وي كارت») — لا كرت منفصل.
                    // «المستثنون من الرسائل» (المالك ١٤ نوفمبر): من أُوقفت رسائله وحده يُعرض له كرت «لا تصله: …»؛ الإيقاف من «المزيد».
                    // «كل الشركات» (١٥ نوفمبر): الكرت بقائمة شركة الصفّ نفسها.
                    MessageExclusionCard(
                      key: ValueKey('mx-${sub.companyKey ?? ''}-${sub.username}'),
                      sub: sub,
                      pageLocked: _pageLock != null,
                      onEdit: _editMessageExclusion,
                    ),
                    // معلومات الجهاز (ONT/UBNT) — تظهر لأي مشترك غير معطَّل
                    // ولم ينتهِ اشتراكه. الـcard يجرّب:
                    //   1) SAS4 IP لو موجود
                    //   2) customIp من DeviceConfig (يشتغل حتى بدون RADIUS session)
                    //   3) placeholder "لم يُتمكّن من الوصول" + زر إعدادات
                    // مطابق v1 (subscriber_details_screen.dart:2666-2685) —
                    // كان v2 يشترط sub.isOnline + IP نشط، يخفي كل الكارت
                    // للمشتركين اللي مفروض المدير يفحصهم أو يضبطهم
                    // (بلاغ 2026-07-13).
                    //
                    // ⚠️ ٢٠٢٦-٠٩-٠٢: وسقط الشرطان الباقيان أيضاً.
                    //
                    // بلاغ المستخدم: «معلومات الاتصال مال النانو مفروض
                    // حتّى لو معطّل تظهر». وهو محقّ، والسبب أعمق من
                    // الراحة: **التعطيل قرارٌ في الفوترة، والنانو جهازٌ
                    // على سطح بيت**. تعطيلُ الخدمة لا يُطفئ الجهاز ولا
                    // يُنزله.
                    //
                    // ومن يُعطَّل هو بالضبط من تحتاج فحص جهازه: هل
                    // ما زال في مكانه؟ هل نُقل إلى جارٍ؟ هل يُسحب منه
                    // إنترنت؟ وإخفاءُ الكارت عنه يمنع السؤال الذي
                    // يُطرح لأجله.
                    //
                    // وفوقه «آخر اتصال» لغير المتّصل: متى وآخر جهاز (MAC) —
                    // كصفّ القائمة، لكلّ المزوّدين (المجموعة ② ١٨ أكتوبر).
                    LastSeenCard(sub: sub),
                    // جهاز الألياف (ONU) للمشترك المربوط بها من «شبكة الألياف» — حالته وضوؤه الآن والتشخيص.
                    FiberSubscriberCard(sub: sub),
                    // «الليف والموقع» للشركات المُضافة التي يقرأ خادمها الضوء والعنوان (المشروع الوطنيّ، ٣١ أكتوبر — «الباور والموقع»).
                    if (KitFiberCard.shownFor(sub)) KitFiberCard(key: ValueKey('kit-fiber-${sub.idx}'), sub: sub),
                    // «من بوّابة الوطني» (١ نوفمبر — الأقسام التجريبيّة): محفظته وسجل أخطائه وتذاكره ومهامّه وجلساته، تُجلب حين تُفتح.
                    if (NationalSubscriberExtras.shownFor(sub))
                      NationalSubscriberExtras(
                        key: ValueKey('national-extras-${sub.idx}'),
                        sub: sub,
                        // «تعبئة محفظته» بدين ⇒ دينه تغيّر: قراءةٌ طازجة كالسحب للتحديث
                        onChanged: () => unawaited(_onDataChanged(force: true)),
                      ),
                    // المشروع الوطنيّ: لا «معلومات الجهاز» ولا «الجهاز الثاني» (المالك ١٤ نوفمبر: «نلغي منه معلومات الجهاز… ماعدهم
                    // منجمنت حتى لايصير ضغط بالصفحه» — [subscriberDevicesHidden]): لا كرت يدور على جهازٍ لا يصله الوكيل.
                    if (!subscriberDevicesHidden(sub)) ...[
                      // الأقسام تنطوي وتُحفظ حالها (١٤ نوفمبر — المالك: «الاقسام خليهن توكل كلوز واحد منهن ع الاقل بشكل دائمي»)
                      FoldableSection(
                        id: 'dev1',
                        title: tl('معلومات الجهاز'),
                        icon: LucideIcons.router300,
                        builder: (fold) => DeviceProbeCard(
                          key: _deviceCardKey,
                          ip: sub.ipAddress ?? '',
                          username: sub.username,
                          company: sub.companyKey,
                          subscriberIdx: sub.idx,
                          onFold: fold,
                        ),
                      ),
                      // «الجهاز الثاني» (نانو + راوتر) — يظهر حين يُحفظ له عنوانٌ في إعداد الجهاز.
                      SecondDeviceSlot(ip: sub.ipAddress ?? '', username: sub.username, company: sub.companyKey, subscriberIdx: sub.idx),
                    ],
                    const SizedBox(height: Sp.sm),
                    // مطلب 2026-06-12: _SubscriptionCard المنفصل أُلغي
                    // — كل معلوماته (الباقة/السعر/الانتهاء/التابع/الهاتف)
                    // صارت داخل _SubscriberHero. كرت الرصيد لا يزال يظهر
                    // مستقلاً لما الـbalance != 0.
                    //
                    // 2026-08-29 (S4): شبكة العمليّات ذات الـ18 بلاطة
                    // أُلغيت. المخطّط يوزّعها على ثلاث طبقات: أربع بلاطات
                    // فوق · زرّ تجديد أساسي هنا · والباقي في شيت «المزيد».
                    //
                    // ٢٠٢٦-١٠-١٤: بلا `subscribers.activate` يبقى الزرّ مقفلاً
                    // في مكانه (لا شيت تفعيل ولا طلب) بدل أن يختفي.
                    // وما لا يخدمه مزوّد الشركة (تفعيلٌ مطفأٌ لحساب شركةٍ مُضافة) لا يظهر — [_providerHides].
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// «نسخ كلّ المعلومات» — سطر «التسمية: القيمة» لكلّ ما في الكارت.
  ///
  /// ⚠️ بلا أيّ جلبٍ لحظة النسخ: ما في الذاكرة وحده — المشترك، وكلمة السرّ
  /// إن جُلبت **وظهرت**، وما يرسمه كارتا الاتّصال والجهاز **الآن**. نسخٌ
  /// ينتظر الشبكة يضيع نصفه إن أُغلقت الشاشة.
  ///
  /// 🐛 والمرسوم لا المخزَّن: كارت الجهاز يُبقي آخر قراءةٍ ناجحة إن فشل فحصٌ
  /// بعدها والمخزن يحفظ الفشل، وجلبُ إعدادٍ فاشل يرسم الكارت بلا عنوانه
  /// المثبَّت ويُبقي المخزن القديم — فكان المنسوخ يُسقط ما على الشاشة أو
  /// يضيف ما ليس عليها. والمخزن احتياطٌ لكارتٍ لم يُركَّب بعد (خارج الشاشة):
  /// هو ما سيرسمه حين يُركَّب.
  /// «طباعة وصل» — بطاقة معلومات المشترك الآن، كزرّ الموقع (بلا صلاحيّة: يُطبع ما يُعرض له).
  /// الحاسبة بطابعةٍ مباشرة: تخرج فوراً بلا نافذة.
  bool _printingReceipt = false;

  /// «لا يطفى» (٩ ديسمبر — «إيقاف المدينين»، الإعدادات المتقدّمة): حال المشترك — null = الميزة مطفأةٌ للصفحة أو لم يُقرأ بعد (لا زرّ).
  DcExemptOne? _dcExempt;

  /// «إيقاف بتاريخ» (١٠ ديسمبر — المالك: «يقدر يحدد تاريخ ايقاف للمشترك اللي عليه دين مباشرة … الميزة تنضاف مرة واحدة»): شركة الصفحة
  /// تسمح بالإيقاف ([_dcmSupported]) وموعده المعلّق إن كان ([_dcManual]).
  bool _dcmSupported = false;
  DcManual? _dcManual;

  /// «التفعيل التلقائي» (١٠ ديسمبر): الميزة مفتوحة للصفحة وشركتها ساس ([_aaOn])، وقاعدة هذا المشترك إن كانت ([_aaRule]).
  bool _aaOn = false;
  AaRule? _aaRule;
  AaList? _aaList;
  bool get _aaLocked => !_has(kAaPerm);

  /// «كل الشركات» (١٧ ديسمبر — المالك: «تمام اكمل بعد تعميم الميزات الاخرى بوضع الشركتين»): صفّ شركة ساس أو ايرث لنك (المالك: «الميزات
  /// بوضع الشركتين لكل الشركات كون تشتغل» — الخادم b864bb7c وممرّ ايرث لنك e8bbf70e) ⇒ قراءته وكتابته لشركته نفسها ([MergedOps]؛ والخادم
  /// يربط كلّ كتابةٍ بنافذة المشترك)؛ صفّ شركةٍ لا تخدمها (المُضافة، فايبر اكس…) ⇒ لا زرّ. كتابتها الموجَّهة غير مُعلَنة (routed_writes ليس
  /// true) ⇒ الزرّ مقفلٌ بمكانه بسببها ([_aaRouteLock]). الوضع العاديّ كما كان حرفاً.
  bool get _aaRowOk {
    final k = sub.companyKey;
    if (k == null) return true;
    final p = MergedMode.companyOf(k)?.provider;
    return p == MergedProvider.sas4 || p == MergedProvider.earthlink;
  }

  String? _aaRouteLock;

  /// الموظّف بلا الصلاحيّة: هل الميزة مفتوحة (علامات القائمة) ⇒ الزرّ مقفلٌ بمكانه.
  Future<void> _loadAutoActivate() async {
    if (!_aaRowOk) return;
    if (_aaLocked) {
      final on = await MergedOps.run(sub, AutoActivateApi.featureOn);
      if (!mounted || on != true) return;
      setState(() => _aaOn = true);
      return;
    }
    final idx = sub.idx;
    if (idx == null || idx.isEmpty) return;
    final r = await MergedOps.run(sub, () => AutoActivateApi.list(idx: idx));
    if (!mounted || !r.ok || r.data == null) return;
    final l = r.data!;
    setState(() {
      _aaList = l;
      _aaOn = l.enabled && l.supported;
      _aaRule = [for (final x in l.rules) if (x.idx == idx) x].firstOrNull;
      _aaRouteLock = _dcRoutedLock(l.routedWrites);
    });
  }

  Future<void> _openAutoActivate() async {
    final name = sub.fullName.trim().isNotEmpty ? sub.fullName.trim() : sub.username;
    final idx = sub.idx;
    if (idx == null) return;
    final s = sub;
    final out = await showAutoActivateSheet(
      context,
      idx: idx,
      title: MergedOps.withCompany(name, s.companyKey),
      username: sub.username,
      current: _aaRule,
      notifyDaysMax: _aaList?.notifyDaysMax ?? 30,
      frozen: _aaList?.frozen ?? false,
      // شركة الصفّ صراحةً (وفي الوضع العاديّ النداء كما هو): الحفظ و«ألغِ هالمرّة» والإيقاف بمرجع نافذته، واقتراح «موعد التسديد» من شركته
      save: (i, {required mode, required repeat, runAt, required payment, partialAmount, required notifyDays, dueDays, dueMode, maxDebt}) =>
          MergedOps.write(
              s,
              () => AutoActivateApi.save(i,
                  mode: mode,
                  repeat: repeat,
                  runAt: runAt,
                  payment: payment,
                  partialAmount: partialAmount,
                  notifyDays: notifyDays,
                  dueDays: dueDays,
                  dueMode: dueMode,
                  maxDebt: maxDebt)),
      skip: (i, on) => MergedOps.write(s, () => AutoActivateApi.skip(i, on)),
      remove: (i) => MergedOps.write(s, () => AutoActivateApi.remove(i)),
      dueFetch: s.companyKey == null ? null : () => MergedOps.run(s, () => DebtDueApi.forSub(idx: s.idx, username: s.username)),
    );
    if (out == null || !mounted) return;
    setState(() => _aaRule = out.removed ? null : out.rule);
    unawaited(showSheetSnack(context, out.removed ? tl('توقّف التفعيل التلقائي') : tl('حُفظ التفعيل التلقائي')));
  }

  /// «تحديث الاتصال المجدول» (١٢ ديسمبر): الميزة مفتوحة للصفحة وشركتها ساس ([_crOn])، وحالها لهذا المشترك ([_cr] — قاعدته وآخر تنفيذاته).
  /// صلاحيّة زرّ «فصل» نفسها ([kCrPerm])؛ الموظّف بلاها يراه مقفلاً بمكانه حين الميزة مفتوحة.
  bool _crOn = false;
  CrState? _cr;
  bool get _crLocked => !_has(kCrPerm);

  /// «كل الشركات» (١٣ ديسمبر — المالك: «وهاي المزيات هم لازم تشتغل بوضع الشركتين كون ما تقيدها بوضع شركه وحده»): صفّ شركة ساس ⇒
  /// قراءاته وكتاباته لشركته نفسها ([MergedOps]؛ والخادم يربط كلّ كتابةٍ بنافذة المشترك)؛ صفّ شركةٍ لا تخدمها (ايرث لنك، المُضافة…) ⇒ لا
  /// زرّ. الوضع العاديّ كما كان حرفاً.
  bool get _crRowOk {
    final k = sub.companyKey;
    return k == null || MergedMode.companyOf(k)?.provider == MergedProvider.sas4;
  }

  Future<void> _loadConnRefresh() async {
    if (!_crRowOk) return;
    if (_crLocked) {
      final on = await MergedOps.run(sub, ConnRefreshApi.featureOn);
      if (!mounted || on != true) return;
      setState(() => _crOn = true);
      return;
    }
    final idx = sub.idx;
    if (idx == null || idx.isEmpty) return;
    // يوزره تلميحٌ للخادم: حال جهازه لـ«إعادة تشغيل الجهاز» قبل أن تكون له قاعدة
    final r = await MergedOps.run(sub, () => ConnRefreshApi.load(idx, username: sub.username));
    if (!mounted || !r.ok || r.data == null) return;
    setState(() {
      _cr = r.data;
      _crOn = r.data!.usable;
    });
  }

  Future<void> _openConnRefresh() async {
    final idx = sub.idx;
    final st = _cr;
    if (idx == null || st == null) return;
    final name = sub.fullName.trim().isNotEmpty ? sub.fullName.trim() : sub.username;
    final s = sub;
    final out = await showConnRefreshSheet(
      context,
      idx: idx,
      title: MergedOps.withCompany(name, s.companyKey),
      state: st,
      // شركة الصفّ صراحةً (وفي الوضع العاديّ النداء كما هو): الكتابات بمرجع نافذته، والنتيجة قراءةٌ بشركته
      save: (i, {required time, required everyDays, enabled = true, action}) =>
          MergedOps.write(s, () => ConnRefreshApi.save(i, time: time, everyDays: everyDays, enabled: enabled, action: action)),
      remove: (i) => MergedOps.write(s, () => ConnRefreshApi.remove(i)),
      runNow: (i, {action}) => MergedOps.write(s, () => ConnRefreshApi.runNow(i, action: action)),
      run: (id) => MergedOps.run(s, () => ConnRefreshApi.run(id)),
    );
    if (out == null || !mounted) return;
    final had = st.rule;
    setState(() => _cr = st.withRule(out.removed ? null : out.rule, out.runs));
    if (out.removed) {
      unawaited(showSheetSnack(context, tl('توقّف تحديث الاتصال المجدول')));
    } else if (out.rule != null && !identical(out.rule, had)) {
      unawaited(showSheetSnack(context, tl('حُفظ تحديث الاتصال المجدول')));
    }
  }

  /// «التعطيل المجدول» (١٢ ديسمبر): الميزة مفتوحة للصفحة وشركتها تسمح ([_dsOn])، وجدول هذا المشترك إن كان ([_ds]). صلاحيّة «تعطيل
  /// الحساب» نفسها ([kDsPerm])؛ الموظّف بلاها (وبعرض المشتركين) يرى الجدول وحاله والزرّ مقفلٌ بمكانه.
  bool _dsOn = false;
  DsItem? _ds;
  bool get _dsLocked => !_has(kDsPerm);

  /// «كل الشركات» (١٣ ديسمبر): صفّ شركةٍ تعطي إيقاف المشترك (ساس، ايرث لنك، المُضافة) ⇒ قراءاته وكتاباته لشركته نفسها ([MergedOps])؛
  /// وغيرها (فايبر اكس، الوطنيّ القديم) لا زرّ. الوضع العاديّ كما كان حرفاً.
  bool get _dsRowOk {
    final k = sub.companyKey;
    if (k == null) return true;
    final p = MergedMode.companyOf(k)?.provider;
    return p == MergedProvider.sas4 || p == MergedProvider.earthlink || p == MergedProvider.kit;
  }

  Future<void> _loadDisableSchedule() async {
    if (!_dsRowOk) return;
    final idx = sub.idx;
    if (idx == null || idx.isEmpty) return;
    final r = await MergedOps.run(sub, () => DisableScheduleApi.list(idx: idx));
    if (!mounted || !r.ok || r.data == null) return;
    final l = r.data!;
    setState(() {
      _dsOn = l.usable;
      _ds = [for (final x in l.items) if (x.idx == idx) x].firstOrNull;
    });
  }

  Future<void> _openDisableSchedule() async {
    final idx = sub.idx;
    if (idx == null) return;
    final full = sub.fullName.trim();
    final s = sub;
    final out = await showDisableScheduleSheet(
      context,
      idx: idx,
      title: MergedOps.withCompany(full.isNotEmpty ? full : sub.username, s.companyKey),
      username: sub.username,
      name: full.isNotEmpty && full != sub.username ? full : null,
      phone: sub.displayPhone.isEmpty ? null : sub.displayPhone,
      current: _ds,
      // شركة الصفّ صراحةً (وفي الوضع العاديّ النداء كما هو): الحفظ و«شغّله الآن» والإيقاف بمرجع نافذته
      save: (i, b) => MergedOps.write(s, () => DisableScheduleApi.save(i, b)),
      resume: (i) => MergedOps.write(s, () => DisableScheduleApi.resume(i)),
      stop: (i) => MergedOps.write(s, () => DisableScheduleApi.stop(i)),
    );
    if (out == null || !mounted) return;
    setState(() => _ds = out.item);
    unawaited(showSheetSnack(context, out.message, isError: !out.ok));
  }

  /// سطر الزرّ: الوقت (يومياً) أو التكرار والوقت.
  String? get _crMeta {
    final r = _cr?.rule;
    if (r == null || !r.enabled) return null;
    return r.everyDays == 1 ? crTimeLabel(r.time) : tl('{0} · {1}', [crEveryLabel(r.everyDays), r.time]);
  }

  /// سطر الزرّ: الموعد القصير، أو «ملغى لهالمرّة»، أو «ينتظر تفعيلك».
  String? get _aaMeta {
    final r = _aaRule;
    if (r == null || !r.enabled) return null;
    if (r.nextAt == null) return tl('ينتظر تفعيلك');
    if (r.skipped) return tl('ملغى لهالمرّة');
    return aaWhenShort(r.nextAt);
  }

  /// «كل الشركات» (١٧ ديسمبر — المالك: «اكو هواي ميزات ما مفتوحة بالشركتين… حتى تعممها»): صفّ شركةٍ أخرى ⇒ قراءته وكتابته لشركته
  /// نفسها ([MergedOps]؛ والخادم يربط كلّ كتابةٍ بنافذة المشترك)، و«لا يُوقَف» و«إيقاف بتاريخ» لكلّ شركةٍ تعطي الإيقاف (٢١ ديسمبر — المالك:
  /// «كملهن»: الخادم 1222dcex يمرّر حال «لا يُوقَف» لممرّي ايرث لنك والمُضافة ويوجّهه للثلاث؛ كان لشركة ساسٍ وحدها). كتابتها الموجَّهة مطفأة بالخادم (routed_writes ليس true) ⇒ الزرّ مقفلٌ بمكانه
  /// بسببه ([_dcRoutedLock]). الوضع العاديّ كما كان حرفاً.
  bool get _dcExemptRowOk => _dcManualRowOk;

  bool get _dcManualRowOk {
    final k = sub.companyKey;
    if (k == null) return true;
    final p = MergedMode.companyOf(k)?.provider;
    return p == MergedProvider.sas4 || p == MergedProvider.earthlink || p == MergedProvider.kit;
  }

  /// صفّ شركةٍ أخرى وكتابتها الموجَّهة لم تُعلَن ⇒ سبب القفل؛ وإلّا null.
  String? _dcRoutedLock(bool? routedWrites) =>
      sub.companyKey != null && routedWrites != true ? tl('من صفحتها الآن — افتحها وحدها من «شركاتي»') : null;
  String? _dcExemptLock;
  String? _dcManualLock;

  Future<void> _loadDcExempt() async {
    if (!_dcExemptRowOk) return;
    if (sub.companyKey == null) {
      final last = DebtCutoffState.last;
      final me = last != null && last.featureEnabled ? last : await DebtCutoffState.refresh();
      if (me == null || !me.featureEnabled || !mounted) return;
    }
    // صفّ شركةٍ أخرى: القراءة نفسها تحسم (الميزة مطفأة لصفحته ⇒ رفضٌ ⇒ لا زرّ)
    final r = await MergedOps.run(sub, () => DebtCutoffApi.exemptOne(idx: sub.idx, username: sub.username));
    if (!mounted || !r.ok) return;
    setState(() {
      _dcExempt = r.data;
      _dcExemptLock = _dcRoutedLock(r.data?.routedWrites);
    });
  }

  Future<void> _openDcExempt() async {
    final one = _dcExempt;
    if (one == null) return;
    final name = sub.fullName.trim().isNotEmpty ? sub.fullName.trim() : sub.username;
    final s = sub;
    final r = await showDcExemptSheet(
      context,
      target: DcExemptTarget.subscriber(idx: sub.idx, username: sub.username),
      title: MergedOps.withCompany(name, s.companyKey),
      current: one.exempt ? (untilMs: one.untilMs, reason: one.reason, maxDebt: one.maxDebt) : null,
      // شركة الصفّ صراحةً (وفي الوضع العاديّ النداء كما هو): الحفظ بمرجع نافذته
      send: (target, on, {reason, days, until, maxDebt}) => MergedOps.write(
          s, () => DebtCutoffApi.exemptSet(target, on, reason: reason, days: days, until: until, maxDebt: maxDebt)),
    );
    if (r == null || !mounted) return;
    showSheetSnack(context, dcExemptSavedText(r));
    unawaited(_loadDcExempt());
  }

  /// صفّ شركةٍ أخرى في «كل الشركات» (١٧ ديسمبر): موعده من شركته وبكتابتها ([_dcManualRowOk]، [MergedOps]).
  Future<void> _loadDcManual() async {
    if (!_dcManualRowOk) return;
    final r = await MergedOps.run(sub, () => DebtCutoffManualApi.forSub(idx: sub.idx, username: sub.username));
    if (!mounted || !r.ok) return;
    setState(() {
      _dcmSupported = r.data!.supported;
      _dcManual = r.data!.item;
      _dcManualLock = _dcRoutedLock(r.data!.routedWrites);
    });
  }

  Future<void> _openDcManual() async {
    final name = sub.fullName.trim().isNotEmpty ? sub.fullName.trim() : sub.username;
    final s = sub;
    final out = await showDcManualSheet(
      context,
      idx: sub.idx,
      username: sub.username,
      title: MergedOps.withCompany(name, s.companyKey),
      debt: sub.hasDebt ? sub.debtAbs : null,
      current: _dcManual,
      // شركة الصفّ صراحةً (وفي الوضع العاديّ النداء كما هو): الضبط بمرجع نافذته، والإلغاء برقم موعده في شركته
      send: ({idx, required username, required runAtMs, required warn}) => MergedOps.write(
          s, () => DebtCutoffManualApi.schedule(idx: idx, username: username, runAtMs: runAtMs, warn: warn)),
      cancel: (id) => MergedOps.write(s, () => DebtCutoffManualApi.cancel(id)),
    );
    if (out == null || !mounted) return;
    setState(() => _dcManual = out.cancelled ? null : out.saved);
    // علامات قائمة المشتركين للمفتوحة وحدها (صفّ شركةٍ أخرى لا علامة له هناك)
    if (s.companyKey == null) unawaited(DcManualMarks.load(force: true));
    showSheetSnack(context, out.cancelled ? tl('أُلغي موعد الإيقاف') : dcmTimerLine(out.saved!));
  }

  Future<void> _printReceipt() async {
    if (_printingReceipt) return;
    setState(() => _printingReceipt = true);
    final r = await ReceiptService.printSubscriberCard(sub);
    if (!mounted) return;
    setState(() => _printingReceipt = false);
    showPrintResult(context, r);
  }

  Future<void> _copyAll() async {
    final ip = sub.ipAddress?.trim() ?? '';
    final config = _drawnConfig ??
        DeviceConfigApi.peekConfig(sub.username, company: sub.companyKey);
    final DeviceCardShown device;
    if (DeviceProbeCard.shownBy(_deviceCardKey) case final shown?) {
      device = shown;
    } else {
      final cached = DeviceProbeApi.peek(
          username: sub.username, ip: ip, company: sub.companyKey);
      device = (snap: cached?.snap, at: cached?.at, notes: config?.notes);
    }
    // «شكل المبالغ والتاريخ» (١٣ ديسمبر): ما يُنسخ يُلصق للمشترك ⇒ بصيغتَي رسائل الوكيل (شركة المشترك في «كل الشركات»)
    final fields = subscriberCopyFields(
      sub,
      password: _subscriberPassword,
      passwordVisible: _passwordVisible,
      contacts: _heroContacts,
      deviceConfig: config,
      device: device,
      msgFormat: _msgFormat,
    );
    final hasPassword = (_subscriberPassword ?? '').isNotEmpty;
    await copyToClipboard(
      context,
      copyFieldsText(fields),
      message: !hasPassword
          ? 'copy.all_done'.tr()
          : (_passwordVisible
              ? 'copy.all_done_password'.tr()
              : 'copy.all_done_password_hidden'.tr()),
      duration: const Duration(seconds: 3),
    );
  }

  Future<void> _confirmDisconnect() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(
          'subscribers.disconnect_user'.tr(),
          style: AppType.label(color: AppColors.textHi)
              .copyWith(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'subscribers.disconnect_session_body'
              .tr(namedArgs: {'name': sub.fullName}),
          style: AppType.subtitle(color: AppColors.textMid),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.errorFill),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text('subscribers.disconnect'.tr()),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _runDisconnect();
  }

  Future<void> _runDisconnect() async {
    final id = sub.idx;
    if (id == null) return;
    setState(() => _disconnecting = true);
    final result = await MergedOps.write(sub, () => SubscribersApi.disconnect(id));
    final success = result.ok;
    if (!mounted) return;
    setState(() {
      _disconnecting = false;
      if (success) sub = sub.copyWithOnline(online: false);
    });
    if (success) SubscriberEvents.notifyChange();
    // 2026-08-18: overlay بدل ScaffoldMessenger → يظهر فوق أي modal مفتوح.
    // ٢٠ ديسمبر: رفضٌ بسببٍ من الخادم (الوطنيّ: «غير متّصل الآن» / «لا صلاحيّة فصل الجلسات» / «لم يتأكّد») يُقال بنصّه لا «تعذّر الفصل».
    final why = (result.message ?? '').trim();
    showSheetSnack(
      context,
      success
          ? 'subscribers.disconnect_ok_user'.tr()
          : (why.isNotEmpty ? why : 'subscribers.disconnect_failed'.tr()),
      isError: !success,
    );
  }

  /// المشروع الوطنيّ (١ نوفمبر): «تعليق/تشغيل» المشترك في بوّابته لا «تعطيل/تفعيل الحساب» — لمشترك الجلسة نفسها (صفّ «كل
  /// الشركات» من شركةٍ أخرى بكلماته العامّة).
  bool get _suspendVocab => sub.companyKey == null && ProviderService.togglesAsSuspend;

  /// مفتاح «تعديل»: الوطنيّ = التفعيل (نافذته تغيير الباقة وحدها — ٦ ديسمبر)، وغيره `subscribers.edit` كما كان.
  String get _editKey => editActionKey(sub);

  /// «الأمر الصوتيّ»: زرّ العمليّة نفسه بشروطه — ما لا يظهر/مقفلٌ/الحال المطلوبة قائمة ⇒ سطرٌ يقول لماذا، ولا نافذة.
  Future<void> _runAutoAction(SubscriberAutoAction a) async {
    switch (a) {
      case SubscriberAutoAction.activate:
        await _autoActivate(prefill: widget.autoPrefill);
      case SubscriberAutoAction.extend:
        // فايبر اكس: «تمديد» رسالةٌ منهم للمشترك بمفتاحه — كزرّه
        if (sessionIsFiberx && sub.companyKey == null && _shows('fiberx.extend')) {
          if (_locked('fiberx.extend')) {
            showSheetSnack(context, tl('ليست لديك صلاحيّة التمديد — اطلبها من مديرك'), isError: true);
            return;
          }
          await showFiberxExtendFlow(context, sub);
          return;
        }
        if (_shows('subscribers.extend')) {
          if (_locked('subscribers.extend')) {
            showSheetSnack(context, tl('ليست لديك صلاحيّة التمديد — اطلبها من مديرك'), isError: true);
            return;
          }
          await showExtendSheet(context, sub);
          return;
        }
        // لا «تمديد» عند شركته ⇒ التجديد هو ما يمدّ اشتراكه — يُفتح ويُقال
        if (_activateShown) {
          showSheetSnack(context, tl('لا تمديد عند هذه الشركة — هذه شاشة التجديد'));
          await _autoActivate(prefill: widget.autoPrefill);
          return;
        }
        showSheetSnack(context, tl('التمديد غير متاح لهذا المشترك من حسابك'), isError: true);
      case SubscriberAutoAction.edit:
      case SubscriberAutoAction.changePackage:
        final pkg = a == SubscriberAutoAction.changePackage;
        if (_shows(_editKey)) {
          if (_locked(_editKey)) {
            showSheetSnack(context, tl('ليست لديك صلاحيّة التعديل — اطلبها من مديرك'), isError: true);
            return;
          }
          final want = (widget.autoHint ?? '').trim();
          await showEditSubscriberSheet(
            context,
            sub,
            voiceNote: !pkg
                ? null
                : want.isEmpty
                    ? tl('من الأمر الصوتي: تغيير الباقة — اخترها من حقل «الباقة»')
                    : tl('من الأمر الصوتي: الباقة «{0}» — اخترها من حقل «الباقة»', [want]),
          );
          return;
        }
        // شركاتٌ تُغيَّر باقتها من شاشة التجديد (فايبر اكس والمُضافة)
        if (pkg && _activateShown) {
          showSheetSnack(context, tl('الباقة عند هذه الشركة تُغيَّر من شاشة التجديد — اخترها فيها'));
          await _autoActivate();
          return;
        }
        showSheetSnack(context, tl('{0} غير متاح لهذا المشترك من حسابك', [pkg ? tl('تغيير الباقة') : tl('التعديل')]), isError: true);
      case SubscriberAutoAction.disconnect:
        if (sub.idx == null ||
            !_shows('subscribers.toggle') ||
            (sub.companyKey == null && subscriberDisconnectHidden())) {
          showSheetSnack(context, tl('الفصل غير متاح لهذا المشترك من حسابك'), isError: true);
          return;
        }
        if (_locked('subscribers.toggle')) {
          showSheetSnack(context, tl('ليست لديك صلاحيّة الفصل — اطلبها من مديرك'), isError: true);
          return;
        }
        if (!sub.isOnline) {
          showSheetSnack(context, tl('المشترك غير متّصل الآن — لا جلسة تُفصل'));
          return;
        }
        if (_autoPageLocked()) return;
        await _confirmDisconnect();
      case SubscriberAutoAction.usage:
        await showConsumptionSheet(context, sub);
      case SubscriberAutoAction.location:
        if (sub.hasLocation) {
          await showLocationSheet(context, sub: sub);
          return;
        }
        if (!_has('subscribers.edit_location')) {
          showSheetSnack(
              context,
              _locked('subscribers.edit_location')
                  ? tl('ما له موقع مسجّل — وليست لديك صلاحيّة إضافته')
                  : tl('ما له موقع مسجّل'));
          return;
        }
        if (_autoPageLocked()) return;
        showSheetSnack(context, tl('ما له موقع مسجّل — أضِفه من هنا'));
        await showLocationEditSheet(context, sub: sub);
      case SubscriberAutoAction.sessions:
        if (!_autoAllowed('reports.sessions', tl('سجلّ الجلسات'))) return;
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => SessionsV2Screen(initialUsername: sub.username, companyKey: sub.companyKey),
        ));
      case SubscriberAutoAction.price:
        if (sub.idx == null) {
          showSheetSnack(context, tl('السعر الثابت غير متاح لهذا المشترك'), isError: true);
          return;
        }
        if (!_autoPriceAllowed('subscriber_prices.manage', tl('السعر الثابت'))) return;
        if (_autoPageLocked()) return;
        await showSubscriberPriceSheet(
          context,
          idx: sub.idx!,
          name: Sees.nameOf(sub.fullName, sub.username),
          companyKey: sub.companyKey,
        );
      case SubscriberAutoAction.sell:
        // «المبيعات» مفتاحٌ بالخادم — حالها قد لم تُسأل بعد إن فُتح المشترك أوّلاً
        await SalesState.ensureFresh();
        if (!mounted) return;
        if (!SalesState.visible || sub.idx == null || !_shows('sales.sell')) {
          showSheetSnack(context, tl('البيع غير متاح لهذا المشترك من حسابك'), isError: true);
          return;
        }
        if (_locked('sales.sell') || SalesState.gate.value!.scoped) {
          showSheetSnack(context, tl('ليست لديك صلاحيّة البيع — اطلبها من مديرك'), isError: true);
          return;
        }
        if (_autoPageLocked()) return;
        await showSellToSubscriber(
          context,
          idx: sub.idx!,
          username: sub.username,
          name: sub.fullName.trim(),
          phone: sub.displayPhone.isEmpty ? null : sub.displayPhone,
          companyKey: sub.companyKey,
        );
      case SubscriberAutoAction.note:
        if (sub.idx == null || !_shows('subscribers.private_note')) {
          showSheetSnack(context, tl('الملاحظة غير متاحة لهذا المشترك من حسابك'), isError: true);
          return;
        }
        if (_locked('subscribers.private_note')) {
          showSheetSnack(context, tl('ليست لديك صلاحيّة الملاحظة — اطلبها من مديرك'), isError: true);
          return;
        }
        if (_autoPageLocked()) return;
        // تُجلب أوّلاً: حفظٌ على ملاحظةٍ لم تُقرأ قد يمحوها (كزرّها المعطَّل حتى تجهز)
        final note = _privateNote;
        for (var i = 0; i < 40 && mounted && !note.loaded && !note.failed; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
        if (!mounted) return;
        if (!note.ready) {
          showSheetSnack(context, tl('الملاحظة غير متاحة الآن — حاول بعد قليل'), isError: true);
          return;
        }
        await note.edit(context);
      case SubscriberAutoAction.deleteHint:
        showSheetSnack(context, tl('الحذف نهائيّ — يبقى متاحاً من «المزيد» أسفل الصفحة'));
      case SubscriberAutoAction.disable:
      case SubscriberAutoAction.enable:
        final wantEnable = a == SubscriberAutoAction.enable;
        if (sub.idx == null || !_shows('subscribers.toggle')) {
          showSheetSnack(context, tl('الإيقاف والتشغيل غير متاحين لهذا المشترك من حسابك'), isError: true);
          return;
        }
        if (_locked('subscribers.toggle')) {
          showSheetSnack(context, tl('ليست لديك صلاحيّة الإيقاف والتشغيل — اطلبها من مديرك'), isError: true);
          return;
        }
        if (wantEnable != sub.isDisabled) {
          showSheetSnack(context, wantEnable ? tl('المشترك مُشغَّل مسبقاً') : tl('المشترك موقوف مسبقاً'));
          return;
        }
        if (_autoPageLocked()) return;
        await _confirmToggleEnabled();
      case SubscriberAutoAction.payDebt:
        if (!_autoAllowed('subscribers.pay_debt', tl('التسديد'))) return;
        if (!sub.hasDebt) {
          showSheetSnack(context, tl('ليس عليه دين'));
          return;
        }
        final amount = widget.autoFullDebt ? sub.debtAbs.round() : widget.autoAmount;
        await showPayDebtSheet(context, sub, initialAmount: amount);
      case SubscriberAutoAction.addDebt:
        if (!_autoAllowed('subscribers.add_debt', tl('إضافة الدين'))) return;
        await showAddDebtSheet(context, sub, initialAmount: widget.autoAmount);
      case SubscriberAutoAction.addCredit:
        if (!_autoAllowed('subscribers.add_credit', tl('إضافة الرصيد'))) return;
        await showAddCreditSheet(context, sub, initialAmount: widget.autoAmount);
      case SubscriberAutoAction.discount:
        if (!_autoPriceAllowed('discounts.manage', tl('الخصم'))) return;
        await showQuickDiscountSheet(context, sub);
      case SubscriberAutoAction.debtReminder:
        if (!_autoAllowed('subscribers.send_whatsapp', tl('إرسال الرسائل'))) return;
        if (!sub.hasDebt) {
          showSheetSnack(context, tl('ليس عليه دين — لا تذكير'));
          return;
        }
        await _sendTemplate('debt_reminder');
      case SubscriberAutoAction.expiryWarning:
        if (!_autoAllowed('subscribers.send_whatsapp', tl('إرسال الرسائل'))) return;
        await _sendTemplate('expiry_warning');
      case SubscriberAutoAction.sendInfo:
        if (!_autoAllowed('subscribers.send_whatsapp', tl('إرسال الرسائل'))) return;
        await _sendTemplate('subscriber_info');
      case SubscriberAutoAction.printReceipt:
        await _printReceipt();
      case SubscriberAutoAction.qr:
        if (!(MergedOps.isEarthlink(sub) != null || ProviderService.hasPortalQrCard)) {
          showSheetSnack(context, tl('رمز الدخول غير متاح لهذه الشركة'), isError: true);
          return;
        }
        if (!_autoAllowed('subscribers.send_whatsapp', tl('رمز الدخول'))) return;
        await showQrLoginSheet(context, sub);
      case SubscriberAutoAction.statement:
        if (!_autoAllowed('reports.account_statement', tl('كشف الحساب'))) return;
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => AccountStatementV2Screen(
            username: sub.username,
            // كشفه من شركته («كل الشركات» — التحقّق الثالث من 179)
            companyKey: sub.companyKey,
            displayName: sub.fullName.trim().isEmpty ? null : sub.fullName.trim(),
            phone: sub.phone,
          ),
        ));
      case SubscriberAutoAction.movements:
        if (!_autoAllowed('subscribers.view_activity', tl('سجل الحركات'))) return;
        await showMovementsSheet(context, sub);
      case SubscriberAutoAction.call:
      case SubscriberAutoAction.whatsapp:
        final phone = (sub.phone ?? '').trim();
        if (!Sees.phones) {
          showSheetSnack(context, tl('هاتف المشترك مخفيٌّ عنك بأمر مديرك'), isError: true);
          return;
        }
        if (phone.isEmpty) {
          showSheetSnack(context, tl('ليس لديه رقم هاتف مسجّل'), isError: true);
          return;
        }
        await _launchUri(a == SubscriberAutoAction.call
            ? Uri.parse('tel:${localPhone(phone)}')
            : Uri.parse('https://wa.me/${_digits(phone)}'));
    }
  }

  /// زرّ «تجديد» ظاهرٌ لهذا المشترك (حيّاً أو مقفلاً)؟
  bool get _activateShown => permShown(const ['subscribers.activate']) && !_providerHides('subscribers.activate');

  /// «فعّل فلان» بالأمر الصوتيّ: شاشة التفعيل بشروط زرّها، وما قيل عن الدفع مختارٌ فيها ([ActivatePrefill]).
  Future<void> _autoActivate({ActivatePrefill? prefill}) async {
    if (!_activateShown) {
      showSheetSnack(context, tl('التجديد غير متاح لهذا المشترك من حسابك'), isError: true);
      return;
    }
    if (_locked('subscribers.activate')) {
      showSheetSnack(context, tl('ليست لديك صلاحيّة التجديد — اطلبها من مديرك'), isError: true);
      return;
    }
    await showActivateSheet(context, sub, prefill: prefill);
  }

  /// «كل الصفحات» للموظّف: مشترك صفحةٍ كتابتها مغلقةٌ من هنا ⇒ سببه بسطرٍ ولا نافذة — كزرّها المقفل (شيتات المال تحرس نفسها).
  bool _autoPageLocked() {
    final lock = _pageLock;
    if (lock == null) return false;
    showSheetSnack(context, lock, isError: true);
    return true;
  }

  /// العمليّة متاحةٌ له (كظهورها بـ«المزيد») ⇒ true؛ وإلّا سطرٌ بالسبب.
  /// كـ[_autoAllowed] لعمليّة سعر: السعر مخفيٌّ عن الموظّف ⇒ لا تُفتح («ما يراه الموظّف»).
  bool _autoPriceAllowed(String perm, String what) {
    if (!Sees.prices) {
      showSheetSnack(context, tl('أسعار الباقات مخفيّةٌ عنك بأمر مديرك — {0} لمديرك', [what]), isError: true);
      return false;
    }
    return _autoAllowed(perm, what);
  }

  bool _autoAllowed(String perm, String what) {
    if (!_shows(perm)) {
      showSheetSnack(context, tl('{0} غير متاح لهذا المشترك من حسابك', [what]), isError: true);
      return false;
    }
    if (_locked(perm)) {
      showSheetSnack(context, tl('ليست لديك صلاحيّة {0} — اطلبها من مديرك', [what]), isError: true);
      return false;
    }
    return true;
  }

  Future<void> _confirmToggleEnabled() async {
    final wantEnable = sub.isDisabled;
    final suspend = _suspendVocab;
    final action = suspend
        ? (wantEnable ? 'subscribers.resume'.tr() : 'subscribers.suspend'.tr())
        : (wantEnable ? 'subscribers.enable'.tr() : 'subscribers.disable'.tr());
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(
          suspend
              ? (wantEnable ? 'subscribers.resume_title'.tr() : 'subscribers.suspend_title'.tr())
              : 'subscribers.confirm_action'.tr(namedArgs: {'action': action}),
          style: AppType.label(color: AppColors.textHi)
              .copyWith(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Text(
          suspend
              ? (wantEnable
                  ? 'subscribers.resume_body'.tr(namedArgs: {'name': sub.fullName})
                  : 'subscribers.suspend_body'.tr(namedArgs: {'name': sub.fullName}))
              : wantEnable
                  ? 'subscribers.enable_body'.tr(namedArgs: {'name': sub.fullName})
                  : 'subscribers.disable_body'
                      .tr(namedArgs: {'name': sub.fullName}),
          style: AppType.subtitle(color: AppColors.textMid),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: wantEnable ? AppColors.brand : AppColors.warning,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _runToggleEnabled(wantEnable);
  }

  Future<void> _confirmDelete() async {
    if (_deleting) return;
    // Front-line guard — backend rejects deletes for subs in debt
    // with a specific message, but warning the admin BEFORE the
    // round-trip is cheaper than waiting for the API to reject and
    // matches v1's flow.
    if (sub.hasDebt) {
      showSheetSnack(
        context,
        'subscribers.delete_debt_block'
            .tr(namedArgs: {'amt': formatIQD(sub.debtAbs.round())}),
        isError: true,
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(
          'subscribers.delete_confirm_title'.tr(),
          style: AppType.label(color: AppColors.textHi)
              .copyWith(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'subscribers.delete_confirm_body'
              .tr(namedArgs: {'name': sub.fullName}),
          style: AppType.subtitle(color: AppColors.textMid),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.errorFill),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text('common.delete'.tr()),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _runDelete();
  }

  Future<void> _runDelete() async {
    final idx = sub.idx;
    if (idx == null) return;
    setState(() => _deleting = true);
    final result = await MergedOps.write(sub, () => SubscribersApi.delete(idx));
    if (!mounted) return;
    setState(() => _deleting = false);
    if (result.ok) {
      SubscriberEvents.notifyChange();
      showSheetSnack(context, 'subscribers.delete_ok'.tr());
      // Pop back to the list — the subscriber no longer exists and
      // the underlying state will refresh from dataChanged.
      Navigator.of(context).pop();
    } else {
      showSheetSnack(
        context,
        result.message ?? 'subscribers.delete_failed'.tr(),
        isError: true,
      );
    }
  }

  /// «إرسال رسالة واتساب»: الوكيل يختار الرسالة ثمّ ورقة معاينتها ([showWaMessagePicker]).
  /// «إرسال تبليغ»: الورقة تعيد نصّ النجاح من الخادم (أو null إن أُغلقت) — يُقال فوق أيّ ورقة.
  Future<void> _openNotice() async {
    final msg = await showSubscriberNoticeSheet(context, sub);
    if (msg == null || !mounted) return;
    showSheetSnack(context, msg);
  }

  Future<void> _pickAndSendMessage() async {
    if (_sendingTemplate != null) return;
    final kind = await showWaMessagePicker(context, sub);
    if (kind == null || !mounted) return;
    setState(() => _pickerSending = true);
    try {
      await _sendTemplate(kind.template, intent: kind.intent, label: kind.label);
    } finally {
      if (mounted) setState(() => _pickerSending = false);
    }
  }

  Future<void> _sendTemplate(String templateType, {String? intent, String? label}) async {
    if (_sendingTemplate != null) return; // single flight per screen
    // «كل الشركات» (٢١ نوفمبر): قوالب شركة المشترك وإرسالها موجَّهان لها (sendTemplateWithPreview) — لا حجب. قفل صفحة الموظّف
    // يحكم الزرّ قبل هنا ([_pageLock])، والمعترض لا يرسل كتابةً على صفحةٍ مقفلة ولو وصلت.
    setState(() => _sendingTemplate = templateType);
    // 2026-08-26: sendTemplateWithPreview يعرض preview + chip قبل الإرسال.
    // يقرأ ManualWaPrefs الافتراضي ويسمح للمدير بتبديل الوضع لهذه العمليّة.
    final result = await WhatsAppApi.sendTemplateWithPreview(
      context: context,
      sub: sub,
      templateType: templateType,
      intent: intent,
    );
    if (!mounted) return;
    setState(() => _sendingTemplate = null);
    // reason='cancelled' → المدير أغلق الـpreview sheet، لا snackbar.
    if (result.reason == 'cancelled') return;
    final ok = result.ok;
    final defaultOkMsg = switch (templateType) {
      'debt_reminder' => 'subscribers.wa_debt_reminder_sent'.tr(),
      'expiry_warning' => 'subscribers.wa_expiry_warning_sent'.tr(),
      'subscriber_info' => 'subscribers.wa_subscriber_info_sent'.tr(),
      _ => label != null ? tl('تم إرسال «{0}»', [label]) : 'subscribers.wa_message_sent'.tr(),
    };
    final chArabic = result.channelArabic;
    // للوضع اليدوي: result.message يحمل تعليمة "افتح واتساب واضغط إرسال"
    // — نعرضها كـsuccess (isError=false) رغم إن الإرسال لسّه ما تمّ فعلاً.
    final msg = ok
        ? (result.message ??
            (chArabic != null ? tl('{0} · عبر {1}', [defaultOkMsg, chArabic]) : defaultOkMsg))
        : (result.message ?? 'subscribers.wa_message_send_failed'.tr());
    showSheetSnack(context, msg, isError: !ok);
  }

  Future<void> _runToggleEnabled(bool wantEnable) async {
    final id = sub.idx;
    if (id == null) return;
    final suspend = _suspendVocab;
    setState(() => _toggling = true);
    // رسالة الخادم نفسها عند الرفض (المشروع الوطنيّ: «الاشتراك منتهٍ…»، «عمليّات تعليق كثيرة…»، «ما نعرف… الإعادة آمنة») — لا
    // «تعذّر» عامّة؛ و«كما هو» (الحال المطلوبة أصلاً) يُقال كما هو.
    final r = await MergedOps.write(sub, () => SubscribersApi.toggleResult(id, enable: wantEnable));
    final success = r.ok;
    if (!mounted) return;
    // The backend disconnects any live session on disable (matches v1 —
    // see /api/v2/subscribers/:idx/toggle-enabled in server.js). Reflect
    // that locally so the live session card disappears immediately
    // without waiting for the dataChanged refresh.
    setState(() {
      _toggling = false;
      if (success && !wantEnable && sub.isOnline) {
        sub = sub.copyWithOnline(online: false);
      }
    });
    // «ما نعرف» يتغيّر عند المزوّد ربّما ⇒ تحديثٌ أيضاً (الخادم أسقط قائمته)
    if (success || r.code == 'OUTCOME_UNKNOWN') SubscriberEvents.notifyChange();
    if (!mounted) return;
    final String text;
    if (success && r.unchanged) {
      text = suspend
          ? (wantEnable ? 'subscribers.resume_already'.tr() : 'subscribers.suspend_already'.tr())
          : (wantEnable ? 'subscribers.enable_ok'.tr() : 'subscribers.disable_ok'.tr());
    } else if (success) {
      text = suspend
          ? (wantEnable ? 'subscribers.resume_ok'.tr() : 'subscribers.suspend_ok'.tr())
          : (wantEnable ? 'subscribers.enable_ok'.tr() : 'subscribers.disable_ok'.tr());
    } else {
      text = r.message ??
          (suspend
              ? (wantEnable ? 'subscribers.resume_failed'.tr() : 'subscribers.suspend_failed'.tr())
              : (wantEnable ? 'subscribers.enable_failed'.tr() : 'subscribers.disable_failed'.tr()));
    }
    showSheetSnack(
      context,
      text,
      isError: !success,
      duration: Duration(seconds: !success && r.message != null ? 6 : 3),
    );
  }

  // ═══════════ الشريحة 4 — بناء الإجراءات ═══════════
  //
  // الشبكة القديمة كانت تبني `List<_Op>` واحدة بـ18 عنصراً وتعرضها
  // دفعةً واحدة. المخطّط يوزّعها: أربع بلاطات + زرّ تجديد + شيت.
  // البوّابات (`Perms.has`) نُقلت كما هي حرفيّاً — لا إجراء يُنفَّذ لمن
  // لا يملكه، ولا إجراء سقط في النقل.
  //
  // ── بلاغ ٢٠٢٦-١٠-١٤ (صاحب المشروع، لقطة موظّف): «القوائم تبقى بس
  // تظهر ما عنده صلاحيّة». فالإجراء الذي ينقصه مفتاحه **يبقى في مكانه
  // مقفلاً** (`locked: true`، ونداؤه null فلا شيت ولا طلب) بدل أن يختفي،
  // فلا تتبدّل البلاطات والمجموعات بين موظّفٍ وآخر. ويبقى مخفيّاً:
  //   • ما تحجبه الحالة (لا دين، غير متّصل، لا idx، لا هاتف…).
  //   • ما لا يدعمه المزوّد (ايرث لنك) — ليس صلاحيّة.
  //   • مفتاحٌ لا يُمنح لهذا الدور أصلاً (`permShown`) — «اطلبها من
  //     مديرك» لما لا يملك المدير منحه وعدٌ كاذب.
  // والمالك يملك كلّ شيء، فكلّ `locked` عنده false وشاشته كما هي.

  /// لا يملكه **ويمكن أن يُمنحه** → يُعرض مقفلاً. (لا يملكه ولا يُمنح
  /// لدوره → لا هذا ولا ذاك، فيبقى مخفيّاً.)
  ///
  /// وما لا يخدمه مزوّد الجلسة (فايبر اكس: تعديل/حذف/فصل… — [providerHidesAction]) لا يُعرض أصلاً، لا مقفلاً ولا حيّاً.
  bool _locked(String key) =>
      !_providerHides(key) && !_has(key) && permShown([key]);

  /// عمليّة سعرٍ (الخصم السريع، السعر الثابت): مقفلةٌ أيضاً حين أخفى المدير السعر عن الموظّف — نافذتاها تعرضانه وتبنيان عليه
  /// («ما يراه الموظّف»، ٣٠ نوفمبر).
  bool _priceLocked(String key) => _locked(key) || !Sees.prices;

  /// «كل الصفحات» للموظّف (٩ نوفمبر): صلاحيّة [key] في صفحة **المشترك** (خريطتها من ردّ صفحاته) — صفحته الحاليّة غيرها في
  /// غيرها. المالك، والوضع العاديّ، وخادمٌ بلا خرائط ⇒ Perms.has كما كان حرفاً.
  bool _has(String key) => MergedMode.can(sub.companyKey, key);

  /// «كل الصفحات» للموظّف (٩ نوفمبر): مشترك صفحةٍ كتابتها مغلقةٌ من هنا (غير صفحته الحاليّة) ⇒ سبب القفل لكلّ عمليّة كتابة —
  /// الزرّ بمكانه مقفلاً بهذا السبب («انتقل إلى الصفحة من «صفحاتي» لتنفيذها») ولا يُرسل شيء. null للمالك ولصفحته الحاليّة؛
  /// والقراءات (الحركات، الجلسات، الاستهلاك، النسخ، الطباعة) كما هي.
  String? get _pageLock => MergedOps.writeLock(sub);

  /// قفل مال المشترك — التجديد والتسديد وإضافة الدين: [_pageLock] حرفاً، إلّا مشترك فايبر اكس في «كل الشركات» حين يفتح الخادم مالها
  /// (١٨ ديسمبر — [MergedOps.moneyLock]). بقيّة كتاباته بـ[_pageLock] كما كانت.
  String? get _moneyLock => MergedOps.moneyLock(sub);

  /// قائمة مستثني شركة الصفّ وصلت أو تغيّرت ⇒ زرّ «إيقاف الرسائل» في «المزيد» يُرسم بحاله (الكرت يسمع وحده).
  void _onMessageExclusions() {
    if (mounted) setState(() {});
  }

  /// ورقة «إيقاف الرسائل» لهذا المشترك في شركته (مفتاح صفّه في «كل الشركات»، وبلا مفتاح الصفحة المفتوحة) — ما يُحفظ يرسم الكرت
  /// والقائمة فوراً ([MessageExclusionsState]).
  void _editMessageExclusion() {
    if (!MessageExclusionsState.canManageFor(sub.companyKey) || _pageLock != null) return;
    unawaited(showMessageExclusionSheet(context, subject: mxSubjectOf(sub), companyKey: sub.companyKey).then((changed) {
      if (changed == true && mounted) setState(() {});
    }));
  }

  /// سبب قفل زرّ مالٍ يُبنى على الدين المعروض ([key]: «تسديد»، «إضافة دين»): قفل الصفحة أوّلاً، ثمّ أرقامٌ لم تتحدّث ([_staleLock])
  /// لمن يملك المفتاح — ومن لا يملكه يبقى قفله قفل الصلاحيّة. null ⇒ لا قفل غير الصلاحيّة.
  String? _debtLock(String key) => _moneyLock ?? (_has(key) ? _staleLock : null);

  /// يُعرض الإجراء أصلاً (حيّاً أو مقفلاً)؟
  bool _shows(String key) =>
      !_providerHides(key) && (_has(key) || _locked(key));

  /// مزوّد **شركة المشترك** لا يخدم [key]. «كل الشركات» تُبقي الجلسة المفتوحة كما هي: مشترك شركةٍ أخرى (`companyKey`) بمزوّد شركته
  /// ([rowProviderHidesAction] — فايبر اكس منذ ١٧ ديسمبر)، لا بقيود الجلسة المفتوحة.
  bool _providerHides(String key) =>
      sub.companyKey == null ? providerHidesAction(key) : rowProviderHidesAction(sub, key);

  /// حالة زرّ «تذكير بالدين» بمعزلٍ عن الصلاحيّة: دَينٌ + هاتف + لا إرسال
  /// جارٍ. غيابها يُخفي الزرّ للجميع؛ وحضورها بلا مفتاح يُقفله.
  bool get _remindState =>
      sub.hasDebt && _sendingTemplate == null && sub.displayPhone.isNotEmpty;

  /// البلاطات الأربع: تمديد · تعديل · تعطيل/تفعيل · المزيد.
  /// «المزيد» حاضرة دائماً — هي المدخل الوحيد لباقي العمليّات.
  List<SubAction> _quickActions() {
    return <SubAction>[
      // فايبر اكس: «تمديد» رسالة واتساب منهم للمشترك ليمدّد من تطبيقهم (لا مال) — بمفتاحه `fiberx.extend` (مع التفعيل).
      if (sessionIsFiberx && sub.companyKey == null && _shows('fiberx.extend'))
        SubAction(
          icon: LucideIcons.calendarPlus300,
          label: 'subscribers.op_extend'.tr(),
          locked: _locked('fiberx.extend'),
          onTap: (_isBusy || _locked('fiberx.extend'))
              ? null
              : () => showFiberxExtendFlow(context, sub),
        ),
      if (_shows('subscribers.extend'))
        SubAction(
          icon: LucideIcons.calendarPlus300,
          label: 'subscribers.op_extend'.tr(),
          locked: _locked('subscribers.extend'),
          // «وقفل التمديد» (١٦ ديسمبر): يوزر الفري ⇒ مقفلٌ بسببه («جدّده أو عدّل تاريخ انتهائه من «اليوزرات الفري»») لا مخفيّ
          unavailable: _pageLock ?? (FreeUsersState.itemFor(sub) != null ? FreeUsersState.noExtendText : null),
          onTap: (_isBusy || _locked('subscribers.extend'))
              ? null
              : () => showExtendSheet(context, sub),
        ),
      if (_shows(_editKey))
        SubAction(
          icon: LucideIcons.pencil300,
          label: 'subscribers.op_edit'.tr(),
          locked: _locked(_editKey),
          unavailable: _pageLock,
          onTap: (_isBusy || _locked(_editKey))
              ? null
              : () => showEditSubscriberSheet(context, sub),
        ),
      // التسمية تتبع الحالة (`isDisabled`) حتّى وهو مقفل. المشروع الوطنيّ: «تعليق/تشغيل» بأيقونتَي الإيقاف المؤقّت والتشغيل.
      if (_shows('subscribers.toggle'))
        SubAction(
          icon: _suspendVocab
              ? (sub.isDisabled ? LucideIcons.play300 : LucideIcons.pause300)
              : (sub.isDisabled ? LucideIcons.circleCheck300 : LucideIcons.ban300),
          label: _suspendVocab
              ? (sub.isDisabled ? 'subscribers.resume'.tr() : 'subscribers.suspend'.tr())
              : sub.isDisabled
                  ? 'subscribers.enable'.tr()
                  : 'subscribers.disable'.tr(),
          color: sub.isDisabled ? AppColors.success : AppColors.warning,
          busy: _toggling,
          locked: _locked('subscribers.toggle'),
          unavailable: _pageLock,
          onTap: (sub.idx == null || _isBusy || _locked('subscribers.toggle'))
              ? null
              : _confirmToggleEnabled,
        ),
      // فصل الجلسة إجراءٌ يوميّ يُطلَب والمشترك على الهاتف — ودفنُه
      // في «المزيد ← منطقة الخطر» يكلّف نقرتين وبحثاً. وهو مشروطٌ
      // بالاتّصال: لا معنى لفصل مفصول.
      // الصلاحيّة: نفس قدرة الفصل الجماعيّ (`subscribers.toggle` في
      // subscribers_screen.dart) — بدونها كان المقيَّد بـtoggle:false
      // يُحجَب عنه الفصل الجماعيّ ويبقى فصل التفصيل = تصعيد صلاحيّة
      // أغلقه تدقيق ٢٠٢٦-١٠-٠٨.
      // والحالة (متّصل + idx) تُخفيه للجميع؛ نقص المفتاح وحده يُقفله.
      // وما لا يخدمه المزوّد لا يظهر أصلاً ([subscriberDisconnectHidden]: الوطنيّ لا فصل عنده للمقاول، والشركة المُضافة بقدرتها).
      if (_shows('subscribers.toggle') &&
          sub.isOnline &&
          sub.idx != null &&
          !(sub.companyKey == null && subscriberDisconnectHidden()))
        SubAction(
          icon: LucideIcons.power300,
          // «فصل» لا «فصل المستخدم»: البلاطات تتقاسم العرض، وخمسٌ منها
          // على شاشة ٣٢٠ تترك ~٥١ نقطة فتُقصّ الطويلة إلى «فصل الم…».
          // والأيقونة وحوار التأكيد يحملان بقيّة المعنى.
          label: 'subscribers.disconnect'.tr(),
          color: AppColors.error,
          busy: _disconnecting,
          locked: _locked('subscribers.toggle'),
          unavailable: _pageLock,
          onTap: (_isBusy || _locked('subscribers.toggle'))
              ? null
              : _confirmDisconnect,
        ),
      // «تنبيه المشترك» — **عند المشكلة وحدها**، كشريط القائمة. لا تظهر
      // لمشتركٍ سليم، ولا لمن تعذّر الوصول إلى جهازه: لا مشكلةَ معروفة
      // نُنبّهه عليها. (طلب المستخدم ٢٠٢٦-١٠-٠١، بعد أن كان زرّاً دائماً
      // أسفل كارت الجهاز.)
      if (_connectionProblems().isNotEmpty)
        SubAction(
          icon: LucideIcons.bellRing300,
          // قصيرة: البلاطات قد تصير ستّاً، وعلى شاشة ٣٢٠ يبقى للتسمية
          // نحو ثلاثين نقطة.
          label: 'conn_alerts.tile'.tr(),
          color: AppColors.warning,
          busy: _alerting,
          onTap: _isBusy ? null : _alertConnection,
        ),
      SubAction(
        icon: LucideIcons.ellipsis300,
        label: 'subscribers.more_actions'.tr(),
        color: AppColors.textMid,
        onTap: () => showMoreActionsSheet(
          context,
          subtitle: Sees.nameOf(sub.fullName, sub.username),
          groups: _moreGroups(),
        ),
      ),
    ];
  }

  /// مشاكل آخر قراءةٍ **طازجة** لجهاز المشترك بحدود المدير، أو فارغة.
  ///
  /// الكاش يُقرأ بمهلة الخمس دقائق: قراءةٌ أقدم لا تُظهر البلاطة، فلا
  /// نُنبّه مشتركاً على حالٍ ربّما تغيّرت. وكارت الجهاز يُحدّثها ثمّ ينادي
  /// `DeviceProbeBus` فتظهر.
  List<ConnectionProblem> _connectionProblems() {
    if (!_has('whatsapp.send') || sub.displayPhone.isEmpty) {
      return const [];
    }
    // «كل الشركات» (٢١ نوفمبر): التنبيه بحدود شركة المشترك وقوالبها وواتسابها (showConnectionAlertFlow موجَّه) — حدودها لم تصل
    // بعد ⇒ لا بلاطة حتى تصل؛ وصفحة موظّفٍ كتابتها مقفلةٌ ⇒ لا بلاطة تنتهي برفض. القراءة نفسها على كارت الجهاز.
    if (sub.companyKey != null && _pageLock != null) return const [];
    final settings = ConnectionAlertSettings.forRow(sub.companyKey);
    if (settings == null || !settings.enabled) return const [];
    final ip = sub.ipAddress?.trim() ?? '';
    // قراءة الجهاز من مخبأ شركة الصفّ (كشريط القائمة) — بلا مفتاح كما كان
    final snap = DeviceProbeApi.cachedForUser(sub.username, company: sub.companyKey) ??
        (ip.isEmpty ? null : DeviceProbeApi.cached(ip, company: sub.companyKey));
    if (snap == null) return const [];
    return ConnectionAlerts.detect(snap, settings);
  }

  Future<void> _alertConnection() async {
    if (_alerting) return;
    setState(() => _alerting = true);
    try {
      await showConnectionAlertFlow(context, sub);
    } finally {
      if (mounted) setState(() => _alerting = false);
    }
  }

  // ─────────── «مهامّ الفحص» (٩ ديسمبر) ───────────

  void _onFieldGate() {
    if (!mounted) return;
    setState(() {});
    if (_fieldOpen == null) unawaited(_loadFieldOpen());
  }

  /// حال القسم لصفّ هذا المشترك: المفتوحة لصفٍّ بلا مفتاح، وشركته هو في «كل الشركات».
  FieldRowGate get _fieldGate => FieldRowGate.of(sub.companyKey);

  /// مهمّة المشترك المفتوحة من ذاكرة الشارة (دقيقة) — [force] بعد إرسالٍ أو رجوعٍ من المهمّة. صفّ «كل الشركات»: من قائمة شركته.
  Future<void> _loadFieldOpen({bool force = false}) async {
    final g = _fieldGate;
    if (!g.visible || !g.canManage) return;
    final m = await FieldOpenTasks.loadFor(sub.companyKey, force: force);
    if (!mounted) return;
    final t = FieldOpenTasks.of(m, idx: sub.idx, username: sub.username);
    if (t?.id != _fieldOpen?.id || t?.status != _fieldOpen?.status || t?.urgent != _fieldOpen?.urgent) {
      setState(() => _fieldOpen = t);
    }
  }

  Future<void> _openFieldTask(int id) async {
    await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => FieldTaskScreen(taskId: id, companyKey: sub.companyKey)));
    if (mounted) unawaited(_loadFieldOpen(force: true));
  }

  /// مشاكل آخر قراءةٍ طازجة لجهازه بحدود «تنبيه المشترك» — ولو كان التنبيه مطفأً أو بلا هاتف (الصيانة لا تراسل المشترك).
  List<FieldCheckProblem> _maintProblems() {
    final ip = sub.ipAddress?.trim() ?? '';
    final snap = DeviceProbeApi.cachedForUser(sub.username, company: sub.companyKey) ??
        (ip.isEmpty ? null : DeviceProbeApi.cached(ip, company: sub.companyKey));
    if (snap == null) return const [];
    final t = ConnectionAlertSettings.forRow(sub.companyKey) ?? ConnectionAlertSettings.current.value;
    return fieldCheckProblems(
      ConnectionAlerts.detect(snap, t).map((p) => p.kind),
      SubsReading.ofSnapshot(snap, DateTime.now()),
    );
  }

  /// «أرسل للصيانة»: مشاكل آخر فحص (أو بلا قراءة)، والنوع والشخص و«عاجلة» بالنافذة — ومهمّته المفتوحة إن كانت تأخذ القراءة.
  Future<void> _sendToMaintenance() async {
    final sent = await showFieldCheckSendSheet(
      context,
      [(subscriber: fieldSubscriberOf(sub), problems: _maintProblems())],
      open: _fieldOpen,
      // الشيت يأخذ شركة الصفّ لحظة فتحه: الأنواع والفريق والمهمّة كلّها لها
      companyKey: sub.companyKey,
    );
    if (sent && mounted) unawaited(_loadFieldOpen(force: true));
  }

  /// مجموعات شيت «إجراءات أخرى». ما ظهر كبلاطة أعلاه (تمديد/تعديل/
  /// تعطيل) وما ظهر كزرّ أساسي (تجديد) لا يتكرّر هنا.
  List<SubActionGroup> _moreGroups() {
    final phone = sub.displayPhone;
    // ايرث لنك لا تسمح بحذف المشترك ⇒ لا «حذف» أصلاً ([subscriberDeleteHidden]).
    final deleteHidden = subscriberDeleteHidden();
    return <SubActionGroup>[
      SubActionGroup('subscribers.group_money'.tr(), [
        if (_shows('subscribers.add_debt'))
          SubAction(
            icon: LucideIcons.plus300,
            label: 'subscribers.op_add_debt'.tr(),
            color: AppColors.warning,
            locked: _locked('subscribers.add_debt'),
            unavailable: _debtLock('subscribers.add_debt'),
            onTap: _locked('subscribers.add_debt')
                ? null
                : () => showAddDebtSheet(context, sub),
          ),
        // عكس «إضافة الدين» — إضافة رصيدٍ دائن للمشترك (المالك ٢٧ أكتوبر).
        if (_shows('subscribers.add_credit'))
          SubAction(
            icon: LucideIcons.coins300,
            label: tl('إضافة رصيد'),
            color: AppColors.successFill,
            locked: _locked('subscribers.add_credit'),
            unavailable: _pageLock,
            onTap: _locked('subscribers.add_credit')
                ? null
                : () => showAddCreditSheet(context, sub),
          ),
        // «لا يطفى» (٩ ديسمبر — «إيقاف المدينين»، الإعدادات المتقدّمة): استثناؤه بسببٍ ومدّة ([showDcExemptSheet]) — حين الميزة شغّالة
        // للصفحة أو هو مستثنىً، بصلاحيّة «إيقاف الحساب» نفسها وقفلها بمكانه؛ وحاله تحت الاسم («حتى …» / «أبداً»).
        if (_dcExempt != null && (_dcExempt!.enabled || _dcExempt!.exempt) && _shows('subscribers.toggle'))
          SubAction(
            key: const ValueKey('sub-dc-exempt'),
            icon: LucideIcons.shieldCheck300,
            label: tl('لا يُوقَف'),
            color: _dcExempt!.exempt ? AppColors.successFill : null,
            // (البند ٥) سقفه ⇒ «سقفه IQD 50,000» (المدّة داخل الورقة)
            meta: !_dcExempt!.exempt
                ? null
                : (_dcExempt!.maxDebt ?? 0) > 0
                    ? tl('سقفه {0}', [dcIqd(_dcExempt!.maxDebt!)])
                    : (_dcExempt!.untilMs != null ? tl('حتى {0}', [dcUntilDay(_dcExempt!.untilMs)]) : tl('أبداً')),
            locked: _locked('subscribers.toggle'),
            unavailable: _pageLock ?? _dcExemptLock,
            onTap: _locked('subscribers.toggle') ? null : _openDcExempt,
          ),
        // «إيقاف بتاريخ» (١٠ ديسمبر): موعدٌ واحد يطفيه إن بقي عليه دين — لمن عليه دين أو عليه موعدٌ معلّق، بصلاحيّة «إيقاف الحساب»
        // وقفلها بمكانه؛ وموعده تحت الاسم («ينطفي 12/15»).
        if (_dcmSupported && (sub.hasDebt || _dcManual != null) && _shows('subscribers.toggle'))
          SubAction(
            key: const ValueKey('sub-dc-manual'),
            icon: LucideIcons.timer300,
            label: tl('إيقاف بتاريخ'),
            color: _dcManual != null ? AppColors.warning : null,
            meta: _dcManual == null ? null : DcmTimerPill.textOf(_dcManual!, dense: true), // «تذكير 12/20» لـ«تذكير فقط»
            locked: _locked('subscribers.toggle'),
            unavailable: _pageLock ?? _dcManualLock,
            onTap: _locked('subscribers.toggle') ? null : _openDcManual,
          ),
        // «التفعيل التلقائي» (المالك ١٠ ديسمبر: «اضافة ميزة التفعيل المجدول التلقائي لمشتركين معينين…»): متى يتفعّل وبأيّ دفع وقبل كم يوم
        // يوصله الإشعار ([showAutoActivateSheet]) — حين الميزة مفتوحة للصفحة وشركتها ساس؛ الموظّف بلا صلاحيّتها يراه مقفلاً بمكانه.
        if (_aaOn)
          SubAction(
            key: const ValueKey('sub-auto-activate'),
            icon: LucideIcons.calendarClock300,
            label: tl('التفعيل التلقائي'),
            color: _aaRule != null && _aaRule!.enabled && _aaRule!.nextAt != null && !_aaRule!.skipped ? AppColors.successFill : null,
            meta: _aaLocked ? null : _aaMeta,
            locked: _aaLocked,
            unavailable: _pageLock ?? _aaRouteLock,
            onTap: _aaLocked ? null : _openAutoActivate,
          ),
        // 2026-08-29 وسّع الشرط إلى `balanceAmount != 0` ليصل المدخلُ
        // صاحبَ الرصيد الدائن. وكان ذلك خطأً: التسديد يجمع على الرصيد
        // (newBalance = balance + amount)، فصاحب ٣٠٬٠٠٠ دائن يخرج بـ
        // ٦٠٬٠٠٠، والشيت يسمّي رصيده «الدين الحالي» بالأحمر لأنّ
        // `debtAbs` قيمةٌ مطلقة لا دين. استهلاك الرصيد بابه «إضافة دين».
        // المقفل بلا `meta`: المبلغ والسعر بياناتٌ مبوّبة بالمفتاح نفسه.
        if (sub.hasDebt && _shows('subscribers.pay_debt'))
          SubAction(
            icon: LucideIcons.banknote300,
            label: 'subscribers.op_pay_debt'.tr(),
            color: AppColors.brandAccent,
            locked: _locked('subscribers.pay_debt'),
            unavailable: _debtLock('subscribers.pay_debt'),
            meta: _locked('subscribers.pay_debt')
                ? null
                : formatIQD(sub.debtAbs.round()),
            onTap: _locked('subscribers.pay_debt')
                ? null
                : () => showPayDebtSheet(context, sub),
          ),
        // «بيع مادّة» (المالك ٢٣ أكتوبر: «من صفحه المشتركين … الكه زر بيع ماده للمشترك») — «بيع جديد» والمشترك مختار.
        // حين تكون «المبيعات» مفعّلةً للحساب. «كل الشركات» (٨ نوفمبر — المالك: «مجاي اكدر ابيع»): مشترك أيّ شركة ⇒ البيع
        // موجَّهٌ لشركته (موادّها ودين المشترك عليها) خلف sales_routed — مطفأ لشركته ⇒ يُقال السبب عند الضغط.
        if (SalesState.visible && sub.idx != null && _shows('sales.sell'))
          SubAction(
            icon: LucideIcons.shoppingCart300,
            label: 'sales.sell_to_sub'.tr(),
            color: AppColors.brandAccent,
            locked: _locked('sales.sell') || SalesState.gate.value!.scoped,
            unavailable: _pageLock,
            onTap: (_locked('sales.sell') || SalesState.gate.value!.scoped)
                ? null
                : () => showSellToSubscriber(
                      context,
                      idx: sub.idx!,
                      username: sub.username,
                      name: sub.fullName.trim(),
                      phone: sub.displayPhone.isEmpty ? null : sub.displayPhone,
                      companyKey: sub.companyKey,
                    ),
          ),
        if (_shows('discounts.manage'))
          SubAction(
            icon: LucideIcons.tag300,
            label: 'subscribers.op_quick_discount'.tr(),
            locked: _priceLocked('discounts.manage'),
            unavailable: _pageLock,
            onTap: _priceLocked('discounts.manage')
                ? null
                : () => showQuickDiscountSheet(context, sub),
          ),
        // «أسعار المشتركين» — بجانب الخصم لأنّه أخوه: الثابت يلغي الخصم.
        if (_shows('subscriber_prices.manage') && sub.idx != null)
          SubAction(
            icon: LucideIcons.banknote300,
            label: 'sp.op_fixed_price'.tr(),
            locked: _priceLocked('subscriber_prices.manage'),
            unavailable: _pageLock,
            meta: _priceLocked('subscriber_prices.manage')
                ? null
                : (sub.isFixedPrice && sub.price != null
                    ? formatIQD(sub.price!)
                    : (sub.needsRepricing
                        ? 'sp.needs_repricing_short'.tr()
                        : null)),
            onTap: _priceLocked('subscriber_prices.manage')
                ? null
                : () => showSubscriberPriceSheet(
                      context,
                      idx: sub.idx!,
                      name: sub.fullName.trim().isNotEmpty
                          ? sub.fullName
                          : sub.username,
                      companyKey: sub.companyKey,
                    ),
          ),
      ]),
      SubActionGroup('subscribers.group_contact'.tr(), [
        // «أرقام تواصل إضافيّة» (المالك ١٤ نوفمبر: «اضافة امكانيه اضافة رقم واتساب ومعرف او رقم تلي كرام للمشترك»): على خادمنا،
        // تُستعمل حين لا يصل رقمه. المفتاح مطفأ للحساب ⇒ لا زرّ. صاحب الحساب دائماً — ولو مديراً فرعيّاً لا يعدّل المشترك بالساس
        // (٣٠ نوفمبر: «اريدها للكل مفتوح لكل الشركات»)؛ الموظّف بلا subscribers.edit يراه بمكانه مقفلاً.
        if (_subContacts.enabled)
          SubAction(
            icon: LucideIcons.userPlus300,
            label: (_subContacts.contact?.isEmpty ?? true) ? tl('إضافة واتساب ثانٍ أو تلغرام') : tl('تعديل الأرقام الإضافيّة'),
            locked: !canEditSubscriberContacts(sub.companyKey),
            unavailable: _pageLock,
            onTap: !canEditSubscriberContacts(sub.companyKey) || !_subContacts.ready ? null : () => _subContacts.edit(context),
          ),
        // «المستثنون من الرسائل» (المالك ١٤ نوفمبر: «ذولا ما تروح لهم رسائل… التفعيل، التنبيهات، التذكير، التبليغات»): إيقاف رسائل
        // النظام عن هذا المشترك — كلّها أو أنواعٌ منها — على خادمنا. الميزة مطفأةٌ للحساب ⇒ لا زرّ؛ من لا يُدير (موظّفٌ بلا
        // صلاحيّتها) يراه بمكانه مقفلاً. «كل الشركات» (١٥ نوفمبر): بقائمة شركة الصفّ وصلاحيّته فيها.
        if (MessageExclusionsState.enabledFor(sub.companyKey))
          SubAction(
            icon: LucideIcons.bellOff300,
            label: MessageExclusionsState.ofRow(sub.companyKey, sub.username) == null ? tl('إيقاف الرسائل') : tl('تعديل الرسائل الموقوفة'),
            locked: !MessageExclusionsState.canManageFor(sub.companyKey),
            unavailable: _pageLock,
            onTap: !MessageExclusionsState.canManageFor(sub.companyKey) ? null : _editMessageExclusion,
          ),
        if (sub.hasDebt && _shows('subscribers.send_whatsapp'))
          SubAction(
            icon: LucideIcons.bellRing300,
            label: 'subscribers.op_debt_reminder'.tr(),
            color: AppColors.warning,
            busy: _sendingTemplate == 'debt_reminder',
            locked: _locked('subscribers.send_whatsapp'),
            unavailable: _pageLock,
            onTap: _locked('subscribers.send_whatsapp')
                ? null
                : () => _sendTemplate('debt_reminder'),
          ),
        if (sub.isNearExpiry && _shows('subscribers.send_whatsapp'))
          SubAction(
            icon: LucideIcons.alarmClock300,
            label: 'subscribers.op_expiry_warning'.tr(),
            color: AppColors.warning,
            busy: _sendingTemplate == 'expiry_warning',
            locked: _locked('subscribers.send_whatsapp'),
            unavailable: _pageLock,
            onTap: _locked('subscribers.send_whatsapp')
                ? null
                : () => _sendTemplate('expiry_warning'),
          ),
        // «إرسال رسالة واتساب» (المالك ٣٠ نوفمبر: «بزر إرسال المعلومات نغيره نسميه مثل إرسال رسالة واتساب. ويختار الوكيل الرسالة اللي
        // يريدها»): كان «إرسال المعلومات» — الآن قائمةٌ (المعلومات، التفعيل، التمديد، تذكير الدين، قرب الانتهاء، الانتهاء) ثمّ ورقة
        // المعاينة نفسها (من واتسابك أو من واتساب الصفحة، و«أرسل إلى»).
        if (_shows('subscribers.send_whatsapp'))
          SubAction(
            key: const ValueKey('sub-send-wa-message'),
            icon: LucideIcons.messageSquareText300,
            label: 'subscribers.op_send_wa_message'.tr(),
            busy: _pickerSending,
            locked: _locked('subscribers.send_whatsapp'),
            unavailable: _pageLock,
            onTap: _locked('subscribers.send_whatsapp')
                ? null
                : _pickAndSendMessage,
          ),
        // «إرسال تبليغ» (٩ ديسمبر — المالك: «زر ارسال اشعار … يكتب كتابة ويحدد القناة اللي يريدها»): نصٌّ حرّ بواتساب/تلغرام/التطبيق
        // أو تلقائي ([showSubscriberNoticeSheet]) — بصلاحيّة «إرسال رسالة واتساب» نفسها وقفلها. صفّ «كل الشركات» (١١ ديسمبر — الدفعة ج):
        // الورقة تُفتح لشركة الصفّ وتحسم هي قبول الخادم لتبليغها الموجَّه؛ وصفحةٌ ليست صفحة الموظّف الحاليّة مقفلةٌ بسببها ([_pageLock]).
        if (_shows('subscribers.send_whatsapp'))
          SubAction(
            key: const ValueKey('sub-send-notice'),
            icon: LucideIcons.megaphone300,
            label: tl('إرسال تبليغ'),
            locked: _locked('subscribers.send_whatsapp'),
            unavailable: _pageLock,
            onTap: _locked('subscribers.send_whatsapp') ? null : _openNotice,
          ),
        // «نسخ كلّ المعلومات» — أخو «إرسال المعلومات»: ذاك يرسلها بقالب،
        // وهذا يضعها في الحافظة لتُلصق أينما شاء. بلا صلاحيّة: لا يُنسخ إلّا
        // ما يُعرض له أصلاً (كلمة السرّ بمفتاحها وحين تظهر). وهو نفسه زرّ
        // النسخ في رأس الشاشة؛ هنا باسمه لمن لا يعرف الأيقونة.
        SubAction(
          icon: LucideIcons.copy300,
          label: 'copy.all'.tr(),
          onTap: _copyAll,
        ),
        // «طباعة وصل» باسمه هنا أيضاً لمن لا يعرف أيقونة الرأس — كقائمة الموقع.
        SubAction(
          icon: LucideIcons.printer300,
          label: 'printer.receipt'.tr(),
          busy: _printingReceipt,
          onTap: _printingReceipt ? null : _printReceipt,
        ),
        // رمز QR لتطبيق المشترك — كلّ شركةٍ لها بوّابة (٧ نوفمبر: كان لسوبرنت والساسات وحدها؛ ايرث لنك مخفيّ) — FTTH القديم وحده
        // بلا ([hasPortalQrCard]). «كل الشركات»: شركاتها كلّها لها بوّابة (والخادم يوجّه الرمز لشركة المشترك).
        if (_shows('subscribers.send_whatsapp') && (MergedOps.isEarthlink(sub) != null || ProviderService.hasPortalQrCard))
          SubAction(
            icon: LucideIcons.qrCode300,
            label: 'subscribers.op_qr_login'.tr(),
            locked: _locked('subscribers.send_whatsapp'),
            unavailable: _pageLock,
            onTap: _locked('subscribers.send_whatsapp')
                ? null
                : () => showQrLoginSheet(context, sub),
          ),
        if (phone.isNotEmpty)
          SubAction(
            icon: LucideIcons.phone300,
            label: 'subscribers.call'.tr(),
            meta: localPhone(phone),
            onTap: () => _launchUri(Uri.parse('tel:${localPhone(phone)}')),
          ),
        if (phone.isNotEmpty)
          SubAction(
            icon: ChannelIcons.whatsapp,
            label: 'subscribers.op_whatsapp'.tr(),
            color: AppColors.success,
            onTap: () =>
                _launchUri(Uri.parse('https://wa.me/${_digits(phone)}')),
          ),
      ]),
      // «الصيانة» (٩ ديسمبر — «مهامّ الفحص»): مهمّة صيانةٍ بمشاكل آخر فحص، لفنّيٍّ يختاره أو حسب النوع. القسم مطفأٌ للصفحة ⇒ لا
      // مجموعة؛ الموظّف بلا «الصيانة والمبيعات» يراه بمكانه مقفلاً. صفّ «كل الشركات» (١١ ديسمبر): القسم والفريق لشركة الصفّ
      // نفسها ([FieldRowGate]) — تُرسل لفريقها بلا تنقّل، ومقفلٌ بسببه حين لا يقبل الخادم كتابتها الموجَّهة.
      if (_fieldGate.visible)
        SubActionGroup(tl('الصيانة'), [
          SubAction(
            key: const ValueKey('sub-send-maintenance'),
            icon: LucideIcons.hardHat300,
            label: tl('أرسل للصيانة'),
            meta: _fieldOpen == null ? null : tl('بالصيانة #{0}', [_fieldOpen!.id]),
            locked: !_fieldGate.canManage,
            unavailable: _fieldGate.canManage ? _fieldGate.sendBlocked : null,
            onTap: _fieldGate.canSend ? _sendToMaintenance : null,
          ),
        ]),
      // «تحديث الاتصال المجدول» (١٢ ديسمبر — المالك: «… نسوي شي من يمنا افضل»): فصل جلسته من الشركة بموعدٍ والتأكّد أنّه رجع
      // ([showConnRefreshSheet]) — حين الميزة مفتوحة للصفحة وشركتها ساس؛ الموظّف بلا صلاحيّة «فصل» يراه مقفلاً بمكانه.
      // «التعطيل المجدول» (١٢ ديسمبر — المالك: «… يوقفون النت الخط بفتره الى فتره معينه وبشكل دوري او محدد بيوم»): يُعطَّل بأوقاتٍ
      // تحدّدها ويعود تلقائيّاً ([showDisableScheduleSheet]) — حين الميزة مفتوحة للصفحة وشركتها تسمح؛ الموظّف بلا «تعطيل الحساب»
      // يراه مقفلاً بمكانه، وحاله بسطره (القراءة بعرض المشتركين).
      if ((_crOn || _dsOn) && sub.idx != null)
        SubActionGroup(tl('الاتصال'), [
          if (_crOn)
            SubAction(
              key: const ValueKey('sub-conn-refresh'),
              icon: LucideIcons.refreshCw300,
              label: tl('تحديث الاتصال المجدول'),
              color: _cr?.rule?.enabled == true ? AppColors.successFill : null,
              meta: _crLocked ? null : _crMeta,
              locked: _crLocked,
              unavailable: _pageLock,
              onTap: _crLocked || _cr == null ? null : _openConnRefresh,
            ),
          if (_dsOn)
            SubAction(
              key: const ValueKey('sub-disable-schedule'),
              icon: LucideIcons.calendarOff300,
              label: tl('التعطيل المجدول'),
              color: _ds?.disabledNow == true ? AppColors.warning : (_ds?.isLive == true ? AppColors.successFill : null),
              meta: dsMeta(_ds),
              locked: _dsLocked,
              unavailable: _pageLock,
              onTap: _dsLocked ? null : _openDisableSchedule,
            ),
        ]),
      SubActionGroup('subscribers.group_records'.tr(), [
        // «ملاحظة» خاصّة (المالك ١ نوفمبر: «اضافة الملاحظة حولها بالمزيد») — كانت زرّاً عريضاً بكرتٍ بحاله أعلى الصفحة.
        // قبل جلبها (أو إن تعذّر) معطّلة: حفظٌ على ملاحظةٍ لم تُقرأ قد يمحوها.
        if (sub.idx != null && _shows('subscribers.private_note'))
          SubAction(
            icon: LucideIcons.notebookPen300,
            label: _privateNote.note != null ? tl('تعديل الملاحظة') : tl('إضافة ملاحظة'),
            locked: _locked('subscribers.private_note'),
            unavailable: _pageLock,
            meta: _locked('subscribers.private_note') || _privateNote.ready
                ? null
                : (_privateNote.failed ? tl('غير متاحة الآن') : tl('جارٍ التحميل…')),
            onTap: _locked('subscribers.private_note') || !_privateNote.ready
                ? null
                : () => _privateNote.edit(context),
          ),
        // ⚠️ لا شرطَ اتّصال.
        //
        // 🐛 بلاغ ٢٠٢٦-٠٩-٠٢: «الاستهلاك مفروض يظهر حتّى لو طافي
        // المشترك». والاستهلاك **تاريخٌ** يقرأه SAS4 من سجلّاته
        // (يوميّ ٣١ خانة · شهريّ ١٢)، لا قياسٌ لحظيّ من الجلسة.
        //
        // بل هو أنفع للمنقطع: من يشكو انقطاعاً تُسأل عن استهلاكه
        // أمس، ومن يُخفيه الشرطُ عنك هو بالضبط من تحتاج بياناته.
        SubAction(
          icon: LucideIcons.chartLine300,
          label: 'subscribers.op_consumption'.tr(),
          onTap: () => showConsumptionSheet(context, sub),
        ),
        if (_shows('subscribers.view_activity'))
          SubAction(
            icon: LucideIcons.history300,
            label: 'subscribers.op_movements'.tr(),
            locked: _locked('subscribers.view_activity'),
            onTap: _locked('subscribers.view_activity')
                ? null
                : () => showMovementsSheet(context, sub),
          ),
        // «سجلّ التعديلات» (المالك ٢٠ نوفمبر): من غيّر ماذا ومتى «من … إلى …» — يُقرأ حين يُفتح، بصلاحيّة عرض المشترك نفسها
        // (لا قفل). بلا FTTH القديم، ولا فايبر اكس في «كل الشركات» ([subscriberEditsAvailable]).
        if (subscriberEditsAvailable(sub))
          SubAction(
            icon: LucideIcons.fileDiff300,
            label: tl('سجلّ التعديلات'),
            onTap: () => showSubscriberEditsSheet(context, sub),
          ),
        // «سجلّ الجلسات» — تقرير الجلسات مبحوثاً باسم دخوله (كلّ الجلسات):
        // SAS4 من UserSessions، وايرث لنك سجلّ هذا المشترك (usersession/user).
        if (_shows('reports.sessions'))
          SubAction(
            icon: LucideIcons.wifi300,
            label: 'subscribers.op_sessions'.tr(),
            locked: _locked('reports.sessions'),
            onTap: _locked('reports.sessions')
                ? null
                : () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            SessionsV2Screen(initialUsername: sub.username, companyKey: sub.companyKey),
                      ),
                    ),
          ),
        if (_shows('reports.account_statement'))
          SubAction(
            icon: LucideIcons.fileText300,
            label: 'subscribers.account_statement'.tr(),
            locked: _locked('reports.account_statement'),
            onTap: _locked('reports.account_statement')
                ? null
                : () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => AccountStatementV2Screen(
                          username: sub.username,
                          // كشفه من شركته («كل الشركات» — التحقّق الثالث من 179)
                          companyKey: sub.companyKey,
                          // firstname/lastname غير قابلين للـnull في الموديل —
                          // نمرّر null فقط حين يكونان فارغين معاً.
                          displayName: sub.fullName.trim().isEmpty
                              ? null
                              : sub.fullName.trim(),
                          phone: sub.phone,
                        ),
                      ),
                    ),
          ),
        // 2026-08-26: يظهر إذا الموقع مُعيَّن (أيّ موظّف يفتحه بالخرائط)
        // أو الموظّف يملك صلاحيّة تعديله.
        // ٢٠٢٦-١٠-١٤: بلا موقعٍ ولا `subscribers.edit_location` يبقى صفّ
        // «إضافة موقع» مقفلاً. ١٨ أكتوبر: ولايرث لنك أيضاً — صار له مخزنٌ
        // محلّيّ على خادمنا، فالقفل بالصلاحيّة وحدها كباقي الشركات.
        if (sub.hasLocation ||
            _has('subscribers.edit_location') ||
            _locked('subscribers.edit_location'))
          SubAction(
            icon: LucideIcons.mapPin300,
            label: sub.hasLocation
                ? 'subscribers.op_location'.tr()
                : 'subscribers.op_location_add'.tr(),
            locked: !sub.hasLocation && !_has('subscribers.edit_location'),
            unavailable: sub.hasLocation ? null : _pageLock,
            onTap: !sub.hasLocation && !_has('subscribers.edit_location')
                ? null
                : () async {
                    if (!sub.hasLocation) {
                      await showLocationEditSheet(context, sub: sub);
                      return;
                    }
                    await showLocationSheet(context, sub: sub);
                  },
          ),
      ]),
      // «فصل المستخدم» صعد إلى البلاطات السريعة — ولا يتكرّر هنا،
      // كما لا يتكرّر التمديد والتعديل والتعطيل.
      SubActionGroup('subscribers.group_danger'.tr(), [
        // ايرث لنك لا تسمح بحذف المشترك (قرار المالك ١٩ أكتوبر): لا «حذف»
        // لمشتركيها أصلاً — فالمجموعة تفرغ ولا تُعرض. شركات SAS4 وFTTH: مقفلاً
        // بلا أحمر لمن لا يملك المفتاح (اللون للخطر الحيّ وحده)، ومخفيّاً لدورٍ
        // لا يُمنحه (`permShown`).
        if (!deleteHidden && _shows('subscribers.delete'))
          SubAction(
            icon: LucideIcons.trash2300,
            label: 'common.delete'.tr(),
            color: _locked('subscribers.delete') ? null : AppColors.error,
            busy: _deleting,
            locked: _locked('subscribers.delete'),
            unavailable: _pageLock,
            onTap: (sub.idx == null || _locked('subscribers.delete'))
                ? null
                : _confirmDelete,
          ),
      ]),
    ];
  }

  /// رابط واتساب بالصيغة الدوليّة (٢١ نوفمبر): [waPhone] — كان يحذف ما ليس رقماً وحده فيفتح «07…» بلا مفتاح الدولة.
  static String _digits(String phone) => waPhone(phone);

  /// ⚠️ **بلا `canLaunchUrl` على `tel:`** — انظر `_call`.
  ///
  /// الفحص يُرجع `false` على الآيفون لغياب `LSApplicationQueriesSchemes`،
  /// فتظهر «لا يمكن فتح الرابط» والهاتف قادر. وأمّا `https:` فالفحص
  /// عليه سليمٌ ويُبقى.
  Future<void> _launchUri(Uri uri) async {
    if (uri.scheme != 'tel') {
      final ok = await canLaunchUrl(uri);
      if (!mounted) return;
      if (!ok) {
        showSheetSnack(context, tl('لا يمكن فتح الرابط'), isError: true);
        return;
      }
    }
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (opened || !mounted) return;
    showSheetSnack(context, tl('لا يمكن فتح الرابط'), isError: true);
  }
}

/// «نسخ كلّ المعلومات» — كلّ ما في كارت المشترك، سطر «التسمية: القيمة»
/// لكلّ معلومة، بالتسميات والصياغة نفسها التي ترسمها الكروت.
///
/// من الذاكرة وحدها، بلا أيّ جلب:
///   • [password] تُضمّ حين تظهر وحدها ([passwordVisible]) — من يرى النقاط
///     لا يتوقّع أن يلصق كلمة السرّ مع غيرها في محادثة.
///   • [deviceConfig] الإعداد الذي رُسم به كارت الاتّصال: عنوانه المثبَّت.
///   • [device] ما يرسمه كارت الجهاز: قراءته ووقتها وملاحظة المدير.
///
/// والترتيب ترتيب رسالة: المشترك والاشتراك أوّلاً، ثمّ الاتّصال والجهاز،
/// ثمّ الموقع. وما لا قيمة له لا يظهر سطراً فارغاً.
///
/// ⚠️ تسميات الحقول المشتركة وصياغة المال وترتيبها هي نفسها في الموقع
/// (`client-v2/src/lib/subscriber-info.ts`): السعر بعد الخصم، والرصيد
/// بحالاته الثلاث، و«تابع إلى»، و«IP الجلسة». من يغيّر هنا يغيّر هناك.
@visibleForTesting
List<CopyField> subscriberCopyFields(
  Subscriber sub, {
  String? password,
  bool passwordVisible = false,
  SubscriberContacts? contacts,
  DeviceConfig? deviceConfig,
  DeviceCardShown? device,
  DateTime? now,
  MsgFormat? msgFormat,
}) {
  final last = sub.isOnline ? null : parseSasLocal(sub.lastOnline);
  final notes = device?.notes?.trim() ?? '';
  final snap = device?.snap;
  final fields = [
    ..._SubscriberHero.copyFields(
      sub,
      password: password,
      passwordVisible: passwordVisible,
      contacts: contacts,
      now: now,
    ),
    ..._LiveSessionCard.copyFields(
      sub,
      pinned: _LiveSessionCard.pinnedIp(sub, deviceConfig),
    ),
    // وقت آخر اتّصالٍ مطلقاً لا «قبل ساعتين»: النصّ المنسوخ يُقرأ لاحقاً.
    if (last != null)
      CopyField(tl('آخر اتصال'), _SubscriberHero._dateTimeText(last),
          noun: tl('وقت آخر اتصال')),
    if (snap != null) ...deviceCopyFields(snap, at: device?.at),
    if (notes.isNotEmpty) deviceNoteField(notes),
    if (sub.hasLocation)
      CopyField(
        tl('الموقع'),
        '${sub.latitude!.toStringAsFixed(6)},'
            '${sub.longitude!.toStringAsFixed(6)}',
        noun: tl('الإحداثيّات'),
      ),
    if (sub.hasManualAddressText) CopyField(tl('العنوان'), sub.addressRaw!.trim()),
  ];
  return msgFormat == null ? fields : msgFormattedCopyFields(fields, msgFormat);
}

/// «شكل المبالغ والتاريخ» (١٣ ديسمبر — كالموقع `client-v2/src/lib/subscriber-info.ts`): «نسخ كلّ المعلومات» يُلصق للمشترك
/// كرسالة ⇒ السعر والدين/الرصيد الدائن والتواريخ بصيغتَي رسائل الوكيل ([formatMsgText] — حرفاً كالخادم). الاسم واليوزر والهاتف
/// والباقة وIP وMAC… كما هي.
@visibleForTesting
List<CopyField> msgFormattedCopyFields(List<CopyField> fields, MsgFormat f) {
  final labels = {tl('السعر'), tl('تاريخ الانتهاء'), tl('الدين'), tl('رصيد دائن'), tl('آخر اتصال'), tl('آخر تسديد')};
  return [
    for (final c in fields)
      labels.contains(c.label) ? CopyField(c.label, formatMsgText(c.value, f), noun: c.noun == c.label ? null : c.noun) : c,
  ];
}

/// كارت «معلومات الاتصال» — كارت أبيض r20 بحدّ 1px وبلا ظلّ، رأسه
/// أيقونة 18 بلون الـaccent + عنوان 14/w600 وحبّة «متصل منذ …» في
/// الطرف، وجسمه ثلاث بلاطات غاطسة (#F7F8F5 / r14): تحميل · رفع · IP، وتحتها «تحديث المعلومات».
class _LiveSessionCard extends StatelessWidget {
  const _LiveSessionCard({required this.sub, required this.onRefresh, this.onDrawn});
  final Subscriber sub;

  /// «تحديث المعلومات»: يقرأ الجلسة الآن ويحدّث [sub] عند صاحبه. true = قُرئت.
  final Future<bool> Function() onRefresh;

  /// يُبلَّغ في كلّ بناءٍ بالإعداد الذي رُسم به الكرت — فينسخ «نسخ كلّ
  /// المعلومات» العنوانَ المثبَّت الذي على الشاشة. (جلبٌ فاشلٌ بعد انقضاء
  /// مخزن الإعداد يرسم الثابت وحده ويُبقي في المخزن القديم.)
  final ValueChanged<DeviceConfig?>? onDrawn;

  /// العنوان المثبَّت: إعداد الجهاز أوّلاً، ثمّ الثابت المحجوز في الساس.
  static String pinnedIp(Subscriber sub, DeviceConfig? config) {
    final custom = config?.customIp?.trim() ?? '';
    return custom.isNotEmpty ? custom : (sub.staticIp?.trim() ?? '');
  }

  /// جلسةٌ قائمة تستحقّ أرقامها — لا «متّصل» بلا أيّ أثر.
  static bool hasSession(Subscriber sub) =>
      sub.isOnline &&
      ((sub.ipAddress ?? '').isNotEmpty ||
          (sub.sessionTime ?? 0) > 0 ||
          (sub.downloadBytes ?? 0) > 0 ||
          (sub.uploadBytes ?? 0) > 0);

  /// ما يرسمه الكرت بتسمياته — للنسخ المفرد والكلّيّ معاً.
  static List<CopyField> copyFields(Subscriber sub, {required String pinned}) {
    final live = hasSession(sub);
    final ip = sub.ipAddress?.trim() ?? '';
    final secs = live ? (sub.sessionTime ?? 0) : 0;
    return [
      if (secs > 0) _durationField(secs),
      if (live) ...[
        _downloadField(sub),
        _uploadField(sub),
        if (ip.isNotEmpty) _sessionIpField(ip),
      ],
      if (pinned.isNotEmpty) _pinnedIpField(pinned),
    ];
  }

  static CopyField _sessionIpField(String ip) => CopyField(tl('IP الجلسة'), ip);

  static CopyField _pinnedIpField(String ip) => CopyField(tl('IP المثبَّت'), ip);

  static CopyField _durationField(int secs) => CopyField(
        'subscribers.label_session_time'.tr(),
        _formatDuration(secs),
        noun: tl('مدّة الاتصال'),
      );

  static CopyField _downloadField(Subscriber sub) => CopyField(
        'subscribers.label_download'.tr(),
        _formatBytes(sub.downloadBytes ?? 0),
        noun: tl('التحميل'),
      );

  static CopyField _uploadField(Subscriber sub) => CopyField(
        'subscribers.label_upload'.tr(),
        _formatBytes(sub.uploadBytes ?? 0),
        noun: tl('الرفع'),
      );

  @override
  Widget build(BuildContext context) {
    // النبضة تُعيد القراءة بعد حفظ شيت الإعدادات (الحفظ يُبطل الكاش)،
    // فلا يبقى عنوانٌ قديم معروضاً بعد تغييره.
    return ValueListenableBuilder<int>(
      valueListenable: DeviceProbeBus.tick,
      builder: (_, __, ___) => FutureBuilder<DeviceConfig?>(
        future: DeviceConfigApi.fetchConfig(sub.username,
            company: sub.companyKey),
        builder: (context, snap) {
          // ما يُرسم الآن بالضبط (أثناء جلبٍ جديد يبقى السابق مرسوماً).
          // تسجيلٌ في حقلٍ لا `setState` — لا يُعاد بناء شيء.
          onDrawn?.call(snap.data);
          final pinned = pinnedIp(sub, snap.data);
          final hasSession = _LiveSessionCard.hasSession(sub);
          // لا جلسةَ ولا عنوانَ مثبَّت ⇒ لا كرت. (كارتٌ فارغ يوحي
          // بقيمةٍ تعذّر جلبها، وهو أسوأ من غيابه.)
          if (!hasSession && pinned.isEmpty) return const SizedBox.shrink();
          final title = hasSession ? 'subscribers.section_connection'.tr() : tl('عنوان الجهاز');
          return FoldableSection(
            id: 'addr',
            title: title,
            icon: Icons.wifi_rounded,
            builder: (fold) => Padding(
              padding: const EdgeInsets.only(bottom: Sp.sm),
              child: _body(context, hasSession: hasSession, pinned: pinned, onFold: fold),
            ),
          );
        },
      ),
    );
  }

  Widget _body(BuildContext context,
      {required bool hasSession, required String pinned, VoidCallback? onFold}) {
    Theme.of(context); // theme-dep (dark-mode)
    final ip = sub.ipAddress ?? '';
    final secs = hasSession ? (sub.sessionTime ?? 0) : 0;
    final sinceStyle = AppType.bodyStrong(color: AppColors.brandOnSoft).copyWith(fontWeight: FontWeight.w700);
    final sinceFit = (base: DefaultTextStyle.of(context).style, scaler: MediaQuery.textScalerOf(context), dir: Directionality.of(context));
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ⚠️ لا `Spacer` هنا — بل `Expanded` يلفّ الشارة و`Align` يدفعها.
          //
          // 🐛 كان الصفّ: أيقونة + عنوان **ثابت** + `Spacer` + شارةٌ ثابتة،
          // فلا مرنَ فيه يمتصّ الضيق. قِيس بالخطّ الحقيقيّ عند ٣٢٠:
          //   ١٨ + ٨ + عنوان ٩٢٫٥ + شارة ١٧٤٫٨ = ٢٩٣٫٣ في ٢٥٦ متاحة
          // → **فيضٌ أحمر بمقدار ٣٧ نقطة**. وعند ٣٦٠ يمرّ بفارق ٢٫٧ نقطة
          // فقط — فجلسةٌ أطول («100 يوم») تُفيضه هناك أيضاً.
          //
          // والعنوان يبقى ثابتاً عمداً: نصٌّ واحدٌ معلوم لا يحتاج مرونة.
          // والشارة داخل `Expanded` + `Align.centerEnd` تنال الطرف كما
          // كانت مع `Spacer`، لكنّها الآن **محدودةٌ بالمتاح** فتقصّ مدّتها
          // بدل أن تفيض. راجع `test/text_truncation_test.dart`.
          Row(
            children: [
              FoldTitle(
                icon: Icons.wifi_rounded,
                title: hasSession ? 'subscribers.section_connection'.tr() : tl('عنوان الجهاز'),
                onFold: onFold,
              ),
              const SizedBox(width: Sp.sm),
              if (secs > 0)
                Expanded(
                    child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: Copyable.field(
                          _durationField(secs),
                          radius: R.pill,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 11, vertical: 5),
                            decoration: BoxDecoration(
                              color: AppColors.brandSoftBg,
                              borderRadius: BorderRadius.circular(R.pill),
                              border:
                                  Border.all(color: AppColors.brandSoftBorder),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: AppColors.successDot,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  // يصغر ولا يُبتر؛ وحين لا يتّسع ولو مصغَّراً (٣٢٠/٣٦٠ بجلسةٍ بالأيّام) «منذ 11 يوم 5س» — WidthSwitch بالقياس
                                  child: WidthSwitch(
                                    fits: (w) => _textWidth(sinceFit, tl('متصل منذ {0}', [_formatDuration(secs)]), sinceStyle) * FitLine.defaultMinScale <= w,
                                    wide: FitLine(
                                      child: Text(
                                        tl('متصل منذ {0}', [_formatDuration(secs)]),
                                        style: sinceStyle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    narrow: FitLine(
                                      child: Text(
                                        tl('منذ {0}', [_formatDurationShort(secs)]),
                                        style: sinceStyle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ))),
            ],
          ),
          const SizedBox(height: 14),
          // 🐛 بلاغ 2026-08-31: عنوان الـIP مقصوص — «10.100.11…».
          //
          // كان ثلاث بلاطات في صفّ، فالعنوان يأخذ الثلث:
          //   المتاح @430dp ≈ 91 نقطة · @414 ≈ 86 · @360 ≈ 68 · @320 ≈ 55
          //   «192.168.100.254» يحتاج 113.8 نقطة
          // فلم يتّسع على **أيّ** جهاز قطّ. والقصّ يأكل آخر العنوان —
          // أي رقم المضيف نفسه، وهو الجزء الوحيد الذي يميّز جهازاً عن
          // آخر. والبلاطة قابلة للنقر لفتح الجهاز، فالمدير ينقر عنواناً
          // لا يستطيع قراءته.
          //
          // التحميل والرفع قصيران وثابتا الشكل («4.9 GB») فيبقيان
          // شريكَين؛ والعنوان ينزل صفّاً كاملاً — 348 نقطة على 414dp،
          // أي 3× حاجته.
          // التحميل والرفع بيانات جلسة — لا معنى لهما لمفصولٍ نعرض
          // له عنوانه المثبَّت وحده.
          if (hasSession)
            Row(
              children: [
                Expanded(
                  child: _SunkenTile(
                    icon: Icons.south_rounded,
                    field: _downloadField(sub),
                    color: AppColors.success,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: _SunkenTile(
                    icon: Icons.north_rounded,
                    field: _uploadField(sub),
                    color: AppColors.info,
                  ),
                ),
              ],
            ),
          // العنوانان صفّان كاملان لا نصفان: النصف على شاشة ٣٢٠ يترك
          // ٩٥ نقطة للنصّ و«192.168.100.254» يحتاج ١١٤ — فيُقصّ رقم
          // المضيف، وهو المميِّز الوحيد بين جهازٍ وآخر.
          ..._ipRow(context, hasSession: hasSession, ip: ip, pinned: pinned),
          const SizedBox(height: 10),
          _RefreshSessionButton(onRefresh: onRefresh),
        ],
      ),
    );
  }

  /// العنوانان في **صفٍّ واحد عمودين** حين يتوفّران معاً، وعمودٌ
  /// كامل حين ينفرد أحدهما: عنوان الجلسة للمتّصل، والمثبَّت للمفصول.
  ///
  /// والقيمة تُصغَّر بـ`FittedBox` لا تُقصّ: النصف على شاشة ٣٢٠ يترك
  /// ~١١٥ نقطة و«192.168.100.254» يحتاج ~١١٤ — على الحافّة تماماً.
  /// والقصّ هنا يأكل رقم المضيف وهو المميِّز الوحيد بين جهازٍ وآخر،
  /// فالتصغير اليسير أهون من عنوانٍ ناقص.
  List<Widget> _ipRow(
    BuildContext context, {
    required bool hasSession,
    required String ip,
    required String pinned,
  }) {
    final tiles = <Widget>[
      // النقر يفتح صفحة الجهاز داخل التطبيق (ويندوز: المتصفح — [DeviceIpLink.openInside])، والضغط المطوّل ينسخ العنوان —
      // لا يتزاحمان. المالك ٧ ديسمبر: «اي خليه داخل التطبيق هم بجدول المشتركين والكارت».
      if (hasSession && ip.isNotEmpty)
        _SunkenTile(
          icon: Icons.open_in_new_rounded,
          field: _sessionIpField(ip),
          color: AppColors.textHi,
          shrinkValue: true,
          onTap: () => DeviceIpLink.openInside(context, ip,
              title: sub.fullName,
              logins: DeviceWebSavedLogins.ofSubscriber(address: ip, username: sub.username, company: sub.companyKey)),
        ),
      if (pinned.isNotEmpty)
        _SunkenTile(
          icon: Icons.push_pin_rounded,
          field: _pinnedIpField(pinned),
          color: AppColors.info,
          shrinkValue: true,
          onTap: () => DeviceIpLink.openInside(context, pinned,
              title: sub.fullName,
              logins: DeviceWebSavedLogins.ofSubscriber(address: pinned, username: sub.username, company: sub.companyKey)),
        ),
    ];
    if (tiles.isEmpty) return const [];
    return [
      SizedBox(height: hasSession ? 9 : 0),
      if (tiles.length == 2)
        // `IntrinsicHeight` يسوّي ارتفاع العمودين؛ بدونه يتفاوتان لو
        // التفّ عنوانٌ دون الآخر.
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: tiles[0]),
              const SizedBox(width: 9),
              Expanded(child: tiles[1]),
            ],
          ),
        )
      else
        tiles.first,
    ];
  }

  /// «11 يوماً 6س 28د». النسخة السابقة كانت ساعات فقط فتعرض «270س».
  static String _formatDuration(int seconds) {
    final d = seconds ~/ 86400;
    final h = (seconds % 86400) ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    if (d > 0) return tl('{0} {1}س {2}د', [arDays(d), h, m]);
    if (h > 0) return tl('{0}س {1}د', [h, m]);
    return tl('{0}د', [m]);
  }

  /// «11 يوماً 5س» — بلا الدقائق حين تبلغ الجلسة أيّاماً (شارةٌ ضيّقة)؛ وما دون اليوم كما هو.
  static String _formatDurationShort(int seconds) {
    final d = seconds ~/ 86400;
    final h = (seconds % 86400) ~/ 3600;
    return d > 0 ? tl('{0} {1}س', [arDays(d), h]) : _formatDuration(seconds);
  }

  /// عرض نصٍّ بنمطه المرسوم (النمط المحيط مدموجاً + سلّم الخطّ).
  static double _textWidth(({TextStyle base, TextScaler scaler, ui.TextDirection dir}) fit, String text, TextStyle style) {
    final tp = TextPainter(text: TextSpan(text: text, style: fit.base.merge(style)), textDirection: fit.dir, textScaler: fit.scaler, maxLines: 1)
      ..layout();
    final w = tp.width;
    tp.dispose();
    return w;
  }

  /// 🐛 كان يقفز إلى الميغابايت دائماً، فـ20 كيلوبايت تُعرَض «0.0 MB» —
  /// وهي بصريّاً «لا شيء». مشتركٌ فتح جلسةً وسحب قليلاً يبدو كمن لم
  /// يسحب أبداً، وهو الفرق بين «الخطّ يعمل» و«الخطّ ميّت».
  ///
  /// الدرجات الأصغر تُضاف لأنّ الصدق أهمّ من ثبات الوحدة، والبلاطة
  /// تتّسع لها («512 KB» ليست أطول من «0.0 MB»).
  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0';
    // الوحدة من الدالّة الموحّدة (حتى TB وPB)، والشكل كما كان
    final s = scaleBytes(bytes);
    if (s.index == 0) return '$bytes B';
    return '${s.value.toStringAsFixed(s.index == 1 ? 0 : 1)} ${s.unit}';
  }
}

/// البلاطة الغاطسة — تسمية 10.5 فوق قيمة 14/w700 ملوّنة دلاليّاً.
/// تسميتها وقيمتها من [field] نفسه الذي يُنسخ، فالضغط المطوّل ينسخ ما يُرى.
/// «تحديث المعلومات» آخر كرت الاتصال: يدور أثناء القراءة ثمّ «حُدِّثت الآن» ثوانيَ — فالرقم الذي لم يتغيّر مقروءٌ الآن لا زرٌّ لا يعمل.
class _RefreshSessionButton extends StatefulWidget {
  const _RefreshSessionButton({required this.onRefresh});
  final Future<bool> Function() onRefresh;

  @override
  State<_RefreshSessionButton> createState() => _RefreshSessionButtonState();
}

class _RefreshSessionButtonState extends State<_RefreshSessionButton> {
  bool _busy = false;
  bool _done = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _tap() async {
    if (_busy) return;
    _reset?.cancel();
    setState(() {
      _busy = true;
      _done = false;
    });
    final ok = await widget.onRefresh();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _done = ok;
    });
    if (ok) {
      _reset = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _done = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return OutlinedButton.icon(
      key: const ValueKey('session-refresh'),
      onPressed: _busy ? null : _tap,
      icon: _busy
          ? SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brandAccent))
          : Icon(_done ? LucideIcons.check300 : LucideIcons.refreshCw300, size: 16),
      label: Text(
        _busy ? tl('جارٍ التحديث…') : (_done ? tl('حُدِّثت الآن') : tl('تحديث المعلومات')),
        style: AppType.label(color: _busy ? AppColors.textMid : AppColors.brandOnSoft).copyWith(fontWeight: FontWeight.w700),
      ),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(42),
        foregroundColor: AppColors.brandOnSoft,
        disabledForegroundColor: AppColors.textMid,
        side: BorderSide(color: AppColors.brandSoftBorder),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.icon)),
      ),
    );
  }
}

class _SunkenTile extends StatelessWidget {
  const _SunkenTile({
    required this.icon,
    required this.field,
    required this.color,
    this.onTap,
    this.shrinkValue = false,
  });
  final IconData icon;
  final CopyField field;
  final Color color;
  final VoidCallback? onTap;

  /// يُصغّر القيمة لتتّسع بدل أن تُقصّ — للأعمدة الضيّقة.
  final bool shrinkValue;

  String get label => field.label;
  String get value => field.value;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final body = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: AppColors.textLabel),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style: AppType.micro(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Builder(builder: (_) {
            final text = Text(
              value,
              textDirection: ui.TextDirection.ltr,
              style: AppType.cardTitle(color: color)
                  .copyWith(fontWeight: FontWeight.w700),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            );
            if (!shrinkValue) return text;
            return FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: text,
            );
          }),
        ],
      ),
    );
    // 🐛 كانت الخلفيّة على `Container` **داخل** الـInkWell، فتغطّي أثر
    // النقر فتبدو البلاطة ميّتة — والمستخدم يظنّ أنّ الأيقونة وحدها
    // هي الزرّ. الآن اللون على `Material` والـInkWell فوقه، فالموجة
    // تظهر على كامل المساحة وهي مساحة النقر نفسها.
    return Copyable.field(
      field,
      radius: R.icon,
      child: Material(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.icon),
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? body
            : InkWell(
                onTap: onTap,
                child: body,
              ),
      ),
    );
  }
}

/// Slim one-line balance card — wrapping the section header pattern
/// would duplicate the 'دين على المشترك' label inside the title, so we
/// render a single inline row: icon + label on the leading edge, the
/// amount as a colored chip on the trailing edge. Reads at-a-glance
/// without dominating the screen like the previous hero number did.

/// مطلب 2026-06-12: AppBar نظيف مطابق screenshot v1 — الاسم العربي
/// مركزي + سهم رجوع يميني (RTL يعكس). بدون ظل.
/// ترويسة صفحة المشترك — المخطّط يجعلها خفيفة عمداً: زرّ رجوع 38×38
/// أبيض بحدّ و r14، وعنوان عامّ 14/w600 في الوسط، ومساحة مكافئة يساراً
/// ليبقى العنوان متمركزاً بصريّاً.
///
/// العنوان **عامّ** («تفاصيل المشترك») لا اسم المشترك: الاسم يظهر
/// بحجم 20/w700 في بطاقة الهويّة تحته مباشرةً، وتكراره يزاحمها.
///
/// والمساحة المكافئة يساراً صارت زرّ «نسخ كلّ المعلومات» بمقاس زرّ الرجوع
/// نفسه — فيبقى العنوان متمركزاً ولا يُضاف شريطٌ ولا صفّ.
class _SimpleAppBar extends StatelessWidget {
  const _SimpleAppBar({
    required this.title,
    required this.companyKey,
    required this.onClose,
    required this.onCopyAll,
    required this.onPrint,
    this.printing = false,
  });
  final String title;

  /// «كل الشركات»: شركة المشترك تحت العنوان (بلا مفتاح ⇒ المفتوحة) — ما يُنفَّذ هنا لها (التحقّق الثالث من 179).
  final String? companyKey;
  final VoidCallback onClose;
  final VoidCallback onCopyAll;

  /// «طباعة وصل» — بجانب النسخ، بمقاس زرّ الرجوع نفسه.
  final VoidCallback onPrint;
  final bool printing;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.x6, Sp.lg, Sp.x6),
      // فوق القائمة لا خلفها (عمود) ⇒ bg: «زجاجي» شفّافٌ على الشفق بلا حافّة؛ وغيره كما كان.
      color: AppColors.bg,
      child: Row(
        children: [
          _button(icon: LucideIcons.arrowRight300, size: 20, onTap: onClose),
          // يقابل زرّ الطباعة يساراً فيبقى العنوان في الوسط.
          const SizedBox(width: H.iconBtn + Sp.sm),
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FitLine(
                    alignment: Alignment.center,
                    child: Text(
                      title,
                      style: AppType.cardTitle(color: AppColors.textBody),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  RowCompanyTag(companyKey: companyKey, fontSize: 11),
                ],
              ),
            ),
          ),
          _button(
            icon: printing ? LucideIcons.loaderCircle300 : LucideIcons.printer300,
            size: 18,
            onTap: printing ? () {} : onPrint,
            tooltip: 'printer.receipt'.tr(),
          ),
          const SizedBox(width: Sp.sm),
          _button(
            icon: LucideIcons.copy300,
            size: 18,
            onTap: onCopyAll,
            tooltip: 'copy.all'.tr(),
          ),
        ],
      ),
    );
  }

  /// زرّ أيقونيّ 38×38 أبيض بحدّ و r14 — زرّ الرجوع وزرّ النسخ بشكلٍ واحد.
  Widget _button({
    required IconData icon,
    required double size,
    required VoidCallback onTap,
    String? tooltip,
  }) {
    final button = Look.shadowed(radius: R.icon, child: Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Look.radius(R.icon)),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Look.radius(R.icon)),
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Look.radius(R.icon)),
            border: Border.all(color: AppColors.borderSoft),
          ),
          width: H.iconBtn,
          height: H.iconBtn,
          child: Icon(icon, size: size, color: AppColors.textBody),
        ),
      ),
    ));
    // التلميح اسمُ الأيقونة: ضغطةٌ مطوّلة تقول ما يفعله الزرّ، وقارئ
    // الشاشة يقرؤه بدل «زرّ» مجرّد.
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }
}

/// مطلب 2026-06-12 (screenshot v1): كرت هيرو teal كبير في أعلى
/// صفحة المشترك. يعرض: أيقونة دائرة بيضاء كبيرة مع حرف/رقم الباقة
/// + الاسم الكامل + username + 3 إحصاءات بالأسفل (الدين / الباقة
/// / الأيام المتبقية).
/// بطاقة الهويّة — البلوك الأوّل في صفحة المشترك حسب المخطّط.
///
/// بطاقة داكنة واحدة `#103D2E` بنصف قطر 26 تجمع خمس طبقات كانت مبعثرة:
/// الاسم وشارة الاتصال · صفّ بيانات الدخول · شبكة إحصاءات ثلاثيّة ·
/// صفّ الهاتف · تذييل التابعيّة والانتهاء.
///
/// الطبقات مبنيّة على أبيض شفّاف فوق الأخضر (`onBrandFill1` = .09
/// للأسطح، `.14` للحبّات والفواصل) — وهذا هو سبب عدم حاجتها لأيّ تعديل
/// في الوضع الداكن: سطحها داكن أصلاً في الحالتين.
///
/// ⚠️ فرق مقصود عن المخطّط: المخطّط يلوّن البطاقة أخضر ثابتاً دائماً،
/// بينما التنفيذ السابق كان يلوّنها حسب الحالة (طلب المستخدم 2026-07-16:
/// «تمييز فوري للحالة»). حَفِظنا القصد داخل لغة المخطّط: البطاقة تبقى
/// خضراء، وحالة المشترك تُقرأ من **حبّة الحالة** أعلى اليسار (نقطة
/// نعناعيّة + تسمية) ومن لون بلاطة الأيّام.
class _SubscriberHero extends StatelessWidget {
  const _SubscriberHero({
    required this.sub,
    this.password,
    required this.showPassword,
    this.passwordError,
    this.onRetryPassword,
    required this.passwordVisible,
    required this.onTogglePassword,
    this.contacts,
  });

  /// كلمة السرّ لم تُقرأ — نصّ الخادم (ساس الشركة لم يُجب) أو «تعذّر جلب كلمة المرور»: «إعادة» مكان المؤشّر والنصّ تحت الصفّ.
  final String? passwordError;
  final VoidCallback? onRetryPassword;
  final Subscriber sub;

  /// «أرقام تواصل إضافيّة» القائمة (واتساب ثانٍ وتلغرام — على خادمنا لا الساس). null أو فارغة ⇒ لا صفّ ولا مساحة.
  /// المالك ١٤ نوفمبر: «الرقم الثاني ومعرف التلي كرام يظهرهن هنا وي كارت» — تحت سطر الهاتف وبشكله.
  final SubscriberContacts? contacts;

  /// null = لم تصل بعد من الـbackend.
  final String? password;

  /// خانة كلمة المرور تُرسم — من الشاشة ([subscriberPasswordAllowed]: قدرة الشركة لصاحب الصفحة، و«عرض كلمة مرور المشترك» للموظّف)،
  /// وتختفي حين يقول الخادم ألّا شيء يُعرض.
  final bool showPassword;

  /// العين مفتوحة — حالتها عند الشاشة لا هنا (انظر `_passwordVisible`).
  final bool passwordVisible;
  final VoidCallback onTogglePassword;

  // ───────── المعلومات كما تُنسخ ─────────
  //
  // كلّ معلومةٍ في البطاقة `CopyField` واحد: منه تُرسم تسميتها، ومنه
  // يُنسخ بالضغط المطوّل، ومنه يُبنى «نسخ كلّ المعلومات» — فلا تختلف
  // تسميةٌ ولا قيمةٌ بين ما يُرى وما يُلصق.

  /// معلومات البطاقة بترتيب قراءتها في رسالة لا بترتيب رسمها: الاسم
  /// وبيانات الدخول أوّلاً، ثمّ الاشتراك، ثمّ المال والحالة.
  static List<CopyField> copyFields(
    Subscriber sub, {
    String? password,
    bool passwordVisible = false,
    SubscriberContacts? contacts,
    DateTime? now,
  }) {
    final name = _nameField(sub);
    final phone = sub.displayPhone;
    final wa2 = contacts?.waPhone2?.trim() ?? '';
    final tg = contacts?.tgContact?.trim() ?? '';
    final addr = contacts?.addressText?.trim() ?? '';
    final price = _salePriceField(sub);
    final exp = sub.parsedExpiration;
    final parent = sub.parentUsername?.trim() ?? '';
    return [
      // بلا اسمٍ يُعرض المشترك باسم مستخدمه، وتكراره سطرين لا يُفيد.
      if (name.value.trim() != sub.username.trim() || !Sees.usernames) name,
      // «ما يراه الموظّف»: اليوزر مخفيّ عنه ⇒ لا يُنسخ ولا يُشارَك
      if (Sees.usernames) _usernameField(sub),
      if (passwordVisible && (password ?? '').isNotEmpty)
        _passwordField(password!),
      if (phone.isNotEmpty) _phoneField(phone),
      // بترتيب الكرت: تحت الهاتف.
      if (wa2.isNotEmpty) _wa2Field(wa2),
      if (tg.isNotEmpty) _tgField(tg),
      if (addr.isNotEmpty) _addrField(addr),
      _packageField(sub),
      if (price != null) price,
      if (exp != null) _expiryField(exp),
      _remainingField(_remaining(sub, now: now)),
      _balanceField(sub),
      _statusField(sub),
      if (parent.isNotEmpty) _parentField(parent),
    ];
  }

  static CopyField _nameField(Subscriber sub) =>
      CopyField(tl('الاسم'), Sees.nameOf(normalizeDigits(sub.fullName), sub.username));

  static CopyField _statusField(Subscriber sub) =>
      CopyField(tl('الحالة'), _statusPill(sub).$1);

  static CopyField _usernameField(Subscriber sub) =>
      CopyField(tl('اسم المستخدم'), sub.username);

  static CopyField _passwordField(String password) =>
      CopyField(tl('كلمة المرور'), password);

  /// الرقم **المحلّي** (‏07…) كما يُتّصل به — لا ‎9647… كما يخزّنه الساس.
  static CopyField _phoneField(String phone) =>
      CopyField(tl('الهاتف'), localPhone(phone), noun: tl('الرقم'));

  /// الرقم الثاني محلّيّاً (‏07…) كالهاتف — للاتصال والنسخ.
  static CopyField _wa2Field(String wa2) =>
      CopyField(tl('واتساب ثانٍ'), localPhone(wa2), noun: tl('الرقم'));

  /// «الموقع المكتوب» (٢٦ ديسمبر) كما كتبه الوكيل.
  static CopyField _addrField(String a) => CopyField(tl('الموقع المكتوب'), a);

  /// معرّف تلغرام (‎@name‎) أو رقمه كما حُفظ — رقمٌ ينسخ محلّيّاً كالهاتف.
  static CopyField _tgField(String tg) => CopyField(tl('تلغرام'), _tgIsPhone(tg) ? localPhone(tg) : tg,
      noun: _tgIsPhone(tg) ? tl('الرقم') : tl('المعرّف'));

  static CopyField _packageField(Subscriber sub) =>
      CopyField(tl('الباقة'), sub.profileName ?? '—', noun: tl('اسم الباقة'));

  /// «السعر» في نسخ الكلّ — ما يدفعه المشترك فعلاً لا سعر الباقة قبل خصمه:
  /// سعر البيع الحاليّ ([Subscriber.currentSalePrice] — الثابت إن سرى، وإلّا
  /// سعر الباقة ناقص خصمه)، ومعه «بعد خصم …» حين ينزل به خصمه.
  ///
  /// 🐛 كان سعر الباقة نفسه («25,000» لمن خصمه 5,000)، والمدير يلصق النصّ
  /// للمشترك في واتساب — فيقرأ سعراً غير الذي يدفعه، والموقع ينسخ للمشترك
  /// نفسه «20,000 د.ع بعد خصم 5,000». الصيغة هنا هي صيغة الموقع حرفاً بحرف
  /// (`subscriberPrice` في `client-v2/src/lib/subscriber-info.ts`).
  ///
  /// `null` حين لا يُعرف سعر الباقة (أو صفر) — كما يُخفيه الهيرو.
  static CopyField? _salePriceField(Subscriber sub) {
    // «ما يراه الموظّف» (٣٠ نوفمبر): السعر مخفيّ ⇒ لا «السعر» بنسخ الكلّ
    if (!Sees.prices) return null;
    final base = sub.price;
    if (base == null || base <= 0) return null;
    final sale = sub.currentSalePrice ?? base;
    final discount = sub.discount ?? 0;
    // الثابت الساري يُلغي الخصم (الخادم يرسله صفراً معه أصلاً).
    final discounted =
        discount > 0 && !(sub.isFixedPrice && !sub.needsRepricing);
    return CopyField(
      tl('السعر'),
      discounted
          // «IQD» (المالك ١ ديسمبر: «اي نعم» على «نسخ معلومات المشترك») — الموقع ما زال «د.ع»
          ? tl('{0} {1} بعد خصم {2}', [kCurrencyCode, formatIQD(sale), formatIQD(discount)])
          : '$kCurrencyCode ${formatIQD(sale)}',
    );
  }

  /// الرقم الذي في تسمية بلاطة الباقة («الباقة · 25,000») — سعر الباقة قبل
  /// خصم المشترك. ضغطُها المطوّل ينسخه هو باسمه، فلا يُسمّى «السعر» وهو
  /// غير سعر «نسخ كلّ المعلومات» لمن عليه خصم.
  static CopyField _packagePriceField(num price) =>
      CopyField(tl('سعر الباقة'), '$kCurrencyCode ${formatIQD(price)}');

  /// ⚠️ ثلاث حالات لا اثنتان: من رصيده صفر لا دين عليه، ووسمُه بـ«الدين»
  /// يجعل الشاشة تتّهمه بما ليس فيه. والتسمية نفسها تحت رقم البلاطة.
  static CopyField _balanceField(Subscriber sub) {
    // «ما يراه الموظّف»: الدين مخفيّ ⇒ «مخفي» لا «لا دين ولا رصيد»
    if (!Sees.debts) return CopyField(tl('الدين والرصيد'), kHiddenWord);
    final debt = sub.balanceAmount;
    return CopyField(
      debt > 0
          ? tl('رصيد دائن')
          : debt < 0
              ? tl('الدين')
              : tl('الرصيد'),
      debt == 0 ? tl('لا دين ولا رصيد') : '$kCurrencyCode ${formatIQD(debt.abs())}',
      noun: debt > 0 ? tl('الرصيد الدائن') : null,
    );
  }

  static CopyField _remainingField(_Remaining r) =>
      CopyField(tl('المتبقي'), r.text, noun: tl('المدّة المتبقية'));

  // المشروع الوطنيّ: الحقل زون لا مدير (ProviderService.parentIsZone).
  static CopyField _parentField(String parent) => ProviderService.parentIsZone
      ? CopyField(tl('الزون'), parent, noun: tl('الزون'))
      : CopyField(tl('تابع إلى'), parent, noun: tl('اسم المدير'));

  static CopyField _expiryField(DateTime exp) =>
      CopyField(tl('تاريخ الانتهاء'), _dateTimeText(exp));

  /// ‏`2026/10/15 10:00` — صيغة التذييل نفسها.
  static String _dateTimeText(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}/${two(t.month)}/${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final phone = sub.displayPhone;
    return Container(
      padding: const EdgeInsets.all(Sp.xl),
      // V4: «زجاجي»/«مودرن» بتدرّجٍ بلون العلامة نفسه وظلٍّ أخضر ([Look.brandFill])؛ «أساسي» كما كان.
      decoration: Look.brandFill(BoxDecoration(
        // `brandSurface` لا `brand`: كلّ طبقات onBrand* داخل البطاقة
        // معايرة على #103D2E الثابت. راجع تعليقه في colors.dart.
        color: AppColors.brandSurface,
        borderRadius: BorderRadius.circular(R.hero),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _titleRow(),
          // «ما يراه الموظّف»: لا يوزر ولا كلمة مرور تُعرض ⇒ لا صفّ «بيانات الدخول» فارغاً
          if (_showCredentials) ...[
            const SizedBox(height: Sp.md),
            _credentialsRow(context),
            if (password == null && passwordError != null && showPassword) ...[
              const SizedBox(height: Sp.sm),
              _passwordErrorLine(),
            ],
          ],
          const SizedBox(height: Sp.lg),
          _statsGrid(),
          if (phone.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            _phoneRow(context, phone),
          ],
          // صفّا «أرقام تواصل إضافيّة» تحت الهاتف — القائم وحده (الكرت لا يكبر بلا معلومة). الإضافة/التعديل من «المزيد».
          if (_wa2.isNotEmpty) ...[
            SizedBox(height: phone.isNotEmpty ? Sp.sm : Sp.md),
            _wa2Row(context, _wa2),
          ],
          if (_tg.isNotEmpty) ...[
            SizedBox(height: phone.isNotEmpty || _wa2.isNotEmpty ? Sp.sm : Sp.md),
            _tgRow(context, _tg),
          ],
          // «الموقع المكتوب» (٢٦ ديسمبر — المالك: «… ويظهر بورقة المشترك بكارد المشترك») تحت الأرقام
          if (_addr.isNotEmpty) ...[
            SizedBox(height: phone.isNotEmpty || _wa2.isNotEmpty || _tg.isNotEmpty ? Sp.sm : Sp.md),
            _addrRow(context, _addr),
          ],
          const SizedBox(height: Sp.md),
          _footer(),
        ],
      ),
    );
  }

  // ───────── الاسم + حبّة الحالة ─────────

  Widget _titleRow() {
    final st = _statusPill(sub);
    final name = _nameField(sub);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Copyable.field(
                name,
                onBrandSurface: true,
                // حتى أربعة أسطر لا اثنان: اسمٌ رباعيّ («عبد الرحمن محمد الموسوي الحسيني») يأخذ أربعة على ٣٢٠ بخطّ ١٫٢ بجانب حبّة الحالة،
                // وكان يُقصّ بسطرين (مسح صفحة المشترك ١٠ ديسمبر). الاسم أوّل ما يُعرف به المشترك — يطول الكرت ولا يُقصّ.
                child: Text(
                  name.value,
                  style: AppType.heroName(),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (_showCredentials) const SizedBox(height: 2),
              if (_showCredentials)
              Text(
                tl('بيانات الدخول'),
                style: AppType.muted(color: AppColors.onBrandTertiary)
                    .copyWith(fontSize: 11.5),
              ),
            ],
          ),
        ),
        const SizedBox(width: Sp.sm),
        Copyable.field(
          _statusField(sub),
          onBrandSurface: true,
          radius: R.pill,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.onBrandFill2,
              borderRadius: BorderRadius.circular(R.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration:
                      BoxDecoration(color: st.$2, shape: BoxShape.circle),
                ),
                const SizedBox(width: 5),
                Text(
                  st.$1,
                  style: AppType.body(color: AppColors.onBrand)
                      .copyWith(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// (التسمية، لون النقطة). الحالة تُقرأ من هنا بدل تلوين البطاقة كلّها.
  static (String, Color) _statusPill(Subscriber sub) {
    if (sub.isDisabled) {
      // الوطنيّ: «موقوف» (معلّقٌ في بوّابته) لا «معطّل»
      return (
        sub.companyKey == null && ProviderService.togglesAsSuspend ? 'subscribers.status_suspended'.tr() : tl('معطّل'),
        AppColors.onBrandDanger,
      );
    }
    if (sub.isExpired) return (tl('منتهي'), AppColors.onBrandDanger);
    if (sub.isOnline) return (tl('متصل'), AppColors.onBrandMint);
    return (tl('غير متصل'), AppColors.onBrandTertiary);
  }

  // ───────── بيانات الدخول ─────────

  /// صفّ «بيانات الدخول» فيه شيء: اليوزر (ما لم يُخفِه المدير عن الموظّف) أو كلمة المرور (بصلاحيّة الساس).
  bool get _showCredentials => Sees.usernames || showPassword;

  /// كلمة السرّ لم تُقرأ: النصّ كاملاً تحت صفّ «بيانات الدخول» — يلتفّ ولا يُقصّ، والضغط يعيد الجلب كـ«إعادة» في الصفّ.
  Widget _passwordErrorLine() => InkWell(
        key: const ValueKey('hero-password-error'),
        onTap: onRetryPassword,
        borderRadius: BorderRadius.circular(R.icon),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(LucideIcons.cloudAlert300, size: 14, color: AppColors.onBrandSecondary),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  passwordError!,
                  style: AppType.body(color: AppColors.onBrandSecondary),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _credentialsRow(BuildContext context) {
    final pass = password;
    final showPass = showPassword;
    final userStyle = AppType.body(color: AppColors.onBrand).copyWith(fontSize: 13, fontWeight: FontWeight.w600);
    final userPart = <Widget>[
      Flexible(
        flex: 3,
        child: Copyable.field(
          _usernameField(sub),
          onBrandSurface: true,
          // يصغر ولا يُبتر (بعرض ٣٢٠: «unc.thaa…»)
          child: FitLine(
            child: Text(
              sub.username,
              textDirection: ui.TextDirection.ltr,
              style: userStyle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
      const SizedBox(width: 8),
      _OnBrandIcon(
        icon: Icons.content_copy_rounded,
        size: 16,
        onTap: () =>
            copyToClipboard(context, sub.username, label: tl('اسم المستخدم')),
      ),
    ];
    final divider = Container(
      width: 1,
      height: 16,
      margin: const EdgeInsets.symmetric(horizontal: 12),
      color: AppColors.onBrandFill3,
    );
    Widget heroPassword(String p) => _HeroPassword(
          password: p,
          visible: passwordVisible,
          onToggle: onTogglePassword,
        );
    final decoration = BoxDecoration(
      color: AppColors.onBrandFill1,
      borderRadius: BorderRadius.circular(R.icon),
    );
    const padding = EdgeInsets.symmetric(horizontal: 12, vertical: 10);

    // اليوزر وكلمة المرور كلاهما ظاهران: سطرٌ واحد حين يتّسعان كاملين بالقياس (كما كان حرفاً)، وإلّا كلمة المرور سطرٌ تحت
    // اليوزر بعرض الصفّ — بعرض ٣٢٠/٣٦٠ كان لنقاطها نحو ١٦ نقطة فلا تظهر أصلاً («•••…»/فراغ). WidthSwitch لا LayoutBuilder.
    if (Sees.usernames && showPass && pass != null) {
      final fit = (base: DefaultTextStyle.of(context).style, scaler: MediaQuery.textScalerOf(context), dir: Directionality.of(context));
      final shown = passwordVisible ? pass : '•' * pass.length.clamp(4, 12);
      final passStyle = passwordVisible
          ? AppType.body(color: AppColors.onBrandStrong).copyWith(fontSize: 13, fontWeight: FontWeight.w600)
          : AppType.password(color: AppColors.onBrandStrong);
      return Container(
        padding: padding,
        decoration: decoration,
        child: WidthSwitch(
          // اليوزر + أيقونته (8+16) + الفاصل (1+24) + النقاط + أيقونتا العين والنسخ (8+17+10+17) + هامش بكسل
          fits: (w) =>
              _HeroPassword._width(fit, sub.username, userStyle) + 24 + 25 + _HeroPassword._width(fit, shown, passStyle) + 52 <= w - 1,
          wide: Row(children: [...userPart, divider, Expanded(flex: 2, child: heroPassword(pass))]),
          narrow: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: userPart),
              const SizedBox(height: 8),
              heroPassword(pass),
            ],
          ),
        ),
      );
    }
    return Container(
      padding: padding,
      decoration: decoration,
      child: Row(
        children: [
          // ⚠️ وزنٌ بحسب المحتوى: اسم المستخدم أطول من كلمة السرّ عادةً.
          //
          // 🐛 كانا `Flexible(1)` و`Expanded(1)` — أي مناصفةً. وعند ٣٢٠
          // يبقى للطرفين ١٧٥ نقطة، فيُحدّ الاسم بـ٨٧٫٥ بينما
          // «unc.thaaer@popq» يحتاج نحو ١٠٥. والاثنان بيانات دخولٍ
          // تُنسخ، فقصُّ أحدهما يُفقده معناه.
          //
          // ٣:٢ يعطي الاسم ١٠٥ وكلمة السرّ ٧٠ — يكفيان المقيس.
          // «ما يراه الموظّف»: اليوزر مخفيّ عنه ⇒ كلمة المرور وحدها (إن سُمح بها)
          if (Sees.usernames) ...userPart,
          // Pro: عرض كلمة المرور مُسيَّجٌ بصلاحيّة الساس — أغلب الشركات لا
          // تسمح به. show_password=false → يختفي الفاصل والباسورد معاً.
          if (showPass) ...[
            if (Sees.usernames) divider,
            if (pass == null && passwordError != null)
              _OnBrandIcon(
                key: const ValueKey('hero-password-retry'),
                icon: LucideIcons.refreshCw300,
                size: 16,
                onTap: onRetryPassword ?? () {},
              )
            else if (pass == null)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: AppColors.onBrandTertiary,
                ),
              )
            else
              Expanded(flex: 2, child: heroPassword(pass)),
          ],
        ],
      ),
    );
  }

  // ───────── شبكة الإحصاءات الثلاثيّة ─────────

  Widget _statsGrid() {
    final debt = sub.balanceAmount;
    // «ما يراه الموظّف»: السعر مخفيّ ⇒ «الباقة» بلا رقمها ولا نسخه
    final price = Sees.prices ? sub.price : null;
    final balance = _balanceField(sub);
    final remaining = _remaining(sub);
    final packageName = sub.profileName ?? '—';
    final balanceTile = _stat(
      copy: balance,
      value: !Sees.debts ? kHiddenWord : (debt == 0 ? '—' : formatIQD(debt.abs())),
      label: balance.label,
      color: debt < 0 ? AppColors.onBrandDanger : AppColors.onBrand,
    );
    final packageTile = _stat(
      copy: _packageField(sub),
      // السعر في تسمية البلاطة — فضغطها المطوّل ينسخه هو لا الباقة.
      labelCopy: price != null && price > 0 ? _packagePriceField(price) : null,
      value: packageName,
      label: price != null && price > 0 ? tl('الباقة · {0}', [formatIQD(price)]) : tl('الباقة'),
      valueSize: _packageValueSize,
    );
    final daysTile = _stat(
      copy: _remainingField(remaining),
      value: remaining.big,
      label: remaining.small,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.onBrandFill1,
        borderRadius: BorderRadius.circular(R.card),
      ),
      // ⚠️ اسم باقةٍ طويل في ثلث العرض يصغر حتى لا يُقرأ: «10M-Unlimited-30D-Promo» نزل إلى ٠٫٣٢ من حجمه على ٣٢٠ بخطّ ١٫٢
      // و٠٫٥١ على ٣٩٠ (مسح صفحة المشترك ١٠ ديسمبر — المالك: «ابحث وين تنقص الشاشات وصلحها»). فحين لا يتّسع ثلثه ولو مصغَّراً
      // إلى [_packageMinScale] تأخذ الباقة صفّاً كاملاً فوق الرصيد والمتبقّي؛ وإلّا الصفّ الثلاثيّ كما كان.
      child: LayoutBuilder(
        builder: (context, c) {
          final third = (c.maxWidth - 2) / 3;
          final need = _statValueWidth(context, packageName, _packageValueSize);
          if (need * _packageMinScale <= third) {
            return Row(
              children: [
                Expanded(child: balanceTile),
                _divider(),
                Expanded(child: packageTile),
                _divider(),
                Expanded(child: daysTile),
              ],
            );
          }
          return Column(
            key: const ValueKey('hero-stats-two-rows'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              packageTile,
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 10),
                child: Container(height: 1, color: AppColors.onBrandFill2),
              ),
              Row(
                children: [
                  Expanded(child: balanceTile),
                  _divider(),
                  Expanded(child: daysTile),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  /// حجم اسم الباقة في بلاطتها، وأصغر ما يُسمح به قبل أن تأخذ صفّاً كاملاً.
  static const double _packageValueSize = 15;
  static const double _packageMinScale = 0.7;

  /// عرض قيمة البلاطة بسطرٍ واحد بخطّها وحجم الخطّ الحاليّ (بلا تصغير).
  static double _statValueWidth(BuildContext context, String value, double size) {
    final tp = TextPainter(
      text: TextSpan(text: value, style: AppType.statValue(color: AppColors.onBrand).copyWith(fontSize: size)),
      textDirection: ui.TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final w = tp.width;
    tp.dispose();
    return w;
  }

  Widget _divider() => Container(
        width: 1,
        height: 30,
        color: AppColors.onBrandFill2,
      );

  /// [copy] ما ينسخه الضغط المطوّل على البلاطة، و[labelCopy] ما تنسخه
  /// تسميتها حين تحمل معلومةً غيرها (سعر الباقة).
  Widget _stat({
    required CopyField copy,
    required String value,
    required String label,
    CopyField? labelCopy,
    Color? color,
    double valueSize = 17,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      // `stretch` لا التوسيط: هدفُ الضغط المطوّل عرضُ العمود كلّه لا حروف
      // الرقم وحدها. والتوسيط باقٍ كما هو — `FittedBox` يتوسّط افتراضاً،
      // والتسمية بـ`textAlign`.
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ⚠️ يتقلّص ولا يُقصّ.
        //
        // 🐛 الأعمدة الثلاثة `Expanded` متساوية = ٧٦٫٧ نقطة لكلٍّ عند
        // ٣٢٠. واسم الباقة أطولها بكثير («10M-Unlimited-30D» = ١٤٠
        // نقطة) فيُقصّ **عند كلّ العروض حتّى ٤٣٠**.
        //
        // والوزن غير المتساوي يحلّ الباقة ويكسر الرصيد. و`scaleDown`
        // يحلّ الثلاثة معاً: كلٌّ يتقلّص بقدر حاجته ويبقى مقروءاً
        // كاملاً — واسم باقةٍ ناقصٌ لا يُعرف صاحبه.
        Copyable.field(
          copy,
          onBrandSurface: true,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              textDirection: ui.TextDirection.ltr,
              style: AppType.statValue(color: color ?? AppColors.onBrand)
                  .copyWith(fontSize: valueSize),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
            ),
          ),
        ),
        const SizedBox(height: 3),
        // والتسمية مثله: تصغر ولا تُقصّ (المالك ١٠ ديسمبر: «صلحهن» — «الباقة · 45,...» على ٣٢٠ بخطّ ١٫٢؛ سعرٌ ناقص لا يُقرأ).
        Copyable.field(
          labelCopy ?? copy,
          onBrandSurface: true,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              style: AppType.muted(color: AppColors.onBrandSecondary),
              maxLines: 1,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }

  /// المتبقّي: الرقم الكبير والتسمية تحته في البلاطة، ونصّه سطراً واحداً
  /// للنسخ. محسوبٌ من `parsedExpiration` — لا من `remainingDays` (SAS4
  /// يقرّب لأعلى فيعطي 31 لباقة 30).
  static _Remaining _remaining(Subscriber sub, {DateTime? now}) {
    final exp = sub.parsedExpiration;
    if (exp == null) return (big: '—', small: tl('الأيام المتبقية'), text: '—');
    final diff = exp.difference(now ?? DateTime.now());
    if (diff.isNegative) return (big: '0', small: tl('منتهي'), text: tl('منتهي'));
    final d = diff.inDays;
    final h = diff.inHours.remainder(24);
    final m = diff.inMinutes.remainder(60);
    if (d > 0) {
      return (big: arDays(d), small: tl('{0}س {1}د', [h, m]), text: tl('{0} {1}س {2}د', [arDays(d), h, m]));
    }
    if (h > 0) return (big: tl('{0}س', [h]), small: tl('{0}د', [m]), text: tl('{0}س {1}د', [h, m]));
    return (big: tl('{0}د', [m]), small: tl('أقل من ساعة'), text: tl('{0}د', [m]));
  }

  // ───────── الهاتف ─────────

  Widget _phoneRow(BuildContext context, String phone) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.onBrandFill1,
        borderRadius: BorderRadius.circular(R.icon),
      ),
      child: Row(
        children: [
          // 🐛 كانت `Icon` صامتةً بلا `onTap`: تبدو زرّاً ولا تفعل شيئاً.
          // (طلب المستخدم ٢٠٢٦-١٠-٠٥: «هذا الزرّ مفروض يتفعّل الاتصال»)
          _OnBrandIcon(
            icon: Icons.call_rounded,
            size: 17,
            onTap: () => _call(context, phone),
          ),
          const SizedBox(width: 10),
          // «رقم الإرسال» (١٠ ديسمبر — المالك: «حتى يعرف من الرقم اللي يرسل له ومن الرقم اللي متجاهل النظام»): الرسائل للثاني ⇒ رقمه
          // بالشركة «متجاهَل» (وسمٌ هادئ على سطح البطاقة، بسطرٍ واحد لا يُقصّ)
          if (_sendsToSecond) ...[
            _OnBrandTag(key: const ValueKey('hero-phone-ignored'), text: tl('متجاهَل')),
            const SizedBox(width: 8),
          ],
          Expanded(
            // النقر يتّصل والضغط المطوّل ينسخ — لا يتزاحمان.
            child: Copyable.field(
              _phoneField(phone),
              onBrandSurface: true,
              child: InkWell(
                onTap: () => _call(context, phone),
                // أربع أيقوناتٍ تجاوره الآن (الاتصال والنسخ والواتساب ورمز تطبيق MyServices — ١٠ ديسمبر): الرقم لا يُقصّ بل يصغر حين لا
                // يتّسع (٣٢٠ بخطّ ١٫٢) — كقيم «ثانٍ/تلغرام» تحته: رقمٌ ناقص أسوأ من رقمٍ أصغر. عند النسخ (يسار الصفّ) كما كان.
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerEnd,
                    child: Text(
                      phone,
                      textDirection: ui.TextDirection.ltr,
                      maxLines: 1,
                      style: AppType.body(color: AppColors.onBrand)
                          .copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
            ),
          ),
          _OnBrandIcon(
            icon: Icons.content_copy_rounded,
            size: 16,
            onTap: () =>
                copyToClipboard(context, localPhone(phone), label: tl('الرقم')),
          ),
          const SizedBox(width: 12),
          _OnBrandIcon(
            icon: Icons.chat_rounded,
            size: 17,
            color: AppColors.onBrandMint,
            onTap: () => _openUri(
              context,
              Uri.parse(
                  'https://wa.me/${waPhone(phone)}'),
            ),
          ),
          // «حالة تطبيق المشترك» (١٠ ديسمبر): هاتفٌ ونقطة الحال بجانب قنوات الوصول إليه — النقرة تُظهر النصّ. «كل الشركات» (١١ ديسمبر —
          // الدفعة هـ): صفّ شركةٍ بمفتاحها من لقطة شركته هو.
          AppStatusIcon(idx: sub.idx, companyKey: sub.companyKey, padding: const EdgeInsetsDirectional.only(start: 12)),
        ],
      ),
    );
  }

  // ───────── أرقام تواصل إضافيّة ─────────
  //
  // المالك ١٤ نوفمبر: «الرقم الثاني ومعرف التلي كرام يظهرهن هنا وي كارت». حبّةٌ بشكل حبّة الهاتف لكلّ رقمٍ قائم: الاتصال يميناً،
  // ثمّ تسميةٌ قصيرة («ثانٍ» / «تلغرام»)، والقيمة عند النسخ، وأيقونة تطبيقها يساراً (واتساب نعناعيّ، تلغرام أزرقه). القيمة لا تُقصّ:
  // تصغر حين لا تتّسع (٣٢٠ بخطّ ١٫٢، أو معرّفٌ طويل) — رقمٌ ناقص أسوأ من رقمٍ أصغر.

  String get _wa2 => contacts?.waPhone2?.trim() ?? '';
  String get _tg => contacts?.tgContact?.trim() ?? '';
  String get _addr => contacts?.addressText?.trim() ?? '';

  /// «رقم الإرسال» الثاني (١٠ ديسمبر): الرسائل التلقائيّة له ورقمه بالشركة متجاهَل.
  bool get _sendsToSecond => _wa2.isNotEmpty && (contacts?.sendToSecond ?? false);

  /// تلغرام المحفوظ رقمٌ لا معرّف (‎@name‎).
  static bool _tgIsPhone(String tg) => RegExp(r'^\+?\d[\d\s-]{6,}$').hasMatch(tg.trim());

  /// أرقام الرابط الدوليّة (wa.me / t.me/+) من أيّ صيغة: ‎07…‎ ⇒ ‎9647…‎، ‎00964…‎ ⇒ ‎964…‎؛ غير المفهوم كما هو.
  static String _intlDigits(String raw) => waPhone(raw);

  static Uri _tgUri(String tg) => _tgIsPhone(tg)
      ? Uri.parse('https://t.me/+${_intlDigits(tg)}')
      : Uri.parse('https://t.me/${tg.replaceFirst(RegExp(r'^@'), '')}');

  Widget _contactPill(
    BuildContext context, {
    required Widget lead,
    required String caption,
    required String value,
    required CopyField field,
    required VoidCallback onCopy,
    required Widget trail,
    VoidCallback? onTapValue,
  }) {
    final captionStyle = AppType.muted(color: AppColors.onBrandSecondary).copyWith(fontSize: 11.5);
    final valueStyle = AppType.body(color: AppColors.onBrand).copyWith(fontSize: 13, fontWeight: FontWeight.w600);
    final scaler = MediaQuery.textScalerOf(context);
    final captionW = _lineWidth(caption, captionStyle, scaler, Directionality.of(context));
    final valueW = _lineWidth(value, valueStyle, scaler, ui.TextDirection.ltr);
    final valueBox = Copyable.field(
      field,
      onBrandSurface: true,
      child: InkWell(
        onTap: onTapValue,
        child: Align(
          // عند النسخ كرقم الهاتف فوقه (يسار الصفّ).
          alignment: AlignmentDirectional.centerEnd,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerEnd,
            child: Text(value, textDirection: ui.TextDirection.ltr, maxLines: 1, style: valueStyle),
          ),
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.onBrandFill1,
        borderRadius: BorderRadius.circular(R.icon),
      ),
      child: Row(
        children: [
          lead,
          const SizedBox(width: 10),
          // ⚠️ التسمية («ثانٍ» / «تلغرام») تُترك حين تضيق: معرّفٌ طويل («@abdulrahman_almousawi_net») كان يصغر إلى نصف حجمه على ٣٢٠
          // بخطّ ١٫٢ (مسح صفحة المشترك ١٠ ديسمبر). أيقونة تطبيقه آخر الصفّ تكفي لتعرّفه؛ والقيمة لا تصغر دون ٠٫٧ ما أمكن.
          Expanded(
            child: WidthSwitch(
              fits: (w) => captionW + Sp.sm + valueW * 0.7 <= w,
              wide: Row(children: [
                Text(caption, maxLines: 1, style: captionStyle),
                const SizedBox(width: Sp.sm),
                Expanded(child: valueBox),
              ]),
              narrow: valueBox,
            ),
          ),
          _OnBrandIcon(icon: Icons.content_copy_rounded, size: 16, onTap: onCopy),
          const SizedBox(width: 12),
          trail,
        ],
      ),
    );
  }

  /// عرض [text] بسطرٍ واحد بخطّه وحجم الخطّ الحاليّ.
  static double _lineWidth(String text, TextStyle style, TextScaler scaler, ui.TextDirection dir) {
    final tp = TextPainter(text: TextSpan(text: text, style: style), textDirection: dir, textScaler: scaler, maxLines: 1)..layout();
    final w = tp.width;
    tp.dispose();
    return w;
  }

  /// واتساب ثانٍ: اتصال · «ثانٍ» · الرقم · نسخ · واتساب — كسطر الهاتف.
  Widget _wa2Row(BuildContext context, String wa2) => _contactPill(
        context,
        lead: _OnBrandIcon(icon: Icons.call_rounded, size: 17, onTap: () => _call(context, wa2)),
        // «رقم الإرسال» (١٠ ديسمبر): التسمية تقولها بدل «ثانٍ»
        caption: _sendsToSecond ? tl('رقم الإرسال') : tl('ثانٍ'),
        value: wa2,
        field: _wa2Field(wa2),
        onTapValue: () => _call(context, wa2),
        onCopy: () => copyToClipboard(context, localPhone(wa2), label: tl('الرقم')),
        trail: _OnBrandIcon(
          icon: Icons.chat_rounded,
          size: 17,
          color: AppColors.onBrandMint,
          onTap: () => _openUri(context, Uri.parse('https://wa.me/${_intlDigits(wa2)}')),
        ),
      );

  /// «الموقع المكتوب»: دبّوس · النصّ ملتفّاً (لا يُقصّ — ٨٠ حرفاً على الأكثر) · نسخ. الضغط المطوّل ينسخه كبقيّة المعلومات.
  Widget _addrRow(BuildContext context, String addr) {
    return Container(
      key: const ValueKey('hero-address-text'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.onBrandFill1,
        borderRadius: BorderRadius.circular(R.icon),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(LucideIcons.mapPin300, size: 16, color: AppColors.onBrandSecondary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Copyable.field(
              _addrField(addr),
              onBrandSurface: true,
              child: Text(addr, style: AppType.body(color: AppColors.onBrand).copyWith(fontSize: 13, fontWeight: FontWeight.w600, height: 1.45)),
            ),
          ),
          const SizedBox(width: 8),
          _OnBrandIcon(icon: Icons.content_copy_rounded, size: 16, onTap: () => copyToClipboard(context, addr, label: tl('الموقع'))),
        ],
      ),
    );
  }

  /// تلغرام: (رقمٌ ⇒ اتصال، معرّفٌ ⇒ «@» ساكنة) · «تلغرام» · القيمة · نسخ · فتح المحادثة بتلغرام.
  Widget _tgRow(BuildContext context, String tg) {
    final phone = _tgIsPhone(tg);
    void open() => _openUri(context, _tgUri(tg));
    return _contactPill(
      context,
      lead: phone
          ? _OnBrandIcon(icon: Icons.call_rounded, size: 17, onTap: () => _call(context, tg))
          : const Icon(LucideIcons.atSign300, size: 16, color: AppColors.onBrandSecondary),
      caption: tl('تلغرام'),
      value: tg,
      field: _tgField(tg),
      onTapValue: open,
      onCopy: () => copyToClipboard(context, phone ? localPhone(tg) : tg, label: phone ? tl('الرقم') : tl('المعرّف')),
      trail: _OnBrandIcon(icon: ChannelIcons.telegram, size: 16, color: AppColors.channelTelegram, onTap: open),
    );
  }

  // ───────── التذييل ─────────

  Widget _footer() {
    final parent = sub.parentUsername?.trim();
    final exp = sub.parsedExpiration;
    final style = AppType.muted(color: AppColors.onBrandSecondary).copyWith(fontSize: 11.5);
    // «حالة تطبيق المشترك» لمن لا هاتف له (فلا سطر هاتف) — قبل التاريخ.
    final appIcon = sub.displayPhone.isEmpty
        ? AppStatusIcon(idx: sub.idx, companyKey: sub.companyKey, size: 15, padding: const EdgeInsetsDirectional.only(end: Sp.sm))
        : null;
    final date = exp == null
        ? null
        : Copyable.field(
            _expiryField(exp),
            onBrandSurface: true,
            child: Text(_dateTimeText(exp), textDirection: ui.TextDirection.ltr, style: style),
          );
    // بلا مدير أب (المشتركون تحت الأدمن الأعلى — الشائع): التاريخ عند الطرف كما كان.
    if (parent == null || parent.isEmpty) {
      return Row(children: [const Spacer(), if (appIcon != null) appIcon, if (date != null) date]);
    }
    // ⚠️ اسم المدير لا يُقصّ (المالك ١٠ ديسمبر: «صلحهن» — «تابع إلى admin...» على ٣٢٠ بخطّ ١٫٢).
    //
    // كان `Expanded` بسطرٍ واحد و«…»: يأخذ ما بقي بعد التاريخ، فإن لم يكفِ قُصّ. الآن [OverflowBar]: المدير والتاريخ بسطرٍ واحد
    // (المدير عند البداية والتاريخ عند الطرف — كما كان) متى اتّسعا معاً، وإلّا سطران: المدير كاملاً ثمّ التاريخ تحته. واسمٌ أطول
    // من السطر كلّه يلتفّ سطرين ولا يُقصّ.
    return OverflowBar(
      alignment: MainAxisAlignment.spaceBetween,
      overflowAlignment: OverflowBarAlignment.start,
      overflowSpacing: 4,
      children: [
        Row(
          key: const ValueKey('hero-parent'),
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.shield_rounded, size: 15, color: AppColors.onBrandSecondary),
            const SizedBox(width: 6),
            Flexible(
              child: Copyable.field(
                _parentField(parent),
                onBrandSurface: true,
                child: Text(
                  ProviderService.parentIsZone ? tl('الزون {0}', [parent]) : tl('تابع إلى {0}', [parent]),
                  style: style,
                  maxLines: 2,
                ),
              ),
            ),
            // فاصلٌ عن التاريخ حين يجاوره بالسطر نفسه
            const SizedBox(width: Sp.sm),
          ],
        ),
        if (appIcon != null || date != null)
          Row(mainAxisSize: MainAxisSize.min, children: [if (appIcon != null) appIcon, if (date != null) date]),
      ],
    );
  }

  static Future<void> _openUri(BuildContext ctx, Uri uri) async {
    if (!await canLaunchUrl(uri)) {
      if (!ctx.mounted) return;
      showSheetSnack(ctx, tl('لا يمكن فتح الرابط'), isError: true);
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// اتّصالٌ بالرقم **المحلّي** — ‏`07…` لا `9647…`.
  ///
  /// ⚠️ **بلا `canLaunchUrl`.**
  ///
  /// 🐛 `ios/Runner/Info.plist` لا يحمل `LSApplicationQueriesSchemes`،
  /// فقد يُرجع الفحص `false` لـ`tel:` على الآيفون والهاتف قادرٌ على
  /// الاتصال — فتظهر «لا يمكن فتح الرابط» كذباً. نُنادي الفتح مباشرةً
  /// ونُبلّغ عن فشله هو، لا عن فشل فحصٍ سابقٍ له.
  /// (`docs/subscriber-phone-call-prompt.md` §٢ و§٤-٧)
  static Future<void> _call(BuildContext ctx, String phone) async {
    final n = localPhone(phone);
    if (n.isEmpty) return;
    var ok = false;
    try {
      ok = await launchUrl(
        Uri.parse('tel:$n'),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      ok = false;
    }
    if (ok || !ctx.mounted) return;
    showSheetSnack(ctx, tl('لا يمكن فتح الرابط'), isError: true);
  }
}

/// المتبقّي بأجزائه: [big] رقم البلاطة، [small] تسميتها، [text] سطره.
typedef _Remaining = ({String big, String small, String text});

/// أيقونة تفاعليّة فوق البطاقة الداكنة — بلا خلفيّة، بلون أبيض شفّاف
/// كما في المخطّط (لا كبسولة دائريّة كالنسخة السابقة).
class _OnBrandIcon extends StatelessWidget {
  const _OnBrandIcon({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 16,
    this.color,
  });
  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return InkResponse(
      onTap: onTap,
      radius: 18,
      child: Icon(icon, size: size, color: color ?? AppColors.onBrandSecondary),
    );
  }
}

/// نقاط كلمة السرّ + عين الإظهار + النسخ. النسخ يعمل والباس مخفي.
/// `letterSpacing: 2.7` مطلوب وإلّا التصقت النقاط (المخطّط: 0.2em).
///
/// الإظهار عند الشاشة ([visible] + [onToggle]) لا هنا: «نسخ كلّ المعلومات»
/// يضمّ كلمة السرّ حين تظهر وحدها، فيحتاج أن يعرف حالها.
class _HeroPassword extends StatelessWidget {
  const _HeroPassword({
    required this.password,
    required this.visible,
    required this.onToggle,
  });
  final String password;
  final bool visible;
  final VoidCallback onToggle;

  static double _width(({TextStyle base, TextScaler scaler, ui.TextDirection dir}) fit, String text, TextStyle style) {
    final tp = TextPainter(text: TextSpan(text: text, style: fit.base.merge(style)), textDirection: fit.dir, textScaler: fit.scaler, maxLines: 1)
      ..layout();
    final w = tp.width;
    tp.dispose();
    return w;
  }

  @override
  Widget build(BuildContext context) {
    final shown = visible ? password : '•' * password.length.clamp(4, 12);
    final style = visible
        ? AppType.body(color: AppColors.onBrandStrong).copyWith(fontSize: 13, fontWeight: FontWeight.w600)
        : AppType.password(color: AppColors.onBrandStrong);
    final fit = (base: DefaultTextStyle.of(context).style, scaler: MediaQuery.textScalerOf(context), dir: Directionality.of(context));
    return Row(
      children: [
        Flexible(
          // الضغط المطوّل كأيقونة النسخ: ينسخها مخفيّةً أيضاً — من يملك
          // مفتاح عرضها يملك نسخها، والإشعار لا يكشفها.
          child: Copyable.field(
            _SubscriberHero._passwordField(password),
            onBrandSurface: true,
            // تصغر ولا تُبتر؛ والنقاط أربعٌ حين لا تتّسع ولو مصغَّرةً (بعرض ٣٢٠/٣٦٠ كانت «•••…» — النقاط قناعٌ لا طول)
            child: WidthSwitch(
              fits: (w) => visible || _HeroPassword._width(fit, shown, style) * FitLine.defaultMinScale <= w,
              wide: FitLine(
                child: Text(shown, textDirection: ui.TextDirection.ltr, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              narrow: FitLine(
                child: Text('••••', textDirection: ui.TextDirection.ltr, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        _OnBrandIcon(
          icon: visible
              ? Icons.visibility_off_rounded
              : Icons.visibility_rounded,
          size: 17,
          onTap: onToggle,
        ),
        const SizedBox(width: 10),
        _OnBrandIcon(
          icon: Icons.content_copy_rounded,
          size: 17,
          onTap: () =>
              copyToClipboard(context, password, label: tl('كلمة المرور')),
        ),
      ],
    );
  }
}

/// وسمٌ صغير على سطح بطاقة الهويّة (أخضر العلامة) — «متجاهَل» بسطر الهاتف حين «رقم الإرسال» الثاني (١٠ ديسمبر). بسطرٍ واحد لا يُقصّ.
class _OnBrandTag extends StatelessWidget {
  const _OnBrandTag({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tl('رقمه بالشركة — الرسائل التلقائيّة لا تذهب له'),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(color: AppColors.onBrandFill2, borderRadius: BorderRadius.circular(R.pill)),
          child: Text(
            text,
            maxLines: 1,
            softWrap: false,
            style: AppType.muted(color: AppColors.onBrandStrong).copyWith(fontSize: 10.5, fontWeight: FontWeight.w600, height: 1.3),
          ),
        ),
      );
}

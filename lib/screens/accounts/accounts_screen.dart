
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/auth_api.dart';
import '../../api/company_route.dart';
import '../../api/managers_api.dart';
import '../../services/active_company.dart';
import '../../services/auth_storage.dart';
import '../../services/company_creds_store.dart';
import '../../services/fcm_service.dart';
import '../../services/permissions_service.dart';
import '../../services/provider_service.dart';
import '../../services/saved_profiles_store.dart';
import '../../services/session_manager.dart';
import '../../theme/colors.dart';
import '../main_shell.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../core/platform/store_policy.dart';
import '../../core/util/error_text.dart';
import '../../widgets/merged_section.dart';
import '../../widgets/sas_captcha_sheet.dart';
import '../account/my_devices_screen.dart';
import '../desktop/desk_widgets.dart';
import 'typed_login_sheet.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// شاشة "الصفحات" — التبديل السريع بين حسابات المدراء الفرعيّين
/// (2026-08-26). طلب المستخدم:
///
/// > "قسم الصفحات — يجلب المدراء وباسورداتهم، هم موجودين أصلاً. يُضاف
///   فوق بصف الإعدادات بحيث المدير يقدر ينتقل بين الصفحات بدون تسجيل
///   دخول."
///
/// **كيف تعمل**:
/// 1. تعرض قائمة المدراء الفرعيّين تحت الأدمن الحاليّ (ManagersApi.listFull)
/// 2. لكل واحد: card فيه اسم + username + زر "دخول"
/// 3. الضغط على دخول → يجيب password من الـbackend (المخزَّن في
///    whatsapp_sessions.admin_password_encrypted) → يحفظ الحساب الحاليّ
///    في SavedProfilesStore (للعودة السريعة) → يسجّل دخول بحساب المدير
///    الفرعي → يفتح MainShell جديد.
/// 4. الأدمن الأصلي يقدر يعود بضغطة واحدة من شاشة الدخول (chip محفوظ).
///
/// **صلاحيّة**: `managers.edit` — لا `managers.view`.
///
/// 🐛 ٢٠٢٦-١٠-٠٤: التبديل يجلب كلمة سرّ المدير الفرعيّ ويُسجّل الدخول
/// بها، و**رؤية** كلمة السرّ محكومةٌ بـ`managers.edit`. فكان الأضعف
/// حرساً هو الأقوى أثراً.
class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});

  /// من يملك «الصفحات»: `managers.edit` (الساس)، أو **صاحب حساب ايرث لنك** (لا موظّفه) — حساباته التابعة صفحاته (٦ ديسمبر —
  /// المالك: «ايرث لنك يقدر يتنقل بين المدراء اللي جوا»). قدرات ايرث لنك المعياريّة `managers.*` كلّها false (لا مدراء ساس هناك)،
  /// فكان صاحب الحساب بلا سهم تنقّل. والخادم يحرس الشيء نفسه (موظّف ايرث لنك ⇒ OWNER_ONLY).
  static bool get allowed => Perms.has('managers.edit') || (ProviderService.isEarthlink && !Perms.isEmployee);

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  bool _loading = true;
  String? _error;
  List<_AccountRow> _rows = const [];
  String? _currentUsername;

  /// حساب "الأصلي" — يظهر لو الأدمن الرئيسي انتقل لحساب فرعي.
  /// null لو ما فيه انتقال جارٍ (الأدمن دخل مباشرة).
  ({String username, String password, String displayName})? _original;
  final Set<int> _switching = {};
  bool _returningToOriginal = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    // الاسم الحاليّ حتى نميّزه في القائمة.
    _currentUsername = await AuthStorage.readAdminUsername();
    // الحساب الأصلي (لو الأدمن انتقل من super-admin لفرعي، نخزّن هوّيته
    // للعودة السريعة). null لو ما فيه انتقال جارٍ. أيضاً null لو الحاليّ
    // نفسه هو الأصلي (رجعنا بالفعل).
    // ٣.٠.٦: ومن شركة الجلسة وحدها — بعد «تبديل الشركة» لا يظهر هنا مدير
    // الشركة السابقة ([SavedProfilesStore.originalFor]).
    final orig =
        await SavedProfilesStore.originalFor(await AuthStorage.readSasUrl() ?? '');
    if (orig != null && orig.username != _currentUsername) {
      _original = orig;
    } else {
      _original = null;
      // نظّف إن كنّا رجعنا للأصلي طبيعياً
      if (orig != null) await SavedProfilesStore.clearOriginal();
    }
    // جلب كل المدراء (نجرّب page=1 count=200 حتى نغطّي الحسابات).
    // قد يفشل للفرعي (ما عنده مدراء تحته) — نعرض قائمة فاضية + return only.
    try {
      // «الصفحات» = المدراء الفرعيّون تحت الجلسة المفتوحة — لها صراحةً («كل الشركات»، مراجعة 179): شريط الحاسبة يفتحها داخل الجزء
      // الظاهر، فكان قسم «المدراء» الموجَّه لشركةٍ أخرى يعطيها مدراء تلك الشركة (وكلمات سرّهم) كأنّهم صفحات المفتوحة.
      final res = await CompanyRoute.runOpen(() => ManagersApi.listFull(
            page: 1,
            count: 200,
            sortBy: 'username',
            direction: 'asc',
          ));
      final rows = res.rows
          .map((m) => _AccountRow(
                id: m.id,
                username: m.username,
                fullName: m.fullName,
                isActive: m.isActive,
              ))
          .toList();
      if (!mounted) return;
      setState(() {
        _rows = rows;
        // ساس الشركة لم يُجب (٢٩ نوفمبر): رسالة الخادم وزرّ «إعادة المحاولة» — لا قائمةٌ فارغة كأنّ لا صفحات. وغيره (المدير
        // الفرعيّ بلا مدراء تحته، الصلاحيّة) قائمةٌ فارغة كما كان. وداخل حسابٍ فرعيّ (_original) لا خطأ، كالفشل أدناه.
        _error = rows.isEmpty && res.error != null && _original == null ? res.error : null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _rows = const [];
        _error = _original == null ? humanError(e) : null;
        _loading = false;
      });
    }
  }

  /// [confirmed]: إعادةٌ بعد إفراغ خانة جهاز ([showDeviceLimitSheet]) — وافق عليها المدير سلفاً.
  Future<void> _switchTo(_AccountRow row, {bool confirmed = false}) async {
    // منع التبديل للحساب نفسه.
    if (row.username == _currentUsername) {
      _snack(tl('أنت الآن مسجّل دخول بهذا الحساب'), error: true);
      return;
    }
    // تأكيد
    final bool? ok = confirmed ? true : await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          tl('تبديل الحساب'),
          style: TextStyle(fontFamily: AppType.family, fontWeight: FontWeight.w700),
        ),
        content: Text(
          tl('سيتمّ تسجيل دخول بحساب "{0}". الحساب الحاليّ يُحفظ في شاشة الدخول للعودة السريعة.', [row.username]),
          style: TextStyle(fontFamily: AppType.family, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tl('إلغاء'), style: TextStyle(fontFamily: AppType.family)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.brand),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tl('تبديل'),
                style: TextStyle(
                    fontFamily: AppType.family, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _switching.add(row.id));
    try {
      // 1) اجلب كلمة السر للفرعي
      final pw = await CompanyRoute.runOpen(() => ManagersApi.fetchPassword(row.id));
      if (!mounted) return;
      // ايرث لنك (٦ ديسمبر): يوزر الدخول من الخادم (admin@<اسم الحساب التابع> غالباً) لا اسم الحساب بالقائمة. ولم يفتح صاحبه
      // التطبيق (NO_STORED_PASSWORD) ⇒ يكتب المالك كلمة سرّه مرّةً — والدخول نفسه يخزّنها، فالمرّة القادمة بلا كلمة. الساس كما كان.
      var loginUser = pw.username ?? row.username;
      var loginPw = pw.password;
      var typed = false;
      if (loginPw == null) {
        if (pw.code != 'NO_STORED_PASSWORD') {
          _snack(pw.message ?? tl('تعذّر جلب كلمة المرور'), error: true);
          return;
        }
        final t = await showTypedLoginSheet(context,
            name: row.username,
            username: loginUser,
            note: tl('لم يفتح صاحب هذا الحساب التطبيق بعد — اكتب كلمة سرّه مرّةً واحدة.'));
        if (t == null || !mounted) return;
        loginUser = t.username;
        loginPw = t.password;
        typed = true;
      }
      // Pro البند ٤ ③: نفس ساس الجلسة الحاليّة — بدونه يذهب للأصل.
      final sasUrl = await AuthStorage.readSasUrl();
      if (!mounted) return;
      // 2) قبل ما نبدّل — احفظ الحساب الحاليّ كـ"الأصلي" حتى نقدر نرجع.
      //    كلمة سرّه من كلمات هذه الشركة (CompanyCredsStore: ساس+يوزر، تُكتب
      //    مع كلّ دخول)، وإلّا من الحسابات المحفوظة — مفتاحها اليوزر وحده، فقد
      //    يحمل يوزرٌ بالاسم نفسه كلمة سرّ شركةٍ أخرى. لو غير موجود لسبب ما،
      //    نتخطّى — الأدمن ما راح يشوف زر رجوع لكن العمل يكمل عادي.
      if (_currentUsername != null && _original == null) {
        try {
          var plain =
              await CompanyCredsStore.passwordFor(sasUrl ?? '', _currentUsername!);
          if (plain == null) {
            final saved = await SavedProfilesStore.list();
            final me =
                saved.where((p) => p.username == _currentUsername).firstOrNull;
            if (me != null) {
              plain = await SavedProfilesStore.decrypt(me.encryptedPassword);
            }
          }
          if (plain != null) {
            final displayName =
                await AuthStorage.readDisplayName() ?? _currentUsername!;
            await SavedProfilesStore.setOriginal(
              username: _currentUsername!,
              plainPassword: plain,
              displayName: displayName,
              sasUrl: sasUrl ?? '',
            );
          }
        } catch (_) {/* best-effort */}
      }
      if (!mounted) return;
      // 3) اسجّل دخول بالحساب الجديد
      var res = await SasCaptchaLogin.login(
        context,
        username: loginUser,
        password: loginPw,
        sasUrl: sasUrl,
      );
      if (!mounted) return;
      // ايرث لنك: الكلمة المخزّنة رُفضت (غيّرها صاحبها لدى ايرث لنك) ⇒ تُطلب الحاليّة مرّةً بدل «فشل» بلا مخرج.
      if (res is LoginFailure && res.rejected && !typed && pw.username != null) {
        final t = await showTypedLoginSheet(context,
            name: row.username,
            username: loginUser,
            note: tl('كلمة السرّ المحفوظة لهذا الحساب لم تعد صحيحة — اكتب كلمة سرّه الحاليّة.'));
        if (t == null || !mounted) return;
        loginUser = t.username;
        loginPw = t.password;
        res = await SasCaptchaLogin.login(context, username: loginUser, password: loginPw, sasUrl: sasUrl);
        if (!mounted) return;
      }
      switch (res) {
        case LoginSuccess(
            :final token,
            :final adminId,
            :final adminUsername,
            :final displayName,
            :final expiresAt,
            :final isSuperAdmin,
            :final canAccessManagers,
            :final canAccessPackages,
            :final isEmployee,
            :final canonicalPermissions,
          ):
          // الشركة قبل المسح — المدير الفرعيّ في الساس نفسه فيرث اسمها.
          final prevCompany = ActiveCompany.current;
          // مزوّد الجلسة (ايرث لنك؟) قبل المسح — الحساب التابع/الأصل من الشركة نفسها (٦ ديسمبر).
          final wasEl = ProviderService.isEarthlink;
          // 3) امسح الجلسة الحاليّة (بدون مسح الملفّات المحفوظة).
          await SessionManager.clearAllSessionData(
            unregisterFcm: false,
            clearAuth: false,
          );
          // 4) خزّن الجديد
          await AuthStorage.saveSession(
            token: token,
            adminId: adminId,
            adminUsername: adminUsername,
            displayName: displayName,
            autoLogin: true,
            tokenExpiry: expiresAt,
            isSuperAdmin: isSuperAdmin,
            canAccessManagers: canAccessManagers,
            canAccessPackages: canAccessPackages,
            isEmployee: isEmployee,
            sasUrl: sasUrl,
          );
          // شريط الشركة أعلى الواجهة: الشركة نفسها بيوزر المدير الفرعيّ.
          await ActiveCompany.saveFromLogin(
            sasUrl: sasUrl ?? '',
            adminId: adminId,
            loginUsername: loginUser,
            adminUsername: adminUsername,
            isEmployee: isEmployee,
            previous: prevCompany,
          );
          // 5) أضف الحساب الجديد للملفّات المحفوظة (حتى يظهر chip
          //    لاحقاً)، والحساب السابق موجود سلفاً لأنّه سجّل دخول من
          //    نفس هذا الجهاز.
          await SavedProfilesStore.upsert(
            username: loginUser,
            plainPassword: loginPw,
            displayName: displayName.isNotEmpty ? displayName : row.username,
          );
          // 6) جدّد الصلاحيّات ثم افتح MainShell جديد
          if (isEmployee) {
            final okPerms = await PermissionsService.refreshFromBackend();
            if (!mounted) return;
            if (!okPerms) await PermissionsService.clear();
          } else {
            // Pro: المدير الفرعيّ المُبدَّل إليه — اضبط قدراته المعياريّة من
            // الساس (وإلّا بقي كامل الصلاحيّات بعد مسح الجلسة).
            await PermissionsService.setManagerCapabilities(
              isSuperAdmin: isSuperAdmin,
              canonical: canonicalPermissions,
            );
            if (!mounted) return;
          }
          // المسح أعلاه يمحو المزوّد، و«الصفحات» لم تكن تعيده (كان مسار الساس وحده: المزوّد فارغ أصلاً) ⇒ الحساب التابع لايرث لنك
          // يُبنى بشاشات الساس. يُضبط فوراً (لا لحظة بشاشات الساس)، ثمّ يُؤكَّد من `/api/auth/me` كالدخول العاديّ (SasLoginFlow).
          if (wasEl) await ProviderService.setProvider('earthlink');
          // ignore: unawaited_futures
          ProviderService.refreshFromBackend();
          // ignore: unawaited_futures
          FcmService.initAfterLogin();
          if (!mounted) return;
          Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const MainShell()),
            (route) => false,
          );
        case final LoginFailure f:
          // حدّ الأجهزة: نافذة «إدارة أجهزتي» بدل رسالةٍ عابرة — وبعد إفراغ خانةٍ يُعاد التبديل نفسه.
          if (f.isDeviceLimit) {
            if (await showDeviceLimitSheet(context, message: f.message) && mounted) {
              setState(() => _switching.remove(row.id));
              await _switchTo(row, confirmed: true);
            }
            return;
          }
          if (f.message.isNotEmpty) _snack(f.message, error: true); // فارغة = أُغلقت نافذة رمز الصورة
      }
    } catch (e) {
      if (mounted) _snack(tl('فشل التبديل: {0}', [e]), error: true);
    } finally {
      if (mounted) setState(() => _switching.remove(row.id));
    }
  }

  /// 2026-08-26: العودة للحساب الأصلي. يستدعي login بالمرجع المحفوظ في
  /// SavedProfilesStore.readOriginal() ثم يمسحه. الأدمن يرجع بضغطة واحدة.
  Future<void> _returnToOriginal() async {
    final orig = _original;
    if (orig == null) return;
    setState(() => _returningToOriginal = true);
    try {
      final sasUrl = await AuthStorage.readSasUrl();
      if (!mounted) return;
      final res = await SasCaptchaLogin.login(
        context,
        username: orig.username,
        password: orig.password,
        sasUrl: sasUrl,
      );
      if (!mounted) return;
      switch (res) {
        case LoginSuccess(
            :final token,
            :final adminId,
            :final adminUsername,
            :final displayName,
            :final expiresAt,
            :final isSuperAdmin,
            :final canAccessManagers,
            :final canAccessPackages,
            :final isEmployee,
            :final canonicalPermissions,
          ):
          final prevCompany = ActiveCompany.current;
          // مزوّد الجلسة (ايرث لنك؟) قبل المسح — الحساب التابع/الأصل من الشركة نفسها (٦ ديسمبر).
          final wasEl = ProviderService.isEarthlink;
          await SessionManager.clearAllSessionData(
            unregisterFcm: false,
            clearAuth: false,
          );
          await AuthStorage.saveSession(
            token: token,
            adminId: adminId,
            adminUsername: adminUsername,
            displayName: displayName,
            autoLogin: true,
            tokenExpiry: expiresAt,
            isSuperAdmin: isSuperAdmin,
            canAccessManagers: canAccessManagers,
            canAccessPackages: canAccessPackages,
            isEmployee: isEmployee,
            sasUrl: sasUrl,
          );
          // شريط الشركة: الشركة نفسها بيوزر الحساب الأصليّ.
          await ActiveCompany.saveFromLogin(
            sasUrl: sasUrl ?? '',
            adminId: adminId,
            loginUsername: orig.username,
            adminUsername: adminUsername,
            isEmployee: isEmployee,
            previous: prevCompany,
          );
          // نظّف مرجع الأصلي — رجعنا فعلاً.
          await SavedProfilesStore.clearOriginal();
          if (isEmployee) {
            final okPerms = await PermissionsService.refreshFromBackend();
            if (!mounted) return;
            if (!okPerms) await PermissionsService.clear();
          } else {
            // Pro: المدير الفرعيّ المُبدَّل إليه — اضبط قدراته المعياريّة من
            // الساس (وإلّا بقي كامل الصلاحيّات بعد مسح الجلسة).
            await PermissionsService.setManagerCapabilities(
              isSuperAdmin: isSuperAdmin,
              canonical: canonicalPermissions,
            );
            if (!mounted) return;
          }
          // المسح أعلاه يمحو المزوّد، و«الصفحات» لم تكن تعيده (كان مسار الساس وحده: المزوّد فارغ أصلاً) ⇒ الحساب التابع لايرث لنك
          // يُبنى بشاشات الساس. يُضبط فوراً (لا لحظة بشاشات الساس)، ثمّ يُؤكَّد من `/api/auth/me` كالدخول العاديّ (SasLoginFlow).
          if (wasEl) await ProviderService.setProvider('earthlink');
          // ignore: unawaited_futures
          ProviderService.refreshFromBackend();
          // ignore: unawaited_futures
          FcmService.initAfterLogin();
          if (!mounted) return;
          Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const MainShell()),
            (route) => false,
          );
        case final LoginFailure f:
          if (f.isDeviceLimit) {
            if (await showDeviceLimitSheet(context, message: f.message) && mounted) {
              setState(() => _returningToOriginal = false);
              await _returnToOriginal();
            }
            return;
          }
          if (f.message.isNotEmpty) _snack(f.message, error: true); // فارغة = أُغلقت نافذة رمز الصورة
      }
    } catch (e) {
      if (mounted) _snack(tl('فشلت العودة: {0}', [e]), error: true);
    } finally {
      if (mounted) setState(() => _returningToOriginal = false);
    }
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    msg = StorePolicy.storeSafe(msg); // آيفون: بلا «رقِّ باقتك» في رسائل الخادم
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: TextStyle(fontFamily: AppType.family)),
      backgroundColor: error ? AppColors.error : AppColors.brand,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.sm)),
      duration: const Duration(seconds: 3),
    ));
  }

  /// صفحةٌ للشركة المفتوحة وحدها ([OpenCompanyScope]) — ما تحتها لا يتبع قسماً ظاهراً لشركةٍ أخرى.
  @override
  Widget build(BuildContext context) => OpenCompanyScope(child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    Theme.of(context); // theme-dep
    // ⚠️ حارسٌ ثانٍ في الشاشة لا في مدخلها وحده: مدخلٌ يُضاف غداً
    // (إشعارٌ أو رابطٌ عميق) لا يعرف أن يفحص.
    if (!AccountsScreen.allowed) {
      return Scaffold(
        backgroundColor: AppColors.bg,
        appBar: deskPageBar(
          context,
          mobile: AppBar(
            backgroundColor: AppColors.appBar,
            elevation: 0,
            scrolledUnderElevation: 0,
            title: Text('accounts.title'.tr(), style: AppType.cardTitleBold()),
          ),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(Sp.xl),
            child: Text(
              'accounts.need_edit'.tr(),
              textAlign: TextAlign.center,
              style: AppType.body(color: AppColors.textMid),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            tl('الصفحات'),
            style: TextStyle(
              fontFamily: AppType.family,
              fontSize: 16, height: 1.3,
              fontWeight: FontWeight.w700,
            ),
          ),
          iconTheme: IconThemeData(color: AppColors.textHi),
        ),
      ),
      body: SafeArea(
        child: _loading
            ? const LookLoading(child: Center(child: CircularProgressIndicator()))
            : (_error != null && _original == null)
                ? _errorState()
                : RefreshIndicator(
                    onRefresh: _load,
                    color: AppColors.brand,
                    child: ListView(
                      padding: EdgeInsets.only(
                          bottom: MediaQuery.paddingOf(context).bottom + 32),
                      children: [
                        _compactHeader(),
                        // 2026-08-26: بطاقة "العودة للحساب الأصلي" —
                        // تظهر أول شي لمّا يكون فيه انتقال جارٍ.
                        if (_original != null) _originalTile(_original!),
                        if (_rows.isEmpty && _original == null)
                          Padding(
                            padding: const EdgeInsets.only(top: 48),
                            child: _emptyState(),
                          )
                        else if (_rows.isEmpty && _original != null)
                          Padding(
                            padding: const EdgeInsets.all(20),
                            child: Text(
                              tl('لا يوجد مدراء تحت هذا الحساب — استعمل زر "العودة" أعلاه للرجوع للحساب الأصلي.'),
                              style: TextStyle(
                                fontFamily: AppType.family,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: AppColors.textMid,
                                height: 1.5,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          )
                        else
                          for (final r in _rows) _accountTile(r),
                      ],
                    ),
                  ),
      ),
    );
  }

  Widget _compactHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        // امتدادٌ للرأس فبلونه: «زجاجي» لوحٌ شفّاف كالشريط فوقه (كان أبيض صلباً يقطع الشفق)؛ أساسي ومودرن الأبيض نفسه
        color: AppColors.appBar,
        border: Border(
          bottom: BorderSide(color: AppColors.border, width: 0.5),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.brandSoftBg,
              borderRadius: BorderRadius.circular(R.sm),
            ),
            alignment: Alignment.center,
            child: Icon(LucideIcons.repeat2300, size: 18, color: AppColors.brand),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tl('التبديل السريع'),
                  style: TextStyle(
                    fontFamily: AppType.family,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textHi,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  tl('اضغط "دخول" لتسجيل الدخول بحساب مدير آخر بلا كتابة كلمة المرور.'),
                  style: TextStyle(
                    fontFamily: AppType.family,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textMid,
                    height: 1.4,
                  ),
                  maxLines: 2,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 2026-08-26: bar بارز للعودة للحساب الأصلي. لون brand بارز حتى
  /// المدير يشوفه فوراً — دخل بلا قصد لحساب فرعي والحل بضغطة واحدة.
  Widget _originalTile(
      ({String username, String password, String displayName}) orig) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppColors.brand,
            AppColors.brandSoftBorder,
          ],
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ),
        borderRadius: BorderRadius.circular(R.icon),
        boxShadow: [
          BoxShadow(
            color: AppColors.brandSoftBorder,
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(R.icon),
          onTap: _returningToOriginal ? null : _returnToOriginal,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.onBrand.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(R.md),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    LucideIcons.arrowLeftToLine300,
                    color: AppColors.onBrand,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tl('العودة للحساب الأصلي'),
                        style: TextStyle(
                          fontFamily: AppType.family,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.onBrand,
                          height: 1.15,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        orig.displayName.isNotEmpty
                            ? '${orig.displayName}  ·  @${orig.username}'
                            : '@${orig.username}',
                        style: TextStyle(
                          fontFamily: AppType.family,
                          fontSize: 11.5, height: 1.35,
                          fontWeight: FontWeight.w600,
                          color: AppColors.onBrand.withValues(alpha: 0.9),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (_returningToOriginal)
                  const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.onBrand,
                    ),
                  )
                else
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: AppColors.onBrand.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(R.sm),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      LucideIcons.arrowRight300,
                      color: AppColors.onBrand,
                      size: 18,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _accountTile(_AccountRow row) {
    final isCurrent = row.username == _currentUsername;
    final busy = _switching.contains(row.id);
    return Material(
      color: AppColors.surface,
      child: InkWell(
        onTap: (isCurrent || busy) ? null : () => _switchTo(row),
        child: Container(
          padding: const EdgeInsetsDirectional.only(
              start: 12, end: 12, top: 10, bottom: 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: AppColors.border, width: 0.5),
            ),
          ),
          child: Row(
            children: [
              // Rail — أخضر مفعّل / رمادي فعّل معطّل
              Container(
                width: 3,
                height: 36,
                decoration: BoxDecoration(
                  color: row.isActive ? AppColors.brand : AppColors.textLow,
                  borderRadius: BorderRadius.circular(R.pill),
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.brandSoftBg,
                  borderRadius: BorderRadius.circular(R.card),
                ),
                alignment: Alignment.center,
                child: Icon(LucideIcons.shield300,
                    size: 16, color: AppColors.brandAccent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            row.username,
                            style: TextStyle(
                              fontFamily: AppType.family,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textHi,
                              height: 1.15,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (isCurrent) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: AppColors.brandSoftBg,
                              borderRadius: BorderRadius.circular(R.pill),
                            ),
                            child: Text(
                              tl('أنت'),
                              style: AppType.daysWordBold(color: AppColors.brand),
                            ),
                          ),
                        ],
                        if (!row.isActive) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: AppColors.dangerSoftBg,
                              borderRadius: BorderRadius.circular(R.pill),
                            ),
                            child: Text(
                              tl('معطّل'),
                              style: AppType.daysWordBold(color: AppColors.error),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (row.fullName.isNotEmpty &&
                        row.fullName != row.username) ...[
                      const SizedBox(height: 3),
                      Text(
                        row.fullName,
                        style: TextStyle(
                          fontFamily: AppType.family,
                          fontSize: 11, height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textMid,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (isCurrent)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  child: Text(
                    tl('الحالي'),
                    style: AppType.bodyBold(color: AppColors.textLow),
                  ),
                )
              else
                SizedBox(
                  height: 32,
                  child: FilledButton.icon(
                    onPressed: busy ? null : () => _switchTo(row),
                    icon: busy
                        ? const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.5,
                              color: AppColors.onBrand,
                            ),
                          )
                        : const Icon(LucideIcons.logIn300, size: 14),
                    label: Text(
                      tl('دخول'),
                      style: TextStyle(
                        fontFamily: AppType.family,
                        fontSize: 12.5, height: 1.4,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.brand,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(R.sm),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(LucideIcons.userX300, size: 40, color: AppColors.textLow),
          const SizedBox(height: 10),
          Text(
            tl('لا يوجد مدراء فرعيّون'),
            style: TextStyle(
              fontFamily: AppType.family,
              fontSize: 13, height: 1.35,
              fontWeight: FontWeight.w600,
              color: AppColors.textMid,
            ),
          ),
        ],
      ),
    );
  }

  Widget _errorState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(LucideIcons.circleAlert300, size: 40, color: AppColors.error),
          const SizedBox(height: 10),
          Text(
            _error ?? tl('خطأ'),
            style: AppType.body(color: AppColors.textMid),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _load,
            icon: const Icon(LucideIcons.refreshCw300, size: 14),
            label: Text(tl('إعادة المحاولة'),
                style: TextStyle(fontFamily: AppType.family)),
          ),
        ],
      ),
    );
  }
}

class _AccountRow {
  final int id;
  final String username;
  final String fullName;
  final bool isActive;
  const _AccountRow({
    required this.id,
    required this.username,
    required this.fullName,
    required this.isActive,
  });
}

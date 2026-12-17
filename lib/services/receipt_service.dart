import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/company_route.dart';
import '../api/package_names_api.dart';
import '../api/printed_receipts_api.dart';
import '../api/receipt_facts.dart';
import '../api/receipts_archive_api.dart';
import '../api/receipt_settings_api.dart';
import '../api/subscribers_api.dart';
import '../models/merged_company.dart';
import '../models/subscriber.dart';
import 'auth_storage.dart';
import 'merged_mode.dart';
import 'print_output.dart';
import 'print_prefs.dart';
import 'provider_service.dart';
import 'receipt_pdf.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'receipt_layout.dart' show receiptDueDateText;

/// وصولات المشترك كما يطبعها الموقع — المالك ٢٤ أكتوبر: «التطبيق مابي طباعة وصل مباشر مثل
/// الويب للمشترك».
///
/// • التصميم من «قوالب الطباعة» في الموقع (`receipt_settings`) لكلّ المزوّدين: الترويسة والتذييل
///   والأقسام الظاهرة ورمز QR وعرض ورق الكاشير. (كانت ايرث لنك وحدها، والساس على قوالب
///   `print_templates` الكلاسيكيّة التي لا يقرؤها الموقع ولا يكتبها أحد منذ النقل.)
/// • «طباعة وصل» من صفحة المشترك = بطاقة معلوماته الآن، بلا أرشفة (كالموقع).
/// • وصل التفعيل/التمديد/التسديد بعد النجاح: مرقّمٌ في أرشيف الوصولات (رقم الموقع نفسه)، والانتهاء
///   والرصيد كما أعادهما الخادم ([ReceiptFacts]) لا تقديراً.
/// • «الكل الشركات»: باسم شركة المشترك وتصميمها وأرشيفها (كلّ طلبٍ موجَّه لها).
class ReceiptService {
  ReceiptService._();

  /// بطاقة معلومات المشترك الحاليّة.
  static Future<PrintResult> printSubscriberCard(Subscriber sub) => _emit(
        ReceiptKind.info,
        sub,
        packagePrice: sub.currentSalePrice ?? sub.price,
        expiration: sub.expiration,
        remainingDays: sub.remainingDays,
        newBalance: sub.balanceAmount,
      );

  /// وصل التفعيل بعد نجاحه. [price] سعر الباقة الفعليّ، و[partialAmount] المدفوع نقداً للجزئيّ.
  static Future<PrintResult> printActivation({
    required Subscriber sub,
    required num price,
    required ReceiptPay pay,
    num? partialAmount,
    String? packageName,
    int? packageId,
    // «زيادة الآجل» (٩ ديسمبر): ما طبّقه الخادم فوق [price] — «المبلغ» = السعر + الزيادة وسطرها تحته؛ و«سعر الباقة» [price] وحده
    num? creditFee,
    // «موعد التسديد» (١٤ ديسمبر، بند 36): الموعد الذي حُفظ لدين هذا التفعيل ('YYYY-MM-DD') — سطره بعد المبلغ؛ null ⇒ الوصل كما كان
    String? dueDate,
  }) {
    final f = ReceiptFacts.take(sub.idx, companyKey: sub.companyKey);
    final fee = creditFee != null && creditFee > 0 ? creditFee : null;
    return _emit(
      ReceiptKind.activation,
      sub,
      packageName: packageName,
      packageId: packageId,
      packagePrice: price,
      amount: fee == null ? price : price + fee,
      creditFee: fee,
      dueDate: dueDate,
      pay: pay,
      partialAmount: pay == ReceiptPay.partial ? partialAmount : null,
      expiration: f?.expiration,
      remainingDays: f?.remainingDays,
      newBalance: f?.newBalance,
    );
  }

  /// وصل التمديد بعد نجاحه — [price] ما خُصم من رصيد المدير (صفر بالنقاط).
  static Future<PrintResult> printExtension({
    required Subscriber sub,
    required num price,
    String? packageName,
  }) {
    final f = ReceiptFacts.take(sub.idx, companyKey: sub.companyKey);
    return _emit(
      ReceiptKind.extension,
      sub,
      packageName: packageName,
      packagePrice: price,
      amount: price,
      expiration: f?.expiration,
      remainingDays: f?.remainingDays,
      newBalance: f?.newBalance,
    );
  }

  /// وصل تسديد الدين بعد نجاحه.
  static Future<PrintResult> printDebtPayment({
    required Subscriber sub,
    required num paid,
  }) {
    final f = ReceiptFacts.take(sub.idx, companyKey: sub.companyKey);
    return _emit(
      ReceiptKind.payment,
      sub,
      packagePrice: sub.currentSalePrice ?? sub.price,
      amount: f?.amountPaid ?? paid,
      expiration: sub.expiration,
      newBalance: f?.newBalance,
      discount: f?.discount,
    );
  }

  /// وصلٌ من «أرشيف الوصولات» (١١ نوفمبر — إعادة طباعة ما ضاع، أو وصل عمليّةٍ لم تُطبع): برقمه وتاريخه ومحتواه و«أصدره» كما
  /// أعادها الخادم — **بلا أرشفةٍ ثانية** (صفّه قائم) وبتصميم الحساب اليوم. شركته معه ([ArchivedReceipt.companyKey] — مفتاح
  /// الطلب الذي أعاده): تصميمها هي ورابط QR لمشتركها هي.
  /// رمز QR كما في الطباعة ساعة العمليّة ([noQrFor]، وحين يطبعه التصميم) — تعذّره لا يمنع الطباعة.
  static Future<PrintResult> printArchived(ArchivedReceipt r) async {
    try {
      final kind = r.kind;
      if (kind == null) return PrintResult.failed(tl('هذا النوع من الوصولات لا يُطبع'));
      final merged = MergedMode.companyOf(r.companyKey);
      final settings = await CompanyRoute.pin(r.companyKey, ReceiptSettingsApi.fetch);
      final look = settings ?? const ReceiptSettings();
      final id = await _identity(merged);
      final idx = r.idx;
      final noQr = noQrFor(merged);
      String? qr;
      if (look.showQr && !noQr && idx != null && RegExp(r'^\d+$').hasMatch(idx)) {
        try {
          // رقم المشترك من وصل شركته ⇒ الرابط لها هي (شركة الوصل لا شركة الشريط)
          qr = await CompanyRoute.pin(r.companyKey, () => SubscribersApi.receiptLink(idx));
        } catch (_) {
          qr = null;
        }
      }
      final name = (r.name ?? '').trim();
      return _print(ReceiptDoc(
        kind: kind,
        issuedAt: r.issuedAt,
        look: look,
        receiptNo: r.receiptNo,
        copy: r.copy,
        shopName: look.shopName ?? id.shop,
        subscriberName: name.isEmpty ? r.username : name,
        username: r.username,
        phone: r.phone,
        packageName: r.packageName,
        packagePrice: r.packagePrice,
        expiration: r.expiration,
        remainingDays: r.remainingDays,
        pay: r.pay,
        amount: r.amount,
        partialAmount: r.pay == ReceiptPay.partial ? r.partialAmount : null,
        newBalance: r.newBalance,
        discount: kind == ReceiptKind.payment ? r.discount : null,
        creditFee: kind == ReceiptKind.activation ? r.creditFee : null,
        dueDate: kind == ReceiptKind.activation ? r.dueDate : null,
        qrUrl: qr,
        // «أصدره» من أصدره أوّلاً — لا اسم من يطبع الآن
        issuer: r.issuer,
      ));
    } catch (e, st) {
      if (kDebugMode) debugPrint('[ReceiptService] archived: $e');
      final where = st.toString().split('\n').where((l) => l.contains('package:rad_mysvcs')).take(3).join(' < ');
      return PrintResult.failed('$e${where.isEmpty ? '' : ' @ $where'}');
    }
  }

  /// معاينة «قوالب الطباعة»: وصلٌ تجريبيّ بتصميم الحساب، كما يخرج بعد التفعيل.
  static Future<PrintResult> printSample(ReceiptSettings? settings) async => _print(await sampleDoc(settings));

  /// الوصل التجريبيّ نفسه — «طباعة تجريبيّة» في «طابعة الوصولات» تطبعه بلا نافذة الاختيار.
  static Future<ReceiptDoc> sampleDoc(ReceiptSettings? settings) async {
    final id = await _identity(null);
    return ReceiptDoc(
      kind: ReceiptKind.activation,
      issuedAt: DateTime.now(),
      look: settings ?? const ReceiptSettings(),
      shopName: settings?.shopName ?? id.shop,
      subscriberName: tl('أحمد محمد'),
      username: 'ahmed01',
      phone: '07701234567',
      packageName: tl('باقة 35 ميغا'),
      packagePrice: 35000,
      expiration: '2026-11-24 18:30',
      remainingDays: 30,
      pay: ReceiptPay.cash,
      amount: 35000,
      newBalance: 0,
      issuer: issuerOf(settings, id.issuer),
    );
  }

  /// «أصدره»: الاسم الذي اختاره المدير لمن يطبع (إعدادات الوصل) إن وُجد، وإلّا [fallback] كما كان.
  static String? issuerOf(ReceiptSettings? look, String? fallback) {
    final chosen = (look?.issuerName ?? '').trim();
    return chosen.isNotEmpty ? chosen : fallback;
  }

  /// اسم المحلّ الاحتياطيّ و«أصدره» لشركةٍ ([companyKey] في «كل الشركات») — لفاتورة البيع ([SalePrint]).
  static Future<({String shop, String? issuer})> identityFor(String? companyKey) =>
      _identity(MergedMode.companyOf(companyKey));

  /// «الطباعة التلقائيّة» في مصمّم الموقع لشركة المشترك: خانة «طباعة وصل بعد التأكيد» تأتي
  /// معلَّمةً (الموقع: `printChecked || isAutoPrintEnabled()`).
  static Future<bool> autoPrintFor(String? companyKey) async {
    final s = await CompanyRoute.pin(companyKey, ReceiptSettingsApi.fetch);
    return s?.autoPrint ?? false;
  }

  // ─── داخليّ ──────────────────────────────────

  /// بلا رمز QR على الوصل (`generate-link`)؟ الساس وايرث لنك يطبعانه — ايرث لنك منذ ٢ ديسمبر (المالك: «ماعده امكانيه يخرج qr
  /// للمشترك… وعممه تطبيق كان ام ويب»؛ الخادم `971e1d0` مرّر المسار لها، وهو معالج رمز الدخول نفسه). فايبر اكس والشركات المُضافة
  /// بلا مسار (رابطهما رمز QR البوّابة من نافذة المشترك). «كل الشركات» ([merged]): الخادم يوجّه generate-link للساس ولايرث لنك
  /// (١٧ ديسمبر، `c87fb13d`) ⇒ صفّاهما برمزٍ كالوضع العاديّ؛ وصفوف المُضافة وفايبر اكس والوطنيّ القديم بلا رمز (لا مسار لها).
  @visibleForTesting
  static bool noQrFor(MergedCompany? merged) => merged != null
      ? merged.provider != MergedProvider.sas4 && merged.provider != MergedProvider.earthlink
      : (ProviderService.isFiberx || ProviderService.isKit);

  /// اسم المحلّ الاحتياطيّ (بلا اسمٍ في المصمّم) و«أصدره».
  ///
  /// جلسة الموظّف: اسم العرض اسمه هو لا اسم الشركة — فالترويسة يوزر المدير، و«أصدره» الموظّف.
  /// «كل الشركات»: اسم شركة الصفّ ([merged]) و«أصدره» مديرها؛ و«كل الصفحات» للموظّف: اسم الصفحة و«أصدره» هو (اسم عرضه) كالوضع
  /// العاديّ — لا يوزر مدير الصفحة (التحقّق الثالث من 179: كان الوصل ينسب عمليّة الموظّف لمديره).
  static Future<({String shop, String? issuer})> _identity(MergedCompany? merged) async {
    if (merged != null) {
      if (!MergedMode.employeeSession) return (shop: merged.name, issuer: merged.username);
      final display = (await AuthStorage.readDisplayName())?.trim() ?? '';
      return (shop: merged.name, issuer: display.isEmpty ? null : display);
    }
    final employee = await AuthStorage.isEmployee();
    final display = (await AuthStorage.readDisplayName())?.trim() ?? '';
    final user = (await AuthStorage.readAdminUsername())?.trim() ?? '';
    final shop = employee ? user : (display.isNotEmpty ? display : user);
    return (
      shop: shop.isEmpty ? 'MyServices' : shop,
      issuer: employee ? (display.isEmpty ? null : display) : (user.isEmpty ? null : user),
    );
  }

  /// اسم الباقة على الوصل كما يراه المشترك (المالك ٢٦ أكتوبر): اسمها في «بوابة المشترك» لرقمها إن كتبه الحساب،
  /// وإلّا كما وصل. الرقم من الكائن نفسه الذي جاء منه الاسم: [packageName] برقمه [packageId] — وبلا رقمٍ كما هو
  /// (باقة التمديد ليست باقة مشترك) — وإلّا باقة المشترك ورقمها.
  @visibleForTesting
  static String packageLabel(
      PackageNames names, Subscriber sub, String? packageName, int? packageId) {
    final sas = (packageName ?? sub.profileName ?? '').trim();
    final id = packageName == null ? sub.profileId : packageId;
    return (names.display(id, sas) ?? sas).trim();
  }

  static Future<PrintResult> _emit(
    ReceiptKind kind,
    Subscriber sub, {
    String? packageName,
    int? packageId,
    num? packagePrice,
    num? amount,
    ReceiptPay? pay,
    num? partialAmount,
    String? expiration,
    int? remainingDays,
    num? newBalance,
    num? discount,
    num? creditFee,
    String? dueDate,
  }) async {
    try {
      final key = sub.companyKey;
      // «تسديد بخصم»: وصل التسديد وحده، وبخصمٍ موجب وحده (غيره ⇒ الوصل وحمولته كما كانا)
      final disc = kind == ReceiptKind.payment && discount != null && discount > 0 ? discount : null;
      // «زيادة الآجل»: وصل التفعيل وحده، وبزيادةٍ موجبة وحدها (غيرها ⇒ الوصل وحمولته كما كانا)
      final fee = kind == ReceiptKind.activation && creditFee != null && creditFee > 0 ? creditFee : null;
      // «موعد التسديد»: وصل التفعيل وحده، وبتاريخٍ حقيقيّ وحده (غيره ⇒ الوصل وحمولته كما كانا)
      final due = kind == ReceiptKind.activation && receiptDueDateText(dueDate) != null ? dueDate : null;
      final merged = MergedMode.companyOf(key);
      final idx = sub.idx;
      // شركة المشترك صراحةً (CompanyRoute.pin): بلا مفتاح ⇒ المفتوحة — لا قسمٌ ظاهرٌ لغيرها، ولا كتابةٌ ضمنيّة على مشترك
      final namesF = CompanyRoute.pin(key, PackageNamesApi.fetch);
      final settings = await CompanyRoute.pin(key, ReceiptSettingsApi.fetch);
      final look = settings ?? const ReceiptSettings();
      final id = await _identity(merged);
      final name = sub.fullName.trim().isEmpty ? sub.username : sub.fullName.trim();
      final phone = sub.displayPhone.trim();
      final pkg = packageLabel(await namesF, sub, packageName, packageId);

      // رابط QR ورقم الأرشيف معاً لا تباعاً: الوصل لا ينتظر رحلتين. فشل أيٍّ منهما لا يمنع الطباعة.
      // QR: الساس وايرث لنك (٢ ديسمبر — كالموقع)؛ فايبر اكس والمُضافة و«كل الشركات» لايرث لنك بلا رمز ([noQrFor]).
      final noQr = noQrFor(merged);
      final qrF = look.showQr && !noQr && idx != null && idx.isNotEmpty
          ? CompanyRoute.pin(key, () => SubscribersApi.receiptLink(idx))
          : Future<String?>.value(null);
      final op = kind.archiveOp;
      final noF = op == null
          ? Future<int?>.value(null)
          : CompanyRoute.pin(
              key,
              () => PrintedReceiptsApi.archive({
                    if (idx != null) 'subscriber_id': idx,
                    'subscriber_username': sub.username,
                    'subscriber_name': name,
                    'subscriber_phone': phone.isEmpty ? null : phone,
                    'operation_type': op,
                    'amount': amount ?? 0,
                    'payment_method': (pay ?? ReceiptPay.cash).archiveMethod,
                    'partial_amount': partialAmount ?? 0,
                    'package_name': pkg.isEmpty ? null : pkg,
                    'package_price': packagePrice ?? 0,
                    'expiry_date': expiration,
                    'remaining_time': remainingDays == null ? null : tl('{0} يوم', [remainingDays]),
                    'payload': {
                      'receiptType': kind.name,
                      'source': 'app',
                      'subscriber': {
                        'username': sub.username,
                        'fullName': name,
                        if (phone.isNotEmpty) 'phone': phone,
                        if (pkg.isNotEmpty) 'profileName': pkg,
                        if (packagePrice != null) 'packagePrice': packagePrice,
                        if (expiration != null) 'expiration': expiration,
                        if (remainingDays != null) 'remainingDays': remainingDays,
                      },
                      if (amount != null) 'amount': amount,
                      if (pay != null) 'paymentType': pay.name,
                      if (partialAmount != null) 'partialAmount': partialAmount,
                      if (newBalance != null) 'newBalance': newBalance,
                      if (disc != null) 'discount': disc,
                      if (fee != null) 'creditFee': fee,
                      if (due != null) 'dueDate': due,
                      if (issuerOf(look, id.issuer) != null) 'issuer': issuerOf(look, id.issuer),
                    },
                  }));
      final qr = await qrF;
      final no = await noF;

      final doc = ReceiptDoc(
        kind: kind,
        issuedAt: DateTime.now(),
        look: look,
        receiptNo: no,
        shopName: look.shopName ?? id.shop,
        subscriberName: name,
        username: sub.username,
        phone: phone.isEmpty ? null : phone,
        packageName: pkg.isEmpty ? null : pkg,
        packagePrice: packagePrice,
        expiration: expiration,
        remainingDays: remainingDays,
        pay: pay,
        amount: amount,
        partialAmount: partialAmount,
        newBalance: newBalance,
        discount: disc,
        creditFee: fee,
        dueDate: due,
        qrUrl: qr,
        issuer: issuerOf(look, id.issuer),
      );
      return _print(doc);
    } catch (e, st) {
      if (kDebugMode) debugPrint('[ReceiptService] error: $e');
      // أوّل أسطر المكدّس مع الخطأ: يعرف التشخيص أين تعذّرت (الإعدادات/اسم الباقة/رسم الوصل/الطابعة).
      final where = st.toString().split('\n').where((l) => l.contains('package:rad_mysvcs')).take(3).join(' < ');
      return PrintResult.failed('$e${where.isEmpty ? '' : ' @ $where'}');
    }
  }

  static Future<PrintResult> _print(ReceiptDoc doc) async {
    final pdf = await ReceiptPdf.build(doc, a4: PrintPrefs.currentTemplateType == 'a4');
    // الهاتف: «صورة» للمشاركة أو الطباعة (٨ نوفمبر)
    return PrintOutput.sendOrShare(pdf, title: doc.kind.title);
  }
}

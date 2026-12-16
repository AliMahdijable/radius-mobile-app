import 'package:flutter/material.dart';

import '../../../api/manager_receipts_api.dart';
import '../../../core/widgets/print_feedback.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../services/manager_receipt_print.dart';
import '../../subscribers/sheets/_print_receipt_checkbox.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «وصولات المدراء» (١٦ ديسمبر ٢٠٢٦ — المالك: «خلينا في الزر إنه يطبع وصل»): خانة «طباعة وصل بعد التأكيد» فوق زرّ نوافذ عمليّات
/// المدراء — كخانة وصل المشترك ([PrintReceiptCheckbox]) ومطفأةٌ افتراضاً. بعد النجاح يُطبع وصل العمليّة (رقمها من ردّ الخادم:
/// `receipt_ref`) ثمّ تُنتظر نتيجة الطباعة **قبل pop** — ورقة سبب طابعة الوصولات تُفتح فوق هذه الورقة (مراجعة 179). ما لم يُطبع
/// يُطبع لاحقاً من «أرشيف الوصولات» ← «المدراء».
mixin ManagerReceiptPrintMixin<T extends StatefulWidget> on State<T> {
  /// الخانة معلَّمة.
  bool printReceipt = false;

  /// الوصل يُصدَر ويُطبع الآن.
  bool printingReceipt = false;

  Widget receiptCheckbox() => PrintReceiptCheckbox(value: printReceipt, onChanged: (v) => setState(() => printReceipt = v));

  /// بعد نجاح العمليّة: إن عُلّمت الخانة ⇒ وصلٌ لكلّ رقم (مستندٌ واحد) ثمّ نتيجة الطباعة. لا رقم (خادمٌ أقدم) ⇒ يُقال ذلك ولا شيء يُطبع.
  Future<void> printReceiptsAfterOp(List<ManagerReceiptRef?> refs) async {
    if (!printReceipt || !mounted) return;
    final list = refs.whereType<ManagerReceiptRef>().toList();
    if (list.isEmpty) {
      showSheetSnack(context, tl('تمّت العمليّة — اطبع وصلها من «أرشيف الوصولات»'), autoExplain: false);
      return;
    }
    setState(() => printingReceipt = true);
    final out = await ManagerReceiptPrint.printRefs(list);
    if (!mounted) return;
    setState(() => printingReceipt = false);
    final res = out.result;
    if (res != null) await showPrintResult(context, res);
    final why = out.error;
    if (why != null && mounted) showSheetSnack(context, why, isError: true, autoExplain: false);
  }
}

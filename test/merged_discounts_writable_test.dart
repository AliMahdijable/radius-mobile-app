// «كل الشركات» (٢٥ ديسمبر — المالك على المؤجَّل: «سويهن كلهن»): أيّ شركةٍ يُكتب خصم مشتركها من قسم «الخصومات» نفسه؟
//
// الخادم يوجّه كتابة خصم المشترك الواحد للساس وايرث لنك والمُضافة وحدها (companyRoutingAllow discount)؛ فايبر اكس وبوّابة FTTH
// القديمة بلا كتابة خصمٍ موجَّهة ⇒ يبقيان «للعرض هنا» بسطر القسم الافتراضيّ، وصفوف خصوماتهما لا تُنقر.
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/screens/discounts/discounts_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';

import 'visual_perm/visual_perm_harness.dart';

const _kSas = 'c0000000000a0';
const _kEl = 'c0000000000e1';
const _kKit = 'c0000000000d1';
const _kFx = 'c0000000000f1';
const _kFtth = 'c0000000000f2';

Map<String, Object?> _companies() => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kSas, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0},
        {'key': _kEl, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'u1', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:77', 'ns': 'e', 'currency': 'IQD', 'color_index': 3},
        {'key': _kKit, 'code': 'watani', 'provider': 'kit', 'username': 'u6', 'name': 'الوطني', 'status': 'ok', 'admin_id': 'watani:9', 'ns': 'w', 'currency': 'IQD', 'color_index': 6},
        {'key': _kFx, 'code': 'fiberx', 'provider': 'fiberx', 'username': 'fx@f', 'name': 'فايبر فاء', 'status': 'ok', 'admin_id': 'fiberx:9', 'ns': 'nF', 'currency': 'IQD', 'color_index': 4},
        {'key': _kFtth, 'code': 'ftth', 'provider': 'ftth', 'username': 'u2', 'name': 'المشروع الوطني', 'status': 'ok', 'admin_id': 'ftth:5', 'ns': 'f', 'currency': 'IQD', 'color_index': 5},
      ],
    };

void main() {
  setUpAll(visualSetUpAll);

  testWidgets('خصم مشترك الشركة يُكتب من القسم للساس وايرث لنك والمُضافة وحدها — فايبر اكس وFTTH للعرض بسطر القسم الافتراضيّ', (t) async {
    await visualSetUp(s1bSasOwner);
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    MergedMode.reset();
    MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
    expect(await t.runAsync(() => MergedMode.enter()), isTrue);

    bool writable(String key) => DiscountsScreen.routedWritable(MergedMode.companyOf(key));
    expect([writable(_kSas), writable(_kEl), writable(_kKit)], [true, true, true]);
    expect([writable(_kFx), writable(_kFtth)], [false, false], reason: 'لا كتابة خصمٍ موجَّهة لهما بالخادم');
    expect(DiscountsScreen.routedWritable(null), isFalse, reason: 'شركةٌ غير معروفة لا تُكتب');

    final line = DiscountsScreen.routedLine(MergedMode.companyOf(_kEl)!);
    expect(line, contains('«ايرث لنك»'));
    expect(line, contains('انقر خصماً لتعديله أو إزالته'));
    expect(DiscountsScreen.routedLine(MergedMode.companyOf(_kFx)!), isNull, reason: 'السطر الافتراضيّ «للعرض هنا»');
    expect(DiscountsScreen.routedLine(MergedMode.companyOf(_kFtth)!), isNull);

    MergedMode.reset();
    await visualTearDown();
  });
}

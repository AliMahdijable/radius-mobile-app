import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/debt_cutoff_api.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «أضف مشتركاً بالبحث» لـ«لا يطفى» (٩ ديسمبر — «إيقاف المدينين»، البند ١) في «كل الشركات»: مسارات الميزة لصفحة الجلسة (المفتوحة)،
/// والبحث على `/api/v2/subscribers` — مسار قسم «المشتركين». قسمٌ موجَّهٌ لشركةٍ أخرى (مفتوحٌ تحت، أو ظاهرٌ على الحاسبة) يأخذ قراءات
/// بادئاته ضمناً ([CompanyRoute.enterSection])، فبلا تثبيتٍ كان البحث يجلب مشتركي تلك الشركة ثمّ يُستثنى رقمُ صفٍّ منها في المفتوحة.
const _kOpen = 'c0000000000a1';
const _kJt = 'c0000000000b2';

class _Srv implements HttpClientAdapter {
  /// «METHOD path key» لكلّ طلب.
  final asked = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    asked.add('${o.method.toUpperCase()} ${o.uri.path} ${key ?? '-'}');
    final jt = key == _kJt;
    return ResponseBody.fromString(
      jsonEncode({
        'success': true,
        'data': [
          {'idx': jt ? '900' : '71', 'username': jt ? 'jt.user' : 'ali.new', 'firstname': jt ? 'من' : 'علي', 'lastname': jt ? 'الجزيرة' : 'جديد'},
        ],
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
        if (key != null) 'x-company-key': [key],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _companies() => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kOpen, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a', 'currency': 'IQD', 'color_index': 0},
        {'key': _kJt, 'code': 'jt', 'username': 'u2', 'name': 'الجزيرة', 'status': 'ok', 'admin_id': 'jt:6836', 'ns': 'j', 'currency': 'IQD', 'color_index': 1},
      ],
    };

void main() {
  setUpAll(visualSetUpAll);

  testWidgets('قسم «المشتركين» موجَّهٌ للجزيرة ⇒ بحث «أضف مشتركاً» للمفتوحة بلا مفتاح (والطلب نفسه بلا تثبيتٍ يذهب للقسم)', (t) async {
    await visualSetUp(s1bSasOwner);
    final srv = _Srv();
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    MergedMode.reset();
    MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
    try {
      expect(await t.runAsync(() => MergedMode.enter()), isTrue);
      final owner = Object();
      CompanyRoute.enterSection(owner, _kJt, const ['/api/v2/subscribers']);
      addTearDown(() => CompanyRoute.leaveSection(owner));

      final r = await t.runAsync(() => DebtCutoffApi.searchSubscribers('ali'));
      expect(r!.ok, isTrue, reason: '${r.message}');
      expect([for (final h in r.data!) (h.idx, h.username, h.name)], [('71', 'ali.new', 'علي جديد')], reason: 'مشتركو المفتوحة');
      // الضابط: القراءة نفسها بلا تثبيتٍ تأخذ وجهة القسم — فالتثبيت هو الذي أبقاها للمفتوحة
      await t.runAsync(() => ApiClient.dio.get<Object?>('/api/v2/subscribers', queryParameters: {'q': 'ali'}));
      expect(srv.asked, ['GET /api/v2/subscribers -', 'GET /api/v2/subscribers $_kJt']);
    } finally {
      MergedMode.reset();
      await visualTearDown();
    }
  });
}

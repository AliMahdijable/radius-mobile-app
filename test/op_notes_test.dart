import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/op_notes_api.dart';
import 'package:rad_mysvcs/api/reports_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/reports/v2/activations_view.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/extend_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/widgets/op_note_widgets.dart';

import 'sim_el/sim_harness.dart';

/// «ملاحظة العمليّة» (١٩ ديسمبر ٢٠٢٦ — المالك: «شلون نقدر نخلي هاي الملاحظة تخص تفعيل فلان … ان كان طلب من برا من بورتال، او ان
/// كان انه تفعيل داخلي من تطبيق البرو» ثمّ «تمام ابدي») — الخادم `server/opNotes.js`:
///
/// - الخانة بنافذتي التفعيل والتمديد حين يقول خادم الصفحة إنّها مفتوحة؛ النصّ `note` بطلب العمليّة نفسه (مقصوصاً بلا فراغات).
/// - خادمٌ أقدم/مطفأ/فارغ ⇒ لا خانة ولا حقل بالطلب: الطلب كما كان حرفاً.
/// - القراءة بأرقام السطور (200 بالطلب)، والحفظ PUT برقم السطر، و«كل الشركات» بمفتاح شركة السطر/النافذة.
const _v = SimVariant(390, dark: false);
const _idx = '55';
const _kB = 'c0000000000b2';

Map<String, dynamic> _sas() => {
      'success': true,
      'data': {
        'user_price': 35000,
        'price_after_discount': 35000,
        'base_price': 35000,
        'profile_name': 'Family',
        'profile_id': 4,
        'profile_duration': '30',
        'current_balance': 0,
        'manager_balance': 100000,
      },
    };

Map<String, dynamic> _opts() => {
      'success': true,
      'data': {
        'idx': _idx,
        'current_profile_id': 4,
        'current_profile_name': 'Family',
        'manager_balance': 100000,
        'reward_points_balance': 0,
        'packages': [
          {'id': 9, 'name': 'days', 'price': 1000, 'reward_points_required': 1, 'duration': 1},
        ],
      },
    };

Subscriber _sub() => Subscriber.fromJson({
      'idx': _idx,
      'username': 'ali@net',
      'firstname': 'علي',
      'lastname': 'حسن',
      'profile_id': 4,
      'profile_name': 'Family',
      'expiration': '2026-11-10 18:00:00',
      'remaining_days': -6,
    });

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': 'jt:6836', 'auth.admin_username': 'admin@jt'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
  });

  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    OpNotesApi.debugStatus = null;
  });

  void statusOn([bool on = true]) =>
      server.reply('GET', '/api/v2/op-notes/status', 200, {'success': true, 'enabled': on, 'max': 300});

  // ═══════════════════════════════ الطبقة ═══════════════════════════════

  group('OpNotesApi', () {
    test('bodyNote: مقصوصٌ بلا فراغات الطرفين، والفارغ أو المطفأ ⇒ لا حقل', () {
      expect(OpNotesApi.bodyNote('  دفع بحوالة زين  ', on: true), 'دفع بحوالة زين');
      expect(OpNotesApi.bodyNote('دفع', on: false), isNull, reason: 'مطفأة ⇒ الطلب كما كان');
      expect(OpNotesApi.bodyNote('   ', on: true), isNull);
      expect(OpNotesApi.bodyNote(null, on: true), isNull);
      final long = 'ب' * 400;
      expect(OpNotesApi.bodyNote(long, on: true)!.runes.length, 300, reason: 'الحدّ بالمحارف كالخادم');
      expect(OpNotesApi.clip('💵' * 301).runes.length, 300, reason: 'الرمز محرفٌ واحد لا وحدتان');
    });

    test('status: مفتوحٌ بنعم الخادم وحدها؛ مطفأ/خادمٌ أقدم (404) ⇒ لا', () async {
      statusOn();
      expect(await OpNotesApi.status(), isTrue);
      statusOn(false);
      expect(await OpNotesApi.status(), isFalse);
      server.reply('GET', '/api/v2/op-notes/status', 404, {'success': false});
      expect(await OpNotesApi.status(), isFalse);
    });

    test('status بمفتاح شركة ⇒ الطلب يحمل مفتاحها («كل الشركات»)', () async {
      server.echoCompanyKey = true;
      statusOn();
      expect(await OpNotesApi.status(key: _kB), isTrue);
      expect(server.calls('GET', '/api/v2/op-notes/status').single.headers['x-company-key'], _kB);
    });

    test('fetch: الأرقام وحدها بلا تكرار، 200 بالطلب، والتعذّر null لا «لا ملاحظات»', () async {
      server.on('GET', '/api/v2/op-notes', (o) {
        final ids = '${o.queryParameters['ids']}'.split(',');
        return SimReply(200, {
          'success': true,
          'data': {
            'rows': {
              for (final id in ids)
                if (id == '21') id: {'note': 'دفع بحوالة', 'sub': 'حوّلت', 'by': 'admin@jt', 'can_edit': true, 'edited': true, 'at': '2026-12-19T11:05:00.000Z'},
            },
          },
        });
      });
      expect(await OpNotesApi.fetch(const []), isEmpty);
      expect(server.calls('GET', '/api/v2/op-notes'), isEmpty, reason: 'لا طلب بلا أرقام');
      final m = (await OpNotesApi.fetch(['21', 'x', '22', '21', '1; drop']))!;
      expect(server.calls('GET', '/api/v2/op-notes').single.queryParameters['ids'], '21,22');
      final n = m['21']!;
      expect([n.note, n.sub, n.by, n.canEdit, n.edited, n.has], ['دفع بحوالة', 'حوّلت', 'admin@jt', true, true, true]);
      expect(m.containsKey('22'), isFalse);
      await OpNotesApi.fetch([for (var i = 1; i <= 250; i++) '$i']);
      final parts = server.calls('GET', '/api/v2/op-notes').skip(1).map((o) => '${o.queryParameters['ids']}'.split(',').length).toList();
      expect(parts, [200, 50]);
      server.reply('GET', '/api/v2/op-notes', 200, {'success': true, 'data': {'rows': {}, 'unavailable': true}});
      expect(await OpNotesApi.fetch(['5']), isNull, reason: 'تعذّر الخادم ⇒ null');
      server.reply('GET', '/api/v2/op-notes', 404, {'success': false});
      expect(await OpNotesApi.fetch(['5']), isNull, reason: 'خادمٌ أقدم ⇒ null');
    });

    test('save: PUT برقم السطر بالنصّ مقصوصاً، والرفض برسالة الخادم العربيّة', () async {
      server.on('PUT', '/api/v2/op-notes/21', (o) {
        final b = o.data as Map;
        return SimReply(200, {
          'success': true,
          'data': {'note': b['note'], 'visible': false, 'by': 'admin@jt', 'edited': true, 'can_edit': true},
        });
      });
      final ok = await OpNotesApi.save('21', '  دفع نقداً  ');
      expect(server.bodies('PUT', '/api/v2/op-notes/21').single, {'note': 'دفع نقداً', 'note_visible': false});
      expect([ok.note?.note, ok.message], ['دفع نقداً', null]);
      server.reply('PUT', '/api/v2/op-notes/22', 403,
          {'success': false, 'code': 'OP_NOTE_NOT_YOURS', 'message': 'تعديل ملاحظة عمليّةٍ لغيرك للمدير وحده'});
      final no = await OpNotesApi.save('22', 'x');
      expect([no.note, no.message], [null, 'تعديل ملاحظة عمليّةٍ لغيرك للمدير وحده']);
      server.on('PUT', '/api/v2/op-notes/23', simTimeout);
      final lost = await OpNotesApi.save('23', 'x');
      expect(lost.note, isNull);
      expect(lost.message, contains('تعذّر حفظ الملاحظة'));
    });

    test('save بمفتاح شركة السطر ⇒ الطلب يحمل مفتاحها', () async {
      server.echoCompanyKey = true;
      server.reply('PUT', '/api/v2/op-notes/31', 200, {'success': true, 'data': {'note': 'x', 'can_edit': true}});
      await OpNotesApi.save('31', 'x', key: _kB);
      expect(server.calls('PUT', '/api/v2/op-notes/31').single.headers['x-company-key'], _kB);
    });

    test('history: الأصل والتعديلات بترتيبها', () async {
      server.reply('GET', '/api/v2/op-notes/21/history', 200, {
        'success': true,
        'data': {
          'original': {'note': 'الأولى', 'visible': false, 'sub': 'من طلبه', 'by': 'admin@jt'},
          'edits': [
            {'note': 'الثانية', 'by': 'زينب', 'at': '2026-12-19T11:05:00.000Z'},
            {'note': null, 'by': 'admin@jt', 'at': '2026-12-19T12:00:00.000Z'},
          ],
        },
      });
      final h = (await OpNotesApi.history('21'))!;
      expect([h.original, h.originalBy, h.sub], ['الأولى', 'admin@jt', 'من طلبه']);
      expect([for (final e in h.edits) e.note], ['الثانية', null]);
      expect(await OpNotesApi.history('99'), isNull, reason: 'تعذّر ⇒ null');
    });

    test('atText بتوقيت بغداد', () {
      expect(OpNotesApi.atText('2026-12-19T11:05:00.000Z'), '2026/12/19 · 2:05 م');
      expect(OpNotesApi.atText('2026-12-19T21:00:00Z'), '2026/12/20 · 12:00 ص');
      expect(OpNotesApi.atText(null), isNull);
      expect(OpNotesApi.atText('x'), isNull);
    });
  });

  group('سطر التقرير', () {
    test('ActivityRow يقرأ ما كُتب مع العمليّة من بياناتها (نصّاً أو خريطة)', () {
      final r = ActivityRow.fromJson({
        'id': 7,
        'action_type': 'SUBSCRIBER_ACTIVATE',
        'action_description': 'تفعيل نقدي',
        'created_at': '2026-12-19 10:00:00',
        'action_data': '{"op_note":"دفع بحوالة","op_note_sub":"حوّلت ٣٥ ألف","package_name":"Plus"}',
      })!;
      expect([r.opNote, r.opNoteSub, r.packageName], ['دفع بحوالة', 'حوّلت ٣٥ ألف', 'Plus']);
      final plain = ActivityRow.fromJson({
        'id': 8,
        'action_type': 'SUBSCRIBER_ACTIVATE',
        'action_description': 'تفعيل',
        'created_at': '2026-12-19 10:00:00',
        'action_data': {'package_name': 'Plus'},
      })!;
      expect([plain.opNote, plain.opNoteSub], [null, null]);
    });

    test('joinExtra: أحدهما وحده كما هو، والاثنان عموداً بترتيبهما', () {
      const a = Text('a'), b = Text('b');
      expect(ActivationsView.joinExtra(null, null), isNull);
      expect(ActivationsView.joinExtra(a, null), same(a));
      expect(ActivationsView.joinExtra(null, b), same(b));
      final both = ActivationsView.joinExtra(a, b)! as Column;
      expect(both.children, [a, b]);
      final r = ActivityRow.fromJson({
        'id': 9,
        'action_type': 'SUBSCRIBER_ACTIVATE',
        'action_description': 'تفعيل نقدي',
        'created_at': '2026-12-19 10:00:00',
        'action_data': {'payment_type': 'نقدي', 'user_price': 35000},
      })!;
      expect(ActivationsView.row(r, noteLine: b).extra, same(b), reason: 'بلا دين ⇒ سطر الملاحظة وحده');
      expect(ActivationsView.row(r).extra, isNull, reason: 'بلا ملاحظة ⇒ كما كان');
    });

    testWidgets('OpNoteRowLine: الملاحظة وملاحظة المشترك سطراً، «ملاحظة» لمن يضيف، ولا شيء لمن لا يملك', (t) async {
      var taps = 0;
      Future<void> pump(OpNote n) => pumpSim(t, _v, home: (_) => Scaffold(body: Center(child: OpNoteRowLine(note: n, onTap: () => taps++))));
      await pump(const OpNote(note: 'دفع بحوالة', sub: 'حوّلت'));
      expect(find.text('دفع بحوالة · ملاحظة المشترك: حوّلت'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('op-note-line')));
      expect(taps, 1);
      await pump(const OpNote(canEdit: true));
      expect(find.byKey(const ValueKey('op-note-add')), findsOneWidget);
      expect(find.text('ملاحظة'), findsOneWidget);
      await pump(const OpNote());
      expect(find.byKey(const ValueKey('op-note-add')), findsNothing);
      expect(find.byKey(const ValueKey('op-note-line')), findsNothing);
      await simDrain(t);
    });
  });

  // ═══════════════════════════════ النوافذ ═══════════════════════════════

  group('نافذة التفعيل', () {
    Future<void> open(WidgetTester t) async {
      server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _sas());
      server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true, 'data': {'new_balance': 0}});
      await pumpSim(t, _v, home: (_) => simLauncher((c) => showActivateSheet(c, _sub())));
      await simOpen(t);
    }

    Future<void> submit(WidgetTester t) async {
      final f = find.text('تجديد الآن');
      await t.ensureVisible(f.last);
      await t.pumpAndSettle();
      await t.tap(f.last);
      await t.pumpAndSettle();
    }

    List<Map<String, dynamic>> sent() => server.bodies('POST', '/api/v2/subscribers/$_idx/activate');

    testWidgets('مفتوحة: الخانة تظهر، والنصّ يخرج `note` بطلب التفعيل نفسه', (t) async {
      statusOn();
      await open(t);
      expect(find.byKey(const ValueKey('op-note-field')), findsOneWidget);
      await t.enterText(find.descendant(of: find.byKey(const ValueKey('op-note-field')), matching: find.byType(TextField)), '  دفع بحوالة زين ');
      await t.pump();
      await submit(t);
      expect(sent().single['note'], 'دفع بحوالة زين');
      await simDrain(t);
    });

    testWidgets('مفتوحة وفارغة ⇒ لا حقل بالطلب', (t) async {
      statusOn();
      await open(t);
      await submit(t);
      expect(sent().single.containsKey('note'), isFalse);
      await simDrain(t);
    });

    testWidgets('مطفأة أو خادمٌ أقدم ⇒ لا خانة ولا حقل — الطلب كما كان', (t) async {
      // لا ردّ للحال (404 كخادمٍ قبل الميزة)
      await open(t);
      expect(find.byKey(const ValueKey('op-note-field')), findsNothing);
      await submit(t);
      expect(sent().single.containsKey('note'), isFalse);
      expect(server.calls('GET', '/api/v2/op-notes/status'), hasLength(1), reason: 'سؤالٌ واحد عند الفتح');
      await simDrain(t);
    });
  });

  group('نافذة التمديد', () {
    const optsPath = '/api/v2/subscribers/$_idx/extension-options';
    const extendPath = '/api/v2/subscribers/$_idx/extend';

    Future<void> open(WidgetTester t) async {
      server.reply('GET', optsPath, 200, _opts());
      server.reply('POST', extendPath, 200, {'success': true, 'message': 'تم'});
      await pumpSim(t, _v, home: (_) => simLauncher((c) => showExtendSheet(c, _sub())));
      await simOpen(t);
    }

    Future<void> submit(WidgetTester t) async {
      await t.ensureVisible(find.text('تمديد الآن'));
      await t.pumpAndSettle();
      await t.tap(find.text('تمديد الآن'));
      await t.pumpAndSettle();
    }

    testWidgets('مفتوحة: النصّ يخرج `note` بطلب التمديد', (t) async {
      statusOn();
      await open(t);
      expect(find.byKey(const ValueKey('op-note-field')), findsOneWidget);
      await t.enterText(find.descendant(of: find.byKey(const ValueKey('op-note-field')), matching: find.byType(TextField)), 'يوم إضافيّ للعطل');
      await t.pump();
      await submit(t);
      expect(server.bodies('POST', extendPath).single['note'], 'يوم إضافيّ للعطل');
      await simDrain(t);
    });

    testWidgets('مطفأة ⇒ لا خانة ولا حقل', (t) async {
      statusOn(false);
      await open(t);
      expect(find.byKey(const ValueKey('op-note-field')), findsNothing);
      await submit(t);
      expect(server.bodies('POST', extendPath).single.containsKey('note'), isFalse);
      await simDrain(t);
    });
  });

  group('نافذة الملاحظة', () {
    /// يفتح النافذة ⇒ دالّةٌ تعطي ما أعادته بعد إغلاقها ((#open) ما دامت مفتوحة).
    Future<Object? Function()> openSheet(WidgetTester t, OpNote n, {String? key}) async {
      Object? got = #open;
      await pumpSim(t, _v, home: (_) => simLauncher((c) async {
            got = await showOpNoteSheet(c, id: '21', companyKey: key, title: 'علي حسن', subtitle: 'تفعيل نقدي', note: n);
          }));
      await simOpen(t);
      return () => got;
    }

    testWidgets('مُعدَّلة: «سجلّ التعديلات» يقرأ الأصل والتعديلات، و«حذف الملاحظة» يحفظ نصّاً فارغاً', (t) async {
      server.reply('GET', '/api/v2/op-notes/21/history', 200, {
        'success': true,
        'data': {
          'original': {'note': null, 'by': null},
          'edits': [
            {'note': 'دفع بحوالة', 'by': 'زينب', 'at': '2026-12-19T11:05:00.000Z'},
          ],
        },
      });
      server.on('PUT', '/api/v2/op-notes/21', (o) => const SimReply(200, {
            'success': true,
            'data': {'note': null, 'visible': false, 'edited': true, 'can_edit': true},
          }));
      final result = await openSheet(t, const OpNote(note: 'دفع بحوالة', by: 'زينب', at: '2026-12-19T11:05:00.000Z', edited: true, canEdit: true));
      expect(find.byKey(const ValueKey('op-note-sheet')), findsOneWidget);
      expect(find.text('آخر تعديل: زينب · 2026/12/19 · 2:05 م'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('op-note-history-toggle')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('op-note-history')), findsOneWidget);
      expect(find.text('بلا ملاحظة مع العمليّة'), findsOneWidget);
      expect(find.text('تعديل · زينب · 2026/12/19 · 2:05 م'), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('op-note-clear')));
      await t.tap(find.byKey(const ValueKey('op-note-clear')));
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '/api/v2/op-notes/21').single, {'note': '', 'note_visible': false});
      expect(find.byKey(const ValueKey('op-note-sheet')), findsNothing);
      final got = result();
      expect(got, isA<OpNote>(), reason: 'النافذة تعيد الملاحظة الجديدة');
      expect((got! as OpNote).note, isNull);
      await simDrain(t);
    });

    testWidgets('الرفض ⇒ رسالة الخادم بالنافذة وتبقى مفتوحة؛ «حفظ» مقفلٌ بلا تغيير', (t) async {
      server.reply('PUT', '/api/v2/op-notes/21', 409, {'success': false, 'code': 'OP_NOTES_OFF', 'message': '«ملاحظة العمليّة» مطفأة الآن'});
      final result = await openSheet(t, const OpNote(canEdit: true));
      final save = find.text('حفظ الملاحظة');
      await t.tap(save);
      await t.pumpAndSettle();
      expect(server.calls('PUT', '/api/v2/op-notes/21'), isEmpty, reason: 'بلا تغيير لا حفظ');
      await t.enterText(find.descendant(of: find.byKey(const ValueKey('op-note-text')), matching: find.byType(TextField)), 'x');
      await t.pump();
      await t.tap(save);
      await t.pumpAndSettle();
      expect(server.calls('PUT', '/api/v2/op-notes/21'), hasLength(1));
      expect(find.text('«ملاحظة العمليّة» مطفأة الآن'), findsOneWidget);
      expect(find.byKey(const ValueKey('op-note-sheet')), findsOneWidget);
      expect(result(), #open, reason: 'لم تُغلق');
      await simDrain(t);
    });
  });

  test('DioException بلا ردّ لا يُسقط القراءة', () async {
    server.on('GET', '/api/v2/op-notes', (o) => throw DioException(requestOptions: o, type: DioExceptionType.connectionError));
    expect(await OpNotesApi.fetch(['1']), isNull);
  });
}

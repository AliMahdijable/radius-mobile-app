// «إشعارٌ واحد لكلّ مهمّة» (١١ ديسمبر — المالك: «من ينقر على اي حدث للتذكره يوصل اشعار تفصيلي للوكيل»): الخادم يرسل كلّ حدثٍ من
// الفنّي بمفتاح طيٍّ (`collapse_key` = field_task:<id>) ⇒ أندرويد والتطبيق مغلق يعرضه بالوسم نفسه (notify(tag, 0))، والتطبيق مفتوحاً
// يعرضه بالموضع نفسه ⇒ الأحدث يحلّ محلّ سابقه ولا تتكدّس ثلاثة إشعاراتٍ للمهمّة الواحدة. بلا مفتاحٍ ⇒ كما كان حرفاً.
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/models/app_notification.dart';
import 'package:rad_mysvcs/services/fcm_service.dart';
import 'package:rad_mysvcs/services/notif_sound_engine.dart';

RemoteMessage _msg(String id, String event, {String? collapse}) => RemoteMessage(
      messageId: id,
      notification: RemoteNotification(title: 'بدأ علي العمل', body: 'حسن (sub1) — النت مقطوع · #12 · $event'),
      data: {
        'type': 'field_task',
        'task_id': '12',
        'event': event,
        'screen': 'field_team',
        'company_admin_id': '2',
        if (collapse != null) 'collapse_key': collapse,
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final shown = <AppNotification>[];

  setUp(() {
    shown.clear();
    FcmService.debugShowSystem = (n) async => shown.add(n);
  });
  tearDown(FcmService.debugReset);

  test('collapseKeyOf: المفتاح اللاتينيّ القصير وحده؛ غيره (عربيّ، فارغ، فوق ٦٤، بمسافة، ليس نصّاً) ⇒ null', () {
    expect(FcmService.collapseKeyOf({'collapse_key': 'field_task:12'}), 'field_task:12');
    expect(FcmService.collapseKeyOf({'collapse_key': 'a.B-9_z:1'}), 'a.B-9_z:1');
    for (final bad in <Object?>['مهمّة:12', '', 'x' * 65, 'a b', 12, null]) {
      expect(FcmService.collapseKeyOf({'collapse_key': bad}), isNull, reason: '$bad');
    }
    expect(FcmService.collapseKeyOf({'type': 'field_task'}), isNull);
  });

  test('systemSlotOf: بالمفتاح ⇒ (0، المفتاح) لكلّ أحداث المهمّة؛ بلاه ⇒ معرّف الرسالة بلا وسم كما كان', () async {
    await FcmService.debugForeground(_msg('m1', 'on_way', collapse: 'field_task:12'));
    await FcmService.debugForeground(_msg('m2', 'working', collapse: 'field_task:12'));
    await FcmService.debugForeground(_msg('m3', 'done'));
    expect(shown.length, 3, reason: 'الثلاثة ترنّ والتطبيق مفتوح (field_task عاجل)');
    final a = FcmService.systemSlotOf(shown[0]);
    final b = FcmService.systemSlotOf(shown[1]);
    final c = FcmService.systemSlotOf(shown[2]);
    expect((a.id, a.tag), (0, 'field_task:12'));
    expect((b.id, b.tag), (a.id, a.tag), reason: 'الحدث الثاني يحلّ محلّ الأوّل');
    expect(c.tag, isNull);
    expect(c.id, shown[2].id.hashCode & 0x7FFFFFFF, reason: 'بلا مفتاحٍ ⇒ كما كان');
    expect(shown[1].data['task_id'], '12', reason: 'النقر يفتح المهمّة نفسها');
  });

  test('مفتاحٌ غير صالح ⇒ كما كان (لا وسم)', () async {
    await FcmService.debugForeground(_msg('m9', 'note', collapse: 'مهمّة 12'));
    final s = FcmService.systemSlotOf(shown.single);
    expect(s.tag, isNull);
    expect(s.id, shown.single.id.hashCode & 0x7FFFFFFF);
  });

  test('androidNotificationOf: الموضع والوسم داخل تفاصيل أندرويد نفسها (ما يُرسل لـshow)', () {
    AppNotification n(String id, Map<String, String> extra) => AppNotification.fromFcmPayload(
          messageId: id,
          title: 'بدأ علي العمل',
          body: 'حسن — النت مقطوع · #12',
          data: {'type': 'field_task', 'task_id': '12', ...extra},
        );
    final sounds = NotifSoundEngine.instance.current;
    final a = FcmService.androidNotificationOf(n('m1', {'collapse_key': 'field_task:12'}), sounds);
    final b = FcmService.androidNotificationOf(n('m2', {'collapse_key': 'field_task:12'}), sounds);
    expect((a.id, a.android.tag), (0, 'field_task:12'));
    expect((b.id, b.android.tag), (a.id, a.android.tag));
    final plain = n('m3', const {});
    final c = FcmService.androidNotificationOf(plain, sounds);
    expect(c.android.tag, isNull);
    expect(c.id, plain.id.hashCode & 0x7FFFFFFF);
    expect(c.android.channelId, a.android.channelId, reason: 'القناة (ونغمة «مهامّ الفريق») كما كانت');
  });
}

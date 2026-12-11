// متغيّرات رسالة الكارت كالخادم (١١ ديسمبر — المالك: «تاكد من بقية المتغيرات هم حتى نرفع اصلاح واحد»): التاريخ بتوقيت بغداد
// «2027/01/06 12:24 مساءً»، المتبقّي بالأيّام والساعات والدقائق أو «منتهي» (بالعدد وتمييزه)، المبالغ «45,000 IQD»، وما يفعله الخادم
// بعد التعبئة (عملتان متجاورتان، «N د.ع» ⇒ «IQD N»). العقد الكامل مع كود الخادم: wa_card_server_contract_test.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/whatsapp_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';

final _now = DateTime.utc(2026, 12, 11, 19); // 22:00 ببغداد

Subscriber _sub({String? expiration, int? remainingDays, String? notes, double? price}) => Subscriber(
      username: 'u1@x',
      firstname: 'علي',
      lastname: 'حسن',
      profileName: 'Basic',
      expiration: expiration,
      remainingDays: remainingDays,
      notes: notes,
      price: price,
    );

void main() {
  group('تاريخ الانتهاء', () {
    test('بتوقيت بغداد: سنة/شهر/يوم، ساعة ١٢ بلا صفرٍ قبلها، بلا ثوانٍ', () {
      expect(WhatsAppApi.expiryForMessage('2027-01-06 12:24:00'), '2027/01/06 12:24 مساءً');
      expect(WhatsAppApi.expiryForMessage('2026-12-17 01:20:00'), '2026/12/17 1:20 صباحاً');
      expect(WhatsAppApi.expiryForMessage('2026-12-25 00:30:00'), '2026/12/25 12:30 صباحاً', reason: 'منتصف الليل 12 صباحاً');
      expect(WhatsAppApi.expiryForMessage('2026-12-25 23:59'), '2026/12/25 11:59 مساءً', reason: 'بلا ثوانٍ');
      expect(WhatsAppApi.expiryForMessage('2026-12-25'), '2026/12/25 12:00 صباحاً');
    });

    test('نصٌّ بمنطقة (Z أو إزاحة) ⇒ يُحوَّل لساعة بغداد لا يُطبع بساعته', () {
      expect(WhatsAppApi.expiryForMessage('2026-12-17T09:20:00Z'), '2026/12/17 12:20 مساءً');
      expect(WhatsAppApi.expiryForMessage('2026-12-17T09:20:00+00:00'), '2026/12/17 12:20 مساءً');
      expect(WhatsAppApi.expiryForMessage('2026-12-17T12:20:00+03:00'), '2026/12/17 12:20 مساءً');
    });

    test('فارغ ⇒ فارغ، ولا يُقرأ ⇒ النصّ كما جاء', () {
      expect(WhatsAppApi.expiryForMessage(null), '');
      expect(WhatsAppApi.expiryForMessage('  '), '');
      expect(WhatsAppApi.expiryForMessage('غير محدد'), 'غير محدد');
    });
  });

  group('المتبقّي', () {
    String rem(String? exp, [int? days]) => WhatsAppApi.remainingForMessage(exp, days, _now);

    test('أيّامٌ وساعاتٌ ودقائق بتمييزها', () {
      expect(rem('2026-12-17 01:20:00'), '5 أيام و 3 ساعات و 20 دقيقة');
      expect(rem('2026-12-11 22:40:00'), '40 دقيقة');
      expect(rem('2026-12-21 22:00:00'), '10 أيام');
      expect(rem('2026-12-12 23:01:00'), 'يوم و ساعة و دقيقة');
      expect(rem('2026-12-14 00:02:00'), 'يومين و ساعتين و دقيقتين');
      expect(rem('2026-12-27 09:15:00'), '15 يوماً و 11 ساعة و 15 دقيقة');
    });

    test('انتهى ⇒ «منتهي» لا «-3»، وأقلّ من دقيقة', () {
      expect(rem('2026-12-08 10:00:00', -3), 'منتهي');
      expect(rem('2026-12-11 22:00:00', 0), 'منتهي', reason: 'اللحظة نفسها');
      expect(rem('2026-12-11 22:00:30'), 'أقل من دقيقة');
    });

    test('بلا تاريخ ⇒ أيّام الساس إن لم تكن سالبة؛ تاريخٌ لا يُقرأ ⇒ فارغ', () {
      expect(rem(null, 5), '5 أيام');
      expect(rem('', 1), 'يوم');
      expect(rem(null, -2), '');
      expect(rem(null), '');
      expect(rem('غير محدد', 5), '');
    });

    test('«{days_remaining} يوم» في القالب ⇒ لا تتكرّر الوحدة؛ والقالب بلاها كما هو', () {
      final s = _sub(expiration: '2026-12-17 01:20:00');
      expect(WhatsAppApi.renderForSubscriber('⏳ الأيام المتبقية: {days_remaining} يوم', s, now: _now),
          '⏳ الأيام المتبقية: 5 أيام و 3 ساعات و 20 دقيقة');
      expect(WhatsAppApi.renderForSubscriber('متبقٍّ {remaining_days} أيام على انتهاء', s, now: _now),
          'متبقٍّ 5 أيام و 3 ساعات و 20 دقيقة على انتهاء');
      expect(WhatsAppApi.renderForSubscriber('باقٍ: {days_remaining}', s, now: _now), 'باقٍ: 5 أيام و 3 ساعات و 20 دقيقة');
      expect(WhatsAppApi.renderForSubscriber('{days_remaining} يومية', s, now: _now), '5 أيام و 3 ساعات و 20 دقيقة يومية',
          reason: 'كلمةٌ أطول ليست الوحدة');
      final ended = _sub(expiration: '2026-12-08 10:00:00', remainingDays: -3);
      expect(WhatsAppApi.renderForSubscriber('⏳ الأيام المتبقية: {days_remaining} يوم', ended, now: _now),
          '⏳ الأيام المتبقية: منتهي');
    });
  });

  group('المبالغ وما بعد التعبئة', () {
    test('«45,000 IQD»، والصفر «0»، والرصيد بلا إشارة', () {
      expect(WhatsAppApi.msgIQD(45000), '45,000 IQD');
      expect(WhatsAppApi.msgIQD(-8250.9), '8,251 IQD');
      final s = _sub(notes: '-35000', price: 45000);
      expect(WhatsAppApi.renderForSubscriber('{debt_amount}|{credit_amount}|{balance}|{package_price}', s, now: _now),
          '35,000 IQD|0|35,000 IQD|45,000 IQD');
    });

    test('عملتان متجاورتان ⇒ الأولى؛ و«N د.ع» ⇒ «IQD N» كالخادم عند الإرسال', () {
      final s = _sub(price: 45000);
      expect(WhatsAppApi.renderForSubscriber('السعر: {package_price} دينار', s, now: _now), 'السعر: 45,000 IQD');
      expect(WhatsAppApi.renderForSubscriber('السعر: {package_price} د.ع', s, now: _now), 'السعر: 45,000 IQD');
      expect(WhatsAppApi.renderForSubscriber('رسم التوصيل 5,000 د.ع', s, now: _now), 'رسم التوصيل IQD 5,000');
      expect(WhatsAppApi.dedupeCurrency('IQD IQD'), 'IQD');
      expect(WhatsAppApi.dedupeCurrency('بالدينار العراقيّ'), 'بالدينار العراقيّ');
    });
  });
}

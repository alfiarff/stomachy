import 'package:flutter_test/flutter_test.dart';
import 'package:stomachy/screens/notification_screen.dart';
import 'package:stomachy/services/notification_service.dart';

void main() {
  group('AppNotification & LocalNotification visibility/unread logic', () {
    test('future visibleAt notifications are not countable or visible', () {
      final now = DateTime.now();
      final futureReminder = LocalNotification(
        id: 'consultation_c1_reminder_before_end',
        type: 'consultation',
        title: 'Konsultasi Segera Berakhir',
        body: 'Konsultasi akan berakhir dalam 5 menit.',
        createdAt: now.add(const Duration(minutes: 10)),
        visibleAt: now.add(const Duration(minutes: 10)),
        isRead: false,
        contentId: 'c1',
      );

      expect(futureReminder.isVisible, isFalse);
      expect(AppNotification.isCountableUnread(futureReminder), isFalse);
    });

    test('visible unread fresh notification is countable until marked read', () {
      final now = DateTime.now();
      final booking = LocalNotification(
        id: 'consultation_c1_booking',
        type: 'consultation',
        title: 'Booking Berhasil',
        body: 'Konsultasi berhasil dibuat.',
        createdAt: now.subtract(const Duration(minutes: 1)),
        isRead: false,
        contentId: 'c1',
      );

      expect(booking.isVisible, isTrue);
      expect(AppNotification.isCountableUnread(booking), isTrue);

      final readBooking = booking.copyWith(isRead: true);
      expect(AppNotification.isCountableUnread(readBooking), isFalse);
    });

    test('stale notifications older than 24 hours are not counted as unread', () {
      final oldNotif = LocalNotification(
        id: 'old_1',
        type: 'consultation',
        title: 'Lama',
        body: 'Sudah lewat 24 jam',
        createdAt: DateTime.now().subtract(const Duration(hours: 25)),
        isRead: false,
        contentId: null,
      );

      expect(AppNotification.isFresh(oldNotif), isFalse);
      expect(AppNotification.isCountableUnread(oldNotif), isFalse);
    });
  });

  group('NotificationService chat deduplication', () {
    test('each unique messageId registers once and blocks duplicates', () {
      expect(NotificationService.registerChatMessageIfNew('msg_a'), isTrue);
      expect(NotificationService.registerChatMessageIfNew('msg_b'), isTrue);
      expect(NotificationService.registerChatMessageIfNew('msg_c'), isTrue);
      expect(NotificationService.registerChatMessageIfNew('msg_a'), isFalse);
      expect(NotificationService.registerChatMessageIfNew('msg_b'), isFalse);
    });

    test('doctor booking notification message formats patient name cleanly', () {
      expect(
        NotificationService.buildDoctorBookingBody("Alfiatul Rofi'ah"),
        "Pasien Alfiatul Rofi'ah telah melakukan booking konsultasi dengan Anda.",
      );
      expect(
        NotificationService.buildDoctorBookingBody('   '),
        'Pasien Pasien telah melakukan booking konsultasi dengan Anda.',
      );
    });
  });
}

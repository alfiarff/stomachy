import 'package:flutter_test/flutter_test.dart';
import 'package:stomachy/screens/doctor/doctor_notification_screen.dart';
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

  group('Notification tap routing (User & Doctor)', () {
    LocalNotification makeNotif({
      required String id,
      required String type,
      required String title,
      String? contentId,
    }) {
      return LocalNotification(
        id: id,
        type: type,
        title: title,
        body: 'Body',
        createdAt: DateTime.now(),
        isRead: false,
        contentId: contentId,
      );
    }

    test('extractConsultationId uses contentId or parses legacy consultation IDs', () {
      expect(
        AppNotification.extractConsultationId(
          makeNotif(id: 'chat_m1', type: 'chat', title: 'Pesan', contentId: 'c99'),
        ),
        'c99',
      );
      expect(
        AppNotification.extractConsultationId(
          makeNotif(
            id: 'consultation_abc_123_booking',
            type: 'consultation',
            title: 'Booking Berhasil',
          ),
        ),
        'abc_123',
      );
      expect(
        AppNotification.extractConsultationId(
          makeNotif(
            id: 'consultation_c42_started',
            type: 'consultation',
            title: 'Waktunya Konsultasi!',
          ),
        ),
        'c42',
      );
      expect(
        AppNotification.extractConsultationId(
          makeNotif(
            id: 'consultation_c42_completed',
            type: 'consultation',
            title: 'Konsultasi Selesai',
          ),
        ),
        'c42',
      );
      expect(
        AppNotification.extractConsultationId(
          makeNotif(
            id: 'legacy_random_id',
            type: 'consultation',
            title: 'Konsultasi Selesai',
          ),
        ),
        isNull,
      );
      expect(
        AppNotification.extractContentId(
          makeNotif(
            id: 'content_makanan_food123',
            type: 'makanan',
            title: 'Rekomendasi Makanan Baru',
          ),
        ),
        'food123',
      );
      expect(
        AppNotification.extractContentId(
          makeNotif(
            id: 'content_olahraga_sport456',
            type: 'olahraga',
            title: 'Rekomendasi Olahraga Baru',
          ),
        ),
        'sport456',
      );
    });

    test('resolves all 8 User notification routes accurately', () {
      expect(
        resolveUserNotificationRoute(
          makeNotif(id: 'a1', type: 'artikel', title: 'Artikel Baru Tersedia', contentId: 'art1'),
        ),
        UserNotificationRoute.articleDetail,
      );
      expect(
        resolveUserNotificationRoute(
          makeNotif(id: 'm1', type: 'makanan', title: 'Rekomendasi Makanan Baru', contentId: 'fd1'),
        ),
        UserNotificationRoute.foodRecommendation,
      );
      expect(
        resolveUserNotificationRoute(
          makeNotif(id: 'o1', type: 'olahraga', title: 'Rekomendasi Olahraga Baru', contentId: 'sp1'),
        ),
        UserNotificationRoute.sportRecommendation,
      );
      expect(
        resolveUserNotificationRoute(
          makeNotif(id: 'consultation_c1_booking', type: 'consultation', title: 'Booking Berhasil', contentId: 'c1'),
        ),
        UserNotificationRoute.consultationsTab,
      );
      expect(
        resolveUserNotificationRoute(
          makeNotif(
            id: 'consultation_c1_reminder_before_start',
            type: 'consultation',
            title: 'Konsultasi Segera Dimulai',
            contentId: 'c1',
          ),
        ),
        UserNotificationRoute.consultationsTab,
      );
      expect(
        resolveUserNotificationRoute(
          makeNotif(
            id: 'consultation_c1_started',
            type: 'consultation',
            title: 'Waktunya Konsultasi!',
            contentId: 'c1',
          ),
        ),
        UserNotificationRoute.consultationChat,
      );
      expect(
        resolveUserNotificationRoute(
          makeNotif(id: 'chat_msg1', type: 'chat', title: 'Pesan baru dari Dokter', contentId: 'c1'),
        ),
        UserNotificationRoute.consultationChat,
      );
      expect(
        resolveUserNotificationRoute(
          makeNotif(
            id: 'consultation_c1_completed',
            type: 'consultation',
            title: 'Konsultasi Selesai',
            contentId: 'c1',
          ),
        ),
        UserNotificationRoute.consultationCompleted,
      );
    });

    test('resolves all Doctor notification routes accurately', () {
      expect(
        resolveDoctorNotificationRoute(
          makeNotif(
            id: 'consultation_c1_booking',
            type: 'consultation',
            title: 'Konsultasi Baru',
            contentId: 'c1',
          ),
        ),
        DoctorNotificationRoute.chatList,
      );
      expect(
        resolveDoctorNotificationRoute(
          makeNotif(
            id: 'consultation_c1_reminder_before_start',
            type: 'consultation',
            title: 'Konsultasi Segera Dimulai',
            contentId: 'c1',
          ),
        ),
        DoctorNotificationRoute.patientsList,
      );
      expect(
        resolveDoctorNotificationRoute(
          makeNotif(
            id: 'consultation_c1_started',
            type: 'consultation',
            title: 'Konsultasi Dimulai',
            contentId: 'c1',
          ),
        ),
        DoctorNotificationRoute.patientChat,
      );
      expect(
        resolveDoctorNotificationRoute(
          makeNotif(
            id: 'chat_msg1',
            type: 'pesan_pasien',
            title: 'Pesan Baru dari alfia',
            contentId: 'c1',
          ),
        ),
        DoctorNotificationRoute.patientChat,
      );
      expect(
        resolveDoctorNotificationRoute(
          makeNotif(
            id: 'consultation_c1_completed',
            type: 'consultation',
            title: 'Konsultasi Selesai',
            contentId: 'c1',
          ),
        ),
        DoctorNotificationRoute.consultationCompleted,
      );
      expect(
        resolveDoctorNotificationRoute(
          makeNotif(id: 'unknown_1', type: 'info', title: 'Info'),
        ),
        DoctorNotificationRoute.none,
      );
    });
  });
}

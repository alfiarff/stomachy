import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import '../screens/notification_screen.dart';
import '../services/admin_content_service.dart';
import '../screens/user_content_detail_screen.dart';
import '../screens/admin/admin_article_detail_screen.dart';

class NotificationService {
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  static Map<String, dynamic>? _pendingContentPayload;
  static bool _contentNavigationReady = false;
  static bool _handlingContentTap = false;

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static Future<void> init() async {
    tzdata.initializeTimeZones();

    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    const DarwinInitializationSettings iosSettings =
        DarwinInitializationSettings();

    const InitializationSettings settings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _plugin.initialize(
      settings,
      onDidReceiveNotificationResponse: (
        NotificationResponse response,
      ) {
        _handleNotificationTap(response.payload);
      },
    );

    // Minta izin notifikasi dan alarm terjadwal pada Android.
    final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.requestNotificationsPermission();
    await androidPlugin?.requestExactAlarmsPermission();

    final iosPlugin = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    await iosPlugin?.requestPermissions(
      alert: true,
      badge: true,
      sound: true,
    );

    // Tangani notifikasi yang membuka aplikasi dari kondisi tertutup.
    final launchDetails =
        await _plugin.getNotificationAppLaunchDetails();

    if (launchDetails?.didNotificationLaunchApp == true) {
      _handleNotificationTap(
        launchDetails?.notificationResponse?.payload,
      );
    }

    await _setupFirebaseMessaging();
    await syncWeeklyScreeningFromSettings();

    debugPrint('NotificationService berhasil diinisialisasi.');
  }

  static void _handleNotificationTap(String? payload) {
    if (payload == null || payload.trim().isEmpty) return;

    try {
      final decoded = jsonDecode(payload);

      if (decoded is! Map) {
        debugPrint('NOTIFIKASI: format payload tidak valid.');
        return;
      }

      final type = decoded['type']
          ?.toString()
          .trim()
          .toLowerCase();

      final contentId = decoded['contentId']?.toString().trim();

      const supportedTypes = <String>{
        'artikel',
        'edukasi',
        'makanan',
        'olahraga',
      };

      if (type == null ||
          contentId == null ||
          contentId.isEmpty ||
          !supportedTypes.contains(type)) {
        debugPrint('NOTIFIKASI: payload konten tidak valid.');
        return;
      }

      // Simpan payload jika Navigator belum siap atau sedang bernavigasi.
      _pendingContentPayload = <String, dynamic>{
        'type': type,
        'contentId': contentId,
      };

      _openPendingContentNotification();
    } catch (e) {
      debugPrint('NOTIFIKASI: payload gagal dibaca: $e');
    }
  }

  /// Panggil setelah aplikasi dan Navigator siap digunakan.
  static void markContentNavigationReady() {
    _contentNavigationReady = true;
    _openPendingContentNotification();
  }

  static Future<void> _openPendingContentNotification() async {
    if (!_contentNavigationReady ||
        _handlingContentTap ||
        _pendingContentPayload == null) {
      return;
    }

    final navigator = navigatorKey.currentState;
    if (navigator == null) return;

    final payload = _pendingContentPayload!;
    _pendingContentPayload = null;
    _handlingContentTap = true;

    try {
      final type = payload['type'] as String;
      final contentId = payload['contentId'] as String;

      if (type == 'artikel') {
        final doc = await FirebaseFirestore.instance
            .collection('articles')
            .doc(contentId)
            .get();

        if (!doc.exists) {
          debugPrint('NOTIFIKASI: artikel tidak ditemukan: $contentId');
          return;
        }

        final article = AdminArticle.fromFirestore(doc);

        await navigator.push(
          MaterialPageRoute(
            builder: (_) =>
                AdminArticleDetailScreen(article: article),
          ),
        );

        return;
      }

      final doc = await FirebaseFirestore.instance
          .collection('contents')
          .doc(contentId)
          .get();

      if (!doc.exists) {
        debugPrint('NOTIFIKASI: konten tidak ditemukan: $contentId');
        return;
      }

      final content = AdminContentItem.fromFirestore(doc);

      await navigator.push(
        MaterialPageRoute(
          builder: (_) => UserContentDetailScreen(item: content),
        ),
      );
    } catch (e) {
      debugPrint(
        'NOTIFIKASI: gagal membuka detail dari popup: $e',
      );
    } finally {
      _handlingContentTap = false;

      // Proses ketukan berikutnya jika ada.
      if (_pendingContentPayload != null) {
        _openPendingContentNotification();
      }
    }
  }

  static const int kWeeklyScreeningId = 1001;
  static const int _consultationReminderBaseId = 200000;
  static const int _doctorReplyBaseId = 300000;
  static const int _patientMessageBaseId = 400000;

  // =============================================================
  // ID BASE UNTUK NOTIFIKASI KONTEN (BARU)
  // =============================================================
  static const int _contentNotifBaseId = 500000;
  static const int _articleNotifBaseId = 550000;

  // =============================================================
  // SINYAL PEMBARUAN BADGE LONCENG
  // =============================================================

  static final ValueNotifier<int> badgeSignal = ValueNotifier<int>(0);

  // =============================================================
// FORMAT NAMA DOKTER
// =============================================================

static String _formatDoctorName(String name) {
  final trimmedName = name.trim();

  if (trimmedName.isEmpty) return trimmedName;

  if (RegExp(
    r'^dr\.?\s+',
    caseSensitive: false,
  ).hasMatch(trimmedName)) {
    return trimmedName;
  }

  return 'dr. $trimmedName';
}

  static void _notifyBadgeChanged() {
    badgeSignal.value = badgeSignal.value + 1;
  }

  static void notifyBadgeChanged() {
    _notifyBadgeChanged();
  }

  // =============================================================
  // GLOBAL CHAT & CONSULTATION WATCHER
  // =============================================================

  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
      _watcherSubAsPatient;

  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
      _watcherSubAsDoctor;

  static final Map<String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
      _messageSubsByConsultation =
      <String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>{};

  static final Map<String, bool> _messageBaselineReady = <String, bool>{};

  static final Map<String, Map<String, dynamic>> _watchedConsultations =
      <String, Map<String, dynamic>>{};

  static final Set<String> _scheduledConsultationIds = <String>{};
  static final Set<String> _handledCompletedConsultations = <String>{};
  static final Set<String> _processingCompletedConsultations = <String>{};
  static final Set<String> _handledDoctorBookingIds = <String>{};
  static final Set<String> _processingDoctorBookingIds = <String>{};
  static final Set<String> _shownBookingIds = <String>{};

  static Timer? _statusSyncTimer;
  static bool _syncingConsultationStatuses = false;

  static String? _watcherUid;
  static String? activeChatConsultationId;

  static final Set<String> _shownChatMessageIds = <String>{};
  static final Set<String> _processingChatMessageIds = <String>{};

  static bool registerChatMessageIfNew(String messageId) {
    if (messageId.isEmpty) return false;

    if (_shownChatMessageIds.length > 2000) {
      _shownChatMessageIds.clear();
    }

    if (_shownChatMessageIds.contains(messageId)) return false;

    _shownChatMessageIds.add(messageId);
    return true;
  }

  static bool isChatMessageShown(String messageId) {
    return _shownChatMessageIds.contains(messageId);
  }

  static void markChatMessageShown(String messageId) {
    if (messageId.isEmpty) return;
    _shownChatMessageIds.add(messageId);
  }

  static Future<void> startChatWatcher() async {
    final User? user = FirebaseAuth.instance.currentUser;

    if (user == null) return;

    final bool alreadyRunning =
        _watcherUid == user.uid &&
        (_watcherSubAsPatient != null ||
            _watcherSubAsDoctor != null);

    if (alreadyRunning) return;

    await stopChatWatcher();

    _watcherUid = user.uid;

    final FirebaseFirestore firestore = FirebaseFirestore.instance;

    _watcherSubAsPatient = firestore
        .collection('consultations')
        .where('userId', isEqualTo: user.uid)
        .snapshots()
        .listen(_handleConsultationSnapshot);

    _watcherSubAsDoctor = firestore
        .collection('consultations')
        .where('doctorId', isEqualTo: user.uid)
        .snapshots()
        .listen(_handleConsultationSnapshot);

    _statusSyncTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => syncConsultationStatusesForCurrentUser(),
    );
    unawaited(syncConsultationStatusesForCurrentUser());

    debugPrint('WATCHER: aktif untuk user ${user.uid}');
  }

  static Future<void> stopChatWatcher() async {
    _statusSyncTimer?.cancel();
    _statusSyncTimer = null;

    await _watcherSubAsPatient?.cancel();
    await _watcherSubAsDoctor?.cancel();

    for (final sub in _messageSubsByConsultation.values) {
      await sub.cancel();
    }
    _messageSubsByConsultation.clear();
    _messageBaselineReady.clear();
    _watchedConsultations.clear();
    _scheduledConsultationIds.clear();
    _handledCompletedConsultations.clear();
    _processingCompletedConsultations.clear();
    _handledDoctorBookingIds.clear();
    _processingDoctorBookingIds.clear();
    _processingChatMessageIds.clear();

    _watcherSubAsPatient = null;
    _watcherSubAsDoctor = null;
    _watcherUid = null;
    activeChatConsultationId = null;

    debugPrint('WATCHER: dihentikan.');
  }

  static DateTime? _parseTimestamp(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    if (value != null) return DateTime.tryParse(value.toString());
    return null;
  }

  static DateTime? _consultationStartTime(Map<String, dynamic> data) {
    return _parseTimestamp(data['consultationTimestamp']);
  }

  static DateTime? _consultationEndTime(
    Map<String, dynamic> data,
    DateTime? startTime,
  ) {
    final explicitEnd = _parseTimestamp(data['consultationEndTimestamp']);
    if (explicitEnd != null) return explicitEnd;
    if (startTime == null) return null;
    final duration = (data['durationMinutes'] as num?)?.toInt() ?? 60;
    return startTime.add(Duration(minutes: duration));
  }

  static String _counterpartName({
    required Map<String, dynamic> data,
    required bool iAmDoctor,
  }) {
    String name = iAmDoctor
        ? (data['userName'] ?? data['name'] ?? '').toString().trim()
        : (data['doctorName'] ?? '').toString().trim();

    if (name.isEmpty) {
      return iAmDoctor ? 'Pasien' : 'Dokter';
    }
    return iAmDoctor ? name : _formatDoctorName(name);
  }

  static Future<void> _handleConsultationSnapshot(
    QuerySnapshot<Map<String, dynamic>> snapshot,
  ) async {
    final User? user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    bool needsStatusSync = false;
    final DateTime now = DateTime.now();

    for (final doc in snapshot.docs) {
      final data = doc.data();
      _watchedConsultations[doc.id] = data;

      final String status =
          (data['status'] ?? '').toString().trim().toLowerCase();
      final bool iAmDoctor = (data['doctorId'] ?? '').toString() == user.uid;
      final DateTime? startTime = _consultationStartTime(data);
      final DateTime? endTime = _consultationEndTime(data, startTime);

      if (status == 'booked') {
        if (iAmDoctor && (endTime == null || endTime.isAfter(now))) {
          unawaited(
            handleDoctorNewBooking(
              consultationId: doc.id,
              consultationData: data,
            ),
          );
        }

        if (startTime != null && endTime != null) {
          if (endTime.isAfter(now) &&
              !_scheduledConsultationIds.contains(doc.id)) {
            _scheduledConsultationIds.add(doc.id);
            unawaited(
              scheduleConsultationNotifications(
                consultationId: doc.id,
                consultationStartTime: startTime,
                consultationEndTime: endTime,
                doctorName: (data['doctorName'] ?? 'Dokter').toString(),
                patientName:
                    (data['userName'] ?? data['name'] ?? 'Pasien').toString(),
                forDoctor: iAmDoctor,
              ),
            );
          }
          if (!now.isBefore(startTime)) {
            needsStatusSync = true;
          }
        }
      } else if (status == 'active') {
        if (iAmDoctor) {
          final createdAt = _parseTimestamp(data['createdAt']);
          if (createdAt != null &&
              createdAt.isAfter(now.subtract(AppNotification.freshWindow))) {
            unawaited(
              handleDoctorNewBooking(
                consultationId: doc.id,
                consultationData: data,
              ),
            );
          }
        }

        _ensureMessageSubscription(doc.id, data, user.uid);

        if (startTime != null && endTime != null) {
          if (endTime.isAfter(now) &&
              !_scheduledConsultationIds.contains(doc.id)) {
            _scheduledConsultationIds.add(doc.id);
            unawaited(
              scheduleConsultationNotifications(
                consultationId: doc.id,
                consultationStartTime: startTime,
                consultationEndTime: endTime,
                doctorName: (data['doctorName'] ?? 'Dokter').toString(),
                patientName:
                    (data['userName'] ?? data['name'] ?? 'Pasien').toString(),
                forDoctor: iAmDoctor,
              ),
            );
          }
          if (!now.isBefore(endTime)) {
            needsStatusSync = true;
          }
        }
      } else if (status == 'completed' || status == 'selesai' || status == 'done') {
        final sub = _messageSubsByConsultation.remove(doc.id);
        if (sub != null) {
          unawaited(sub.cancel());
        }
        _messageBaselineReady.remove(doc.id);

        if (!_handledCompletedConsultations.contains(doc.id)) {
          unawaited(
            handleConsultationCompleted(
              consultationId: doc.id,
              consultationData: data,
            ),
          );
        }
      }
    }

    if (needsStatusSync) {
      unawaited(syncConsultationStatusesForCurrentUser());
    }
  }

  static String buildDoctorBookingBody(String patientName) {
    final trimmed = patientName.trim();
    final displayName = trimmed.isEmpty ? 'Pasien' : trimmed;
    return 'Pasien $displayName telah melakukan booking konsultasi dengan Anda.';
  }

  static Future<void> handleDoctorNewBooking({
    required String consultationId,
    required Map<String, dynamic> consultationData,
  }) async {
    final User? user = FirebaseAuth.instance.currentUser;
    if (user == null || consultationId.trim().isEmpty) return;

    final String doctorId = (consultationData['doctorId'] ?? '').toString();
    if (doctorId != user.uid) return;

    if (_handledDoctorBookingIds.contains(consultationId) ||
        _processingDoctorBookingIds.contains(consultationId)) {
      return;
    }

    _processingDoctorBookingIds.add(consultationId);
    try {
      final String notifId = 'consultation_${consultationId}_booking';
      final existingNotif = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('notifications')
          .doc(notifId)
          .get();

      if (existingNotif.exists) {
        _handledDoctorBookingIds.add(consultationId);
        return;
      }

      final String patientName =
          (consultationData['userName'] ?? consultationData['name'] ?? '')
              .toString()
              .trim();
      final String body = buildDoctorBookingBody(patientName);

      await AppNotification.create(
        uid: user.uid,
        type: 'consultation',
        title: 'Konsultasi Baru',
        body: body,
        notificationId: notifId,
        createdAt: DateTime.now(),
        respectSetting: false,
        overwriteExisting: false,
        contentId: consultationId,
      );

      const NotificationDetails details = NotificationDetails(
        android: AndroidNotificationDetails(
          'consultation_booking',
          'Booking Konsultasi',
          channelDescription: 'Notifikasi saat booking konsultasi berhasil',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      );

      await _plugin.show(
        _consultationId(consultationId) + 50001,
        'Konsultasi Baru',
        body,
        details,
      );

      _handledDoctorBookingIds.add(consultationId);
    } catch (e) {
      debugPrint('NOTIFIKASI BOOKING DOKTER ERROR: $e');
    } finally {
      _processingDoctorBookingIds.remove(consultationId);
    }
  }

  static void _ensureMessageSubscription(
    String consultationId,
    Map<String, dynamic> consultationData,
    String uid,
  ) {
    if (_messageSubsByConsultation.containsKey(consultationId)) return;

    final stream = FirebaseFirestore.instance
        .collection('consultations')
        .doc(consultationId)
        .collection('messages')
        .orderBy('createdAt', descending: false)
        .snapshots();

    _messageSubsByConsultation[consultationId] = stream.listen(
      (msgSnapshot) async {
        final latestData =
            _watchedConsultations[consultationId] ?? consultationData;
        final bool isInitial = !(_messageBaselineReady[consultationId] ?? false);
        _messageBaselineReady[consultationId] = true;

        final bool iAmDoctor =
            (latestData['doctorId'] ?? '').toString() == uid;
        final int unreadCount = iAmDoctor
            ? (latestData['unreadForDoctor'] as num?)?.toInt() ?? 0
            : (latestData['unreadForUser'] as num?)?.toInt() ?? 0;
        final DateTime? lastReadAt = _parseTimestamp(
          iAmDoctor
              ? latestData['lastReadByDoctorAt']
              : latestData['lastReadByUserAt'],
        );

        if (isInitial) {
          for (final doc in msgSnapshot.docs) {
            final msgData = doc.data();
            final DateTime? msgCreatedAt = _parseTimestamp(msgData['createdAt']);
            final bool isUnreadInitial = unreadCount > 0 &&
                (lastReadAt == null ||
                    (msgCreatedAt != null && msgCreatedAt.isAfter(lastReadAt)));

            if (isUnreadInitial) {
              await processIncomingChatMessage(
                messageId: doc.id,
                messageData: msgData,
                consultationId: consultationId,
                consultationData: latestData,
              );
            } else {
              _shownChatMessageIds.add(doc.id);
            }
          }
          return;
        }

        for (final change in msgSnapshot.docChanges) {
          if (change.type != DocumentChangeType.added) continue;
          await processIncomingChatMessage(
            messageId: change.doc.id,
            messageData: change.doc.data() ?? const <String, dynamic>{},
            consultationId: consultationId,
            consultationData: latestData,
          );
        }
      },
      onError: (Object error) {
        debugPrint('WATCHER MESSAGES ERROR ($consultationId): $error');
      },
    );
  }

  static Future<void> processIncomingChatMessage({
    required String messageId,
    required Map<String, dynamic> messageData,
    required String consultationId,
    required Map<String, dynamic> consultationData,
  }) async {
    final User? user = FirebaseAuth.instance.currentUser;
    if (user == null || messageId.isEmpty) return;

    if (_processingChatMessageIds.contains(messageId) ||
        _shownChatMessageIds.contains(messageId)) {
      return;
    }

    _processingChatMessageIds.add(messageId);
    try {
      final String senderId = (messageData['senderId'] ?? '').toString();
      final String senderRole =
          (messageData['senderRole'] ?? '').toString().trim().toLowerCase();
      final String message = (messageData['message'] ?? '').toString().trim();

      if (message.isEmpty || senderId == user.uid) {
        _shownChatMessageIds.add(messageId);
        return;
      }

      final bool iAmDoctor =
          (consultationData['doctorId'] ?? '').toString() == user.uid;

      if (iAmDoctor) {
        final bool isPatientMsg = senderRole == 'user' ||
            senderRole == 'patient' ||
            senderRole == 'pasien';
        if (!isPatientMsg) {
          _shownChatMessageIds.add(messageId);
          return;
        }
      } else {
        final bool isDoctorMsg =
            senderRole == 'doctor' || senderRole == 'dokter';
        if (!isDoctorMsg) {
          _shownChatMessageIds.add(messageId);
          return;
        }
      }

      final String notifId = 'chat_$messageId';
      final existingNotification = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('notifications')
          .doc(notifId)
          .get();

      if (existingNotification.exists) {
        _shownChatMessageIds.add(messageId);
        return;
      }

      _shownChatMessageIds.add(messageId);

      final String counterpart = _counterpartName(
        data: consultationData,
        iAmDoctor: iAmDoctor,
      );

      final bool alreadyViewedInOpenChat =
          activeChatConsultationId == consultationId;

      if (iAmDoctor) {
        await showPatientMessage(
          messageId: messageId,
          patientName: counterpart,
          message: message,
        );

        await AppNotification.create(
          uid: user.uid,
          type: 'pesan_pasien',
          title: 'Pesan Baru dari $counterpart',
          body: message,
          notificationId: notifId,
          contentId: consultationId,
          overwriteExisting: false,
          isRead: alreadyViewedInOpenChat,
        );
      } else {
        await showDoctorReply(
          messageId: messageId,
          doctorName: counterpart,
          message: message,
        );

        await AppNotification.create(
          uid: user.uid,
          type: 'chat',
          title: 'Pesan baru dari Dokter',
          body: '$counterpart: "$message"',
          notificationId: notifId,
          respectSetting: false,
          contentId: consultationId,
          overwriteExisting: false,
          isRead: alreadyViewedInOpenChat,
        );
      }

      _notifyBadgeChanged();
      debugPrint(
        'WATCHER: notifikasi chat dibuat (messageId: $messageId)',
      );
    } catch (e) {
      debugPrint('WATCHER: gagal membuat notifikasi chat = $e');
    } finally {
      _processingChatMessageIds.remove(messageId);
    }
  }

  static Future<void> syncConsultationStatusesForCurrentUser() async {
    if (_syncingConsultationStatuses) return;

    final User? user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    _syncingConsultationStatuses = true;
    try {
      final db = FirebaseFirestore.instance;
      final asPatient = await db
          .collection('consultations')
          .where('userId', isEqualTo: user.uid)
          .get();
      final asDoctor = await db
          .collection('consultations')
          .where('doctorId', isEqualTo: user.uid)
          .get();

      final docsById = <String, QueryDocumentSnapshot<Map<String, dynamic>>>{};
      for (final d in asPatient.docs) {
        docsById[d.id] = d;
      }
      for (final d in asDoctor.docs) {
        docsById[d.id] = d;
      }

      for (final doc in docsById.values) {
        final rawStatus =
            (doc.data()['status'] ?? '').toString().trim().toLowerCase();
        if (rawStatus != 'booked' && rawStatus != 'active') continue;

        final consultationRef = doc.reference;
        final transition = await db.runTransaction<String?>((transaction) async {
          final freshSnapshot = await transaction.get(consultationRef);
          if (!freshSnapshot.exists) return null;

          final data = freshSnapshot.data() ?? {};
          final status = (data['status'] ?? '').toString().trim().toLowerCase();
          if (status != 'booked' && status != 'active') return null;

          final startTime = _consultationStartTime(data);
          if (startTime == null) return null;
          final endTime = _consultationEndTime(data, startTime);
          if (endTime == null) return null;

          final now = DateTime.now();
          if (now.isBefore(startTime)) return null;

          if (!now.isBefore(endTime)) {
            transaction.update(consultationRef, {
              'status': 'completed',
              'completedAt': FieldValue.serverTimestamp(),
              'updatedAt': FieldValue.serverTimestamp(),
            });
            return status == 'booked' ? 'started_and_completed' : 'completed';
          }

          if (status == 'booked') {
            transaction.update(consultationRef, {
              'status': 'active',
              'updatedAt': FieldValue.serverTimestamp(),
            });
            return 'started';
          }

          return null;
        });

        if (transition == null) continue;

        final data = doc.data();
        final bool iAmDoctor = (data['doctorId'] ?? '').toString() == user.uid;
        final String counterpart = _counterpartName(
          data: data,
          iAmDoctor: iAmDoctor,
        );

        if (transition == 'started' || transition == 'started_and_completed') {
          try {
            await AppNotification.create(
              uid: user.uid,
              type: 'consultation',
              title: iAmDoctor ? 'Konsultasi Dimulai' : 'Waktunya Konsultasi!',
              body: iAmDoctor
                  ? 'Konsultasi dengan $counterpart sudah dimulai.'
                  : 'Konsultasi dengan $counterpart sudah dimulai. anda bisa mulai chat sekarang.',
              notificationId: 'consultation_${doc.id}_started',
              respectSetting: false,
              overwriteExisting: false,
              contentId: doc.id,
            );
          } catch (e) {
            debugPrint('Notifikasi mulai konsultasi gagal: $e');
          }
        }

        if (transition == 'completed' ||
            transition == 'started_and_completed') {
          await handleConsultationCompleted(
            consultationId: doc.id,
            consultationData: {
              ...data,
              'status': 'completed',
              'completedAt': Timestamp.now(),
            },
            forceShowPopup: true,
          );
        }
      }
    } catch (e) {
      debugPrint('Gagal sinkronisasi status konsultasi: $e');
    } finally {
      _syncingConsultationStatuses = false;
    }
  }

  static Future<void> handleConsultationCompleted({
    required String consultationId,
    Map<String, dynamic>? consultationData,
    bool forceShowPopup = false,
  }) async {
    final User? user = FirebaseAuth.instance.currentUser;
    if (user == null || consultationId.trim().isEmpty) return;

    if (_handledCompletedConsultations.contains(consultationId) ||
        _processingCompletedConsultations.contains(consultationId)) {
      return;
    }

    _processingCompletedConsultations.add(consultationId);
    try {
      await cancelConsultationReminder(consultationId);
      await AppNotification.deletePendingConsultationReminders(
        user.uid,
        consultationId,
      );

      final Map<String, dynamic> data;
      if (consultationData != null) {
        data = consultationData;
      } else {
        final snap = await FirebaseFirestore.instance
            .collection('consultations')
            .doc(consultationId)
            .get();
        if (!snap.exists) return;
        data = snap.data() ?? {};
      }

      final completedNotifId = 'consultation_${consultationId}_completed';
      final notifRef = FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('notifications')
          .doc(completedNotifId);

      final existingNotif = await notifRef.get();
      if (existingNotif.exists) {
        _handledCompletedConsultations.add(consultationId);
        return;
      }

      final DateTime? completedAt = _parseTimestamp(data['completedAt']) ??
          _parseTimestamp(data['updatedAt']) ??
          _consultationEndTime(data, _consultationStartTime(data));
      final bool isRecent = forceShowPopup ||
          data['endedEarly'] == true ||
          completedAt == null ||
          completedAt.isAfter(
            DateTime.now().subtract(AppNotification.freshWindow),
          );

      if (!isRecent) {
        _handledCompletedConsultations.add(consultationId);
        return;
      }

      final bool iAmDoctor = (data['doctorId'] ?? '').toString() == user.uid;
      final String counterpart = _counterpartName(
        data: data,
        iAmDoctor: iAmDoctor,
      );

      final String body = iAmDoctor
          ? 'Konsultasi dengan $counterpart telah berakhir.'
          : 'Konsultasi dengan $counterpart telah berakhir. anda masih bisa melihat riwayat chat.';

      await AppNotification.create(
        uid: user.uid,
        type: 'consultation',
        title: 'Konsultasi Selesai',
        body: body,
        notificationId: completedNotifId,
        respectSetting: false,
        overwriteExisting: false,
        contentId: consultationId,
      );

      const NotificationDetails details = NotificationDetails(
        android: AndroidNotificationDetails(
          'consultation_schedule_v2',
          'Pengingat Jadwal Konsultasi',
          channelDescription: 'Pengingat sebelum dan sesudah konsultasi',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      );

      await _plugin.show(
        _consultationId(consultationId) + 3,
        'Konsultasi Selesai',
        body,
        details,
      );

      _handledCompletedConsultations.add(consultationId);
    } catch (e) {
      debugPrint('KONSULTASI SELESAI NOTIF ERROR: $e');
    } finally {
      _processingCompletedConsultations.remove(consultationId);
    }
  }

  // =============================================================
  // GLOBAL CONTENT WATCHER (BARU)
  // Memantau koleksi `contents` dan `articles` untuk dokumen baru.
  // =============================================================

  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
      _contentWatcherSub;

  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
      _articlesWatcherSub;

  // Flag baseline: snapshot pertama dianggap sebagai kondisi awal
  // sehingga tidak memicu notifikasi untuk konten yang sudah ada.
  static bool _contentBaselineEstablished = false;
  static bool _articlesBaselineEstablished = false;

  // Menyimpan ID konten/artikel yang sudah dikenal (baseline).
  static final Set<String> _knownContentIds = <String>{};
  static final Set<String> _knownArticleIds = <String>{};

  // Tipe konten yang akan memicu notifikasi (selain artikel).
  static const List<String> _watchedContentTypes = <String>[
    'edukasi',
    'makanan',
    'olahraga',
  ];

  /// Memulai watcher untuk konten (edukasi/makanan/olahraga) dan artikel.
  /// Panggil bersamaan dengan startChatWatcher() saat user login.
  static Future<void> startContentWatcher() async {
    final User? user = FirebaseAuth.instance.currentUser;

    if (user == null) return;

    // Reset baseline setiap kali watcher dimulai.
    await stopContentWatcher();

    final FirebaseFirestore firestore = FirebaseFirestore.instance;

    _contentWatcherSub = firestore
        .collection('contents')
        .snapshots()
        .listen(_handleContentSnapshot);

    _articlesWatcherSub = firestore
        .collection('articles')
        .where('isPublished', isEqualTo: true)
        .snapshots()
        .listen(_handleArticlesSnapshot);

    debugPrint('CONTENT WATCHER: aktif untuk user ${user.uid}');
  }

  static Future<void> stopContentWatcher() async {
    await _contentWatcherSub?.cancel();
    await _articlesWatcherSub?.cancel();

    _contentWatcherSub = null;
    _articlesWatcherSub = null;
    _contentBaselineEstablished = false;
    _articlesBaselineEstablished = false;
    _knownContentIds.clear();
    _knownArticleIds.clear();

    debugPrint('CONTENT WATCHER: dihentikan.');
  }

  /// Menangani snapshot koleksi `contents`.
  /// Snapshot pertama = baseline (tidak mengirim notifikasi).
  /// Snapshot berikutnya: dokumen baru = kirim notifikasi.
  static Future<void> _handleContentSnapshot(
    QuerySnapshot<Map<String, dynamic>> snapshot,
  ) async {
    final User? user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    // Snapshot pertama: tandai semua dokumen yang sudah ada sebagai baseline.
    if (!_contentBaselineEstablished) {
      for (final doc in snapshot.docs) {
        _knownContentIds.add(doc.id);
      }
      _contentBaselineEstablished = true;
      debugPrint(
        'CONTENT WATCHER: baseline ${snapshot.docs.length} contents',
      );
      return;
    }

    // Snapshot berikutnya: proses hanya dokumen yang benar-benar baru.
    for (final doc in snapshot.docs) {
      if (_knownContentIds.contains(doc.id)) continue;
      _knownContentIds.add(doc.id);

      await _processNewContent(doc, user.uid);
    }
  }

  /// Menangani snapshot koleksi `articles` (hanya yang isPublished = true).
  static Future<void> _handleArticlesSnapshot(
    QuerySnapshot<Map<String, dynamic>> snapshot,
  ) async {
    final User? user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    if (!_articlesBaselineEstablished) {
      for (final doc in snapshot.docs) {
        _knownArticleIds.add(doc.id);
      }
      _articlesBaselineEstablished = true;
      debugPrint(
        'ARTICLES WATCHER: baseline ${snapshot.docs.length} articles',
      );
      return;
    }

    for (final doc in snapshot.docs) {
      if (_knownArticleIds.contains(doc.id)) continue;
      _knownArticleIds.add(doc.id);

      await _processNewArticle(doc, user.uid);
    }
  }

  /// Membuat notifikasi untuk dokumen `contents` baru.
  static Future<void> _processNewContent(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
    String uid,
  ) async {
    final data = doc.data();

    final String type =
        (data['type'] ?? '').toString().toLowerCase().trim();

    // Hanya tipe edukasi, makanan, olahraga yang diproses.
    if (!_watchedContentTypes.contains(type)) return;

    // Ambil judul konten — coba beberapa field yang umum dipakai.
    final String contentTitle = _pickTitle(data);
    if (contentTitle.isEmpty) return;

    // Tentukan metadata notifikasi berdasarkan tipe konten.
    final ({String notifType, String notifTitle}) meta =
        _contentMeta(type, contentTitle);

    final String notifId = 'content_${type}_${doc.id}';

    // Cek apakah notifikasi sudah pernah dibuat (anti-duplikat).
    final existingNotif = await FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('notifications')
        .doc(notifId)
        .get();

    if (existingNotif.exists) {
      debugPrint('CONTENT WATCHER: notifikasi sudah ada untuk ${doc.id}');
      return;
    }

    try {
      // Notifikasi in-app selalu disimpan supaya muncul di halaman
      // notifikasi meskipun pengaturan kategori sedang OFF.
      await AppNotification.create(
        uid: uid,
        type: meta.notifType,
        title: meta.notifTitle,
        body: contentTitle,
        notificationId: notifId,
        respectSetting: false,
        contentId: doc.id,
      );

      // Notifikasi popup (HP) tetap mengikuti pengaturan kategori.
      await _showContentLocalNotification(
        notifType: meta.notifType,
        title: meta.notifTitle,
        body: contentTitle,
        contentId: doc.id,
      );

      _notifyBadgeChanged();

      debugPrint(
        'CONTENT WATCHER: notifikasi $type dibuat (${doc.id})',
      );
    } catch (e) {
      debugPrint('CONTENT WATCHER: gagal membuat notifikasi = $e');
    }
  }

  /// Membuat notifikasi untuk dokumen `articles` baru (isPublished = true).
  static Future<void> _processNewArticle(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
    String uid,
  ) async {
    final data = doc.data();

    // Pastikan artikel memang sudah dipublikasikan.
    if (data['isPublished'] != true) return;

    final String articleTitle = _pickTitle(data);
    if (articleTitle.isEmpty) return;

    final String notifId = 'article_${doc.id}';

    final existingNotif = await FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('notifications')
        .doc(notifId)
        .get();

    if (existingNotif.exists) {
      debugPrint('ARTICLES WATCHER: notifikasi sudah ada untuk ${doc.id}');
      return;
    }

    try {
      await AppNotification.create(
        uid: uid,
        type: 'artikel',
        title: 'Artikel Baru Tersedia',
        body: articleTitle,
        notificationId: notifId,
        respectSetting: false,
        contentId: doc.id,
      );

      await _showContentLocalNotification(
        notifType: 'artikel',
        title: 'Artikel Baru Tersedia',
        body: articleTitle,
        contentId: doc.id,
      );

      _notifyBadgeChanged();

      debugPrint(
        'ARTICLES WATCHER: notifikasi artikel dibuat (${doc.id})',
      );
    } catch (e) {
      debugPrint('ARTICLES WATCHER: gagal membuat notifikasi = $e');
    }
  }

  /// Menampilkan notifikasi popup (HP) untuk konten/artikel baru.
  /// Mengikuti pengaturan kategori pengguna.
  static Future<void> _showContentLocalNotification({
    required String notifType,
    required String title,
    required String body,
    required String contentId,
  }) async {
    if (contentId.isEmpty || body.trim().isEmpty) return;

    final User? user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    try {
      final bool enabled =
          await AppNotification.isCategoryEnabled(user.uid, notifType);

      // OFF hanya menghentikan popup HP, in-app notif tetap tersimpan.
      if (!enabled) {
        debugPrint(
          'NOTIFIKASI KONTEN $notifType DILEWATI: pengaturan OFF.',
        );
        return;
      }

      const NotificationDetails details = NotificationDetails(
        android: AndroidNotificationDetails(
          'content_updates',
          'Pembaruan Konten',
          channelDescription:
              'Notifikasi artikel, edukasi, makanan, dan olahraga baru',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
      );

      final int hash = contentId.hashCode.abs();
      final int baseId =
          notifType == 'artikel' ? _articleNotifBaseId : _contentNotifBaseId;
      final int localId = baseId + (hash % 50000);

      await _plugin.show(
        localId,
        title,
        body,
        details,
        payload: jsonEncode({
          'type': notifType,
          'contentId': contentId,
        }),
      );
    } catch (e) {
      debugPrint('NOTIFIKASI KONTEN LOCAL ERROR: $e');
    }
  }

  /// Mengambil judul dari data dokumen (mencoba beberapa field umum).
  /// Mengambil judul dari data dokumen (mencoba beberapa field umum).
  /// Mengambil judul dari data dokumen (mencoba beberapa field umum).
  static String _pickTitle(Map<String, dynamic> data) {
    // 1. Cek field top-level yang umum dipakai.
    final candidates = <String>[
      'title',
      'judul',
      'name',
      'nama',
    ];
    for (final key in candidates) {
      final value = data[key];
      if (value != null) {
        final str = value.toString().trim();
        if (str.isNotEmpty) return str;
      }
    }

    // 2. Cek nested di sections.title (untuk koleksi contents).
    final sections = data['sections'];
    if (sections is Map) {
      final sectionTitle = sections['title'];
      if (sectionTitle != null) {
        final str = sectionTitle.toString().trim();
        if (str.isNotEmpty) return str;
      }
    }

    // 3. Fallback ke summary kalau judul tetap kosong.
    final summary = data['summary'];
    if (summary != null) {
      final str = summary.toString().trim();
      if (str.isNotEmpty) return str;
    }

    return '';
  }

  /// Mengembalikan tipe notifikasi + judul header sesuai tipe konten.
static ({String notifType, String notifTitle}) _contentMeta(
  String type,
  String contentTitle,
) {
  switch (type) {
    case 'edukasi':
      return (
        notifType: 'edukasi',
        notifTitle: 'Edukasi Baru Tersedia',
      );
    case 'makanan':
      return (
        notifType: 'makanan',
        notifTitle: 'Rekomendasi Makanan Baru',
      );
    case 'olahraga':
      return (
        notifType: 'olahraga',
        notifTitle: 'Rekomendasi Olahraga Baru',
      );
    default:
      return (
        notifType: type,
        notifTitle: contentTitle,
      );
  }
}

  static Future<void> _setupFirebaseMessaging() async {
    try {
      final FirebaseMessaging messaging = FirebaseMessaging.instance;
      final NotificationSettings settings =
          await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );

      debugPrint(
        'FCM: authorizationStatus = ${settings.authorizationStatus}',
      );

      if (settings.authorizationStatus ==
          AuthorizationStatus.denied) {
        debugPrint('FCM: izin notifikasi ditolak.');
        return;
      }

      final String? token = await messaging.getToken();

      debugPrint('FCM TOKEN: $token');

      final user = FirebaseAuth.instance.currentUser;

      if (user != null && token != null && token.isNotEmpty) {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .set({
          'fcmToken': token,
          'fcmTokenUpdatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));

        debugPrint(
          'FCM: token berhasil disimpan untuk user ${user.uid}',
        );
      }

      FirebaseMessaging.instance.onTokenRefresh.listen(
        (newToken) async {
          final currentUser = FirebaseAuth.instance.currentUser;

          if (currentUser == null || newToken.isEmpty) {
            return;
          }

          await FirebaseFirestore.instance
              .collection('users')
              .doc(currentUser.uid)
              .set({
            'fcmToken': newToken,
            'fcmTokenUpdatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));

          debugPrint('FCM: token diperbarui.');
        },
      );
    } catch (e) {
      debugPrint('FCM: gagal setup messaging: $e');
    }
  }

  // =============================================================
  // PENGINGAT SKRINING MINGGUAN
  // =============================================================

  static Future<tz.TZDateTime> scheduleWeeklyScreening() async {
    await cancelWeeklyScreening();

    final tz.Location location = _resolveLocation();
    final tz.TZDateTime scheduled = _nextMondayAt9(location);

    const NotificationDetails details = NotificationDetails(
      android: AndroidNotificationDetails(
        'weekly_screening',
        'Pengingat Skrining Mingguan',
        channelDescription:
            'Pengingat skrining GERD setiap Senin 09.00',
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(),
    );

    await _plugin.zonedSchedule(
      kWeeklyScreeningId,
      'Saatnya Cek Lambungmu! 🌟',
      'Jangan lupa lakukan skrining mingguan GERD hari ini ya.',
      scheduled,
      details,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );

    debugPrint(
      'NOTIFIKASI: Pengingat skrining dijadwalkan pertama kali '
      'pada $scheduled',
    );

    return scheduled;
  }

  static Future<void> cancelWeeklyScreening() async {
    await _plugin.cancel(kWeeklyScreeningId);
  }

  // =============================================================
  // ID NOTIFIKASI
  // =============================================================

  static int _consultationId(String consultationId) {
    final int hash = consultationId.hashCode.abs();
    return _consultationReminderBaseId + (hash % 50000);
  }

  static int _doctorReplyId(String messageId) {
    final int hash = messageId.hashCode.abs();
    return _doctorReplyBaseId + (hash % 50000);
  }

  static int _patientMessageId(String messageId) {
    final int hash = messageId.hashCode.abs();
    return _patientMessageBaseId + (hash % 50000);
  }

  // =============================================================
  // PENGINGAT JADWAL KONSULTASI
  // =============================================================

  /// Menjadwalkan empat notifikasi untuk satu sesi konsultasi.
  /// Semua waktu menggunakan zona waktu perangkat.
  static Future<void> scheduleConsultationNotifications({
    required String consultationId,
    required DateTime consultationStartTime,
    required DateTime consultationEndTime,
    required String doctorName,
    required String patientName,
    required bool forDoctor,
  }) async {
    if (consultationId.trim().isEmpty) return;

    if (!consultationEndTime.isAfter(consultationStartTime)) {
      debugPrint('KONSULTASI: waktu selesai harus setelah waktu mulai.');
      return;
    }

    // Pastikan tidak menjadwalkan pengingat untuk konsultasi yang sudah selesai.
    try {
      final snap = await FirebaseFirestore.instance
          .collection('consultations')
          .doc(consultationId)
          .get();
      if (snap.exists) {
        final status =
            (snap.data()?['status'] ?? '').toString().trim().toLowerCase();
        if (status == 'completed' || status == 'selesai' || status == 'done') {
          await cancelConsultationReminder(consultationId);
          return;
        }
      }
    } catch (e) {
      debugPrint('KONSULTASI: gagal cek status sebelum jadwal: $e');
    }

    final location = _resolveLocation();
    final now = tz.TZDateTime.now(location);
    final start = tz.TZDateTime.from(consultationStartTime, location);
    final end = tz.TZDateTime.from(consultationEndTime, location);

    if (!end.isAfter(now)) {
      await cancelConsultationReminder(consultationId);
      return;
    }

    // Hapus jadwal lokal lama agar perubahan jadwal tidak menghasilkan duplikat.
    await cancelConsultationReminder(consultationId);
    _scheduledConsultationIds.add(consultationId);

    final String formattedDoctorName = _formatDoctorName(doctorName);
    final String counterpart = forDoctor ? patientName : formattedDoctorName;

    final String beforeStartBody = forDoctor
        ? 'Konsultasi dengan $patientName akan dimulai dalam 5 menit.'
        : 'Konsultasi dengan $formattedDoctorName akan dimulai dalam 5 menit.';

    final String startBody = forDoctor
        ? 'Konsultasi dengan $patientName sudah dimulai.'
        : 'Konsultasi dengan $formattedDoctorName sudah dimulai. anda bisa mulai chat sekarang.';

    final String beforeEndBody = forDoctor
        ? 'Konsultasi dengan $patientName akan berakhir dalam 5 menit.'
        : 'Konsultasi dengan $formattedDoctorName akan berakhir dalam 5 menit.';

    final String endBody = forDoctor
        ? 'Konsultasi dengan $patientName telah berakhir.'
        : 'Konsultasi dengan $formattedDoctorName telah berakhir.';

    final baseId = _consultationId(consultationId);

    final notices = <({
      int id,
      String? firestoreId,
      String title,
      String body,
      tz.TZDateTime time,
      bool alarm,
    })>[
      (
        id: baseId,
        firestoreId: 'consultation_${consultationId}_reminder_before_start',
        title: 'Konsultasi Segera Dimulai',
        body: beforeStartBody,
        time: start.subtract(const Duration(minutes: 5)),
        alarm: false,
      ),
      (
        id: baseId + 1,
        firestoreId: 'consultation_${consultationId}_started',
        title: forDoctor ? 'Konsultasi Dimulai' : 'Waktunya Konsultasi!',
        body: startBody,
        time: start,
        alarm: true,
      ),
      (
        id: baseId + 2,
        firestoreId: 'consultation_${consultationId}_reminder_before_end',
        title: 'Konsultasi Segera Berakhir',
        body: beforeEndBody,
        time: end.subtract(const Duration(minutes: 5)),
        alarm: false,
      ),
      (
        id: baseId + 3,
        firestoreId: null,
        title: 'Konsultasi Selesai',
        body: endBody,
        time: end,
        alarm: false,
      ),
    ];

    final currentUser = FirebaseAuth.instance.currentUser;

    for (final notice in notices) {
      if (!notice.time.isAfter(now)) {
        debugPrint(
          'KONSULTASI: jadwal dilewati karena waktunya sudah lewat (${notice.title}).',
        );
        continue;
      }

      if (currentUser != null && notice.firestoreId != null) {
        await AppNotification.create(
          uid: currentUser.uid,
          type: 'consultation',
          title: notice.title,
          body: notice.body,
          notificationId: notice.firestoreId,
          createdAt: notice.time.toLocal(),
          visibleAt: notice.time.toLocal(),
          respectSetting: false,
          overwriteExisting: false,
          contentId: consultationId,
        );
      }

      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          notice.alarm
              ? 'consultation_start_alarm_v2'
              : 'consultation_schedule_v2',
          notice.alarm
              ? 'Alarm Mulai Konsultasi'
              : 'Pengingat Jadwal Konsultasi',
          channelDescription: notice.alarm
              ? 'Alarm saat konsultasi dimulai'
              : 'Pengingat sebelum dan sesudah konsultasi',
          importance: notice.alarm ? Importance.max : Importance.high,
          priority: Priority.max,
          category: notice.alarm
              ? AndroidNotificationCategory.alarm
              : AndroidNotificationCategory.event,
          playSound: true,
          audioAttributesUsage: notice.alarm
              ? AudioAttributesUsage.alarm
              : AudioAttributesUsage.notification,
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      );

      try {
        await _plugin.zonedSchedule(
          notice.id,
          notice.title,
          notice.body,
          notice.time,
          details,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        );
        debugPrint(
          'KONSULTASI: ${notice.title} dijadwalkan pada ${notice.time}.',
        );
      } catch (e) {
        // Fallback agar pengingat tetap terjadwal jika izin exact alarm ditolak.
        debugPrint(
          'KONSULTASI: exact alarm gagal (${notice.title}): $e. Menggunakan inexact.',
        );
        await _plugin.zonedSchedule(
          notice.id,
          notice.title,
          notice.body,
          notice.time,
          details,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
      }
    }

    debugPrint(
      'KONSULTASI: proses penjadwalan selesai untuk $consultationId ($counterpart).',
    );
  }

  /// Kompatibilitas untuk pemanggilan lama. Method ini hanya menjadwalkan
  /// alarm tepat saat konsultasi dimulai.
  static Future<void> scheduleConsultationReminder({
    required String consultationId,
    required DateTime consultationTime,
    required String doctorName,
    required String patientName,
    required bool forDoctor,
  }) async {
    if (consultationId.isEmpty) return;

    final location = _resolveLocation();
    final scheduled = tz.TZDateTime.from(consultationTime, location);
    if (!scheduled.isAfter(tz.TZDateTime.now(location))) return;

final formattedDoctorName = _formatDoctorName(doctorName);

final body = forDoctor
    ? 'Konsultasi dengan $patientName sudah dimulai.'
    : 'Konsultasi dengan $formattedDoctorName sudah dimulai. anda bisa mulai chat sekarang.';

    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'consultation_start_alarm_v2',
        'Alarm Mulai Konsultasi',
        channelDescription: 'Alarm saat konsultasi dimulai',
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.alarm,
        playSound: true,
        audioAttributesUsage: AudioAttributesUsage.alarm,
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentSound: true,
      ),
    );

    await _plugin.zonedSchedule(
      _consultationId(consultationId) + 1,
      'Waktunya Konsultasi!',
      body,
      scheduled,
      details,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
    );
  }

  static Future<void> cancelConsultationReminder(
    String consultationId,
  ) async {
    if (consultationId.isEmpty) return;
    final baseId = _consultationId(consultationId);
    for (var offset = 0; offset < 4; offset++) {
      await _plugin.cancel(baseId + offset);
    }
  }

  // =============================================================
  // NOTIFIKASI CHAT LANGSUNG
  // =============================================================

  static Future<void> showDoctorReply({
    required String messageId,
    required String doctorName,
    required String message,
  }) async {
    if (messageId.isEmpty || message.trim().isEmpty) {
      return;
    }

    final User? user = FirebaseAuth.instance.currentUser;

    if (user == null) return;

    try {
      final bool enabled =
          await AppNotification.isCategoryEnabled(user.uid, 'chat');

      // OFF hanya menghentikan popup HP, bukan penyimpanan in-app.
      if (!enabled) {
        debugPrint(
          'NOTIFIKASI BALASAN DOKTER DILEWATI: pengaturan OFF.',
        );
        return;
      }

      const NotificationDetails details = NotificationDetails(
        android: AndroidNotificationDetails(
          'doctor_reply',
          'Balasan Dokter',
          channelDescription:
              'Notifikasi saat dokter membalas pesan konsultasi',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
      );

final formattedDoctorName = _formatDoctorName(doctorName);

await _plugin.show(
  _doctorReplyId(messageId),
  'Pesan baru dari Dokter',
  '$formattedDoctorName: ${message.trim()}',
  details,
);
    } catch (e) {
      debugPrint('NOTIFIKASI BALASAN DOKTER ERROR: $e');
    }
  }

  static Future<void> showPatientMessage({
    required String messageId,
    required String patientName,
    required String message,
  }) async {
    if (messageId.isEmpty || message.trim().isEmpty) return;

    const NotificationDetails details = NotificationDetails(
      android: AndroidNotificationDetails(
        'patient_message',
        'Pesan Baru dari Pasien',
        channelDescription:
            'Notifikasi saat pasien mengirim pesan konsultasi',
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(),
    );

    await _plugin.show(
      _patientMessageId(messageId),
      'Pesan Baru dari $patientName',
      message.trim(),
      details,
    );
  }

  static Future<void> showBookingSuccess({
    required String consultationId,
    required String doctorName,
    required String day,
    required String time,
  }) async {
    if (consultationId.isEmpty) return;
    if (_shownBookingIds.contains(consultationId)) return;
    _shownBookingIds.add(consultationId);

    const NotificationDetails details = NotificationDetails(
      android: AndroidNotificationDetails(
        'consultation_booking',
        'Booking Konsultasi',
        channelDescription:
            'Notifikasi saat booking konsultasi berhasil',
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(),
    );

    final formattedDoctorName = _formatDoctorName(doctorName);
    final bookingBody =
        'Konsultasi dengan $formattedDoctorName pada $day, $time WIB berhasil dibuat.';

    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      await AppNotification.create(
        uid: user.uid,
        type: 'consultation',
        title: 'Booking Berhasil',
        body: bookingBody,
        notificationId: 'consultation_${consultationId}_booking',
        createdAt: DateTime.now(),
        respectSetting: false,
        overwriteExisting: false,
        contentId: consultationId,
      );
    }

    await _plugin.show(
      _consultationId(consultationId) + 50000,
      'Booking Berhasil',
      bookingBody,
      details,
    );
  }

  // =============================================================
  // SINKRONISASI PENGATURAN
  // =============================================================

  static Future<void> syncWeeklyScreeningFromSettings() async {
    try {
      final user = FirebaseAuth.instance.currentUser;

      if (user == null) {
        await cancelWeeklyScreening();
        return;
      }

      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();

      final data = doc.data();
      final settings = data?['settings'];

      final bool enabled = settings is Map
          ? settings['notifPengingatSkrining'] == true
          : false;

      if (enabled) {
        await scheduleWeeklyScreening();
      } else {
        await cancelWeeklyScreening();
      }
    } catch (e) {
      debugPrint('NOTIFIKASI: Gagal sinkronisasi pengaturan: $e');
    }
  }

  // =============================================================
  // HELPER TIMEZONE
  // =============================================================

  static tz.Location _resolveLocation() {
    final offset = DateTime.now().timeZoneOffset;

    if (offset.inHours == 8) {
      return tz.getLocation('Asia/Makassar');
    }

    if (offset.inHours == 9) {
      return tz.getLocation('Asia/Jayapura');
    }

    return tz.getLocation('Asia/Jakarta');
  }

  static tz.TZDateTime _nextMondayAt9(tz.Location location) {
    final tz.TZDateTime now = tz.TZDateTime.now(location);

    tz.TZDateTime scheduled = tz.TZDateTime(
      location,
      now.year,
      now.month,
      now.day,
      9,
      0,
    );

    while (scheduled.weekday != DateTime.monday ||
        !scheduled.isAfter(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }

    return scheduled;
  }
}
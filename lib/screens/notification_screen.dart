
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'dart:async';

import '../services/notification_service.dart';
import '../services/admin_content_service.dart';
import 'user_content_detail_screen.dart';
import 'admin/admin_article_detail_screen.dart';
import 'pengetahuan_screen.dart';
import 'doctor_screen.dart';
import 'consultation_chat_screen.dart';
import 'consultation_history_screen.dart';
import 'screening_screen.dart';

// ===============================================================
// PENYIMPANAN NOTIFIKASI DI FIRESTORE
// Path: users/{uid}/notifications/{notificationId}
// ===============================================================

class AppNotification {
  static final FirebaseFirestore _db = FirebaseFirestore.instance;
  static const Duration freshWindow = Duration(hours: 24);

  static const Map<String, String> _settingKeys = {
    'chat': 'notifBalasanDokter',
    'edukasi': 'notifEdukasi',
    'artikel': 'notifArtikel',
    'makanan': 'notifMakanan',
    'olahraga': 'notifOlahraga',
  };

  static CollectionReference<Map<String, dynamic>> _notifications(
    String uid,
  ) {
    return _db.collection('users').doc(uid).collection('notifications');
  }

  // ===============================================================
  // CEK PENGATURAN NOTIFIKASI
  // ===============================================================

  static Future<bool> isCategoryEnabled(String uid, String type) async {
    // Booking dan pesan pasien selalu diizinkan.
    if (type == 'consultation' || type == 'pesan_pasien') {
      return true;
    }

    final key = _settingKeys[type];

    if (key == null) return false;

    final userDoc = await _db.collection('users').doc(uid).get();
    final settings = userDoc.data()?['settings'];

    if (settings is Map && settings.containsKey(key)) {
      return settings[key] == true;
    }

    // Default sesuai nilai awal SettingsScreen.
    return type != 'chat';
  }

  // ===============================================================
  // MEMBUAT NOTIFIKASI
  // ===============================================================

  static Future<void> create({
    required String uid,
    required String type,
    required String title,
    required String body,
    String? contentId,
    DateTime? createdAt,
    DateTime? visibleAt,
    String? notificationId,
    bool respectSetting = true,
    bool overwriteExisting = false,
    bool isRead = false,
  }) async {
    if (uid.isEmpty || title.trim().isEmpty) return;

    try {
      if (respectSetting &&
          !await isCategoryEnabled(uid, type)) {
        debugPrint(
          'Notifikasi $type dilewati karena kategori nonaktif.',
        );
        return;
      }

      final collection = _notifications(uid);

      final hasCustomId =
          notificationId != null && notificationId.trim().isNotEmpty;

      final doc = hasCustomId
          ? collection.doc(notificationId)
          : collection.doc();

      // Mencegah notifikasi dengan ID yang sama tersimpan dua kali.
      bool existingIsRead = isRead;
      if (hasCustomId) {
        final existing = await doc.get();
        if (existing.exists) {
          if (!overwriteExisting) {
            return;
          }
          existingIsRead = existing.data()?['isRead'] == true;
        }
      }

      await doc.set({
        'id': doc.id,
        'type': type,
        'title': title,
        'body': body,
        'contentId': contentId,
        'createdAt': Timestamp.fromDate(
          createdAt ?? DateTime.now(),
        ),
        if (visibleAt != null) 'visibleAt': Timestamp.fromDate(visibleAt),
        'isRead': existingIsRead,
      });

      debugPrint('NOTIFIKASI TERSIMPAN DI FIRESTORE: $title');

      // Perbarui badge lonceng saat ada notifikasi baru.
      NotificationService.notifyBadgeChanged();
    } catch (e) {
      debugPrint('NOTIFIKASI CREATE ERROR: $e');
      rethrow;
    }
  }

  // ===============================================================
  // MENGAMBIL SEMUA NOTIFIKASI
  // ===============================================================

  static Future<List<LocalNotification>> getAll(String uid) async {
    final snapshot = await _notifications(uid)
        .orderBy('createdAt', descending: true)
        .limit(100)
        .get();

    return snapshot.docs
        .map(
          (doc) => LocalNotification.fromMap({
            ...doc.data(),
            'id': doc.id,
          }),
        )
        .toList();
  }

  static Stream<List<LocalNotification>> watchAll(String uid) {
    return _notifications(uid)
        .orderBy('createdAt', descending: true)
        .limit(100)
        .snapshots()
        .map(
          (snapshot) => snapshot.docs
              .map(
                (doc) => LocalNotification.fromMap({
                  ...doc.data(),
                  'id': doc.id,
                }),
              )
              .toList(),
        );
  }

  static bool isFresh(LocalNotification item) {
    return item.createdAt.isAfter(
      DateTime.now().subtract(freshWindow),
    );
  }

  static bool isCountableUnread(LocalNotification item) {
    return !item.isRead && item.isVisible && isFresh(item);
  }

  static String? extractConsultationId(LocalNotification item) {
    final rawContentId = item.contentId?.trim();
    if (rawContentId != null && rawContentId.isNotEmpty) {
      return rawContentId;
    }

    final match = RegExp(
      r'^consultation_(.+?)_(?:booking|started|completed|reminder_.*)$',
    ).firstMatch(item.id.trim());
    if (match != null) {
      final extracted = match.group(1)?.trim();
      if (extracted != null && extracted.isNotEmpty) {
        return extracted;
      }
    }

    return null;
  }

  static String? extractContentId(LocalNotification item) {
    final rawContentId = item.contentId?.trim();
    if (rawContentId != null && rawContentId.isNotEmpty) {
      return rawContentId;
    }

    final match = RegExp(
      r'^(?:content_(?:edukasi|makanan|olahraga)|article)_(.+)$',
    ).firstMatch(item.id.trim());
    if (match != null) {
      final extracted = match.group(1)?.trim();
      if (extracted != null && extracted.isNotEmpty) {
        return extracted;
      }
    }

    return null;
  }

  static Future<int> getRecentUnreadCount(String uid) async {
    final items = await getAll(uid);

    return items.where(isCountableUnread).length;
  }

  static Future<void> markAsRead(String uid, String notificationId) async {
    if (uid.isEmpty || notificationId.trim().isEmpty) return;

    await _notifications(uid).doc(notificationId).update({'isRead': true});
    NotificationService.notifyBadgeChanged();
  }

  static Future<void> markConsultationChatNotificationsAsRead(
    String uid,
    String consultationId,
  ) async {
    if (uid.isEmpty || consultationId.trim().isEmpty) return;

    final unreadSnapshot = await _notifications(uid)
        .where('isRead', isEqualTo: false)
        .get();

    if (unreadSnapshot.docs.isEmpty) return;

    final List<QueryDocumentSnapshot<Map<String, dynamic>>> docsToMark = [];
    final List<QueryDocumentSnapshot<Map<String, dynamic>>> legacyCandidates = [];

    for (final doc in unreadSnapshot.docs) {
      final data = doc.data();
      final type = (data['type'] ?? '').toString().trim().toLowerCase();
      final bool isChatType =
          type == 'pesan_pasien' || type == 'chat' || doc.id.startsWith('chat_');
      if (!isChatType) continue;

      final contentId = (data['contentId'] ?? '').toString().trim();
      if (contentId == consultationId) {
        docsToMark.add(doc);
      } else if (contentId.isEmpty && doc.id.startsWith('chat_')) {
        legacyCandidates.add(doc);
      }
    }

    if (legacyCandidates.isNotEmpty) {
      final messagesSnap = await _db
          .collection('consultations')
          .doc(consultationId)
          .collection('messages')
          .get();
      final messageIds = messagesSnap.docs.map((d) => d.id).toSet();
      for (final doc in legacyCandidates) {
        final messageId = doc.id.substring('chat_'.length);
        if (messageIds.contains(messageId)) {
          docsToMark.add(doc);
        }
      }
    }

    if (docsToMark.isEmpty) return;

    for (var start = 0; start < docsToMark.length; start += 450) {
      final batch = _db.batch();
      final end = (start + 450 < docsToMark.length)
          ? start + 450
          : docsToMark.length;
      for (var i = start; i < end; i++) {
        batch.update(docsToMark[i].reference, {'isRead': true});
      }
      await batch.commit();
    }

    NotificationService.notifyBadgeChanged();
  }

  static Future<void> deletePendingConsultationReminders(
    String uid,
    String consultationId,
  ) async {
    if (uid.isEmpty || consultationId.trim().isEmpty) return;

    final now = DateTime.now();
    final candidateIds = <String>[
      'consultation_${consultationId}_reminder_before_start',
      'consultation_${consultationId}_started',
      'consultation_${consultationId}_reminder_before_end',
      'consultation_${consultationId}_reminder_0',
      'consultation_${consultationId}_reminder_1',
      'consultation_${consultationId}_reminder_2',
      'consultation_${consultationId}_reminder_3',
    ];

    final batch = _db.batch();
    bool hasDeletes = false;

    for (final id in candidateIds) {
      final ref = _notifications(uid).doc(id);
      final snap = await ref.get();
      if (!snap.exists) continue;

      final data = snap.data() ?? {};
      final rawVisibleAt = data['visibleAt'];
      final DateTime? visibleAt = rawVisibleAt is Timestamp
          ? rawVisibleAt.toDate()
          : (rawVisibleAt != null
              ? DateTime.tryParse(rawVisibleAt.toString())
              : null);

      final bool isLegacyEndReminder =
          id == 'consultation_${consultationId}_reminder_3';
      if (isLegacyEndReminder ||
          (visibleAt != null && visibleAt.isAfter(now))) {
        batch.delete(ref);
        hasDeletes = true;
      }
    }

    if (hasDeletes) {
      await batch.commit();
      NotificationService.notifyBadgeChanged();
    }
  }

  // ===============================================================
  // TandaI SEMUA DIBACA
  // ===============================================================

  static Future<void> markAllAsRead(String uid) async {
    if (uid.isEmpty) return;

    final snapshot = await _notifications(uid)
        .where('isRead', isEqualTo: false)
        .get();

    final now = DateTime.now();
    final visibleDocs = snapshot.docs.where((doc) {
      final rawVisibleAt = doc.data()['visibleAt'];
      if (rawVisibleAt == null) return true;
      final visibleAt = rawVisibleAt is Timestamp
          ? rawVisibleAt.toDate()
          : DateTime.tryParse(rawVisibleAt.toString());
      return visibleAt == null || !visibleAt.isAfter(now);
    }).toList();

    if (visibleDocs.isEmpty) return;

    for (var start = 0; start < visibleDocs.length; start += 450) {
      final batch = _db.batch();

      final end = (start + 450 < visibleDocs.length)
          ? start + 450
          : visibleDocs.length;

      for (var i = start; i < end; i++) {
        batch.update(
          visibleDocs[i].reference,
          {'isRead': true},
        );
      }

      await batch.commit();
    }

    NotificationService.notifyBadgeChanged();
  }

  // ===============================================================
  // HAPUS SEMUA NOTIFIKASI
  // ===============================================================

  static Future<void> clearAll(String uid) async {
    final snapshot = await _notifications(uid).get();

    for (var start = 0; start < snapshot.docs.length; start += 450) {
      final batch = _db.batch();

      final end = (start + 450 < snapshot.docs.length)
          ? start + 450
          : snapshot.docs.length;

      for (var i = start; i < end; i++) {
        batch.delete(snapshot.docs[i].reference);
      }

      await batch.commit();
    }
  }
}

// ===============================================================
// MODEL NOTIFIKASI
// ===============================================================

class LocalNotification {
  final String id;
  final String type;
  final String title;
  final String body;
  final DateTime createdAt;
  final DateTime? visibleAt;
  final bool isRead;
  final String? contentId;

  const LocalNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.createdAt,
    this.visibleAt,
    required this.isRead,
    required this.contentId,
  });

  factory LocalNotification.fromMap(Map<String, dynamic> map) {
    final rawDate = map['createdAt'];

    DateTime date;

    if (rawDate is Timestamp) {
      date = rawDate.toDate();
    } else if (rawDate is DateTime) {
      date = rawDate;
    } else if (rawDate is num) {
      date = DateTime.fromMillisecondsSinceEpoch(
        rawDate.toInt(),
      );
    } else {
      date = DateTime.now();
    }

    final rawVisibleAt = map['visibleAt'];
    DateTime? visibleAt;
    if (rawVisibleAt is Timestamp) {
      visibleAt = rawVisibleAt.toDate();
    } else if (rawVisibleAt is DateTime) {
      visibleAt = rawVisibleAt;
    } else if (rawVisibleAt != null) {
      visibleAt = DateTime.tryParse(rawVisibleAt.toString());
    }

    return LocalNotification(
      id: map['id']?.toString() ?? '',
      type: map['type']?.toString() ?? 'info',
      title: map['title']?.toString() ?? '',
      body: map['body']?.toString() ?? '',
      createdAt: date,
      visibleAt: visibleAt,
      isRead: map['isRead'] == true,
      contentId: map['contentId']?.toString(),
    );
  }

  bool get isVisible => visibleAt == null || !visibleAt!.isAfter(DateTime.now());

  LocalNotification copyWith({bool? isRead}) {
    return LocalNotification(
      id: id,
      type: type,
      title: title,
      body: body,
      createdAt: createdAt,
      visibleAt: visibleAt,
      isRead: isRead ?? this.isRead,
      contentId: contentId,
    );
  }
}

// ===============================================================
// ROUTE NAVIGASI NOTIFIKASI USER
// ===============================================================

enum UserNotificationRoute {
  articleDetail,
  foodRecommendation,
  sportRecommendation,
  educationContent,
  consultationsTab,
  consultationChat,
  consultationCompleted,
  screening,
  none,
}

UserNotificationRoute resolveUserNotificationRoute(LocalNotification item) {
  final type = item.type.trim().toLowerCase();
  final id = item.id.trim().toLowerCase();
  final title = item.title.trim().toLowerCase();

  switch (type) {
    case 'artikel':
      return UserNotificationRoute.articleDetail;
    case 'makanan':
      return UserNotificationRoute.foodRecommendation;
    case 'olahraga':
      return UserNotificationRoute.sportRecommendation;
    case 'edukasi':
      return UserNotificationRoute.educationContent;
    case 'skrining':
      return UserNotificationRoute.screening;
    case 'chat':
      return UserNotificationRoute.consultationChat;
    case 'consultation':
      if (id.endsWith('_booking') || title.contains('booking')) {
        return UserNotificationRoute.consultationsTab;
      }
      if (id.contains('reminder_before_start') ||
          id.endsWith('_reminder_0') ||
          title.contains('segera dimulai')) {
        return UserNotificationRoute.consultationsTab;
      }
      if (id.endsWith('_completed') ||
          id.endsWith('_reminder_3') ||
          title.contains('selesai') ||
          title.contains('berakhir')) {
        if (id.contains('reminder_before_end') ||
            id.endsWith('_reminder_2') ||
            title.contains('segera berakhir')) {
          return UserNotificationRoute.consultationChat;
        }
        return UserNotificationRoute.consultationCompleted;
      }
      if (id.endsWith('_started') ||
          id.endsWith('_reminder_1') ||
          title.contains('waktunya konsultasi') ||
          title.contains('dimulai')) {
        return UserNotificationRoute.consultationChat;
      }
      return UserNotificationRoute.consultationsTab;
    default:
      return UserNotificationRoute.none;
  }
}

// ===============================================================
// SCREEN NOTIFIKASI
// ===============================================================

class NotificationScreen extends StatefulWidget {
  const NotificationScreen({super.key});

  @override
  State<NotificationScreen> createState() =>
      _NotificationScreenState();
}

class _NotificationScreenState extends State<NotificationScreen> {
  final Color backgroundColor = const Color(0xFFFFF5EF);
  final Color accentBrown = const Color(0xFFB9543A);

  bool _isLoading = true;
  bool _markedAsReadOnOpen = false;
  bool _isNavigating = false;

  List<LocalNotification> _unread = [];
  List<LocalNotification> _read = [];
  List<LocalNotification> _allNotifications = [];
  Timer? _visibilityTimer;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
      _notificationSubscription;

  @override
  void initState() {
    super.initState();

    _listenToNotifications();
    _markNotificationsAsReadOnOpen();
    _visibilityTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _applyVisibleNotifications(),
    );
  }

  Future<void> _markNotificationsAsReadOnOpen() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _markedAsReadOnOpen) return;
    _markedAsReadOnOpen = true;
    try {
      await AppNotification.markAllAsRead(user.uid);
    } catch (e) {
      _markedAsReadOnOpen = false;
      debugPrint('NOTIFIKASI MARK ALL AS READ ERROR: $e');
    }
  }

  // ===============================================================
  // FORMAT NAMA DOKTER
  // ===============================================================

  String _addDoctorPrefix(String name) {
    final trimmedName = name.trim();

    if (trimmedName.isEmpty) return trimmedName;

    if (RegExp(r'^dr\.?\s', caseSensitive: false)
        .hasMatch(trimmedName)) {
      return trimmedName;
    }

    return 'dr. $trimmedName';
  }

  String _formatNotificationBody(LocalNotification item) {
    final body = item.body.trim();

    if (body.isEmpty) return body;

    // Notifikasi dokter membalas pesan.
    if (item.type == 'chat' &&
        item.title == 'Dokter Membalas Pesanmu') {
      return _addDoctorPrefix(body);
    }

    // Notifikasi booking konsultasi.
    // Format: Konsultasi dengan Nama Dokter pada ...
    if (item.type == 'consultation') {
      const prefix = 'Konsultasi dengan ';

      if (body.toLowerCase().startsWith(
            prefix.toLowerCase(),
          )) {
        final startIndex = prefix.length;
        final endIndex = body.toLowerCase().indexOf(
              ' pada ',
              startIndex,
            );

        if (endIndex > startIndex) {
          final doctorName = body.substring(
            startIndex,
            endIndex,
          ).trim();

          final formattedName = _addDoctorPrefix(doctorName);

          return '$prefix$formattedName${body.substring(endIndex)}';
        }
      }
    }

    return body;
  }

  // ===============================================================
  // BUKA KONTEN / HALAMAN TUJUAN NOTIFIKASI
  // ===============================================================

  DateTime? _parseConsultationEnd(Map<String, dynamic> data) {
    final endVal = data['consultationEndTimestamp'];
    if (endVal is Timestamp) return endVal.toDate();
    final startVal = data['consultationTimestamp'];
    if (startVal is! Timestamp) return null;
    final duration = (data['durationMinutes'] as num?)?.toInt() ?? 60;
    return startVal.toDate().add(Duration(minutes: duration));
  }

  Future<void> _openUserConsultationTarget(
    LocalNotification item, {
    required bool preferCompletedHistory,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final consultationId = AppNotification.extractConsultationId(item);
    if (consultationId == null || consultationId.isEmpty) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => preferCompletedHistory
              ? const ConsultationHistoryScreen()
              : const DoctorScreen(initialTab: 1),
        ),
      );
      return;
    }

    await NotificationService.syncConsultationStatusesForCurrentUser();
    if (!mounted) return;

    final doc = await FirebaseFirestore.instance
        .collection('consultations')
        .doc(consultationId)
        .get();

    if (!mounted) return;

    if (!doc.exists) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => preferCompletedHistory
              ? const ConsultationHistoryScreen()
              : const DoctorScreen(initialTab: 1),
        ),
      );
      return;
    }

    final data = doc.data() ?? <String, dynamic>{};
    if ((data['userId'] ?? '').toString() != user.uid) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const DoctorScreen(initialTab: 1)),
      );
      return;
    }

    final status = (data['status'] ?? '').toString().trim().toLowerCase();
    final endTime = _parseConsultationEnd(data);
    final bool expired =
        endTime != null && !DateTime.now().isBefore(endTime);
    final bool canOpenChat =
        status == 'active' ||
        status == 'completed' ||
        status == 'selesai' ||
        status == 'done' ||
        expired;

    if (!canOpenChat) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Konsultasi belum aktif. Silakan cek jadwal Anda.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const DoctorScreen(initialTab: 1)),
      );
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ConsultationChatScreen(
          consultationId: consultationId,
          doctorName: (data['doctorName'] ?? 'Dokter').toString(),
          specialty: (data['specialty'] ?? '').toString(),
          doctorImage: (data['doctorImage'] ?? '').toString(),
          selectedTime: (data['consultationTime'] ?? '').toString(),
        ),
      ),
    );
  }

  Future<void> _openRecommendationDetail(
    LocalNotification item, {
    required String expectedType,
  }) async {
    final resolvedId = AppNotification.extractContentId(item);

    if (resolvedId != null && resolvedId.isNotEmpty) {
      final doc = await FirebaseFirestore.instance
          .collection('contents')
          .doc(resolvedId)
          .get();

      if (!mounted) return;
      if (!doc.exists) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Rekomendasi tidak lagi tersedia.'),
          ),
        );
        return;
      }

      final content = AdminContentItem.fromFirestore(doc);
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => UserContentDetailScreen(item: content),
        ),
      );
      return;
    }

    // Fallback aman untuk notifikasi lama tanpa contentId: cocokkan berdasarkan judul/isi notifikasi.
    final targetTitle = item.body.trim().toLowerCase();
    if (targetTitle.isNotEmpty) {
      final snapshot = await FirebaseFirestore.instance
          .collection('contents')
          .where('type', isEqualTo: expectedType)
          .get();

      if (!mounted) return;

      for (final doc in snapshot.docs) {
        final content = AdminContentItem.fromFirestore(doc);
        if (content.title.trim().toLowerCase() == targetTitle ||
            content.summary.trim().toLowerCase() == targetTitle) {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => UserContentDetailScreen(item: content),
            ),
          );
          return;
        }
      }
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Detail rekomendasi tidak ditemukan.'),
      ),
    );
  }

  Future<void> _openNotificationContent(
    LocalNotification item,
  ) async {
    final route = resolveUserNotificationRoute(item);
    final contentId = AppNotification.extractContentId(item);

    try {
      switch (route) {
        case UserNotificationRoute.articleDetail:
          if (contentId == null || contentId.isEmpty) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Artikel tidak ditemukan.')),
              );
            }
            return;
          }
          final doc = await FirebaseFirestore.instance
              .collection('articles')
              .doc(contentId)
              .get();

          if (!mounted) return;
          if (!doc.exists) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Artikel tidak lagi tersedia.')),
            );
            return;
          }

          final article = AdminArticle.fromFirestore(doc);
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => AdminArticleDetailScreen(
                article: article,
              ),
            ),
          );
          return;

        case UserNotificationRoute.foodRecommendation:
          await _openRecommendationDetail(item, expectedType: 'makanan');
          return;

        case UserNotificationRoute.sportRecommendation:
          await _openRecommendationDetail(item, expectedType: 'olahraga');
          return;

        case UserNotificationRoute.educationContent:
          if (contentId != null && contentId.isNotEmpty) {
            final doc = await FirebaseFirestore.instance
                .collection('contents')
                .doc(contentId)
                .get();

            if (!mounted) return;
            if (doc.exists) {
              final content = AdminContentItem.fromFirestore(doc);
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => UserContentDetailScreen(
                    item: content,
                  ),
                ),
              );
              return;
            }
          }
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const PengetahuanScreen()),
          );
          return;

        case UserNotificationRoute.consultationsTab:
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const DoctorScreen(initialTab: 1),
            ),
          );
          return;

        case UserNotificationRoute.consultationChat:
          await _openUserConsultationTarget(
            item,
            preferCompletedHistory: false,
          );
          return;

        case UserNotificationRoute.consultationCompleted:
          await _openUserConsultationTarget(
            item,
            preferCompletedHistory: true,
          );
          return;

        case UserNotificationRoute.screening:
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const ScreeningScreen()),
          );
          return;

        case UserNotificationRoute.none:
          debugPrint('NOTIFIKASI: tidak ada rute khusus untuk tipe ${item.type}.');
          return;
      }
    } catch (e) {
      debugPrint('NOTIFIKASI: gagal membuka tujuan: $e');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Halaman tujuan gagal dibuka.'),
        ),
      );
    }
  }

  // ===============================================================
  // TANDAI NOTIFIKASI DIBACA SAAT DIKLIK & ARAHKAN KE HALAMAN TUJUAN
  // ===============================================================

  Future<void> _handleNotificationTap(LocalNotification item) async {
    if (_isNavigating) return;
    _isNavigating = true;

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null && !item.isRead) {
        final index = _allNotifications.indexWhere((n) => n.id == item.id);
        if (index != -1) {
          _allNotifications[index] = _allNotifications[index].copyWith(
            isRead: true,
          );
          _applyVisibleNotifications();
        }
        try {
          await AppNotification.markAsRead(user.uid, item.id);
        } catch (e) {
          debugPrint('NOTIFIKASI MARK AS READ ERROR: $e');
        }
      }

      if (!mounted) return;
      await _openNotificationContent(item);
    } finally {
      _isNavigating = false;
    }
  }

  // ===============================================================
  // REALTIME LISTENER
  // ===============================================================

  void _listenToNotifications() {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
      return;
    }

    _notificationSubscription = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('notifications')
        .orderBy('createdAt', descending: true)
        .limit(100)
        .snapshots()
        .listen(
      (snapshot) {
        final items = snapshot.docs
            .map(
              (doc) => LocalNotification.fromMap({
                ...doc.data(),
                'id': doc.id,
              }),
            )
            .toList();

        _allNotifications = items;
        _applyVisibleNotifications();
      },
      onError: (Object error) {
        debugPrint('NOTIFIKASI REALTIME ERROR: $error');

        if (!mounted) return;

        setState(() => _isLoading = false);
      },
    );
  }

  void _applyVisibleNotifications() {
    final visibleItems = _allNotifications
        .where((item) => item.isVisible)
        .toList();

    final unread = visibleItems
        .where(AppNotification.isCountableUnread)
        .toList();

    final read = visibleItems
        .where((item) => !AppNotification.isCountableUnread(item))
        .toList();

    if (!mounted) return;
    setState(() {
      _unread = unread;
      _read = read;
      _isLoading = false;
    });
  }

  @override
  void dispose() {
    _visibilityTimer?.cancel();
    _notificationSubscription?.cancel();
    super.dispose();
  }

  // ===============================================================
  // LOAD NOTIFIKASI
  // ===============================================================

  Future<void> _loadNotifications() async {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
      return;
    }

    try {
      final items = await AppNotification.getAll(user.uid);

      _allNotifications = items;
      _applyVisibleNotifications();
    } catch (e) {
      debugPrint('NOTIFIKASI LOAD ERROR: $e');

      if (!mounted) return;

      setState(() => _isLoading = false);

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Notifikasi gagal dimuat. Periksa koneksi dan aturan Firestore.',
          ),
        ),
      );
    }
  }

  // ===============================================================
  // FORMAT WAKTU
  // ===============================================================

  String _formatLabel(
    DateTime date, {
    required bool isUnread,
  }) {
    if (isUnread) {
      final hour = date.hour.toString().padLeft(2, '0');
      final minute = date.minute.toString().padLeft(2, '0');

      return '$hour.$minute';
    }

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final thatDay = DateTime(date.year, date.month, date.day);

    final diffDays = today.difference(thatDay).inDays;

    if (diffDays >= 0 && diffDays <= 7) {
      const days = [
        'Senin',
        'Selasa',
        'Rabu',
        'Kamis',
        'Jumat',
        'Sabtu',
        'Minggu',
      ];

      return days[date.weekday - 1];
    }

    return '${date.day} ${_monthShort(date.month)}';
  }

  String _monthShort(int month) {
    const months = [
      '',
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'Mei',
      'Jun',
      'Jul',
      'Agu',
      'Sep',
      'Okt',
      'Nov',
      'Des',
    ];

    return months[month];
  }

  // ===============================================================
  // STYLE PER TIPE NOTIFIKASI
  // ===============================================================

  ({String emoji, Color bg}) _typeStyle(String type) {
    switch (type) {
      case 'consultation':
        return (
          emoji: '📅',
          bg: const Color(0xFFFFE8D8),
        );

      case 'chat':
        return (
          emoji: '👨‍⚕️',
          bg: const Color(0xFFDFF2E4),
        );

      case 'artikel':
        return (
          emoji: '📰',
          bg: const Color(0xFFE9E2F8),
        );

      case 'edukasi':
        return (
          emoji: '📚',
          bg: const Color(0xFFE9E2F8),
        );

      case 'olahraga':
        return (
          emoji: '🏃',
          bg: const Color(0xFFE2F1DB),
        );

      case 'makanan':
        return (
          emoji: '🥗',
          bg: const Color(0xFFE2F1DB),
        );

      case 'skrining':
        return (
          emoji: '⏰',
          bg: const Color(0xFFFCE0DB),
        );

      default:
        return (
          emoji: '🔔',
          bg: const Color(0xFFFFE8D8),
        );
    }
  }

  // ===============================================================
  // BUILD
  // ===============================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: backgroundColor,
      body: SafeArea(
        child: _isLoading
            ? const Center(
                child: CircularProgressIndicator(
                  color: Color(0xFFB9543A),
                ),
              )
            : _buildContent(),
      ),
    );
  }

  // ===============================================================
  // KONTEN UTAMA
  // ===============================================================

  Widget _buildContent() {
    final isEmpty = _unread.isEmpty && _read.isEmpty;

    if (isEmpty) {
      return _buildEmptyState();
    }

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeader(),

          // BELUM DIBACA
          if (_unread.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text(
              'Belum Dibaca (${_unread.length})',
              style: const TextStyle(
                fontFamily: 'Nunito',
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: Color(0xFF30221E),
              ),
            ),
            const SizedBox(height: 12),
            for (int i = 0; i < _unread.length; i++) ...[
              _buildNotificationCard(
                item: _unread[i],
                isUnread: true,
              ),
              if (i != _unread.length - 1)
                const SizedBox(height: 11),
            ],
          ],

          // SEBELUMNYA
          if (_read.isNotEmpty) ...[
            const SizedBox(height: 22),
            const Text(
              'Sebelumnya',
              style: TextStyle(
                fontFamily: 'Nunito',
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: Color(0xFF30221E),
              ),
            ),
            const SizedBox(height: 12),
            for (int i = 0; i < _read.length; i++) ...[
              _buildNotificationCard(
                item: _read[i],
                isUnread: false,
              ),
              if (i != _read.length - 1)
                const SizedBox(height: 11),
            ],
          ],

          const SizedBox(height: 20),
        ],
      ),
    );
  }

  // ===============================================================
  // HEADER
  // ===============================================================

  Widget _buildHeader() {
    return SizedBox(
      height: 42,
      child: Row(
        children: [
          GestureDetector(
            onTap: () {
              Navigator.pop(context);
            },
            child: const SizedBox(
              width: 45,
              height: 42,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Icon(
                  Icons.arrow_back_rounded,
                  size: 29,
                  color: Color(0xFF171310),
                ),
              ),
            ),
          ),
          const Expanded(
            child: Center(
              child: Text(
                'Notifikasi',
                style: TextStyle(
                  fontFamily: 'Fredoka',
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: Colors.black,
                ),
              ),
            ),
          ),
          const SizedBox(width: 45),
        ],
      ),
    );
  }

  // ===============================================================
  // KARTU NOTIFIKASI
  // ===============================================================

  Widget _buildNotificationCard({
    required LocalNotification item,
    required bool isUnread,
  }) {
    final style = _typeStyle(item.type);

    return InkWell(
      onTap: () => _handleNotificationTap(item),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
          horizontal: 13,
          vertical: 13,
        ),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.08),
              blurRadius: 5,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: style.bg,
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Text(
                  style.emoji,
                  style: const TextStyle(fontSize: 19),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Nunito',
                      fontSize: 13,
                      fontWeight: isUnread
                          ? FontWeight.w800
                          : FontWeight.w700,
                      color: const Color(0xFF30221E),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _formatNotificationBody(item),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Nunito',
                      fontSize: 11.5,
                      height: 1.25,
                      fontWeight: isUnread
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: const Color(0xFF675B57),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              _formatLabel(
                item.createdAt,
                isUnread: isUnread,
              ),
              style: const TextStyle(
                fontFamily: 'Nunito',
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF77716E),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===============================================================
  // EMPTY STATE
  // ===============================================================

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 34),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 120,
              height: 120,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
              child: const Center(
                child: Text(
                  '🔔',
                  style: TextStyle(fontSize: 52),
                ),
              ),
            ),
            const SizedBox(height: 30),
            const Text(
              'Belum Ada Notifikasi',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Nunito',
                fontSize: 19,
                fontWeight: FontWeight.w700,
                color: Color(0xFF171310),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Notifikasi balasan dokter, artikel mingguan, konten baru dan pengingat skrining mingguan akan muncul disini.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Nunito',
                fontSize: 12.5,
                height: 1.5,
                color: Color(0xFF493C37),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

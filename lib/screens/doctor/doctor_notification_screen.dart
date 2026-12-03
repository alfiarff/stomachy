import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'dart:async';

import '../notification_screen.dart';
import '../../services/notification_service.dart';
import 'doctor_patients_screen.dart';
import 'doctor_chat_screen.dart';
import 'doctor_patient_chat_screen.dart';

enum DoctorNotificationRoute {
  chatList,
  patientsList,
  patientChat,
  consultationCompleted,
  none,
}

DoctorNotificationRoute resolveDoctorNotificationRoute(LocalNotification item) {
  final type = item.type.trim().toLowerCase();
  final id = item.id.trim().toLowerCase();
  final title = item.title.trim().toLowerCase();

  switch (type) {
    case 'pesan_pasien':
    case 'chat':
      return DoctorNotificationRoute.patientChat;
    case 'consultation':
      if (id.endsWith('_booking') ||
          title.contains('konsultasi baru') ||
          title.contains('booking')) {
        return DoctorNotificationRoute.chatList;
      }
      if (id.contains('reminder_before_start') ||
          id.endsWith('_reminder_0') ||
          title.contains('segera dimulai')) {
        return DoctorNotificationRoute.patientsList;
      }
      if (id.endsWith('_completed') ||
          id.endsWith('_reminder_3') ||
          title.contains('selesai') ||
          title.contains('berakhir')) {
        if (id.contains('reminder_before_end') ||
            id.endsWith('_reminder_2') ||
            title.contains('segera berakhir')) {
          return DoctorNotificationRoute.patientChat;
        }
        return DoctorNotificationRoute.consultationCompleted;
      }
      if (id.endsWith('_started') ||
          id.endsWith('_reminder_1') ||
          title.contains('dimulai')) {
        return DoctorNotificationRoute.patientChat;
      }
      return DoctorNotificationRoute.patientsList;
    default:
      return DoctorNotificationRoute.none;
  }
}

class DoctorNotificationScreen extends StatefulWidget {
  const DoctorNotificationScreen({super.key});

  @override
  State<DoctorNotificationScreen> createState() =>
      _DoctorNotificationScreenState();
}

class _DoctorNotificationScreenState extends State<DoctorNotificationScreen> {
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
      debugPrint('GAGAL MENandaI NOTIFIKASI DIBACA: $e');
    }
  }

  // ===============================================================
  // DENGARKAN NOTIFIKASI SECARA REALTIME
  // ===============================================================

  void _listenToNotifications() {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      setState(() => _isLoading = false);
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
            .map((doc) => LocalNotification.fromMap({
                  ...doc.data(),
                  'id': doc.id,
                }))
            .toList();

        _allNotifications = items;
        _applyVisibleNotifications();
      },
      onError: (Object error) {
        debugPrint('NOTIFIKASI DOKTER REALTIME ERROR: $error');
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

  DateTime? _parseConsultationEnd(Map<String, dynamic> data) {
    final endVal = data['consultationEndTimestamp'];
    if (endVal is Timestamp) return endVal.toDate();
    final startVal = data['consultationTimestamp'];
    if (startVal is! Timestamp) return null;
    final duration = (data['durationMinutes'] as num?)?.toInt() ?? 60;
    return startVal.toDate().add(Duration(minutes: duration));
  }

  Future<void> _openDoctorConsultationTarget(
    LocalNotification item, {
    required bool preferPatientsFallback,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final consultationId = AppNotification.extractConsultationId(item);
    if (consultationId == null || consultationId.isEmpty) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => preferPatientsFallback
              ? const DoctorPatientsScreen()
              : const DoctorChatScreen(),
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
          builder: (_) => preferPatientsFallback
              ? const DoctorPatientsScreen()
              : const DoctorChatScreen(),
        ),
      );
      return;
    }

    final data = doc.data() ?? <String, dynamic>{};
    if ((data['doctorId'] ?? '').toString() != user.uid) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const DoctorPatientsScreen()),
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
            content: Text('Konsultasi belum aktif. Silakan cek daftar pasien.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const DoctorPatientsScreen()),
      );
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DoctorPatientChatScreen(
          patient: <String, dynamic>{
            ...data,
            'consultationId': consultationId,
          },
        ),
      ),
    );
  }

  Future<void> _openDoctorChatListForBooking(LocalNotification item) async {
    final user = FirebaseAuth.instance.currentUser;
    final consultationId = AppNotification.extractConsultationId(item);
    String? verifiedConsultationId;
    String? verifiedPatientId;

    if (user != null &&
        consultationId != null &&
        consultationId.isNotEmpty) {
      final doc = await FirebaseFirestore.instance
          .collection('consultations')
          .doc(consultationId)
          .get();

      if (!mounted) return;

      if (doc.exists) {
        final data = doc.data() ?? <String, dynamic>{};
        if ((data['doctorId'] ?? '').toString() == user.uid) {
          verifiedConsultationId = consultationId;
          final pid = (data['userId'] ?? '').toString().trim();
          if (pid.isNotEmpty) {
            verifiedPatientId = pid;
          }
        }
      }
    }

    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DoctorChatScreen(
          initialConsultationId: verifiedConsultationId,
          initialPatientId: verifiedPatientId,
        ),
      ),
    );
  }

  Future<void> _openDoctorNotification(LocalNotification item) async {
    final route = resolveDoctorNotificationRoute(item);

    try {
      switch (route) {
        case DoctorNotificationRoute.chatList:
          await _openDoctorChatListForBooking(item);
          return;

        case DoctorNotificationRoute.patientsList:
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const DoctorPatientsScreen()),
          );
          return;

        case DoctorNotificationRoute.patientChat:
          await _openDoctorConsultationTarget(
            item,
            preferPatientsFallback: false,
          );
          return;

        case DoctorNotificationRoute.consultationCompleted:
          await _openDoctorConsultationTarget(
            item,
            preferPatientsFallback: true,
          );
          return;

        case DoctorNotificationRoute.none:
          return;
      }
    } catch (e) {
      debugPrint('NOTIFIKASI DOKTER: gagal membuka tujuan: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Halaman tujuan gagal dibuka.')),
      );
    }
  }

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
          debugPrint('GAGAL MENANDAI NOTIFIKASI DIBACA: $e');
        }
      }

      if (!mounted) return;
      await _openDoctorNotification(item);
    } finally {
      _isNavigating = false;
    }
  }

  @override
  void dispose() {
    _visibilityTimer?.cancel();
    _notificationSubscription?.cancel();
    super.dispose();
  }

  // ===============================================================
  // FORMAT WAKTU
  // ===============================================================

  String _formatLabel(DateTime date, {required bool isUnread}) {
    if (isUnread) {
      final hour = date.hour.toString().padLeft(2, '0');
      final minute = date.minute.toString().padLeft(2, '0');

      return '$hour.$minute';
    }

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final thatDay = DateTime(date.year, date.month, date.day);

    final int diffDays = today.difference(thatDay).inDays;

    if (diffDays <= 7) {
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
        return (emoji: '📅', bg: const Color(0xFFFFE8D8));

      case 'pesan_pasien':
      case 'chat':
        return (emoji: '🧑‍🦰', bg: const Color(0xFFDFF2E4));

      case 'artikel':
        return (emoji: '📰', bg: const Color(0xFFE9E2F8));

      case 'edukasi':
        return (emoji: '📚', bg: const Color(0xFFE9E2F8));

      case 'olahraga':
        return (emoji: '🏃', bg: const Color(0xFFE2F1DB));

      case 'makanan':
        return (emoji: '🥗', bg: const Color(0xFFE2F1DB));

      case 'skrining':
        return (emoji: '⏰', bg: const Color(0xFFFCE0DB));

      default:
        return (emoji: '🔔', bg: const Color(0xFFFFE8D8));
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
                child: CircularProgressIndicator(color: Color(0xFFB9543A)),
              )
            : _buildContent(),
      ),
    );
  }

  // ===============================================================
  // KONTEN UTAMA
  // ===============================================================

  Widget _buildContent() {
    final bool isEmpty = _unread.isEmpty && _read.isEmpty;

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

          // ================================================
          // BELUM DIBACA
          // ================================================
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
              _buildNotificationCard(item: _unread[i], isUnread: true),

              if (i != _unread.length - 1) const SizedBox(height: 11),
            ],
          ],

          // ================================================
          // SEBELUMNYA
          // ================================================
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
              _buildNotificationCard(item: _read[i], isUnread: false),

              if (i != _read.length - 1) const SizedBox(height: 11),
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
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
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
              decoration: BoxDecoration(color: style.bg, shape: BoxShape.circle),
              child: Center(
                child: Text(style.emoji, style: const TextStyle(fontSize: 19)),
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
                      fontWeight: isUnread ? FontWeight.w800 : FontWeight.w700,
                      color: const Color(0xFF30221E),
                    ),
                  ),

                  const SizedBox(height: 3),

                  Text(
                    item.body,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Nunito',
                      fontSize: 11.5,
                      height: 1.25,
                      fontWeight: isUnread ? FontWeight.w600 : FontWeight.w400,
                      color: const Color(0xFF675B57),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(width: 10),

            Text(
              _formatLabel(item.createdAt, isUnread: isUnread),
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
                child: Text('🔔', style: TextStyle(fontSize: 52)),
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
              'Notifikasi pesan baru dari pasien akan muncul disini.',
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

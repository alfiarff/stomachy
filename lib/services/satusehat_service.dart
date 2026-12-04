import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../config/backend_config.dart';

class SatusehatIdentityData {
  final String nik;
  final String name;
  final String birthPlace;
  final String birthDate; // Format YYYY-MM-DD
  final String gender; // 'Laki-laki' atau 'Perempuan'
  final String phone;
  final String email;
  final String addressLine;
  final String provinceCode;
  final String provinceName;
  final String cityCode;
  final String cityName;
  final String districtCode;
  final String districtName;
  final String villageCode;
  final String villageName;
  final String rt;
  final String rw;
  final String postalCode;

  final String? ihsNumber;
  final String satusehatStatus; // 'unlinked' | 'linked' | 'failed'
  final bool satusehatLocked;
  final DateTime? satusehatSyncedAt;
  final String? satusehatError;
  final String? syncSource;

  const SatusehatIdentityData({
    this.nik = '',
    this.name = '',
    this.birthPlace = '',
    this.birthDate = '',
    this.gender = '',
    this.phone = '',
    this.email = '',
    this.addressLine = '',
    this.provinceCode = '',
    this.provinceName = '',
    this.cityCode = '',
    this.cityName = '',
    this.districtCode = '',
    this.districtName = '',
    this.villageCode = '',
    this.villageName = '',
    this.rt = '',
    this.rw = '',
    this.postalCode = '',
    this.ihsNumber,
    this.satusehatStatus = 'unlinked',
    this.satusehatLocked = false,
    this.satusehatSyncedAt,
    this.satusehatError,
    this.syncSource,
  });

  bool get isLinked =>
      satusehatStatus == 'linked' &&
      ihsNumber != null &&
      ihsNumber!.trim().isNotEmpty;

  factory SatusehatIdentityData.fromMap(Map<String, dynamic>? map) {
    if (map == null) return const SatusehatIdentityData();

    DateTime? syncedAt;
    final rawSyncedAt = map['satusehatSyncedAt'];
    if (rawSyncedAt is Timestamp) {
      syncedAt = rawSyncedAt.toDate();
    } else if (rawSyncedAt is String && rawSyncedAt.trim().isNotEmpty) {
      syncedAt = DateTime.tryParse(rawSyncedAt);
    }

    return SatusehatIdentityData(
      nik: (map['nik'] ?? '').toString().trim(),
      name: (map['name'] ?? '').toString().trim(),
      birthPlace: (map['birthPlace'] ?? '').toString().trim(),
      birthDate: (map['birthDate'] ?? '').toString().trim(),
      gender: normalizeGenderLabel((map['gender'] ?? '').toString()),
      phone: (map['phone'] ?? '').toString().trim(),
      email: (map['email'] ?? '').toString().trim(),
      addressLine: (map['addressLine'] ?? map['address'] ?? '').toString().trim(),
      provinceCode: (map['provinceCode'] ?? '').toString().trim(),
      provinceName: (map['provinceName'] ?? '').toString().trim(),
      cityCode: (map['cityCode'] ?? '').toString().trim(),
      cityName: (map['cityName'] ?? '').toString().trim(),
      districtCode: (map['districtCode'] ?? '').toString().trim(),
      districtName: (map['districtName'] ?? '').toString().trim(),
      villageCode: (map['villageCode'] ?? '').toString().trim(),
      villageName: (map['villageName'] ?? '').toString().trim(),
      rt: (map['rt'] ?? '').toString().trim(),
      rw: (map['rw'] ?? '').toString().trim(),
      postalCode: (map['postalCode'] ?? '').toString().trim(),
      ihsNumber: _nullIfEmpty(map['ihsNumber']),
      satusehatStatus:
          _nullIfEmpty(map['satusehatStatus']) ?? 'unlinked',
      satusehatLocked: map['satusehatLocked'] == true,
      satusehatSyncedAt: syncedAt,
      satusehatError: _nullIfEmpty(map['satusehatError']),
      syncSource: _nullIfEmpty(map['syncSource']),
    );
  }

  static String? _nullIfEmpty(dynamic value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  static String normalizeGenderLabel(String raw) {
    final lower = raw.trim().toLowerCase();
    final compact = lower.replaceAll(RegExp(r'[\s-]+'), '');
    if (lower == 'male' || compact == 'lakilaki' || lower == 'pria' || lower == 'l') {
      return 'Laki-laki';
    }
    if (lower == 'female' ||
        compact == 'perempuan' ||
        lower == 'wanita' ||
        lower == 'p') {
      return 'Perempuan';
    }
    return '';
  }

  static String toFhirGender(String label) {
    return normalizeGenderLabel(label) == 'Perempuan' ? 'female' : 'male';
  }
}

class SatusehatScreeningEligibility {
  final bool isEligible;
  final SatusehatIdentityData identity;
  final String? reason;

  const SatusehatScreeningEligibility({
    required this.isEligible,
    required this.identity,
    this.reason,
  });
}

class SatusehatSyncResult {
  final bool linked;
  final String ihsNumber;
  final String satusehatStatus;
  final bool locked;
  final String syncSource;

  const SatusehatSyncResult({
    required this.linked,
    required this.ihsNumber,
    required this.satusehatStatus,
    required this.locked,
    required this.syncSource,
  });
}

class SatusehatApiException implements Exception {
  final String message;
  final String? code;
  final int? statusCode;

  const SatusehatApiException(
    this.message, {
    this.code,
    this.statusCode,
  });

  @override
  String toString() => message;
}

/// Service Flutter untuk validasi identitas SATUSEHAT & komunikasi ke backend lokal (`satusehat-backend`).
/// Tidak menyimpan Client ID, Client Secret, maupun Access Token SATUSEHAT.
class SatusehatService {
  SatusehatService._();

  static bool isValidNik(String nik) {
    return RegExp(r'^\d{16}$').hasMatch(nik.trim());
  }

  static bool isValidEmail(String email) {
    return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.trim());
  }

  static bool isValidBirthDate(String birthDate) {
    final trimmed = birthDate.trim();
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(trimmed)) return false;
    return DateTime.tryParse(trimmed) != null;
  }

  static bool isValidRtRw(String value) {
    return RegExp(r'^\d{1,3}$').hasMatch(value.trim());
  }

  static bool isValidPostalCode(String postalCode) {
    return RegExp(r'^\d{5}$').hasMatch(postalCode.trim());
  }

  static bool isUserRole(String? role) {
    return (role ?? '').trim().toLowerCase() == 'user';
  }

  static Future<String> fetchUserRole(String uid) async {
    final doc =
        await FirebaseFirestore.instance.collection('users').doc(uid).get();
    if (!doc.exists) return '';
    return (doc.data()?['role'] ?? '').toString().trim().toLowerCase();
  }

  static bool hasCompleteRequiredIdentity(
    SatusehatIdentityData? data, {
    String? fallbackEmail,
  }) {
    if (data == null) return false;
    final effectiveEmail =
        data.email.trim().isNotEmpty ? data.email : (fallbackEmail ?? '');
    return data.name.trim().isNotEmpty &&
        isValidNik(data.nik) &&
        isValidEmail(effectiveEmail) &&
        data.phone.trim().isNotEmpty &&
        SatusehatIdentityData.normalizeGenderLabel(data.gender).isNotEmpty &&
        data.birthPlace.trim().isNotEmpty &&
        isValidBirthDate(data.birthDate) &&
        data.provinceCode.trim().isNotEmpty &&
        data.cityCode.trim().isNotEmpty &&
        data.districtCode.trim().isNotEmpty &&
        data.villageCode.trim().isNotEmpty &&
        isValidRtRw(data.rt) &&
        isValidRtRw(data.rw) &&
        data.addressLine.trim().isNotEmpty &&
        isValidPostalCode(data.postalCode);
  }

  static bool isEligibleIdentity(
    SatusehatIdentityData? data, {
    String? fallbackEmail,
  }) {
    if (data == null) return false;
    return hasCompleteRequiredIdentity(data, fallbackEmail: fallbackEmail) &&
        data.satusehatStatus == 'linked' &&
        data.ihsNumber != null &&
        data.ihsNumber!.trim().isNotEmpty;
  }

  static Future<SatusehatIdentityData> fetchPrivateIdentity(String uid) async {
    final doc = await FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('private_identity')
        .doc('satusehat')
        .get();

    if (!doc.exists) {
      return const SatusehatIdentityData();
    }
    return SatusehatIdentityData.fromMap(doc.data());
  }

  static Future<SatusehatScreeningEligibility> checkScreeningEligibility() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const SatusehatScreeningEligibility(
        isEligible: false,
        identity: SatusehatIdentityData(),
        reason: 'Pengguna belum login.',
      );
    }

    final userDoc = await FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .get();
    final userData = userDoc.data();
    final role = (userData?['role'] ?? '').toString().trim().toLowerCase();

    if (!isUserRole(role)) {
      return const SatusehatScreeningEligibility(
        isEligible: false,
        identity: SatusehatIdentityData(),
        reason: 'Fitur identitas pasien dan skrining hanya berlaku untuk akun dengan role user.',
      );
    }

    final fallbackEmail = (userData?['email'] ?? user.email ?? '').toString();
    final identity = await fetchPrivateIdentity(user.uid);
    final complete = hasCompleteRequiredIdentity(
      identity,
      fallbackEmail: fallbackEmail,
    );
    final linked = identity.satusehatStatus == 'linked';
    final hasIhs =
        identity.ihsNumber != null && identity.ihsNumber!.trim().isNotEmpty;

    final eligible = complete && linked && hasIhs;

    String? reason;
    if (!complete) {
      reason = 'Informasi pribadi wajib belum lengkap atau belum sesuai format.';
    } else if (!linked || !hasIhs) {
      reason = 'Identitas pasien belum terhubung dengan SATUSEHAT.';
    }

    return SatusehatScreeningEligibility(
      isEligible: eligible,
      identity: identity,
      reason: reason,
    );
  }

  /// Menyimpan data identitas pasien secara lokal ke `users/{uid}/private_identity/satusehat`
  /// serta status integrasi `unlinked` ke `users/{uid}` jika server backend SATUSEHAT belum dapat dihubungi.
  /// Hanya berlaku untuk akun dengan role `user`.
  static Future<void> savePrivateIdentityDraft({
    required String uid,
    required Map<String, dynamic> payload,
    String? errorMessage,
  }) async {
    final role = await fetchUserRole(uid);
    if (!isUserRole(role)) {
      throw const SatusehatApiException(
        'Identitas pasien SATUSEHAT hanya berlaku untuk akun dengan role user.',
        code: 'ROLE_NOT_ALLOWED',
      );
    }

    final firestore = FirebaseFirestore.instance;
    final privateRef = firestore
        .collection('users')
        .doc(uid)
        .collection('private_identity')
        .doc('satusehat');
    final rootRef = firestore.collection('users').doc(uid);

    await privateRef.set({
      ...payload,
      'satusehatStatus': 'unlinked',
      'satusehatLocked': false,
      if (errorMessage != null && errorMessage.trim().isNotEmpty)
        'satusehatError': errorMessage.trim(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    await rootRef.set({
      'satusehatLinked': false,
      'satusehatStatus': 'unlinked',
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// Mengirim Firebase ID Token + payload identitas ke `satusehat-backend` untuk verifikasi SATUSEHAT.
  /// Backend akan menyimpan hasilnya ke `users/{uid}/private_identity/satusehat`.
  /// Hanya berlaku untuk akun dengan role `user`.
  static Future<SatusehatSyncResult> syncPatientIdentity({
    required Map<String, dynamic> payload,
    bool reverify = false,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const SatusehatApiException(
        'Silakan login terlebih dahulu.',
        code: 'UNAUTHENTICATED',
      );
    }

    final role = await fetchUserRole(user.uid);
    if (!isUserRole(role)) {
      throw const SatusehatApiException(
        'Sinkronisasi SATUSEHAT hanya berlaku untuk akun dengan role user.',
        code: 'ROLE_NOT_ALLOWED',
      );
    }

    final String? idToken = await user.getIdToken(true);
    if (idToken == null || idToken.trim().isEmpty) {
      throw const SatusehatApiException(
        'Gagal mengambil token autentikasi Firebase.',
        code: 'MISSING_ID_TOKEN',
      );
    }

    final String baseUrl = await BackendConfig.getBackendBaseUrl();
    final String path = reverify
        ? '/api/satusehat/patient/reverify'
        : '/api/satusehat/patient/sync';
    final Uri uri = Uri.parse('$baseUrl$path');

    final Map<String, dynamic> requestBody = {
      ...payload,
      if (reverify) 'confirmReverify': true,
    };

    try {
      final response = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Authorization': 'Bearer $idToken',
            },
            body: jsonEncode(requestBody),
          )
          .timeout(const Duration(seconds: 25));

      final Map<String, dynamic>? decoded = _tryDecodeJson(response.body);

      if (response.statusCode >= 200 &&
          response.statusCode < 300 &&
          decoded?['success'] == true) {
        final data = decoded?['data'] as Map<String, dynamic>? ?? {};
        final ihsNumber = (data['ihsNumber'] ?? '').toString().trim();
        if (ihsNumber.isEmpty) {
          throw const SatusehatApiException(
            'Backend tidak mengembalikan nomor IHS yang valid.',
            code: 'EMPTY_IHS',
          );
        }

        return SatusehatSyncResult(
          linked: data['linked'] == true,
          ihsNumber: ihsNumber,
          satusehatStatus:
              (data['satusehatStatus'] ?? 'linked').toString().trim(),
          locked: data['locked'] == true,
          syncSource: (data['syncSource'] ?? '').toString().trim(),
        );
      }

      final String errorMessage = _buildErrorMessage(decoded, response.statusCode);
      throw SatusehatApiException(
        errorMessage,
        code: decoded?['code']?.toString(),
        statusCode: response.statusCode,
      );
    } on TimeoutException {
      throw SatusehatApiException(
        'Koneksi ke server SATUSEHAT ($baseUrl) timeout. Pastikan server backend berjalan dan HP berada di jaringan yang sama.',
        code: 'TIMEOUT',
      );
    } on SocketException catch (e) {
      throw SatusehatApiException(
        'Tidak dapat menghubungi server backend ($baseUrl). Pastikan backend sudah berjalan dan alamat IP LAN sesuai (${e.message}).',
        code: 'NETWORK_ERROR',
      );
    }
  }

  static Future<bool> checkBackendHealth() async {
    final String baseUrl = await BackendConfig.getBackendBaseUrl();
    final Uri uri = Uri.parse('$baseUrl/api/health');
    try {
      final response = await http.get(uri).timeout(const Duration(seconds: 6));
      if (response.statusCode == 200) {
        final decoded = _tryDecodeJson(response.body);
        return decoded?['success'] == true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  static Map<String, dynamic>? _tryDecodeJson(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      final parsed = jsonDecode(raw);
      return parsed is Map<String, dynamic> ? parsed : null;
    } catch (_) {
      return null;
    }
  }

  static String _buildErrorMessage(
    Map<String, dynamic>? decoded,
    int statusCode,
  ) {
    final msg = decoded?['message']?.toString().trim() ?? '';
    final details = decoded?['details']?.toString().trim() ?? '';
    if (msg.isNotEmpty && details.isNotEmpty) {
      return '$msg ($details)';
    }
    if (msg.isNotEmpty) return msg;
    return 'Sinkronisasi SATUSEHAT gagal (HTTP $statusCode).';
  }
}

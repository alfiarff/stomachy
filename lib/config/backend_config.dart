import 'package:shared_preferences/shared_preferences.dart';

/// Konfigurasi Base URL backend Node.js/Express (`satusehat-backend`).
///
/// Untuk pengujian HP Android fisik dalam satu jaringan Wi-Fi dengan laptop:
/// 1. Jalankan `npm.cmd run dev` di folder `satusehat-backend`.
/// 2. Cek output `LAN URL` pada terminal (contoh: `http://10.125.173.226:3000`).
/// 3. Sesuaikan `defaultBackendBaseUrl` di bawah, ATAU jalankan Flutter dengan:
///    `flutter run --dart-define=SATUSEHAT_BACKEND_URL=http://<IP_LAN>:3000`
/// 4. Dalam mode debug, URL juga bisa diubah langsung dari ikon pengaturan server
///    di halaman Informasi Pribadi (disimpan di SharedPreferences lokal).
class BackendConfig {
  BackendConfig._();

  static const String _prefKeyBackendUrl = 'satusehat_backend_base_url';

  static const String _dartDefineBackendUrl = String.fromEnvironment(
    'SATUSEHAT_BACKEND_URL',
    defaultValue: '',
  );

  /// URL default untuk pengujian lokal via Wi-Fi LAN laptop saat ini.
  /// Ganti ke URL HTTPS hosting gratis (mis. Vercel/Render) saat rilis produksi.
  static const String defaultBackendBaseUrl = 'http://10.125.173.226:3000';

  static String normalizeBaseUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return defaultBackendBaseUrl;
    return trimmed.replaceAll(RegExp(r'/+$'), '');
  }

  static Future<String> getBackendBaseUrl() async {
    if (_dartDefineBackendUrl.trim().isNotEmpty) {
      return normalizeBaseUrl(_dartDefineBackendUrl);
    }

    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefKeyBackendUrl);
    if (saved != null && saved.trim().isNotEmpty) {
      return normalizeBaseUrl(saved);
    }

    return normalizeBaseUrl(defaultBackendBaseUrl);
  }

  static Future<void> setCustomBackendBaseUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final normalized = normalizeBaseUrl(url);
    await prefs.setString(_prefKeyBackendUrl, normalized);
  }

  static Future<void> resetBackendBaseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefKeyBackendUrl);
  }
}

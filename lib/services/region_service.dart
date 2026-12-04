import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;

class RegionItem {
  final String code;
  final String name;

  const RegionItem({
    required this.code,
    required this.name,
  });

  factory RegionItem.fromJson(Map<String, dynamic> json) {
    return RegionItem(
      code: normalizeCode(json['code']),
      name: (json['name'] ?? '').toString().trim(),
    );
  }

  static String normalizeCode(dynamic raw) {
    return (raw ?? '').toString().trim();
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RegionItem && other.code == code;
  }

  @override
  int get hashCode => code.hashCode;

  @override
  String toString() => name;
}

/// Memuat dataset wilayah Kemendagri lokal dari `assets/wilayah/` secara lazy per provinsi.
class RegionService {
  RegionService._();

  static const String _baseAssetDir = 'assets/wilayah';
  static const String _legacyAssetDir = 'Assets/wilayah';

  static List<RegionItem>? _provincesCache;
  static Map<String, List<RegionItem>>? _regenciesCache;
  static final Map<String, Map<String, List<RegionItem>>> _districtsByProvCache =
      {};
  static final Map<String, Map<String, List<RegionItem>>> _villagesByProvCache =
      {};

  static String _normalizeLookupKey(String raw) {
    return raw.replaceAll('.', '').trim();
  }

  static Future<String> _loadRegionJson(String relativePath) async {
    try {
      return await rootBundle.loadString('$_baseAssetDir/$relativePath');
    } catch (_) {
      return await rootBundle.loadString('$_legacyAssetDir/$relativePath');
    }
  }

  static Future<List<RegionItem>> getProvinces() async {
    if (_provincesCache != null) {
      return _provincesCache!;
    }

    final raw = await _loadRegionJson('provinces.json');
    final decoded = jsonDecode(raw) as List<dynamic>;
    final list = decoded
        .whereType<Map<String, dynamic>>()
        .map(RegionItem.fromJson)
        .where((item) => item.code.isNotEmpty && item.name.isNotEmpty)
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));

    _provincesCache = list;
    return list;
  }

  static Future<List<RegionItem>> getRegencies(String provinceCode) async {
    final cleanProv = _normalizeLookupKey(provinceCode);
    if (cleanProv.isEmpty) return const [];

    if (_regenciesCache == null) {
      final raw = await _loadRegionJson('regencies.json');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final Map<String, List<RegionItem>> parsed = {};

      decoded.forEach((provKey, items) {
        if (items is List<dynamic>) {
          final cleanKey = _normalizeLookupKey(provKey);
          final list = items
              .whereType<Map<String, dynamic>>()
              .map(RegionItem.fromJson)
              .where((item) => item.code.isNotEmpty && item.name.isNotEmpty)
              .toList()
            ..sort((a, b) => a.name.compareTo(b.name));
          parsed[cleanKey] = list;
        }
      });

      _regenciesCache = parsed;
    }

    return _regenciesCache![cleanProv] ?? const [];
  }

  static Future<List<RegionItem>> getDistricts({
    required String provinceCode,
    required String regencyCode,
  }) async {
    final cleanProv = _normalizeLookupKey(provinceCode);
    final cleanReg = _normalizeLookupKey(regencyCode);
    if (cleanProv.isEmpty || cleanReg.isEmpty) return const [];

    if (!_districtsByProvCache.containsKey(cleanProv)) {
      final raw = await _loadRegionJson('districts/$cleanProv.json');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final Map<String, List<RegionItem>> parsed = {};

      decoded.forEach((regKey, items) {
        if (items is List<dynamic>) {
          final cleanKey = _normalizeLookupKey(regKey);
          final list = items
              .whereType<Map<String, dynamic>>()
              .map(RegionItem.fromJson)
              .where((item) => item.code.isNotEmpty && item.name.isNotEmpty)
              .toList()
            ..sort((a, b) => a.name.compareTo(b.name));
          parsed[cleanKey] = list;
        }
      });

      _districtsByProvCache[cleanProv] = parsed;
    }

    return _districtsByProvCache[cleanProv]?[cleanReg] ?? const [];
  }

  static Future<List<RegionItem>> getVillages({
    required String provinceCode,
    required String districtCode,
  }) async {
    final cleanProv = _normalizeLookupKey(provinceCode);
    final cleanDist = _normalizeLookupKey(districtCode);
    if (cleanProv.isEmpty || cleanDist.isEmpty) return const [];

    if (!_villagesByProvCache.containsKey(cleanProv)) {
      final raw = await _loadRegionJson('villages/$cleanProv.json');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final Map<String, List<RegionItem>> parsed = {};

      decoded.forEach((distKey, items) {
        if (items is List<dynamic>) {
          final cleanKey = _normalizeLookupKey(distKey);
          final list = items
              .whereType<Map<String, dynamic>>()
              .map(RegionItem.fromJson)
              .where((item) => item.code.isNotEmpty && item.name.isNotEmpty)
              .toList()
            ..sort((a, b) => a.name.compareTo(b.name));
          parsed[cleanKey] = list;
        }
      });

      _villagesByProvCache[cleanProv] = parsed;
    }

    return _villagesByProvCache[cleanProv]?[cleanDist] ?? const [];
  }
}

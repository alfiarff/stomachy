import 'package:flutter_test/flutter_test.dart';
import 'package:stomachy/config/backend_config.dart';
import 'package:stomachy/services/region_service.dart';
import 'package:stomachy/services/satusehat_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RegionService (Assets/wilayah)', () {
    test('memuat seluruh provinsi, kabupaten/kota, kecamatan, dan kelurahan Kemendagri', () async {
      final provinces = await RegionService.getProvinces();
      expect(provinces.length, 38);

      final jabar = provinces.firstWhere((p) => p.code == '32');
      expect(jabar.name, 'Jawa Barat');

      final regencies = await RegionService.getRegencies(jabar.code);
      expect(regencies, isNotEmpty);

      final bandung = regencies.firstWhere((r) => r.code == '3273');
      expect(bandung.name, 'Kota Bandung');

      final districts = await RegionService.getDistricts(
        provinceCode: jabar.code,
        regencyCode: bandung.code,
      );
      expect(districts, isNotEmpty);

      final sukasari = districts.firstWhere((d) => d.code == '327301');
      expect(sukasari.name, 'Sukasari');

      final villages = await RegionService.getVillages(
        provinceCode: jabar.code,
        districtCode: sukasari.code,
      );
      expect(villages, isNotEmpty);
      expect(
        villages.any((v) => v.code == '3273011001' && v.name == 'Sukarasa'),
        isTrue,
      );
    });
  });

  group('SatusehatService validation & eligibility', () {
    test('memvalidasi NIK 16 digit dan format tanggal lahir', () {
      expect(SatusehatService.isValidNik('9271060312000001'), isTrue);
      expect(SatusehatService.isValidNik('12345'), isFalse);
      expect(SatusehatService.isValidNik('927106031200000A'), isFalse);

      expect(SatusehatService.isValidBirthDate('2000-12-03'), isTrue);
      expect(SatusehatService.isValidBirthDate('03/12/2000'), isFalse);
    });

    test('isEligibleIdentity hanya bernilai true jika lengkap, linked, dan punya IHS', () {
      const incomplete = SatusehatIdentityData(
        nik: '9271060312000001',
        name: 'Budi Santoso',
        satusehatStatus: 'linked',
        ihsNumber: 'P02478375538',
      );
      expect(SatusehatService.isEligibleIdentity(incomplete), isFalse);

      const unlinked = SatusehatIdentityData(
        nik: '9271060312000001',
        name: 'Budi Santoso',
        phone: '08123456789',
        gender: 'Laki-laki',
        birthPlace: 'Bandung',
        birthDate: '2000-12-03',
        provinceCode: '32',
        cityCode: '3273',
        districtCode: '327301',
        villageCode: '3273011001',
        addressLine: 'Jl. Merdeka No. 1',
        satusehatStatus: 'unlinked',
      );
      expect(SatusehatService.hasCompleteRequiredIdentity(unlinked), isTrue);
      expect(SatusehatService.isEligibleIdentity(unlinked), isFalse);

      const linkedComplete = SatusehatIdentityData(
        nik: '9271060312000001',
        name: 'Budi Santoso',
        phone: '08123456789',
        gender: 'Laki-laki',
        birthPlace: 'Bandung',
        birthDate: '2000-12-03',
        provinceCode: '32',
        cityCode: '3273',
        districtCode: '327301',
        villageCode: '3273011001',
        addressLine: 'Jl. Merdeka No. 1',
        satusehatStatus: 'linked',
        ihsNumber: 'P02478375538',
      );
      expect(SatusehatService.isEligibleIdentity(linkedComplete), isTrue);
    });

    test('BackendConfig menormalkan trailing slash URL', () {
      expect(
        BackendConfig.normalizeBaseUrl('http://192.168.110.163:3000///'),
        'http://192.168.110.163:3000',
      );
    });
  });
}

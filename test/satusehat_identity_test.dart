import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stomachy/config/backend_config.dart';
import 'package:stomachy/screens/personal_information_screen.dart';
import 'package:stomachy/screens/screening_question_screen.dart';
import 'package:stomachy/screens/screening_screen.dart';
import 'package:stomachy/services/region_service.dart';
import 'package:stomachy/services/satusehat_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SatusehatService & SatusehatIdentityData', () {
    test('validates NIK, email, birthDate, RT/RW, and 5-digit postal code', () {
      expect(SatusehatService.isValidNik('9271060312000001'), isTrue);
      expect(SatusehatService.isValidNik('927106031200000'), isFalse);
      expect(SatusehatService.isValidNik('927106031200000a'), isFalse);

      expect(SatusehatService.isValidEmail('user@example.com'), isTrue);
      expect(SatusehatService.isValidEmail('invalid-email'), isFalse);

      expect(SatusehatService.isValidBirthDate('2000-12-03'), isTrue);
      expect(SatusehatService.isValidBirthDate('03/12/2000'), isFalse);

      expect(SatusehatService.isValidRtRw('001'), isTrue);
      expect(SatusehatService.isValidRtRw('12'), isTrue);
      expect(SatusehatService.isValidRtRw(''), isFalse);

      expect(SatusehatService.isValidPostalCode('12810'), isTrue);
      expect(SatusehatService.isValidPostalCode('1281'), isFalse);
    });

    test('enforces user-only role check', () {
      expect(SatusehatService.isUserRole('user'), isTrue);
      expect(SatusehatService.isUserRole('USER'), isTrue);
      expect(SatusehatService.isUserRole('admin'), isFalse);
      expect(SatusehatService.isUserRole('doctor'), isFalse);
      expect(SatusehatService.isUserRole('dokter'), isFalse);
      expect(SatusehatService.isUserRole(''), isFalse);
      expect(SatusehatService.isUserRole(null), isFalse);
    });

    test('normalizes gender labels including legacy Laki - laki', () {
      expect(
        SatusehatIdentityData.normalizeGenderLabel('Laki-laki'),
        'Laki-laki',
      );
      expect(
        SatusehatIdentityData.normalizeGenderLabel('Laki - laki'),
        'Laki-laki',
      );
      expect(SatusehatIdentityData.normalizeGenderLabel('male'), 'Laki-laki');
      expect(
        SatusehatIdentityData.normalizeGenderLabel('Perempuan'),
        'Perempuan',
      );
      expect(
        SatusehatIdentityData.normalizeGenderLabel('female'),
        'Perempuan',
      );
      expect(SatusehatIdentityData.toFhirGender('Laki-laki'), 'male');
      expect(SatusehatIdentityData.toFhirGender('Perempuan'), 'female');
    });

    test('requires all 15 mandatory fields + linked status + IHS number', () {
      const missingPostalAndRtRw = SatusehatIdentityData(
        nik: '9271060312000001',
        name: 'Budi Santoso',
        email: 'budi@example.com',
        phone: '081234567890',
        gender: 'Laki-laki',
        birthPlace: 'Jakarta',
        birthDate: '2000-12-03',
        provinceCode: '31',
        cityCode: '3171',
        districtCode: '317101',
        villageCode: '3171011001',
        addressLine: 'Jl. Merdeka No. 1',
      );
      expect(
        SatusehatService.hasCompleteRequiredIdentity(missingPostalAndRtRw),
        isFalse,
      );

      const completeUnlinked = SatusehatIdentityData(
        nik: '9271060312000001',
        name: 'Budi Santoso',
        email: 'budi@example.com',
        phone: '081234567890',
        gender: 'Laki-laki',
        birthPlace: 'Jakarta',
        birthDate: '2000-12-03',
        provinceCode: '31',
        cityCode: '3171',
        districtCode: '317101',
        villageCode: '3171011001',
        rt: '001',
        rw: '002',
        addressLine: 'Jl. Merdeka No. 1',
        postalCode: '12810',
      );
      expect(
        SatusehatService.hasCompleteRequiredIdentity(completeUnlinked),
        isTrue,
      );
      expect(SatusehatService.isEligibleIdentity(completeUnlinked), isFalse);

      const completeLinked = SatusehatIdentityData(
        nik: '9271060312000001',
        name: 'Budi Santoso',
        email: 'budi@example.com',
        phone: '081234567890',
        gender: 'Laki-laki',
        birthPlace: 'Jakarta',
        birthDate: '2000-12-03',
        provinceCode: '31',
        cityCode: '3171',
        districtCode: '317101',
        villageCode: '3171011001',
        rt: '001',
        rw: '002',
        addressLine: 'Jl. Merdeka No. 1',
        postalCode: '12810',
        satusehatStatus: 'linked',
        ihsNumber: 'P02478375538',
      );
      expect(SatusehatService.isEligibleIdentity(completeLinked), isTrue);
    });
  });

  group('RegionService hierarchical administrative dataset', () {
    test('loads provinces down to villages with consistent parent-child string codes', () async {
      final provinces = await RegionService.getProvinces();
      expect(provinces.length, 38);

      for (final provCode in ['11', '31', '32', '96']) {
        final prov = provinces.firstWhere((p) => p.code == provCode);
        expect(prov.code, provCode);

        final regencies = await RegionService.getRegencies(prov.code);
        expect(regencies, isNotEmpty);
        final firstReg = regencies.first;
        expect(firstReg.code.startsWith(prov.code), isTrue);

        final districts = await RegionService.getDistricts(
          provinceCode: prov.code,
          regencyCode: firstReg.code,
        );
        expect(districts, isNotEmpty);
        final firstDist = districts.first;
        expect(firstDist.code.startsWith(firstReg.code), isTrue);

        final villages = await RegionService.getVillages(
          provinceCode: prov.code,
          districtCode: firstDist.code,
        );
        expect(villages, isNotEmpty);
        final firstVill = villages.first;
        expect(firstVill.code.startsWith(firstDist.code), isTrue);
      }
    });
  });

  group('BackendConfig', () {
    test('stores and resets custom backend URL', () async {
      SharedPreferences.setMockInitialValues({});
      expect(
        await BackendConfig.getBackendBaseUrl(),
        BackendConfig.defaultBackendBaseUrl,
      );

      await BackendConfig.setCustomBackendBaseUrl('http://127.0.0.1:3000/');
      expect(await BackendConfig.getBackendBaseUrl(), 'http://127.0.0.1:3000');

      await BackendConfig.resetBackendBaseUrl();
      expect(
        await BackendConfig.getBackendBaseUrl(),
        BackendConfig.defaultBackendBaseUrl,
      );
    });
  });

  group('ScreeningScreen eligibility dialog gate', () {
    testWidgets('shows dialog with Nanti & Lengkapi Sekarang when incomplete/unlinked', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: ScreeningScreen(
            eligibilityChecker: () async => const SatusehatScreeningEligibility(
              isEligible: false,
              identity: SatusehatIdentityData(),
              reason: 'Belum lengkap',
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Informasi Pribadi Belum Lengkap'), findsOneWidget);
      expect(
        find.text(
          'Silakan lengkapi informasi pribadi dan hubungkan identitas pasien dengan SATUSEHAT terlebih dahulu sebelum melakukan skrining.',
        ),
        findsOneWidget,
      );
      expect(find.text('Nanti'), findsOneWidget);
      expect(find.text('Lengkapi Sekarang'), findsOneWidget);

      // Tap Nanti -> menutup dialog
      await tester.tap(find.text('Nanti'));
      await tester.pumpAndSettle();
      expect(find.text('Informasi Pribadi Belum Lengkap'), findsNothing);

      // Tap Mulai Sekarang saat masih belum lengkap -> tampilkan dialog lagi, tidak masuk ke ScreeningQuestionScreen
      await tester.tap(find.text('Mulai Sekarang'));
      await tester.pumpAndSettle();
      expect(find.text('Informasi Pribadi Belum Lengkap'), findsOneWidget);
      expect(find.byType(ScreeningQuestionScreen), findsNothing);
    });

    testWidgets('navigates to PersonalInformationScreen when tapping Lengkapi Sekarang', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: ScreeningScreen(
            eligibilityChecker: () async => const SatusehatScreeningEligibility(
              isEligible: false,
              identity: SatusehatIdentityData(),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('Lengkapi Sekarang'), findsOneWidget);

      await tester.tap(find.text('Lengkapi Sekarang'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(PersonalInformationScreen), findsOneWidget);
    });

    testWidgets('allows starting screening when identity is complete and linked', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: ScreeningScreen(
            eligibilityChecker: () async => const SatusehatScreeningEligibility(
              isEligible: true,
              identity: SatusehatIdentityData(
                nik: '9271060312000001',
                name: 'Budi Santoso',
                email: 'budi@example.com',
                phone: '081234567890',
                gender: 'Laki-laki',
                birthPlace: 'Jakarta',
                birthDate: '2000-12-03',
                provinceCode: '31',
                cityCode: '3171',
                districtCode: '317101',
                villageCode: '3171011001',
                rt: '001',
                rw: '002',
                addressLine: 'Jl. Merdeka No. 1',
                postalCode: '12810',
                satusehatStatus: 'linked',
                ihsNumber: 'P02478375538',
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('Informasi Pribadi Belum Lengkap'), findsNothing);

      await tester.tap(find.text('Mulai Sekarang'));
      await tester.pumpAndSettle();

      expect(find.byType(ScreeningQuestionScreen), findsOneWidget);
    });
  });
}

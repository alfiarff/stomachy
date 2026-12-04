import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:intl/intl.dart';

import 'home_screen.dart';
import 'screening_screen.dart';
import 'doctor_screen.dart';
import 'edukasi_screen.dart';
import 'profile_screen.dart';
import '../config/backend_config.dart';
import '../services/region_service.dart';
import '../services/satusehat_service.dart';
import '../widgets/bottom_navigation.dart';
import '../widgets/stomachy_card.dart';

class PersonalInformationScreen extends StatefulWidget {
  const PersonalInformationScreen({super.key});

  @override
  State<PersonalInformationScreen> createState() =>
      _PersonalInformationScreenState();
}

class _PersonalInformationScreenState extends State<PersonalInformationScreen> {
  int _selectedIndex = 4;

  final Color backgroundColor = const Color(0xFFFFF5EF);
  final Color primaryBrown = const Color(0xFF5A392F);

  // ===============================================================
  // CONTROLLER
  // ===============================================================

  final TextEditingController nameController = TextEditingController();
  final TextEditingController nikController = TextEditingController();
  final TextEditingController emailController = TextEditingController();
  final TextEditingController phoneController = TextEditingController();
  final TextEditingController birthPlaceController = TextEditingController();
  final TextEditingController birthDateController = TextEditingController();
  final TextEditingController rtController = TextEditingController();
  final TextEditingController rwController = TextEditingController();
  final TextEditingController addressController = TextEditingController();
  final TextEditingController postalCodeController = TextEditingController();
  final TextEditingController legacyBirthController = TextEditingController();
  final TextEditingController legacyGenderController = TextEditingController();
  final Color brown = const Color(0xFFB05039);

  String _userRole = '';
  bool get _isPatientUser => SatusehatService.isUserRole(_userRole);

  static const List<String> _genderOptions = ['Laki-laki', 'Perempuan'];
  String? _selectedGender;
  DateTime? _selectedBirthDate;

  // Wilayah bertingkat (Kemendagri JSON lokal)
  List<RegionItem> _provinces = [];
  List<RegionItem> _regencies = [];
  List<RegionItem> _districts = [];
  List<RegionItem> _villages = [];

  RegionItem? _selectedProvince;
  RegionItem? _selectedRegency;
  RegionItem? _selectedDistrict;
  RegionItem? _selectedVillage;
  bool _isLoadingRegions = false;

  // Status SATUSEHAT & Penguncian Identitas Inti
  String _satusehatStatus = 'unlinked';
  String? _ihsNumber;
  DateTime? _satusehatSyncedAt;
  bool _satusehatLocked = false;
  bool _isReverifyMode = false;
  String? _syncFeedbackMessage;
  bool _syncFeedbackIsError = false;

  // Simpan snapshot nilai terverifikasi bila user membatalkan mode verifikasi ulang
  String _lockedNikBackup = '';
  DateTime? _lockedBirthDateBackup;

  bool _isLoading = true;
  bool _isSaving = false;

  // ===============================================================
  // FOTO PROFIL
  //
  // Disimpan sebagai Base64 di Firestore (field: photoBase64)
  // ===============================================================

  String? _photoBase64;
  String? _googlePhotoUrl;

  bool _isUploadingPhoto = false;

  // ===============================================================
  // INIT
  // ===============================================================

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _loadUserData();
      }
    });
  }

  // ===============================================================
  // LOAD USER DATA
  // ===============================================================

  Future<void> _loadUserData() async {
    try {
      final user = FirebaseAuth.instance.currentUser;

      if (user == null) {
        if (mounted) {
          setState(() {
            _isLoading = false;
          });
        }
        return;
      }

      // Data dasar dari Firebase Authentication
      nameController.text = user.displayName ?? '';
      emailController.text = user.email ?? '';

      // Foto Google sebagai fallback
      final String authPhoto = user.photoURL ?? '';
      if (authPhoto.isNotEmpty && !authPhoto.startsWith('data:')) {
        _googlePhotoUrl = authPhoto;
      }

      // Data tambahan & role dari Firestore (users/{uid})
      String loadedRole = '';
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();

      if (doc.exists) {
        final data = doc.data();
        if (data != null) {
          loadedRole = (data['role'] ?? '').toString().trim().toLowerCase();
          final name = data['name'];
          final email = data['email'];
          final phone = data['phone'];
          final birth = data['birth'];
          final gender = data['gender'];
          final address = data['address'];
          final photoBase64 = data['photoBase64'];

          if (name is String && name.trim().isNotEmpty) {
            nameController.text = name;
          }
          if (email is String && email.trim().isNotEmpty) {
            emailController.text = email;
          }
          if (phone is String) {
            phoneController.text = phone;
          }
          if (birth is String && birth.trim().isNotEmpty) {
            legacyBirthController.text = birth;
            _prefillLegacyBirth(birth);
          }
          if (gender is String) {
            legacyGenderController.text = gender;
            final normalized = SatusehatIdentityData.normalizeGenderLabel(
              gender,
            );
            if (normalized.isNotEmpty) {
              _selectedGender = normalized;
            }
          }
          if (address is String && addressController.text.trim().isEmpty) {
            addressController.text = address;
          }
          if (photoBase64 is String && photoBase64.trim().isNotEmpty) {
            _photoBase64 = photoBase64;
          }
        }
      }

      // Formulir identitas pasien & SATUSEHAT hanya untuk akun role `user`
      if (!SatusehatService.isUserRole(loadedRole)) {
        if (mounted) {
          setState(() {
            _userRole = loadedRole;
          });
        }
        return;
      }

      final List<RegionItem> provinces = await RegionService.getProvinces();

      // Data identitas kependudukan & SATUSEHAT dari subkoleksi privat
      SatusehatIdentityData privateIdentity = const SatusehatIdentityData();
      try {
        privateIdentity = await SatusehatService.fetchPrivateIdentity(user.uid);
      } catch (e) {
        if (mounted) {
          _showSnackBar('Gagal memuat identitas SATUSEHAT: $e');
        }
      }

      if (privateIdentity.name.isNotEmpty) {
        nameController.text = privateIdentity.name;
      }
      if (privateIdentity.nik.isNotEmpty) {
        nikController.text = privateIdentity.nik;
      }
      if (privateIdentity.email.isNotEmpty) {
        emailController.text = privateIdentity.email;
      }
      if (privateIdentity.phone.isNotEmpty) {
        phoneController.text = privateIdentity.phone;
      }
      if (privateIdentity.gender.isNotEmpty) {
        _selectedGender = privateIdentity.gender;
      }
      if (privateIdentity.birthPlace.isNotEmpty) {
        birthPlaceController.text = privateIdentity.birthPlace;
      }
      if (privateIdentity.birthDate.isNotEmpty) {
        final parsedDate = DateTime.tryParse(privateIdentity.birthDate);
        if (parsedDate != null) {
          _selectedBirthDate = parsedDate;
          birthDateController.text = DateFormat(
            'dd/MM/yyyy',
          ).format(parsedDate);
        }
      }
      if (privateIdentity.rt.isNotEmpty) {
        rtController.text = privateIdentity.rt;
      }
      if (privateIdentity.rw.isNotEmpty) {
        rwController.text = privateIdentity.rw;
      }
      if (privateIdentity.addressLine.isNotEmpty) {
        addressController.text = _stripCompositeAddressSuffix(
          privateIdentity.addressLine,
        );
      } else if (addressController.text.trim().isNotEmpty) {
        addressController.text = _stripCompositeAddressSuffix(
          addressController.text,
        );
      }
      if (privateIdentity.postalCode.isNotEmpty) {
        postalCodeController.text = privateIdentity.postalCode;
      }

      // Pre-load pilihan wilayah bertingkat yang sudah tersimpan
      RegionItem? matchedProv;
      List<RegionItem> loadedRegencies = [];
      RegionItem? matchedReg;
      List<RegionItem> loadedDistricts = [];
      RegionItem? matchedDist;
      List<RegionItem> loadedVillages = [];
      RegionItem? matchedVill;

      if (privateIdentity.provinceCode.isNotEmpty) {
        matchedProv = _findRegionByCode(
          provinces,
          privateIdentity.provinceCode,
        );
        if (matchedProv != null) {
          loadedRegencies = await RegionService.getRegencies(matchedProv.code);
          if (privateIdentity.cityCode.isNotEmpty) {
            matchedReg = _findRegionByCode(
              loadedRegencies,
              privateIdentity.cityCode,
            );
            if (matchedReg != null) {
              loadedDistricts = await RegionService.getDistricts(
                provinceCode: matchedProv.code,
                regencyCode: matchedReg.code,
              );
              if (privateIdentity.districtCode.isNotEmpty) {
                matchedDist = _findRegionByCode(
                  loadedDistricts,
                  privateIdentity.districtCode,
                );
                if (matchedDist != null) {
                  loadedVillages = await RegionService.getVillages(
                    provinceCode: matchedProv.code,
                    districtCode: matchedDist.code,
                  );
                  if (privateIdentity.villageCode.isNotEmpty) {
                    matchedVill = _findRegionByCode(
                      loadedVillages,
                      privateIdentity.villageCode,
                    );
                  }
                }
              }
            }
          }
        }
      }

      if (mounted) {
        setState(() {
          _userRole = loadedRole;
          _provinces = provinces;
          _regencies = loadedRegencies;
          _districts = loadedDistricts;
          _villages = loadedVillages;
          _selectedProvince = matchedProv;
          _selectedRegency = matchedReg;
          _selectedDistrict = matchedDist;
          _selectedVillage = matchedVill;
          _satusehatStatus = privateIdentity.satusehatStatus;
          _ihsNumber = privateIdentity.ihsNumber;
          _satusehatSyncedAt = privateIdentity.satusehatSyncedAt;
          _satusehatLocked =
              privateIdentity.satusehatLocked || privateIdentity.isLinked;
          _lockedNikBackup = privateIdentity.nik;
          _lockedBirthDateBackup = _selectedBirthDate;
          if (privateIdentity.satusehatStatus == 'failed' &&
              privateIdentity.satusehatError != null) {
            _syncFeedbackMessage = privateIdentity.satusehatError;
            _syncFeedbackIsError = true;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Gagal mengambil informasi pengguna: $e',
              style: const TextStyle(fontFamily: 'Nunito', fontSize: 11),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  String _stripCompositeAddressSuffix(String rawAddress) {
    String cleaned = rawAddress.trim();
    if (cleaned.isEmpty) return '';

    // Hapus sufiks alamat gabungan yang sempat terduplikasi (mis. ", RT 001/RW 001, ...")
    final rtRwPattern = RegExp(r',\s*RT\s+\d{1,3}/RW\s+\d{1,3}.*$');
    cleaned = cleaned.replaceAll(rtRwPattern, '').trim();
    return cleaned;
  }

  void _prefillLegacyBirth(String rawBirth) {
    final trimmed = rawBirth.trim();
    if (trimmed.isEmpty) return;

    final commaIndex = trimmed.indexOf(',');
    String? placePart;
    String datePart = trimmed;

    if (commaIndex >= 0) {
      placePart = trimmed.substring(0, commaIndex).trim();
      datePart = trimmed.substring(commaIndex + 1).trim();
    }

    DateTime? parsed;
    for (final format in ['dd/MM/yyyy', 'dd-MM-yyyy', 'yyyy-MM-dd']) {
      try {
        parsed = DateFormat(format).parseStrict(datePart);
        break;
      } catch (_) {}
    }

    if (parsed != null) {
      if (placePart != null &&
          placePart.isNotEmpty &&
          birthPlaceController.text.trim().isEmpty) {
        birthPlaceController.text = placePart;
      }
      if (_selectedBirthDate == null) {
        _selectedBirthDate = parsed;
        birthDateController.text = DateFormat('dd/MM/yyyy').format(parsed);
      }
    } else if (commaIndex < 0 && birthPlaceController.text.trim().isEmpty) {
      birthPlaceController.text = trimmed;
    }
  }

  RegionItem? _findRegionByCode(List<RegionItem> list, String code) {
    final clean = code.replaceAll('.', '').trim();
    for (final item in list) {
      if (item.code == clean) return item;
    }
    return null;
  }

  bool get _isCoreIdentityLocked =>
      (_satusehatStatus == 'linked' || _satusehatLocked) && !_isReverifyMode;

  // ===============================================================
  // PILIH SUMBER FOTO
  // ===============================================================

  void _showPhotoSourcePicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Ubah Foto Profil',
                  style: TextStyle(
                    fontFamily: 'Nunito',
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF5A392F),
                  ),
                ),

                const SizedBox(height: 14),

                ListTile(
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFE3D1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.photo_camera_outlined,
                      size: 22,
                      color: Color(0xFFB65339),
                    ),
                  ),
                  title: const Text(
                    'Ambil dari Kamera',
                    style: TextStyle(
                      fontFamily: 'Nunito',
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF30221E),
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _pickAndSavePhoto(ImageSource.camera);
                  },
                ),

                ListTile(
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFE3D1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.photo_library_outlined,
                      size: 22,
                      color: Color(0xFFB65339),
                    ),
                  ),
                  title: const Text(
                    'Pilih dari Galeri',
                    style: TextStyle(
                      fontFamily: 'Nunito',
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF30221E),
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _pickAndSavePhoto(ImageSource.gallery);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ===============================================================
  // PILIH + SIMPAN FOTO SEBAGAI BASE64
  // ===============================================================

  Future<void> _pickAndSavePhoto(ImageSource source) async {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Silakan login terlebih dahulu.',
            style: TextStyle(fontFamily: 'Nunito', fontSize: 11),
          ),
        ),
      );
      return;
    }

    if (_isUploadingPhoto) return;

    try {
      // ===========================================================
      // 1. PILIH FOTO
      // ===========================================================

      final XFile? picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1200,
        maxHeight: 1200,
        imageQuality: 85,
      );

      if (picked == null) return;

      if (!mounted) return;

      // ===========================================================
      // 2. BUKA HALAMAN CROPPING
      // ===========================================================

      final CroppedFile? cropped = await ImageCropper().cropImage(
        sourcePath: picked.path,
        compressFormat: ImageCompressFormat.jpg,
        compressQuality: 85,
        maxWidth: 512,
        maxHeight: 512,
        aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1),
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: 'Atur Foto Profil',
            toolbarColor: const Color(0xFFB05039),
            toolbarWidgetColor: Colors.white,
            activeControlsWidgetColor: Color(0xFFB05039),
            backgroundColor: Colors.black,
            initAspectRatio: CropAspectRatioPreset.square,
            lockAspectRatio: true,
            hideBottomControls: false,
          ),
          IOSUiSettings(
            title: 'Atur Foto Profil',
            aspectRatioLockEnabled: true,
            resetAspectRatioEnabled: false,
            aspectRatioPickerButtonHidden: true,
          ),
        ],
      );

      // User membatalkan cropping
      if (cropped == null) return;

      if (!mounted) return;

      // ===========================================================
      // 3. BARU TAMPILKAN LOADING
      // ===========================================================

      setState(() {
        _isUploadingPhoto = true;
      });

      // ===========================================================
      // 4. BACA HASIL FOTO YANG SUDAH DI-CROP
      // ===========================================================

      final File file = File(cropped.path);

      final List<int> bytes = await file.readAsBytes();

      final String base64String = base64Encode(bytes);

      // ===========================================================
      // 5. CEK UKURAN
      // ===========================================================

      if (base64String.length > 900000) {
        if (!mounted) return;

        setState(() {
          _isUploadingPhoto = false;
        });

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Ukuran foto terlalu besar. Coba pilih foto lain.',
              style: TextStyle(fontFamily: 'Nunito', fontSize: 11),
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );

        return;
      }

      // ===========================================================
      // 6. SIMPAN KE FIRESTORE
      // ===========================================================

      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'photoBase64': base64String,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      if (!mounted) return;

      setState(() {
        _photoBase64 = base64String;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Foto profil berhasil diperbarui.',
            style: TextStyle(fontFamily: 'Nunito', fontSize: 11),
          ),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Gagal menyimpan foto: $e',
            style: const TextStyle(fontFamily: 'Nunito', fontSize: 11),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isUploadingPhoto = false;
        });
      }
    }
  }

  // ===============================================================
  // PILIH TANGGAL LAHIR & WILAYAH BERTINGKAT
  // ===============================================================

  Future<void> _selectBirthDate() async {
    if (_isCoreIdentityLocked || _isSaving) return;

    final DateTime today = DateTime.now();
    final DateTime initialDate = _selectedBirthDate != null &&
            !_selectedBirthDate!.isAfter(today)
        ? _selectedBirthDate!
        : DateTime(today.year - 20, today.month, today.day);

    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(1900),
      lastDate: today,
      helpText: 'Pilih tanggal lahir',
      cancelText: 'Batal',
      confirmText: 'Pilih',
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.light(
              primary: brown,
              onPrimary: Colors.white,
              onSurface: Colors.black,
            ),
          ),
          child: child!,
        );
      },
    );

    if (!mounted || picked == null) return;

    setState(() {
      _selectedBirthDate = picked;
      birthDateController.text = DateFormat('dd/MM/yyyy').format(picked);
    });
  }

  Future<void> _onProvinceChanged(RegionItem? province) async {
    if (province == _selectedProvince) return;

    setState(() {
      _selectedProvince = province;
      _selectedRegency = null;
      _selectedDistrict = null;
      _selectedVillage = null;
      _regencies = [];
      _districts = [];
      _villages = [];
      _isLoadingRegions = province != null;
    });

    if (province == null) return;

    try {
      final regencies = await RegionService.getRegencies(province.code);
      if (!mounted) return;
      setState(() {
        _regencies = regencies;
        _isLoadingRegions = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoadingRegions = false);
      _showSnackBar('Gagal memuat daftar kabupaten/kota: $e');
    }
  }

  Future<void> _onRegencyChanged(RegionItem? regency) async {
    if (regency == _selectedRegency) return;

    final province = _selectedProvince;
    setState(() {
      _selectedRegency = regency;
      _selectedDistrict = null;
      _selectedVillage = null;
      _districts = [];
      _villages = [];
      _isLoadingRegions = province != null && regency != null;
    });

    if (province == null || regency == null) return;

    try {
      final districts = await RegionService.getDistricts(
        provinceCode: province.code,
        regencyCode: regency.code,
      );
      if (!mounted) return;
      setState(() {
        _districts = districts;
        _isLoadingRegions = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoadingRegions = false);
      _showSnackBar('Gagal memuat daftar kecamatan: $e');
    }
  }

  Future<void> _onDistrictChanged(RegionItem? district) async {
    if (district == _selectedDistrict) return;

    final province = _selectedProvince;
    setState(() {
      _selectedDistrict = district;
      _selectedVillage = null;
      _villages = [];
      _isLoadingRegions = province != null && district != null;
    });

    if (province == null || district == null) return;

    try {
      final villages = await RegionService.getVillages(
        provinceCode: province.code,
        districtCode: district.code,
      );
      if (!mounted) return;
      setState(() {
        _villages = villages;
        _isLoadingRegions = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoadingRegions = false);
      _showSnackBar('Gagal memuat daftar desa/kelurahan: $e');
    }
  }

  Future<void> _promptReverifyIdentity() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: const Color(0xFFFFFCF9),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: const Text(
            'Verifikasi Ulang Identitas',
            style: TextStyle(
              fontFamily: 'Fredoka',
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: Color(0xFF5A392F),
            ),
          ),
          content: const Text(
            'NIK dan tanggal lahir dikunci karena sudah terhubung dengan SATUSEHAT. Jika ingin mengubahnya, data harus diverifikasi ulang melalui SATUSEHAT.',
            style: TextStyle(
              fontFamily: 'Nunito',
              fontSize: 12,
              height: 1.4,
              color: Color(0xFF493C37),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text(
                'Batal',
                style: TextStyle(
                  fontFamily: 'Nunito',
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF6B5B53),
                ),
              ),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: brown,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
              child: const Text(
                'Lanjutkan',
                style: TextStyle(
                  fontFamily: 'Nunito',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed == true && mounted) {
      setState(() {
        _lockedNikBackup = nikController.text;
        _lockedBirthDateBackup = _selectedBirthDate;
        _isReverifyMode = true;
        _syncFeedbackMessage =
            'Mode verifikasi ulang aktif. Ubah data yang diperlukan lalu tekan tombol Verifikasi Ulang SATUSEHAT.';
        _syncFeedbackIsError = false;
      });
    }
  }

  void _cancelReverifyMode() {
    setState(() {
      _isReverifyMode = false;
      nikController.text = _lockedNikBackup;
      _selectedBirthDate = _lockedBirthDateBackup;
      birthDateController.text = _lockedBirthDateBackup != null
          ? DateFormat('dd/MM/yyyy').format(_lockedBirthDateBackup!)
          : '';
      _syncFeedbackMessage = null;
      _syncFeedbackIsError = false;
    });
  }

  Future<void> _showBackendUrlDialog() async {
    final currentUrl = await BackendConfig.getBackendBaseUrl();
    if (!mounted) return;
    final controller = TextEditingController(text: currentUrl);

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: const Color(0xFFFFFCF9),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: const Text(
            'URL Backend SATUSEHAT (Dev)',
            style: TextStyle(
              fontFamily: 'Fredoka',
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: Color(0xFF5A392F),
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Masukkan alamat IP LAN laptop tempat satusehat-backend berjalan (contoh: http://192.168.110.163:3000).',
                style: TextStyle(
                  fontFamily: 'Nunito',
                  fontSize: 11,
                  color: Color(0xFF493C37),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: controller,
                style: const TextStyle(fontFamily: 'Nunito', fontSize: 12),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: BackendConfig.defaultBackendBaseUrl,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await BackendConfig.resetBackendBaseUrl();
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                if (mounted) {
                  _showSnackBar(
                    'URL backend dikembalikan ke ${BackendConfig.defaultBackendBaseUrl}',
                  );
                }
              },
              child: const Text(
                'Reset',
                style: TextStyle(
                  fontFamily: 'Nunito',
                  color: Color(0xFF6B5B53),
                ),
              ),
            ),
            ElevatedButton(
              onPressed: () async {
                await BackendConfig.setCustomBackendBaseUrl(controller.text);
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                if (mounted) {
                  _showSnackBar(
                    'URL backend disimpan: ${BackendConfig.normalizeBaseUrl(controller.text)}',
                  );
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: brown,
                foregroundColor: Colors.white,
              ),
              child: const Text(
                'Simpan',
                style: TextStyle(fontFamily: 'Nunito', fontSize: 12),
              ),
            ),
          ],
        );
      },
    );

    controller.dispose();
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(fontFamily: 'Nunito', fontSize: 11),
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  String? _validateForm() {
    if (nameController.text.trim().isEmpty) {
      return 'Nama lengkap wajib diisi.';
    }
    if (!SatusehatService.isValidNik(nikController.text)) {
      return 'NIK harus terdiri dari tepat 16 digit angka.';
    }
    if (!SatusehatService.isValidEmail(emailController.text)) {
      return 'Email akun tidak valid atau belum tersedia.';
    }
    if (phoneController.text.trim().isEmpty) {
      return 'Nomor telepon wajib diisi.';
    }
    if ((_selectedGender ?? '').isEmpty) {
      return 'Jenis kelamin wajib dipilih.';
    }
    if (birthPlaceController.text.trim().isEmpty) {
      return 'Tempat lahir wajib diisi.';
    }
    if (_selectedBirthDate == null) {
      return 'Tanggal lahir wajib dipilih.';
    }
    if (_selectedProvince == null ||
        _selectedRegency == null ||
        _selectedDistrict == null ||
        _selectedVillage == null) {
      return 'Pilih Provinsi, Kabupaten/Kota, Kecamatan, dan Desa/Kelurahan secara lengkap.';
    }
    if (!SatusehatService.isValidRtRw(rtController.text)) {
      return 'RT wajib diisi (1-3 digit angka).';
    }
    if (!SatusehatService.isValidRtRw(rwController.text)) {
      return 'RW wajib diisi (1-3 digit angka).';
    }
    if (addressController.text.trim().isEmpty) {
      return 'Detail alamat wajib diisi.';
    }
    if (!SatusehatService.isValidPostalCode(postalCodeController.text)) {
      return 'Kode pos wajib diisi tepat 5 digit angka.';
    }
    return null;
  }

  // ===============================================================
  // SAVE BASIC PROFILE (NON-USER ROLES, TANPA DATA SATUSEHAT)
  // ===============================================================

  Future<void> _saveBasicProfileData() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      _showSnackBar('Silakan login terlebih dahulu.');
      return;
    }

    setState(() {
      _isSaving = true;
    });

    try {
      final fullName = nameController.text.trim();
      if (fullName.isNotEmpty && fullName != user.displayName) {
        await user.updateDisplayName(fullName);
      }

      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'name': fullName,
        'email': emailController.text.trim(),
        'phone': phoneController.text.trim(),
        'birth': legacyBirthController.text.trim(),
        'gender': legacyGenderController.text.trim(),
        'address': addressController.text.trim(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      if (!mounted) return;
      _showSnackBar('Informasi pribadi berhasil diperbarui.');
    } catch (e) {
      if (!mounted) return;
      _showSnackBar('Gagal menyimpan informasi: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  // ===============================================================
  // SAVE USER DATA & HUBUNGKAN KE SATUSEHAT
  // ===============================================================

  Future<void> _saveUserData() async {
    if (!_isPatientUser) {
      await _saveBasicProfileData();
      return;
    }

    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      _showSnackBar('Silakan login terlebih dahulu.');
      return;
    }

    final String? validationError = _validateForm();
    if (validationError != null) {
      setState(() {
        _syncFeedbackMessage = validationError;
        _syncFeedbackIsError = true;
      });
      _showSnackBar(validationError);
      return;
    }

    setState(() {
      _isSaving = true;
      _syncFeedbackMessage = null;
      _syncFeedbackIsError = false;
    });

    try {
      final String fullName = nameController.text.trim();
      final String email = emailController.text.trim();
      final String phone = phoneController.text.trim();
      final String genderLabel = _selectedGender!;
      final String birthPlace = birthPlaceController.text.trim();
      final String birthDateIso = DateFormat(
        'yyyy-MM-dd',
      ).format(_selectedBirthDate!);
      final String birthDisplay =
          '$birthPlace, ${DateFormat('dd/MM/yyyy').format(_selectedBirthDate!)}';
      final String addressDetail = _stripCompositeAddressSuffix(
        addressController.text,
      );
      if (addressDetail != addressController.text.trim()) {
        addressController.text = addressDetail;
      }
      final String formattedAddress = [
        addressDetail,
        if (rtController.text.trim().isNotEmpty ||
            rwController.text.trim().isNotEmpty)
          'RT ${rtController.text.trim().padLeft(3, '0')}/RW ${rwController.text.trim().padLeft(3, '0')}',
        _selectedVillage!.name,
        _selectedDistrict!.name,
        _selectedRegency!.name,
        _selectedProvince!.name,
        if (postalCodeController.text.trim().isNotEmpty)
          postalCodeController.text.trim(),
      ].join(', ');

      // 1. Update nama di Firebase Authentication
      if (fullName.isNotEmpty && fullName != user.displayName) {
        await user.updateDisplayName(fullName);
      }

      // 2. Simpan field profil dasar non-sensitif ke users/{uid} (merge agar field lain tetap aman)
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'name': fullName,
        'email': email,
        'phone': phone,
        'birth': birthDisplay,
        'gender': genderLabel,
        'address': formattedAddress,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      // 3. Siapkan payload identitas pasien & sinkronisasi ke SATUSEHAT melalui backend (Firebase ID Token)
      final Map<String, dynamic> identityPayload = {
        'nik': nikController.text.trim(),
        'name': fullName,
        'email': email,
        'phone': phone,
        'gender': SatusehatIdentityData.toFhirGender(genderLabel),
        'birthPlace': birthPlace,
        'birthDate': birthDateIso,
        'provinceCode': _selectedProvince!.code,
        'provinceName': _selectedProvince!.name,
        'cityCode': _selectedRegency!.code,
        'cityName': _selectedRegency!.name,
        'districtCode': _selectedDistrict!.code,
        'districtName': _selectedDistrict!.name,
        'villageCode': _selectedVillage!.code,
        'villageName': _selectedVillage!.name,
        'rt': rtController.text.trim(),
        'rw': rwController.text.trim(),
        'addressLine': addressDetail,
        'postalCode': postalCodeController.text.trim(),
      };

      try {
        final result = await SatusehatService.syncPatientIdentity(
          reverify: _isReverifyMode,
          payload: identityPayload,
        );

        // 4. Muat ulang data privat terverifikasi dari Firestore
        await _loadUserData();

        if (!mounted) return;

        setState(() {
          _isReverifyMode = false;
          _syncFeedbackMessage =
              'Identitas berhasil diverifikasi dan terhubung ke SATUSEHAT (No. IHS: ${result.ihsNumber}).';
          _syncFeedbackIsError = false;
        });

        _showSnackBar(
          'Informasi pribadi tersimpan dan terhubung ke SATUSEHAT.',
        );
      } on SatusehatApiException catch (e) {
        final bool isNetworkFailure =
            e.code == 'NETWORK_ERROR' || e.code == 'TIMEOUT';

        if (isNetworkFailure &&
            !_satusehatLocked &&
            _satusehatStatus != 'linked') {
          bool savedDraft = false;
          try {
            await SatusehatService.savePrivateIdentityDraft(
              uid: user.uid,
              payload: identityPayload,
              errorMessage: e.message,
            );
            savedDraft = true;
          } catch (_) {
            // Firestore rules membatasi penulisan private_identity hanya dari backend Admin SDK.
          }
          if (!mounted) return;
          setState(() {
            _satusehatStatus = 'unlinked';
            _syncFeedbackMessage = savedDraft
                ? 'Data identitas pasien tersimpan, namun koneksi ke backend SATUSEHAT gagal: ${e.message}'
                : 'Profil dasar tersimpan, namun koneksi ke backend SATUSEHAT gagal: ${e.message}';
            _syncFeedbackIsError = true;
          });
          _showSnackBar(
            'Koneksi ke backend SATUSEHAT gagal. Pastikan server backend berjalan & IP sesuai.',
          );
        } else {
          if (!mounted) return;
          setState(() {
            if (!_satusehatLocked && _satusehatStatus != 'linked') {
              _satusehatStatus = 'failed';
            }
            _syncFeedbackMessage = e.message;
            _syncFeedbackIsError = true;
          });
          _showSnackBar(e.message);
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _syncFeedbackMessage = 'Gagal menyimpan atau menghubungkan data: $e';
        _syncFeedbackIsError = true;
      });
      _showSnackBar('Gagal menyimpan informasi: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  // ===============================================================
  // DISPOSE
  // ===============================================================

  @override
  void dispose() {
    nameController.dispose();
    nikController.dispose();
    emailController.dispose();
    phoneController.dispose();
    birthPlaceController.dispose();
    birthDateController.dispose();
    rtController.dispose();
    rwController.dispose();
    addressController.dispose();
    postalCodeController.dispose();
    legacyBirthController.dispose();
    legacyGenderController.dispose();
    super.dispose();
  }

  // ===============================================================
  // NAVIGATION
  // ===============================================================

  void _onNavigationTap(int index) {
    if (index == _selectedIndex) {
      return;
    }

    // BERanda
    if (index == 0) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const HomeScreen()),
      );
      return;
    }

    // SKRINING
    if (index == 1) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const ScreeningScreen()),
      );
      return;
    }

    // DOKTER
    if (index == 2) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const DoctorScreen()),
      );
      return;
    }

    // EDUKASI
    if (index == 3) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const EdukasiScreen()),
      );
      return;
    }

    // PROFIL
    if (index == 4) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const ProfileScreen()),
      );
      return;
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
            : SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 105),
                child: Column(
                  children: [
                    // =================================================
                    // HEADER
                    // =================================================

                    _buildHeader(),

                    const SizedBox(height: 28),

                    // =================================================
                    // FOTO PROFIL
                    // =================================================
                    _buildProfilePhoto(),

                    if (_isPatientUser) ...[
                      const SizedBox(height: 20),

                      // ===============================================
                      // PEMBERITAHUAN STATUS KONEKSI SATUSEHAT
                      // ===============================================
                      _buildSatusehatTopNotice(),

                      const SizedBox(height: 22),

                      // ===============================================
                      // BAGIAN A: IDENTITAS PASIEN
                      // ===============================================
                      _buildSectionTitle('A. Identitas Pasien'),
                    const SizedBox(height: 10),

                    _buildInformationField(
                      label: 'Nama Lengkap',
                      controller: nameController,
                      readOnly: false,
                      hintText: 'Masukkan nama lengkap sesuai KTP',
                    ),

                    const SizedBox(height: 11),

                    _buildInformationField(
                      label: 'NIK (16 Digit)',
                      controller: nikController,
                      readOnly: _isCoreIdentityLocked,
                      locked: _isCoreIdentityLocked,
                      hintText: 'Masukkan 16 digit NIK sesuai KTP',
                      keyboardType: TextInputType.number,
                      maxLength: 16,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(16),
                      ],
                    ),

                    const SizedBox(height: 11),

                    _buildInformationField(
                      label: 'Email',
                      controller: emailController,
                      readOnly: true,
                    ),

                    const SizedBox(height: 11),

                    _buildInformationField(
                      label: 'Nomor Telepon',
                      controller: phoneController,
                      hintText: 'Masukkan nomor telepon aktif',
                      keyboardType: TextInputType.phone,
                    ),

                    const SizedBox(height: 11),

                    _buildDropdownCard<String>(
                      label: 'Jenis Kelamin',
                      hintText: 'Pilih jenis kelamin',
                      value: _selectedGender,
                      items: _genderOptions,
                      itemLabel: (val) => val,
                      onChanged: (val) {
                        setState(() {
                          _selectedGender = val;
                        });
                      },
                    ),

                    const SizedBox(height: 22),

                    // =================================================
                    // BAGIAN B: DATA KELAHIRAN
                    // =================================================
                    _buildSectionTitle('B. Data Kelahiran'),
                    const SizedBox(height: 10),

                    _buildInformationField(
                      label: 'Tempat Lahir',
                      controller: birthPlaceController,
                      hintText: 'Masukkan kota/kabupaten tempat lahir',
                    ),

                    const SizedBox(height: 11),

                    _buildBirthDateField(),

                    const SizedBox(height: 22),

                    // =================================================
                    // BAGIAN C: ALAMAT DOMISILI
                    // =================================================
                    _buildSectionTitle('C. Alamat Domisili'),
                    const SizedBox(height: 10),

                    _buildDropdownCard<RegionItem>(
                      label: 'Provinsi',
                      hintText: 'Pilih provinsi',
                      value: _selectedProvince,
                      items: _provinces,
                      itemLabel: (item) => item.name,
                      onChanged: _onProvinceChanged,
                    ),

                    const SizedBox(height: 11),

                    _buildDropdownCard<RegionItem>(
                      label: 'Kabupaten / Kota',
                      hintText: _selectedProvince == null
                          ? 'Pilih provinsi terlebih dahulu'
                          : 'Pilih kabupaten / kota',
                      value: _selectedRegency,
                      items: _regencies,
                      itemLabel: (item) => item.name,
                      enabled: _selectedProvince != null && !_isLoadingRegions,
                      onChanged: _onRegencyChanged,
                    ),

                    const SizedBox(height: 11),

                    _buildDropdownCard<RegionItem>(
                      label: 'Kecamatan',
                      hintText: _selectedRegency == null
                          ? 'Pilih kabupaten / kota terlebih dahulu'
                          : 'Pilih kecamatan',
                      value: _selectedDistrict,
                      items: _districts,
                      itemLabel: (item) => item.name,
                      enabled: _selectedRegency != null && !_isLoadingRegions,
                      onChanged: _onDistrictChanged,
                    ),

                    const SizedBox(height: 11),

                    _buildDropdownCard<RegionItem>(
                      label: 'Desa / Kelurahan',
                      hintText: _selectedDistrict == null
                          ? 'Pilih kecamatan terlebih dahulu'
                          : 'Pilih desa / kelurahan',
                      value: _selectedVillage,
                      items: _villages,
                      itemLabel: (item) => item.name,
                      enabled: _selectedDistrict != null && !_isLoadingRegions,
                      onChanged: (village) {
                        setState(() {
                          _selectedVillage = village;
                        });
                      },
                    ),

                    const SizedBox(height: 11),

                    Row(
                      children: [
                        Expanded(
                          child: _buildInformationField(
                            label: 'RT',
                            controller: rtController,
                            hintText: 'Contoh: 001',
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(3),
                            ],
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: _buildInformationField(
                            label: 'RW',
                            controller: rwController,
                            hintText: 'Contoh: 005',
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(3),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 11),

                    _buildInformationField(
                      label: 'Detail Alamat',
                      controller: addressController,
                      hintText: 'Masukkan nama jalan, nomor rumah, atau patokan',
                      maxLines: 2,
                    ),

                    const SizedBox(height: 11),

                    _buildInformationField(
                      label: 'Kode Pos',
                      controller: postalCodeController,
                      hintText: 'Masukkan kode pos (5 digit)',
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(5),
                      ],
                    ),

                    const SizedBox(height: 22),

                    // =================================================
                    // BAGIAN D: STATUS INTEGRASI SATUSEHAT
                    // =================================================
                    _buildSectionTitle('D. Status Integrasi SATUSEHAT'),
                    const SizedBox(height: 10),

                    _buildSatusehatStatusCard(),

                    const SizedBox(height: 26),

                    // =================================================
                    // TOMBOL SIMPAN DAN HUBUNGKAN SATUSEHAT
                    // =================================================
                    _buildEditButton(),

                    const SizedBox(height: 20),
                    ] else ...[
                      const SizedBox(height: 42),

                      _buildInformationField(
                        label: 'Nama Lengkap',
                        controller: nameController,
                        readOnly: false,
                        hintText: 'Masukkan nama lengkap anda',
                      ),

                      const SizedBox(height: 13),

                      _buildInformationField(
                        label: 'Email',
                        controller: emailController,
                        readOnly: true,
                      ),

                      const SizedBox(height: 13),

                      _buildInformationField(
                        label: 'Nomor Telepon',
                        controller: phoneController,
                        hintText: 'Masukkan nomor telepon anda',
                        keyboardType: TextInputType.phone,
                      ),

                      const SizedBox(height: 13),

                      _buildInformationField(
                        label: 'Tempat, Tanggal Lahir',
                        controller: legacyBirthController,
                        hintText: 'Masukkan tempat, tanggal lahir anda',
                      ),

                      const SizedBox(height: 13),

                      _buildInformationField(
                        label: 'Jenis Kelamin',
                        controller: legacyGenderController,
                        hintText: 'Masukkan jenis kelamin anda',
                      ),

                      const SizedBox(height: 13),

                      _buildInformationField(
                        label: 'Alamat',
                        controller: addressController,
                        hintText: 'Masukkan alamat anda',
                        maxLines: 2,
                      ),

                      const SizedBox(height: 34),

                      _buildEditButton(),

                      const SizedBox(height: 20),
                    ],
                  ],
                ),
              ),
      ),

      // =============================================================
      // BOTTOM NAVIGATION (Hanya untuk akun role user)
      // =============================================================
      bottomNavigationBar: _isPatientUser
          ? AppBottomNavigation(
              selectedIndex: _selectedIndex,
              onItemSelected: _onNavigationTap,
            )
          : null,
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

          Expanded(
            child: Center(
              child: Text(
                'Informasi Pribadi',
                style: TextStyle(
                  fontFamily: 'Fredoka',
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: Colors.black,
                ),
              ),
            ),
          ),

          if (kDebugMode && _isPatientUser)
            GestureDetector(
              onTap: _showBackendUrlDialog,
              child: const SizedBox(
                width: 45,
                height: 42,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Tooltip(
                    message: 'Atur URL Backend Dev',
                    child: Icon(
                      Icons.dns_outlined,
                      size: 22,
                      color: Color(0xFF5A392F),
                    ),
                  ),
                ),
              ),
            )
          else
            const SizedBox(width: 45),
        ],
      ),
    );
  }

  // ===============================================================
  // FOTO PROFIL
  // ===============================================================

  Widget _buildProfilePhoto() {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: 100,
          height: 100,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: Color(0xFFE8E8E8),
          ),
          child: ClipOval(child: _buildPhotoImage()),
        ),

        // LOADING
        if (_isUploadingPhoto)
          Positioned.fill(
            child: Container(
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0x66000000),
              ),
              child: const Center(
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),

        // ICON KAMERA
        Positioned(
          right: -2,
          bottom: -2,
          child: GestureDetector(
            onTap: _isUploadingPhoto ? null : _showPhotoSourcePicker,
            child: Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFFE2E2E2), width: 0.8),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.12),
                    blurRadius: 3,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: const Icon(
                Icons.camera_alt_outlined,
                size: 17,
                color: Color(0xFF3E3936),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ===============================================================
  // GAMBAR FOTO
  // ===============================================================

  Widget _buildPhotoImage() {
    // 1. Foto Base64
    final String? base64 = _photoBase64;

    if (base64 != null && base64.trim().isNotEmpty) {
      try {
        return Image.memory(
          base64Decode(base64),
          width: 100,
          height: 100,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) {
            return _buildDefaultPhotoIcon();
          },
        );
      } catch (e) {
        return _buildDefaultPhotoIcon();
      }
    }

    // 2. Foto Google
    final String? googleUrl = _googlePhotoUrl;

    if (googleUrl != null && googleUrl.trim().isNotEmpty) {
      return Image.network(
        googleUrl,
        width: 100,
        height: 100,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) {
          return _buildDefaultPhotoIcon();
        },
      );
    }

    // 3. Default
    return _buildDefaultPhotoIcon();
  }

  Widget _buildDefaultPhotoIcon() {
    return const SizedBox(
      width: 100,
      height: 100,
      child: Icon(Icons.person, size: 65, color: Color(0xFF777777)),
    );
  }

  // ===============================================================
  // SECTION TITLE & FIELD WIDGETS
  // ===============================================================

  Widget _buildSectionTitle(String title) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Text(
        title,
        style: TextStyle(
          fontFamily: 'Fredoka',
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: primaryBrown,
        ),
      ),
    );
  }

  Widget _buildInformationField({
    required String label,
    required TextEditingController controller,
    String? hintText,
    bool readOnly = false,
    bool locked = false,
    int maxLines = 1,
    int? maxLength,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
  }) {
    return StomachyCard(
      color: locked ? const Color(0xFFF6EFEA) : const Color(0xFFFFFCF9),
      radius: 15,
      padding: const EdgeInsets.fromLTRB(18, 8, 15, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontFamily: 'Nunito',
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF30221E),
                  ),
                ),
              ),
              if (locked)
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.lock_outline_rounded,
                      size: 13,
                      color: Color(0xFFB05039),
                    ),
                    SizedBox(width: 3),
                    Text(
                      'Terkunci',
                      style: TextStyle(
                        fontFamily: 'Nunito',
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFB05039),
                      ),
                    ),
                  ],
                ),
            ],
          ),

          const SizedBox(height: 2),

          TextField(
            controller: controller,
            readOnly: readOnly,
            maxLines: maxLines,
            maxLength: maxLength,
            keyboardType: keyboardType,
            inputFormatters: inputFormatters,
            style: TextStyle(
              fontFamily: 'Nunito',
              fontSize: 11,
              fontWeight: FontWeight.w400,
              color: locked ? const Color(0xFF7A6B65) : const Color(0xFF493C37),
            ),
            decoration: InputDecoration(
              isDense: true,
              counterText: '',
              hintText: hintText,
              hintStyle: const TextStyle(
                fontFamily: 'Nunito',
                fontSize: 11,
                fontWeight: FontWeight.w400,
                color: Color(0xFF999999),
              ),
              border: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBirthDateField() {
    final bool locked = _isCoreIdentityLocked;
    return StomachyCard(
      color: locked ? const Color(0xFFF6EFEA) : const Color(0xFFFFFCF9),
      radius: 15,
      padding: const EdgeInsets.fromLTRB(18, 8, 15, 8),
      onTap: locked ? null : _selectBirthDate,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Tanggal Lahir',
                  style: TextStyle(
                    fontFamily: 'Nunito',
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF30221E),
                  ),
                ),
              ),
              if (locked)
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.lock_outline_rounded,
                      size: 13,
                      color: Color(0xFFB05039),
                    ),
                    SizedBox(width: 3),
                    Text(
                      'Terkunci',
                      style: TextStyle(
                        fontFamily: 'Nunito',
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFB05039),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(
                child: Text(
                  birthDateController.text.isNotEmpty
                      ? birthDateController.text
                      : 'Pilih tanggal lahir anda',
                  style: TextStyle(
                    fontFamily: 'Nunito',
                    fontSize: 11,
                    fontWeight: FontWeight.w400,
                    color: birthDateController.text.isEmpty
                        ? const Color(0xFF999999)
                        : locked
                            ? const Color(0xFF7A6B65)
                            : const Color(0xFF493C37),
                  ),
                ),
              ),
              Icon(
                Icons.calendar_month_outlined,
                size: 18,
                color: locked ? const Color(0xFF999999) : brown,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDropdownCard<T>({
    required String label,
    required String hintText,
    required T? value,
    required List<T> items,
    required String Function(T) itemLabel,
    required ValueChanged<T?>? onChanged,
    bool enabled = true,
  }) {
    final T? safeValue =
        value != null && items.contains(value) ? value : null;

    return StomachyCard(
      color: enabled ? const Color(0xFFFFFCF9) : const Color(0xFFF6EFEA),
      radius: 15,
      padding: const EdgeInsets.fromLTRB(18, 8, 15, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontFamily: 'Nunito',
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFF30221E),
            ),
          ),
          const SizedBox(height: 2),
          DropdownButtonFormField<T>(
            key: ValueKey(
              '${label}_${safeValue is RegionItem ? safeValue.code : (safeValue?.toString() ?? 'none')}_${items.length}',
            ),
            initialValue: safeValue,
            isExpanded: true,
            icon: Icon(
              Icons.keyboard_arrow_down_rounded,
              color: enabled ? brown : const Color(0xFF999999),
              size: 20,
            ),
            style: const TextStyle(
              fontFamily: 'Nunito',
              fontSize: 11,
              fontWeight: FontWeight.w400,
              color: Color(0xFF493C37),
            ),
            decoration: InputDecoration(
              isDense: true,
              hintText: hintText,
              hintStyle: const TextStyle(
                fontFamily: 'Nunito',
                fontSize: 11,
                fontWeight: FontWeight.w400,
                color: Color(0xFF999999),
              ),
              border: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
            items: items.map((item) {
              return DropdownMenuItem<T>(
                value: item,
                child: Text(
                  itemLabel(item),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'Nunito',
                    fontSize: 11,
                    color: Color(0xFF493C37),
                  ),
                ),
              );
            }).toList(),
            onChanged: enabled ? onChanged : null,
          ),
        ],
      ),
    );
  }

  Widget _buildSatusehatTopNotice() {
    final bool isLinked =
        _satusehatStatus == 'linked' && (_ihsNumber?.isNotEmpty ?? false);
    final bool isFailed = _satusehatStatus == 'failed';

    final Color cardBg = isLinked
        ? const Color(0xFFF3FBF6)
        : isFailed
            ? const Color(0xFFFFF5F4)
            : const Color(0xFFFFFCF9);
    final Color iconBg = isLinked
        ? const Color(0xFFDCF2E4)
        : isFailed
            ? const Color(0xFFFFE1DE)
            : const Color(0xFFFFE8D7);
    final Color accentColor = isLinked
        ? const Color(0xFF18865A)
        : isFailed
            ? const Color(0xFFE93636)
            : brown;
    final IconData iconData = isLinked
        ? Icons.verified_user_rounded
        : isFailed
            ? Icons.error_outline_rounded
            : Icons.health_and_safety_outlined;

    final String title = isLinked
        ? 'Terhubung dengan SATUSEHAT'
        : isFailed
            ? 'Sinkronisasi SATUSEHAT Gagal'
            : 'Belum Terhubung dengan SATUSEHAT';
    final String subtitle = isLinked
        ? 'Identitas pasien terverifikasi (No. IHS: $_ihsNumber).'
        : isFailed
            ? 'Periksa kembali NIK dan kelengkapan data identitas wajib, lalu hubungkan ulang.'
            : 'Lengkapi seluruh data identitas wajib di bawah lalu hubungkan dengan SATUSEHAT sebelum melakukan skrining.';

    return StomachyCard(
      color: cardBg,
      radius: 15,
      useBorder: true,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(iconData, size: 19, color: accentColor),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontFamily: 'Nunito',
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: primaryBrown,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontFamily: 'Nunito',
                    fontSize: 11,
                    height: 1.35,
                    color: Color(0xFF493C37),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSatusehatStatusCard() {
    final bool isLinked =
        _satusehatStatus == 'linked' && (_ihsNumber?.isNotEmpty ?? false);
    final bool isFailed = _satusehatStatus == 'failed';

    final Color badgeBg = isLinked
        ? const Color(0xFFDCF2E4)
        : isFailed
            ? const Color(0xFFFFE1DE)
            : const Color(0xFFFFE8D7);
    final Color badgeFg = isLinked
        ? const Color(0xFF18865A)
        : isFailed
            ? const Color(0xFFE93636)
            : brown;
    final String statusLabel = isLinked
        ? 'Sudah Terhubung'
        : isFailed
            ? 'Gagal Sinkronisasi'
            : 'Belum Terhubung';

    final String syncedText = _satusehatSyncedAt != null
        ? DateFormat('dd MMM yyyy, HH:mm').format(_satusehatSyncedAt!.toLocal())
        : '-';

    return StomachyCard(
      color: const Color(0xFFFFFCF9),
      radius: 15,
      useBorder: true,
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Status Koneksi',
                style: TextStyle(
                  fontFamily: 'Nunito',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF30221E),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontFamily: 'Nunito',
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: badgeFg,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 10),

          _buildStatusInfoRow('Nomor IHS', _ihsNumber ?? '-'),
          const SizedBox(height: 5),
          _buildStatusInfoRow('Sinkronisasi Terakhir', syncedText),

          if (isLinked) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF5EF),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    _isReverifyMode
                        ? Icons.verified_user_outlined
                        : Icons.lock_outline_rounded,
                    size: 16,
                    color: brown,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _isReverifyMode
                          ? 'Mode verifikasi ulang aktif. Simpan untuk memverifikasi ulang perubahan identitas inti.'
                          : 'NIK dan tanggal lahir terkunci setelah terhubung ke SATUSEHAT.',
                      style: const TextStyle(
                        fontFamily: 'Nunito',
                        fontSize: 11,
                        color: Color(0xFF493C37),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _isSaving
                    ? null
                    : (_isReverifyMode
                        ? _cancelReverifyMode
                        : _promptReverifyIdentity),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  _isReverifyMode
                      ? 'Batal Verifikasi Ulang'
                      : 'Ubah & Verifikasi Ulang Identitas',
                  style: TextStyle(
                    fontFamily: 'Nunito',
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: brown,
                  ),
                ),
              ),
            ),
          ],

          if (_isSaving) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(
              color: brown,
              backgroundColor: const Color(0xFFF1E1D8),
              minHeight: 4,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 6),
            const Text(
              'Menyimpan data & menyinkronkan dengan SATUSEHAT...',
              style: TextStyle(
                fontFamily: 'Nunito',
                fontSize: 11,
                color: Color(0xFF5A392F),
              ),
            ),
          ],

          if (_syncFeedbackMessage != null &&
              _syncFeedbackMessage!.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _syncFeedbackIsError
                    ? const Color(0xFFFFE1DE)
                    : const Color(0xFFDCF2E4),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    _syncFeedbackIsError
                        ? Icons.error_outline_rounded
                        : Icons.check_circle_outline_rounded,
                    size: 16,
                    color: _syncFeedbackIsError
                        ? const Color(0xFFE93636)
                        : const Color(0xFF18865A),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _syncFeedbackMessage!,
                      style: TextStyle(
                        fontFamily: 'Nunito',
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: _syncFeedbackIsError
                            ? const Color(0xFF9B1C1C)
                            : const Color(0xFF14532D),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusInfoRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 132,
          child: Text(
            label,
            style: const TextStyle(
              fontFamily: 'Nunito',
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Color(0xFF6B5B53),
            ),
          ),
        ),
        const Text(
          ': ',
          style: TextStyle(
            fontFamily: 'Nunito',
            fontSize: 11,
            color: Color(0xFF6B5B53),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              fontFamily: 'Nunito',
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Color(0xFF30221E),
            ),
          ),
        ),
      ],
    );
  }

  // ===============================================================
  // BUTTON SIMPAN DAN HUBUNGKAN SATUSEHAT
  // ===============================================================

  Widget _buildEditButton() {
    if (!_isPatientUser) {
      return SizedBox(
        width: 228,
        height: 48,
        child: ElevatedButton(
          onPressed: _isSaving ? null : _saveUserData,
          style: ElevatedButton.styleFrom(
            backgroundColor: brown,
            foregroundColor: Colors.white,
            disabledBackgroundColor: const Color(0xFFB9543A),
            disabledForegroundColor: Colors.white,
            elevation: 3,
            shadowColor: Colors.black.withOpacity(0.20),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(25),
            ),
          ),
          child: _isSaving
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text(
                  'Ubah Informasi',
                  style: TextStyle(
                    fontFamily: 'Nunito',
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
        ),
      );
    }

    return SizedBox(
      width: 265,
      height: 48,
      child: ElevatedButton(
        onPressed: _isSaving ? null : _saveUserData,
        style: ElevatedButton.styleFrom(
          backgroundColor: brown,
          foregroundColor: Colors.white,
          disabledBackgroundColor: const Color(0xFFB9543A),
          disabledForegroundColor: Colors.white,
          elevation: 3,
          shadowColor: Colors.black.withOpacity(0.20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(25),
          ),
        ),
        child: _isSaving
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : Text(
                _isReverifyMode
                    ? 'Verifikasi Ulang SATUSEHAT'
                    : 'Simpan dan Hubungkan SATUSEHAT',
                style: const TextStyle(
                  fontFamily: 'Nunito',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
      ),
    );
  }
}


import 'package:tflite_flutter/tflite_flutter.dart';

class StomachyModelService {
  late Interpreter _interpreter;
  bool _isLoaded = false;

  static const int expectedFeatures = 27;
  static const double threshold = 0.5;

  Future<void> loadModel() async {
    _interpreter = await Interpreter.fromAsset(
      'assets/models/stomachy_ann.tflite',
    );

    // Pastikan jumlah input model sesuai encoder terbaru.
    final inputShape = _interpreter.getInputTensor(0).shape;

    if (inputShape.last != expectedFeatures) {
      _interpreter.close();

      throw StateError(
        'Input model tidak sesuai. '
        'Shape model: $inputShape, '
        'seharusnya memiliki $expectedFeatures fitur.',
      );
    }

    _isLoaded = true;
  }

  double predict({
    required double age,
    required String gender,
    required String heartBurn,
    required String hbFrequency,
    required String reflux,
    required String refluxFrequency,
    required String chestPain,
    required String cpFrequency,
    required String abdFullness,
    required String medication,
    required String enoughSleep,
  }) {
    if (!_isLoaded) {
      throw StateError(
        'Model belum dimuat. Jalankan loadModel() terlebih dahulu.',
      );
    }

    final input = _buildInput(
      age: age,
      gender: gender,
      heartBurn: heartBurn,
      hbFrequency: hbFrequency,
      reflux: reflux,
      refluxFrequency: refluxFrequency,
      chestPain: chestPain,
      cpFrequency: cpFrequency,
      abdFullness: abdFullness,
      medication: medication,
      enoughSleep: enoughSleep,
    );

    final output = [
      [0.0],
    ];

    _interpreter.run(input, output);

    return (output[0][0] as num).toDouble();
  }

  List<List<double>> _buildInput({
    required double age,
    required String gender,
    required String heartBurn,
    required String hbFrequency,
    required String reflux,
    required String refluxFrequency,
    required String chestPain,
    required String cpFrequency,
    required String abdFullness,
    required String medication,
    required String enoughSleep,
  }) {
    final List<double> input = [];

    // =====================================================
    // 1. AGE
    // MinMaxScaler: min = 18, max = 70
    // =====================================================

    final double scaledAge = (age - 18.0) / 52.0;
    input.add(scaledAge);

    // =====================================================
    // 2. GENDER (2 fitur)
    // =====================================================

    final normalizedGender = gender.trim().toLowerCase();

    final genderValue = normalizedGender == 'perempuan'
        ? 'Female'
        : normalizedGender == 'laki-laki'
            ? 'Male'
            : gender.trim();

    input.addAll(
      _oneHot(
        genderValue,
        ['Female', 'Male'],
        'Gender',
      ),
    );

    // =====================================================
    // 3. HEARTBURN (2 fitur)
    // =====================================================

    final heartBurnValue = _normalizeYesNo(heartBurn);

    input.addAll(
      _oneHot(
        heartBurnValue,
        ['no', 'yes'],
        'HeartBurn',
      ),
    );

    // =====================================================
    // 4. HEARTBURN FREQUENCY (4 fitur)
    // =====================================================

    input.addAll(
      _oneHot(
        _normalizeFrequency(hbFrequency),
        ['Daily', 'Monthly', 'No symptoms', 'Weekly'],
        'Hbfrequency',
      ),
    );

    // =====================================================
    // 5. REFLUX (2 fitur)
    // =====================================================

    final refluxValue = _normalizeYesNo(reflux);

    input.addAll(
      _oneHot(
        refluxValue,
        ['no', 'yes'],
        'Reflux',
      ),
    );

    // =====================================================
    // 6. REFLUX FREQUENCY (4 fitur)
    // =====================================================

    input.addAll(
      _oneHot(
        _normalizeFrequency(refluxFrequency),
        ['Daily', 'Monthly', 'No symptoms', 'Weekly'],
        'RefluxFrequency',
      ),
    );

    // =====================================================
    // 7. CHEST PAIN (2 fitur)
    // =====================================================

    final chestPainValue = _normalizeYesNo(chestPain);

    input.addAll(
      _oneHot(
        chestPainValue,
        ['no', 'yes'],
        'ChestPain',
      ),
    );

    // =====================================================
    // 8. CHEST PAIN FREQUENCY (4 fitur)
    // =====================================================

    input.addAll(
      _oneHot(
        _normalizeFrequency(cpFrequency),
        ['Daily', 'Monthly', 'No symptoms', 'Weekly'],
        'CPfrequency',
      ),
    );

    // =====================================================
    // 9. ABDOMINAL FULLNESS (2 fitur)
    // =====================================================

    input.addAll(
      _oneHot(
        _normalizeYesNo(abdFullness),
        ['no', 'yes'],
        'AbdFullness',
      ),
    );

    // =====================================================
    // 10. MEDICATION (2 fitur)
    // =====================================================

    input.addAll(
      _oneHot(
        _normalizeYesNo(medication),
        ['no', 'yes'],
        'Medication',
      ),
    );

    // =====================================================
    // 11. ENOUGH SLEEP (2 fitur)
    // =====================================================

    input.addAll(
      _oneHot(
        _normalizeYesNo(enoughSleep),
        ['no', 'yes'],
        'EnoughSleep',
      ),
    );

    // =====================================================
    // VALIDASI JUMLAH FITUR
    // =====================================================

    if (input.length != expectedFeatures) {
      throw Exception(
        'Jumlah fitur salah: ${input.length}. '
        'Seharusnya $expectedFeatures.',
      );
    }

    return [input];
  }

  // Mengubah jawaban menjadi kategori no / yes.
  String _normalizeYesNo(String value) {
    final normalized = value.trim().toLowerCase();

    switch (normalized) {
      case 'no':
      case 'tidak':
      case 'false':
        return 'no';

      case 'yes':
      case 'ya':
      case 'true':
      case 'all the time':
      case 'once a month':
      case 'once a week':
      case 'twice a week':
        return 'yes';

      default:
        throw ArgumentError(
          'Kategori jawaban tidak dikenal: $value',
        );
    }
  }

  // Mengubah frekuensi ke kategori encoder.
  String _normalizeFrequency(String value) {
    final normalized = value.trim().toLowerCase();

    switch (normalized) {
      case 'harian':
      case 'daily':
        return 'Daily';

      case 'mingguan':
      case 'weekly':
        return 'Weekly';

      case 'bulanan':
      case 'monthly':
        return 'Monthly';

      case 'tidak ada':
      case 'no symptoms':
        return 'No symptoms';

      default:
        throw ArgumentError(
          'Kategori frekuensi tidak dikenal: $value',
        );
    }
  }

  // Membuat One-Hot Encoding berdasarkan urutan kategori.
  List<double> _oneHot(
    String value,
    List<String> categories,
    String featureName,
  ) {
    if (!categories.contains(value)) {
      throw ArgumentError(
        'Kategori "$value" tidak valid untuk $featureName.',
      );
    }

    return categories
        .map((category) => category == value ? 1.0 : 0.0)
        .toList();
  }

  String classify(double probability) {
    return probability >= threshold ? 'GORD+' : 'GORD-';
  }

  void dispose() {
    if (_isLoaded) {
      _interpreter.close();
      _isLoaded = false;
    }
  }
}

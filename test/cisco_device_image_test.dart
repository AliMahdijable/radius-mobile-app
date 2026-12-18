import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_image.dart';

void main() {
  test('Cisco product identifiers resolve to their own family', () {
    const cases = {
      'WS-C2960-24TT-L': 'WS-C2960-24TT-L.png',
      'WS-C2960-24TC-L': 'WS-C2960-24TC-L.png',
      'WS-C2960X-24TS-L': 'Catalyst 2960-X.png',
      'WS-C2960L-24TS-LL': 'Catalyst 2960-L.png',
      'WS-C2960CX-8TC-L': 'Catalyst 2960-CX.png',
      'WS-C3560CX-12PC-S': 'Catalyst 3560-CX.png',
      'WS-C2960S-48TS-L': 'Catalyst 2960-S.webp',
      'C9200L-24T-4G': 'Catalyst 9200.png',
      'C9300-48P': 'Catalyst 9300.png',
      'WS-C3750G-16TD-S': 'WS-C3750G-16TD.webp',
    };
    for (final entry in cases.entries) {
      expect(DeviceImage.assetFor(entry.key, brand: 'cisco'), entry.value,
          reason: entry.key);
      expect(File('assets/devices-images/${entry.value}').existsSync(), isTrue);
      expect(DeviceImage.assetFor(entry.key, brand: 'mikrotik'), isNull);
    }
  });

  // ١١ ديسمبر: الطرازات كما سجّلها الوكلاء حرفيّاً (admin_devices، علامة cisco) —
  // كلٌّ يأخذ صورته الرسميّة، ولاحقة الترخيص (-S/-E/-L) لا تغيّر العتاد.
  test('registered Cisco models get their own official picture', () {
    const cases = {
      'WS-C2960-24TC-S': 'WS-C2960-24TC-S.jpg',
      'WS-C2960+24TC-S': 'WS-C2960-24TC-S.jpg',
      'WS-C2960+24TC-L': 'WS-C2960-24TC-L.png',
      'WS-C2960-48TT-S': 'WS-C2960-48TT-S.jpg',
      'WS-C2960-24LT-L': 'WS-C2960-24LT-L.jpg',
      'WS-C3750G-48TS': 'WS-C3750G-48TS.webp',
      'WS-C3750G-48TS-S': 'WS-C3750G-48TS.webp',
      'WS-C3750E-24TD-S': 'WS-C3750E-24TD.webp',
      'WS-C3750E-24TD-E': 'WS-C3750E-24TD.webp',
      'WS-C3850-48T': 'WS-C3850-48T.webp',
      'WS-C3850-48T-L': 'WS-C3850-48T.webp',
      'WS-C3850-48T-S': 'WS-C3850-48T.webp',
      'WS-C2950T-24': 'WS-C2950T-24.webp',
    };
    for (final entry in cases.entries) {
      expect(DeviceImage.assetFor(entry.key, brand: 'cisco'), entry.value,
          reason: entry.key);
      expect(File('assets/devices-images/${entry.value}').existsSync(), isTrue,
          reason: entry.value);
      expect(DeviceImage.assetFor(entry.key, brand: 'mikrotik'), isNull,
          reason: entry.key);
    }
  });

  test('neighbours of the new pictures are not guessed', () {
    for (final model in [
      'WS-C3850-48P-L', // PoE: واجهةٌ أخرى
      'WS-C3850-24T-S',
      'WS-C3750E-48TD-S',
      'WS-C3750G-24TS-S',
      'WS-C2950-24',
      'WS-C2950G-48-EI',
      'WS-C2960-24PC-L',
      'WS-C2960-48TC-S',
      // مسجَّلةٌ بلا طرازٍ محدّد — تبقى على الشعار.
      '4960g', '2960', '2190', '2960G',
    ]) {
      expect(DeviceImage.assetFor(model, brand: 'cisco'), isNull,
          reason: model);
    }
  });

  test('unknown and adjacent Cisco families are not guessed', () {
    for (final model in ['Cisco', 'WS-C2960XR-24TS', 'C93000', 'C9500-24Y4C']) {
      expect(DeviceImage.assetFor(model, brand: 'cisco'), isNull,
          reason: model);
    }
  });

  test('all Cisco pictures can be selected manually', () {
    for (final file in DeviceImage.allAssets
        .where((f) => f.startsWith('Catalyst ') || f.startsWith('WS-C'))) {
      expect(
          DeviceImage.assetFor(DeviceImage.boardNameOf(file), brand: 'cisco'),
          file);
    }
  });
}

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// محاكاة شاشات ايرث لنك — اللقطات تُكتب في **كلّ** تشغيل.
///
/// اللقطة هنا صورةٌ للمراجعة لا مرجعٌ يُقارَن: فشل المحاكاة يأتي من الأعطال
/// الحقيقيّة وحدها (استثناء، فيضان RenderFlex، نصّ تقنيّ ظاهر، سلوكٌ مخالف)،
/// لا من بكسلٍ تغيّر لأنّ الواجهة تحسّنت. فـ`matchesGoldenFile` يُبقي مكانه
/// (`--update-goldens` يعمل كالمعتاد)، وبلاه تُعاد كتابة اللقطة ولا تُقارَن.
///
/// المقارنة الصارمة متاحةٌ لمن أرادها:
///   flutter test test/sim_el/ --dart-define=SIM_STRICT_GOLDENS=true
const _strict = bool.fromEnvironment('SIM_STRICT_GOLDENS');

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final base = goldenFileComparator;
  // SIM_STYLE + SIM_OUT (تصميم V4): صور النمط تُكتب في SIM_OUT/<النمط>/ — لقطات «أساسي» المحفوظة لا تُمسّ
  final style = Platform.environment['SIM_STYLE'];
  final out = Platform.environment['SIM_OUT'];
  if (style != null && style.isNotEmpty && style != 'classic') {
    if (out == null || out.isEmpty) throw StateError('SIM_STYLE بلا SIM_OUT — كان سيكتب فوق لقطات «أساسي» المحفوظة');
    goldenFileComparator = _StyledShotWriter('$out/$style');
  } else if (!_strict && base is LocalFileComparator) {
    goldenFileComparator = _ShotWriter(base.basedir.resolve('sim.dart'));
  }
  await testMain();
}

class _StyledShotWriter extends GoldenFileComparator {
  _StyledShotWriter(this.dir);
  final String dir;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    await update(golden, imageBytes);
    return true;
  }

  @override
  Future<void> update(Uri golden, Uint8List imageBytes) async {
    final f = File('$dir/${golden.path.replaceFirst(RegExp(r'^shots/'), '')}');
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(imageBytes);
  }
}

class _ShotWriter extends LocalFileComparator {
  _ShotWriter(super.testFile);

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    await update(golden, imageBytes);
    return true;
  }
}

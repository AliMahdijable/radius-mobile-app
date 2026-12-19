import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/main.dart' show transientNetworkError;

/// المالك ١ نوفمبر («شنو هاي هواي تجيني منها» — رسائل Crashlytics اليوميّة): انقطاع الشبكة العابر يُسجَّل «غير قاتل»،
/// والأعطال الحقيقيّة تبقى «انهياراً».
class ClientException implements Exception {
  ClientException(this.message) : _silent = false;
  ClientException.silent(this.message) : _silent = true;
  final String message;
  final bool _silent;
  @override
  String toString() => _silent ? message : 'ClientException with $message';
}

/// صنفٌ باسمٍ آخر (كما يصير اسم ClientException بعد التشويش) ونصّه نصّ ClientException.
class _Renamed implements Exception {
  _Renamed(this.text);
  final String text;
  @override
  String toString() => text;
}

void main() {
  test('انقطاعات الشبكة عابرة', () {
    expect(transientNetworkError(const SocketException('Software caused connection abort')), isTrue);
    expect(transientNetworkError(const HttpException('Unexpected response (unsolicited response without request).')), isTrue);
    expect(transientNetworkError(const HandshakeException('Connection terminated during handshake')), isTrue);
    expect(transientNetworkError(TimeoutException('x')), isTrue);
    expect(transientNetworkError(ClientException('SocketException: Software caused connection abort')), isTrue);
  });
  test('«تشويش الكود» (١٩ ديسمبر): يُعرف ClientException من نصّه لا من اسم صنفه', () {
    // اسم الصنف يتبدّل بالتشويش، فصنفٌ باسمٍ آخر ونصّ ClientException يُعرف…
    expect(transientNetworkError(_Renamed('ClientException: SocketException: Connection reset by peer')), isTrue);
    // …وصنفٌ اسمه ClientException ونصّه غير ذلك لا يُعرف (لا مقارنة اسمٍ أبداً)
    expect(transientNetworkError(ClientException.silent('SocketException: x')), isFalse);
  });
  test('الأعطال الحقيقيّة تبقى قاتلة', () {
    expect(transientNetworkError(StateError('bad state')), isFalse);
    expect(transientNetworkError(const FormatException('x')), isFalse);
    expect(transientNetworkError(ClientException('Bad request')), isFalse);
    expect(transientNetworkError(null), isFalse);
  });
}

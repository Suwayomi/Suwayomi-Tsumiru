import 'dart:ui' as ui;

import 'native_page_decoder_stub.dart'
    if (dart.library.io) 'native_page_decoder_io.dart' as impl;

class NativeStripException implements Exception {
  const NativeStripException(this.code);

  final String code;

  @override
  String toString() => 'NativeStripException($code)';
}

abstract final class NativePageDecoder {
  static bool get isSupported => impl.isSupported;

  static Future<({int width, int height, bool isAnimated})?> probe(String path) =>
      impl.probe(path);

  static Future<ui.Image?> decodeStrip({
    required String path,
    required int top,
    required int height,
    required int expectedWidth,
    required int? textureLimit,
  }) => impl.decodeStrip(
    path: path,
    top: top,
    height: height,
    expectedWidth: expectedWidth,
    textureLimit: textureLimit,
  );

  static Future<void> clearMemoryCache() => impl.clearMemoryCache();

  static Future<bool> isLowRam() => impl.isLowRam();

  static Future<bool> keepsPassedStrips() => impl.keepsPassedStrips();
}

Future<ui.Image?> uploadRawRgbaFile({
  required String filePath,
  required int width,
  required int height,
  required int rowBytes,
  required int? textureLimit,
}) => impl.uploadRawRgbaFile(
  filePath: filePath,
  width: width,
  height: height,
  rowBytes: rowBytes,
  textureLimit: textureLimit,
);

Future<String> nextStripTempPath(String prefix) => impl.nextStripTempPath(prefix);

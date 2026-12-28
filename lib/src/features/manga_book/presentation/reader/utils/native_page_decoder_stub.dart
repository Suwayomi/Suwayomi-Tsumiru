import 'dart:ui' as ui;

bool get isSupported => false;

Future<({int width, int height, bool isAnimated})?> probe(String path) async => null;

Future<ui.Image?> decodeStrip({
  required String path,
  required int top,
  required int height,
  required int expectedWidth,
  required int? textureLimit,
}) async => null;

Future<ui.Image?> uploadRawRgbaFile({
  required String filePath,
  required int width,
  required int height,
  required int rowBytes,
  required int? textureLimit,
}) {
  throw UnsupportedError('Raw RGBA upload needs dart:io');
}

Future<String> nextStripTempPath(String prefix) {
  throw UnsupportedError('Strip temp files need dart:io');
}

Future<void> clearMemoryCache() async {}

Future<bool> isLowRam() async => false;

Future<bool> keepsPassedStrips() async => false;

// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:tsumiru/src/features/manga_book/presentation/reader/crop/crop_isolate.dart';

/// PNG-encodes a [width]x[height] image: a solid [border] field with a solid
/// [fill] rectangle [rect] cut into it — [cropImageBytes] decodes real
/// encoded bytes (unlike [findContentRect], which takes raw RGBA directly).
Uint8List _encodedImage(
  int width,
  int height,
  img.Color border,
  ({int left, int top, int right, int bottom}) rect,
  img.Color fill,
) {
  final image = img.Image(width: width, height: height, numChannels: 4);
  img.fill(image, color: border);
  img.fillRect(
    image,
    x1: rect.left,
    y1: rect.top,
    x2: rect.right - 1,
    y2: rect.bottom - 1,
    color: fill,
    alphaBlend: false,
  );
  return img.encodePng(image);
}

void main() {
  group('cropImageBytes', () {
    // 100x100 white field, red 80x80 content block (6% border each side —
    // comfortably past findContentRect's area guard).
    final rect = (left: 10, top: 10, right: 90, bottom: 90);
    late Uint8List encoded;
    late Directory tempDir;
    late String outPath;

    setUp(() {
      encoded = _encodedImage(
        100,
        100,
        img.ColorRgb8(255, 255, 255),
        rect,
        img.ColorRgb8(255, 0, 0),
      );
      tempDir = Directory.systemTemp.createTempSync('crop_isolate_test');
      outPath = '${tempDir.path}/cropped.rgba';
    });

    tearDown(() => tempDir.deleteSync(recursive: true));

    test('crops the border and downsizes to the target width', () async {
      final result = await cropImageBytes(
        encoded,
        outputPath: outPath,
        targetWidth: 40,
      );
      expect(result, isNotNull);
      expect(result!.width, 40);
      // Square content, single dimension given -> aspect preserved.
      expect(result.height, 40);
      final rgba = File(outPath).readAsBytesSync();
      expect(rgba.length, 40 * 40 * 4);
      // Every pixel of the cropped output is the red fill.
      for (var p = 0; p < rgba.length; p += 4) {
        expect(rgba[p], 255);
        expect(rgba[p + 1], 0);
        expect(rgba[p + 2], 0);
      }
    });

    test('writes colour channels premultiplied by alpha', () async {
      final translucent = _encodedImage(
        100,
        100,
        img.ColorRgba8(255, 255, 255, 255),
        rect,
        img.ColorRgba8(200, 100, 0, 128),
      );
      final result = await cropImageBytes(translucent, outputPath: outPath);
      expect(result, isNotNull);
      final rgba = File(outPath).readAsBytesSync();
      expect(rgba.sublist(0, 4), [100, 50, 0, 128]);
    });
  });
}

// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/reader_mode/infinity_continuous/tall_page_image.dart';

int? _strip(
  Size source, {
  double displayWidth = 400,
  double viewportHeight = 800,
  int? textureLimit,
}) => tallPageStripHeight(
  source: source,
  displayWidth: displayWidth,
  viewportHeight: viewportHeight,
  textureLimit: textureLimit,
);

void main() {
  group('tallPageStripHeight', () {
    test('keeps pages up to two screens whole', () {
      expect(_strip(const Size(1000, 4000)), isNull);
    });

    test('cuts longer pages into strips of at most two screens', () {
      expect(_strip(const Size(1000, 30000)), 3750);
    });

    test('never leaves a strip shorter than one screen', () {
      for (var height = 4001; height <= 60000; height += 499) {
        final strip = _strip(Size(1000, height.toDouble()))!;
        final count = (height / strip).ceil();
        final last = height - (count - 1) * strip;
        expect(strip, lessThanOrEqualTo(4000), reason: '$height');
        expect(strip, greaterThanOrEqualTo(2000), reason: '$height');
        expect(last, greaterThanOrEqualTo(2000), reason: '$height');
      }
      expect(_strip(const Size(1000, 4001)), 2001);
    });

    test('cuts even when the GPU has no texture limit', () {
      expect(_strip(const Size(1000, 30000)), isNotNull);
    });

    test('never exceeds the texture limit', () {
      expect(_strip(const Size(1000, 30000), textureLimit: 2048), 2000);
      expect(_strip(const Size(1000, 3000), textureLimit: 2048), isNotNull);
    });

    test('keeps wide sources at full resolution, capped per strip', () {
      expect(_strip(const Size(4000, 60000)), 7500);
    });

    test('rejects degenerate sizes', () {
      expect(_strip(Size.zero), isNull);
      expect(_strip(const Size(1000, 30000), viewportHeight: 0), isNull);
    });
  });

  group('tallPageShouldCut', () {
    test('keeps animated pages whole', () {
      expect(
        tallPageShouldCut(
          size: const Size(800, 16000),
          isAnimated: true,
          cropBorders: false,
          lowRam: false,
          textureLimit: null,
        ),
        isFalse,
      );
    });

    test('keeps small Auto-crop pages whole except on low-RAM Android', () {
      expect(
        tallPageShouldCut(
          size: const Size(800, 16000),
          isAnimated: false,
          cropBorders: true,
          lowRam: false,
          textureLimit: null,
        ),
        isFalse,
      );
      expect(
        tallPageShouldCut(
          size: const Size(800, 16000),
          isAnimated: false,
          cropBorders: true,
          lowRam: true,
          textureLimit: null,
        ),
        isTrue,
      );
      expect(
        tallPageShouldCut(
          size: const Size(2000, 16000),
          isAnimated: false,
          cropBorders: true,
          lowRam: false,
          textureLimit: null,
        ),
        isTrue,
      );
    });
  });

  test('tallPageDisplayWidth follows the scale mode', () {
    const source = Size(1000, 30000);
    expect(
      tallPageDisplayWidth(
        source: source,
        crossAxisExtent: 400,
        horizontal: false,
        naturalSize: false,
      ),
      400,
    );
    expect(
      tallPageDisplayWidth(
        source: source,
        crossAxisExtent: 2000,
        horizontal: false,
        naturalSize: true,
      ),
      1000,
    );
    expect(
      tallPageDisplayWidth(
        source: source,
        crossAxisExtent: 900,
        horizontal: true,
        naturalSize: false,
      ),
      30,
    );
  });
}

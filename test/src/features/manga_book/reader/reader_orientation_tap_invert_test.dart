// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.
//
// Pure mappings: ReaderOrientation → platform orientations
// and TapInvert legacy-bool migration + axis truth table.

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/constants/enum.dart';

void main() {
  group('TapInvert', () {
    test('old tap-invert on and off settings map to both or none', () {
      expect(TapInvert.fromLegacyInvert(true), TapInvert.both);
      expect(TapInvert.fromLegacyInvert(false), TapInvert.none);
      expect(TapInvert.fromLegacyInvert(null), TapInvert.none);
    });

  });
}

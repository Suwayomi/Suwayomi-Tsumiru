// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/tracking/domain/track_progress_gate.dart';

void main() {
  group('shouldTrackProgress', () {
    test('auto tracking is gated by its after-reading setting', () {
      expect(
        shouldTrackProgress(
          isRead: true,
          enabledAfterReading: true,
          enabledManualMarkRead: true,
          manual: false,
          trackRecordCount: 1,
        ),
        isTrue,
      );
      expect(
        shouldTrackProgress(
          isRead: true,
          enabledAfterReading: false,
          enabledManualMarkRead: true,
          manual: false,
          trackRecordCount: 1,
        ),
        isFalse,
      );
    });
  });
}

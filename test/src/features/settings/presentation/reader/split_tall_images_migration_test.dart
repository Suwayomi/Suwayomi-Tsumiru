// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/features/settings/presentation/reader/widgets/reader_paged_prefs/reader_paged_prefs.dart';

void main() {
  final key = DBKeys.splitTallImages.name;

  Future<SharedPreferences> prefsWith(bool? saved) async {
    SharedPreferences.setMockInitialValues({key: ?saved});
    return SharedPreferences.getInstance();
  }

  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    test('drops the old saved default once on ${platform.name}', () async {
      final prefs = await prefsWith(true);
      await migrateSplitTallImagesDefault(prefs, isWeb: false, platform: platform);
      expect(prefs.getBool(key), isNull, reason: 'the platform default applies');

      // A later opt-in survives: the reset runs only once.
      await prefs.setBool(key, true);
      await migrateSplitTallImagesDefault(prefs, isWeb: false, platform: platform);
      expect(prefs.getBool(key), isTrue);
    });
  }

  test('keeps Android on and a saved off untouched', () async {
    final android = await prefsWith(true);
    await migrateSplitTallImagesDefault(
      android,
      isWeb: false,
      platform: TargetPlatform.android,
    );
    expect(android.getBool(key), isTrue);

    final off = await prefsWith(false);
    await migrateSplitTallImagesDefault(
      off,
      isWeb: false,
      platform: TargetPlatform.iOS,
    );
    expect(off.getBool(key), isFalse);
  });
}

// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:shared_preferences/shared_preferences.dart';

import '../../../constants/db_keys.dart';

Future<void> migrateLongStripPaddingPreference(SharedPreferences prefs) async {
  const migratedKey = 'longStripPaddingSplit';
  if (prefs.getBool(migratedKey) == true) return;
  final readerPadding = prefs.getDouble(DBKeys.readerPadding.name);
  if (readerPadding != null) {
    for (final key in [
      DBKeys.longStripPadding.name,
      DBKeys.longStripGapsPadding.name,
    ]) {
      if (!prefs.containsKey(key)) await prefs.setDouble(key, readerPadding);
    }
  }
  await prefs.setBool(migratedKey, true);
}

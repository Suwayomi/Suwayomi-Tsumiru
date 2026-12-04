// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../../../constants/db_keys.dart';
import '../../../../../../constants/enum.dart';
import '../../../../../../utils/mixin/shared_preferences_client_mixin.dart';
import '../../../../../../utils/platform/eink_device.dart';
import '../../../reader/widgets/reader_general_prefs/reader_general_prefs.dart';
import '../../../reader/widgets/reader_paged_prefs/reader_paged_prefs.dart';

part 'eink_mode_settings.g.dart';

@riverpod
class EInkMode extends _$EInkMode with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.einkMode);

  Future<void> turnOn() async {
    if (state == true) return;
    final background =
        (ref.read(readerBackgroundColorKeyProvider) ??
                DBKeys.readerBackgroundColor.initial)
            as ReaderBackgroundColor;
    final flash =
        (ref.read(flashColorKeyProvider) ?? DBKeys.flashColor.initial)
            as FlashColor;
    ref
        .read(eInkSnapshotProvider.notifier)
        .update(
          jsonEncode({
            DBKeys.animatePageTransitions.name:
                ref.read(animatePageTransitionsProvider) ??
                DBKeys.animatePageTransitions.initial,
            DBKeys.readerBackgroundColor.name: background.index,
            DBKeys.flashOnPageChange.name:
                ref.read(flashOnPageChangeProvider) ??
                DBKeys.flashOnPageChange.initial,
            DBKeys.flashDuration.name:
                ref.read(flashDurationProvider) ?? DBKeys.flashDuration.initial,
            DBKeys.flashPageInterval.name:
                ref.read(flashPageIntervalProvider) ??
                DBKeys.flashPageInterval.initial,
            DBKeys.flashColor.name: flash.index,
          }),
        );
    ref.read(animatePageTransitionsProvider.notifier).update(false);
    ref
        .read(readerBackgroundColorKeyProvider.notifier)
        .update(ReaderBackgroundColor.white);
    ref.read(flashOnPageChangeProvider.notifier).update(true);
    ref.read(flashPageIntervalProvider.notifier).update(6);
    ref
        .read(eInkDeviceProvider.notifier)
        .update(einkDeviceString(await einkDeviceInfo()));
    state = true;
  }

  void turnOff() {
    final snapshot = decodeEinkSnapshot(ref.read(eInkSnapshotProvider));
    if (snapshot != null) {
      ref
          .read(animatePageTransitionsProvider.notifier)
          .update(snapshot.animatePageTransitions);
      ref
          .read(readerBackgroundColorKeyProvider.notifier)
          .update(ReaderBackgroundColor.values[snapshot.readerBackgroundColor]);
      ref
          .read(flashOnPageChangeProvider.notifier)
          .update(snapshot.flashOnPageChange);
      ref.read(flashDurationProvider.notifier).update(snapshot.flashDuration);
      ref
          .read(flashPageIntervalProvider.notifier)
          .update(snapshot.flashPageInterval);
      ref
          .read(flashColorKeyProvider.notifier)
          .update(FlashColor.values[snapshot.flashColor]);
    }
    ref.read(eInkSnapshotProvider.notifier).update(null);
    state = false;
  }
}

@riverpod
class EInkDevice extends _$EInkDevice with SharedPreferenceClientMixin<String> {
  @override
  String? build() => initialize(DBKeys.einkDevice);
}

@riverpod
class EInkSnapshot extends _$EInkSnapshot
    with SharedPreferenceClientMixin<String> {
  @override
  String? build() => initialize(DBKeys.einkSnapshot);
}

/// A null snapshot or an invalid one restores nothing; the mode still turns off.
({
  bool animatePageTransitions,
  int readerBackgroundColor,
  bool flashOnPageChange,
  int flashDuration,
  int flashPageInterval,
  int flashColor,
})?
decodeEinkSnapshot(String? raw) {
  if (raw == null) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (decoded is! Map) return null;
  final animate = decoded[DBKeys.animatePageTransitions.name];
  final background = decoded[DBKeys.readerBackgroundColor.name];
  final flashOn = decoded[DBKeys.flashOnPageChange.name];
  final duration = decoded[DBKeys.flashDuration.name];
  final interval = decoded[DBKeys.flashPageInterval.name];
  final color = decoded[DBKeys.flashColor.name];
  if (animate is! bool ||
      background is! int ||
      flashOn is! bool ||
      duration is! int ||
      interval is! int ||
      color is! int) {
    return null;
  }
  if (background < 0 ||
      background >= ReaderBackgroundColor.values.length ||
      color < 0 ||
      color >= FlashColor.values.length) {
    return null;
  }
  return (
    animatePageTransitions: animate,
    readerBackgroundColor: background,
    flashOnPageChange: flashOn,
    flashDuration: duration,
    flashPageInterval: interval,
    flashColor: color,
  );
}

/// A backup restored onto another device turns E-ink mode off instead of forcing the old preset.
Future<void> maybeDisableEinkModeForNewDevice(SharedPreferences prefs) async {
  if (prefs.getBool(DBKeys.einkMode.name) != true) return;
  final saved = prefs.getString(DBKeys.einkDevice.name);
  if (saved == null || saved.isEmpty) return;
  final current = await einkDeviceInfo();
  if (current == null) return;
  if (einkDeviceString(current) == saved) return;
  final snapshot = decodeEinkSnapshot(
    prefs.getString(DBKeys.einkSnapshot.name),
  );
  if (snapshot != null) {
    await prefs.setBool(
      DBKeys.animatePageTransitions.name,
      snapshot.animatePageTransitions,
    );
    await prefs.setInt(
      DBKeys.readerBackgroundColor.name,
      snapshot.readerBackgroundColor,
    );
    await prefs.setBool(
      DBKeys.flashOnPageChange.name,
      snapshot.flashOnPageChange,
    );
    await prefs.setInt(DBKeys.flashDuration.name, snapshot.flashDuration);
    await prefs.setInt(
      DBKeys.flashPageInterval.name,
      snapshot.flashPageInterval,
    );
    await prefs.setInt(DBKeys.flashColor.name, snapshot.flashColor);
  }
  await prefs.remove(DBKeys.einkSnapshot.name);
  await prefs.setBool(DBKeys.einkMode.name, false);
}

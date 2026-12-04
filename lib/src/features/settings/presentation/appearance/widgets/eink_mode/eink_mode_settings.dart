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
import '../../../../../onboarding/data/onboarding_complete.dart';
import '../../../reader/widgets/reader_general_prefs/reader_general_prefs.dart';
import '../../../reader/widgets/reader_paged_prefs/reader_paged_prefs.dart';

part 'eink_mode_settings.g.dart';

@riverpod
class EInkMode extends _$EInkMode with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.einkMode);

  Future<void> turnOn() async {
    if (state == true) return;
    final device = einkDeviceString(await einkDeviceInfo());
    if (!ref.mounted || state == true) return;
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
          encodeEinkSnapshot(
            animatePageTransitions:
                ref.read(animatePageTransitionsProvider) ??
                DBKeys.animatePageTransitions.initial,
            readerBackgroundColor: background.index,
            flashOnPageChange:
                ref.read(flashOnPageChangeProvider) ??
                DBKeys.flashOnPageChange.initial,
            flashDuration:
                ref.read(flashDurationProvider) ?? DBKeys.flashDuration.initial,
            flashPageInterval:
                ref.read(flashPageIntervalProvider) ??
                DBKeys.flashPageInterval.initial,
            flashColor: flash.index,
          ),
        );
    ref.read(animatePageTransitionsProvider.notifier).update(false);
    ref
        .read(readerBackgroundColorKeyProvider.notifier)
        .update(ReaderBackgroundColor.white);
    ref.read(flashOnPageChangeProvider.notifier).update(true);
    ref.read(flashPageIntervalProvider.notifier).update(6);
    ref.read(eInkDeviceProvider.notifier).update(device);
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

String encodeEinkSnapshot({
  required bool animatePageTransitions,
  required int readerBackgroundColor,
  required bool flashOnPageChange,
  required int flashDuration,
  required int flashPageInterval,
  required int flashColor,
}) => jsonEncode({
  DBKeys.animatePageTransitions.name: animatePageTransitions,
  DBKeys.readerBackgroundColor.name: readerBackgroundColor,
  DBKeys.flashOnPageChange.name: flashOnPageChange,
  DBKeys.flashDuration.name: flashDuration,
  DBKeys.flashPageInterval.name: flashPageInterval,
  DBKeys.flashColor.name: flashColor,
});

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

/// Provider-free equivalent of [EInkMode.turnOn] for startup detection.
Future<void> turnOnEinkModeInPrefs(SharedPreferences prefs, String device) async {
  await prefs.setString(
    DBKeys.einkSnapshot.name,
    encodeEinkSnapshot(
      animatePageTransitions:
          prefs.getBool(DBKeys.animatePageTransitions.name) ??
          DBKeys.animatePageTransitions.initial,
      readerBackgroundColor:
          prefs.getInt(DBKeys.readerBackgroundColor.name) ??
          (DBKeys.readerBackgroundColor.initial as ReaderBackgroundColor).index,
      flashOnPageChange:
          prefs.getBool(DBKeys.flashOnPageChange.name) ??
          DBKeys.flashOnPageChange.initial,
      flashDuration:
          prefs.getInt(DBKeys.flashDuration.name) ??
          DBKeys.flashDuration.initial,
      flashPageInterval:
          prefs.getInt(DBKeys.flashPageInterval.name) ??
          DBKeys.flashPageInterval.initial,
      flashColor:
          prefs.getInt(DBKeys.flashColor.name) ??
          (DBKeys.flashColor.initial as FlashColor).index,
    ),
  );
  await prefs.setBool(DBKeys.animatePageTransitions.name, false);
  await prefs.setInt(
    DBKeys.readerBackgroundColor.name,
    ReaderBackgroundColor.white.index,
  );
  await prefs.setBool(DBKeys.flashOnPageChange.name, true);
  await prefs.setInt(DBKeys.flashPageInterval.name, 6);
  await prefs.setString(DBKeys.einkDevice.name, device);
  await prefs.setBool(DBKeys.einkMode.name, true);
}

/// A null result is retried next launch; a non-e-ink result marks detection done.
/// An existing install gets the offer while a fresh one turns the mode on directly.
Future<void> applyEinkDetectionResult(
  SharedPreferences prefs,
  Map<String, String>? info,
) async {
  if (info == null) return;
  await prefs.setBool(DBKeys.einkDetectionDone.name, true);
  if (info['eink'] != 'true') return;
  if (prefs.getBool(DBKeys.onboardingComplete.name) == null &&
      !serverConfiguredForOnboarding(prefs.getString(DBKeys.serverUrl.name))) {
    await turnOnEinkModeInPrefs(prefs, einkDeviceString(info));
  } else {
    await prefs.setBool(DBKeys.einkOffer.name, true);
  }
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

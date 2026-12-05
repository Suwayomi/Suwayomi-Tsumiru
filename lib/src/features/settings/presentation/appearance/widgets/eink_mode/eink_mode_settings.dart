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
import '../../../../../../global_providers/global_providers.dart';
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
            flashPageInterval:
                ref.read(flashPageIntervalProvider) ??
                DBKeys.flashPageInterval.initial,
          ),
        );
    ref.read(animatePageTransitionsProvider.notifier).update(false);
    ref
        .read(readerBackgroundColorKeyProvider.notifier)
        .update(ReaderBackgroundColor.white);
    ref.read(flashOnPageChangeProvider.notifier).update(true);
    ref.read(flashPageIntervalProvider.notifier).update(6);
    if (device.isNotEmpty) {
      ref.read(eInkDeviceProvider.notifier).update(device);
    }
    await ref.read(sharedPreferencesProvider).remove(DBKeys.einkOffer.name);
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
      ref
          .read(flashPageIntervalProvider.notifier)
          .update(snapshot.flashPageInterval);
    }
    ref.read(eInkSnapshotProvider.notifier).update(null);
    ref.read(sharedPreferencesProvider).remove(DBKeys.einkOffer.name);
    state = false;
  }
}

@riverpod
bool einkNativeRefreshActive(Ref ref) =>
    ref.watch(eInkModeProvider) == true &&
    (ref.watch(einkNativeRefreshProvider).value ?? false);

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
  required int flashPageInterval,
}) => jsonEncode({
  DBKeys.animatePageTransitions.name: animatePageTransitions,
  DBKeys.readerBackgroundColor.name: readerBackgroundColor,
  DBKeys.flashOnPageChange.name: flashOnPageChange,
  DBKeys.flashPageInterval.name: flashPageInterval,
});

({
  bool animatePageTransitions,
  int readerBackgroundColor,
  bool flashOnPageChange,
  int flashPageInterval,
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
  final interval = decoded[DBKeys.flashPageInterval.name];
  if (animate is! bool ||
      background is! int ||
      flashOn is! bool ||
      interval is! int) {
    return null;
  }
  if (background < 0 ||
      background >= ReaderBackgroundColor.values.length) {
    return null;
  }
  return (
    animatePageTransitions: animate,
    readerBackgroundColor: background,
    flashOnPageChange: flashOn,
    flashPageInterval: interval,
  );
}

Future<void> turnOnEinkModeInPrefs(SharedPreferences prefs, String device) async {
  if (prefs.getBool(DBKeys.einkMode.name) == true) return;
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
      flashPageInterval:
          prefs.getInt(DBKeys.flashPageInterval.name) ??
          DBKeys.flashPageInterval.initial,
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
  await prefs.remove(DBKeys.einkOffer.name);
  await prefs.setBool(DBKeys.einkMode.name, true);
}

Future<void> applyEinkDetectionResult(
  SharedPreferences prefs,
  Map<String, String>? info, {
  bool hosted = false,
}) async {
  if (info == null) return;
  final alreadyDone = prefs.getBool(DBKeys.einkDetectionDone.name) == true;
  await prefs.setBool(DBKeys.einkDetectionDone.name, true);
  final device = einkDeviceString(info);
  if (info['eink'] != 'true') {
    await prefs.remove(DBKeys.einkOffer.name);
    // Keep any saved device id while E-ink is on so maybeDisableEinkModeForNewDevice sees the mismatch.
    final savedDevice = prefs.getString(DBKeys.einkDevice.name);
    if (prefs.getBool(DBKeys.einkMode.name) != true ||
        savedDevice == null ||
        savedDevice.isEmpty) {
      await prefs.setString(DBKeys.einkDevice.name, device);
    }
    return;
  }
  if (alreadyDone) {
    if (prefs.getBool(DBKeys.einkMode.name) == true) {
      await prefs.setString(DBKeys.einkDevice.name, device);
    } else {
      await turnOnEinkModeInPrefs(prefs, device);
    }
    return;
  }
  await prefs.setString(DBKeys.einkDevice.name, device);
  if (!hosted &&
      prefs.getBool(DBKeys.onboardingComplete.name) != true &&
      !serverConfiguredForOnboarding(prefs.getString(DBKeys.serverUrl.name))) {
    await turnOnEinkModeInPrefs(prefs, device);
  } else {
    await prefs.setBool(DBKeys.einkOffer.name, true);
  }
}

Future<void> maybeDisableEinkModeForNewDevice(SharedPreferences prefs) async {
  if (prefs.getBool(DBKeys.einkMode.name) != true) return;
  final saved = prefs.getString(DBKeys.einkDevice.name);
  if (saved == null || saved.isEmpty) return;
  final current = await einkDeviceInfo();
  if (current == null) return;
  final currentDevice = einkDeviceString(current);
  if (currentDevice == saved) return;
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
    await prefs.setInt(
      DBKeys.flashPageInterval.name,
      snapshot.flashPageInterval,
    );
  }
  await prefs.remove(DBKeys.einkSnapshot.name);
  await prefs.remove(DBKeys.einkOffer.name);
  await prefs.setString(DBKeys.einkDevice.name, currentDevice);
  await prefs.setBool(DBKeys.einkMode.name, false);
}

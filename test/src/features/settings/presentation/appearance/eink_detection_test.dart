// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/settings/presentation/appearance/widgets/eink_mode/eink_mode_settings.dart';

Map<String, String> booxInfo({String eink = 'true'}) => {
  'brand': 'onyx',
  'manufacturer': 'onyx',
  'model': 'GoColor7_2',
  'device': 'GoColor7_2',
  'product': 'GoColor7_2',
  'hardware': 'mt8768',
  'eink': eink,
};

void main() {
  test('fresh install on e-ink device turns the mode on with the preset', () async {
    SharedPreferences.setMockInitialValues({
      DBKeys.flashDuration.name: 5,
    });
    final prefs = await SharedPreferences.getInstance();

    await applyEinkDetectionResult(prefs, booxInfo());

    expect(prefs.getBool(DBKeys.einkDetectionDone.name), isTrue);
    expect(prefs.getBool(DBKeys.einkMode.name), isTrue);
    expect(prefs.getBool(DBKeys.einkOffer.name), isNot(isTrue));
    expect(prefs.getBool(DBKeys.animatePageTransitions.name), isFalse);
    expect(
      prefs.getInt(DBKeys.readerBackgroundColor.name),
      ReaderBackgroundColor.white.index,
    );
    expect(prefs.getBool(DBKeys.flashOnPageChange.name), isTrue);
    expect(prefs.getInt(DBKeys.flashPageInterval.name), 6);
    expect(prefs.getString(DBKeys.einkDevice.name), 'onyx/GoColor7_2');
    final snapshot = decodeEinkSnapshot(
      prefs.getString(DBKeys.einkSnapshot.name),
    );
    expect(snapshot?.animatePageTransitions, isTrue);
    expect(
      snapshot?.readerBackgroundColor,
      ReaderBackgroundColor.black.index,
    );
    expect(snapshot?.flashOnPageChange, isFalse);
    expect(snapshot?.flashPageInterval, 1);
  });

  test('existing and older installs on e-ink device only set the offer', () async {
    SharedPreferences.setMockInitialValues({
      DBKeys.onboardingComplete.name: true,
    });
    final prefs = await SharedPreferences.getInstance();

    await applyEinkDetectionResult(prefs, booxInfo());

    expect(prefs.getBool(DBKeys.einkDetectionDone.name), isTrue);
    expect(prefs.getBool(DBKeys.einkOffer.name), isTrue);
    expect(prefs.getBool(DBKeys.einkMode.name), isNot(isTrue));
    expect(prefs.getBool(DBKeys.animatePageTransitions.name), isNull);
    expect(prefs.getString(DBKeys.einkSnapshot.name), isNull);

    SharedPreferences.setMockInitialValues({
      DBKeys.serverUrl.name: 'https://suwayomi.example.com',
    });
    final older = await SharedPreferences.getInstance();

    await applyEinkDetectionResult(older, booxInfo());

    expect(older.getBool(DBKeys.einkOffer.name), isTrue);
    expect(older.getBool(DBKeys.einkMode.name), isNot(isTrue));
    expect(older.getBool(DBKeys.animatePageTransitions.name), isNull);
  });

  test('restored phone prefs on an e-ink reader turn the mode on', () async {
    SharedPreferences.setMockInitialValues({
      DBKeys.einkDetectionDone.name: true,
      DBKeys.einkMode.name: false,
      DBKeys.einkDevice.name: 'someBrand/SomePhone',
      DBKeys.animatePageTransitions.name: true,
      DBKeys.readerBackgroundColor.name: ReaderBackgroundColor.black.index,
      DBKeys.flashOnPageChange.name: false,
      DBKeys.flashPageInterval.name: 1,
      DBKeys.flashDuration.name: 5,
      DBKeys.flashColor.name: FlashColor.white.index,
    });
    final prefs = await SharedPreferences.getInstance();

    await applyEinkDetectionResult(prefs, booxInfo());

    expect(prefs.getBool(DBKeys.einkDetectionDone.name), isTrue);
    expect(prefs.getBool(DBKeys.einkMode.name), isTrue);
    expect(prefs.getBool(DBKeys.einkOffer.name), isNot(isTrue));
    expect(prefs.getBool(DBKeys.animatePageTransitions.name), isFalse);
    expect(
      prefs.getInt(DBKeys.readerBackgroundColor.name),
      ReaderBackgroundColor.white.index,
    );
    expect(prefs.getBool(DBKeys.flashOnPageChange.name), isTrue);
    expect(prefs.getInt(DBKeys.flashPageInterval.name), 6);
    expect(prefs.getString(DBKeys.einkDevice.name), 'onyx/GoColor7_2');
  });

  test('restored e-ink prefs with the mode on stay on untouched', () async {
    SharedPreferences.setMockInitialValues({
      DBKeys.einkDetectionDone.name: true,
      DBKeys.einkMode.name: true,
      DBKeys.einkDevice.name: 'otherBrand/OtherReader',
      DBKeys.animatePageTransitions.name: true,
      DBKeys.readerBackgroundColor.name: ReaderBackgroundColor.black.index,
      DBKeys.flashOnPageChange.name: false,
      DBKeys.flashPageInterval.name: 3,
      DBKeys.flashDuration.name: 7,
      DBKeys.flashColor.name: FlashColor.black.index,
    });
    final prefs = await SharedPreferences.getInstance();

    await applyEinkDetectionResult(prefs, booxInfo());

    expect(prefs.getBool(DBKeys.einkMode.name), isTrue);
    expect(prefs.getBool(DBKeys.einkOffer.name), isNot(isTrue));
    expect(prefs.getString(DBKeys.einkDevice.name), 'onyx/GoColor7_2');
    expect(prefs.getBool(DBKeys.animatePageTransitions.name), isTrue);
    expect(
      prefs.getInt(DBKeys.readerBackgroundColor.name),
      ReaderBackgroundColor.black.index,
    );
    expect(prefs.getBool(DBKeys.flashOnPageChange.name), isFalse);
    expect(prefs.getInt(DBKeys.flashPageInterval.name), 3);
    expect(prefs.getInt(DBKeys.flashDuration.name), 7);
    expect(
      prefs.getInt(DBKeys.flashColor.name),
      FlashColor.black.index,
    );
  });

  test('null or non-e-ink result changes nothing; null is retried', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await applyEinkDetectionResult(prefs, null);

    expect(prefs.getBool(DBKeys.einkDetectionDone.name), isNull);
    expect(prefs.getBool(DBKeys.einkOffer.name), isNot(isTrue));
    expect(prefs.getBool(DBKeys.einkMode.name), isNot(isTrue));

    await applyEinkDetectionResult(prefs, booxInfo(eink: 'false'));

    expect(prefs.getBool(DBKeys.einkDetectionDone.name), isTrue);
    expect(prefs.getBool(DBKeys.einkOffer.name), isNot(isTrue));
    expect(prefs.getBool(DBKeys.einkMode.name), isNot(isTrue));
    expect(prefs.getString(DBKeys.einkSnapshot.name), isNull);
  });
}

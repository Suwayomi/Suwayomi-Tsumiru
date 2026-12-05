// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tsumiru/src/features/offline/data/account_storage_migration_io.dart';
import 'package:tsumiru/src/features/offline/data/account_storage_paths.dart';

void main() {
  late Directory root;
  late String account;
  setUp(() {
    root = Directory.systemTemp.createTempSync('account-settled-');
    account = accountStoragePath(root.path, 'a');
    Directory(account).createSync(recursive: true);
    File(p.join(account, accountStorageMarker)).writeAsStringSync('a');
    File(p.join(account, '.account-owner')).writeAsStringSync('7');
    File(p.join(account, storageVettedMarker)).writeAsStringSync('1');
    File(p.join(account, 'catalog.sqlite')).writeAsStringSync('');
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<bool> settled({String? legacy = 'a', String? owner = '7'}) =>
      accountStorageSettled(
        offlineRoot: root.path,
        instanceId: 'a',
        legacyInstanceId: legacy,
        accountOwner: owner,
      );

  test('storage already set up opens without the lock', () async {
    expect(await settled(), isTrue);
  });

  test('anything left to do takes the locked path', () async {
    File(p.join(account, storageVettedMarker)).deleteSync();
    expect(await settled(), isFalse, reason: 'not vetted');
    File(p.join(account, storageVettedMarker)).writeAsStringSync('1');

    expect(await settled(owner: '8'), isFalse, reason: 'another owner');
    expect(await settled(owner: '1'), isFalse, reason: 'legacy owner upgrade');

    File(p.join(account, accountStorageMarker)).deleteSync();
    expect(await settled(), isFalse, reason: 'incomplete');
    File(p.join(account, accountStorageMarker)).writeAsStringSync('a');

    File(p.join(root.path, rootAccountStorageMarker)).writeAsStringSync('a');
    expect(await settled(), isFalse, reason: 'lives at the root');
  });

  test(
    'a legacy root catalogue waits unless the account was cleared',
    () async {
      File(p.join(root.path, 'catalog.sqlite')).writeAsStringSync('');
      expect(await settled(), isFalse);
      expect(await settled(legacy: 'b'), isTrue, reason: 'another account');

      File(p.join(account, accountStorageClearedMarker)).writeAsStringSync('a');
      expect(await settled(), isTrue);
    },
  );

  test('a broken marker takes the locked path, which reports it', () async {
    File(p.join(account, accountStorageClearedMarker)).writeAsStringSync('b');
    expect(await settled(), isFalse);
  });
}

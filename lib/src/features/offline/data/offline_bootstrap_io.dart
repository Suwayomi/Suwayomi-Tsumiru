// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../utils/crash/diagnostics.dart';
import 'account_storage_migration_io.dart';
import 'account_storage_paths.dart';
import 'account_storage_recovery.dart';
import 'background/background_download_lock.dart';
import 'offline_database.dart';
import 'offline_media_storage.dart';
import 'offline_page_store.dart';
import 'offline_page_store_io.dart';
import 'offline_paths.dart';

Future<({OfflineDatabase db, OfflinePaths paths, OfflinePageStore store})?>
openOfflineStorage({
  String? accountId,
  String? legacyInstanceId,
  String? ownedRoot,
  String? accountOwner,
  AccountStorageRecovery? recovery,
}) async {
  final support = await getApplicationSupportDirectory();
  final root = p.join(support.path, 'offline');
  final locks = <BackgroundDownloadLock>[];
  try {
    var baseDir = root;
    if (accountId == null && await rootAccountStorageId(root) != null) {
      baseDir = nonAccountStoragePath(root);
    }
    // Storage that is already set up needs no migration, so opening it skips
    // the download lock: taking it at every launch paused a running download
    // until the launch had finished.
    final settled =
        accountId != null &&
        recovery == null &&
        await accountStorageSettled(
          offlineRoot: root,
          instanceId: accountId,
          legacyInstanceId: legacyInstanceId,
          accountOwner: accountOwner,
        );
    if (settled) {
      baseDir = accountStoragePath(root, accountId);
    } else if (accountId != null) {
      final target = accountStoragePath(root, accountId);
      await accountStorageComplete(offlineRoot: root, instanceId: accountId);
      for (final directory in {root, target}) {
        if (directory == ownedRoot) continue;
        for (final name in [
          '.bg_lock.sqlite',
          '.bg_lock.sqlite-journal',
          '.bg_lock.sqlite-wal',
          '.bg_lock.sqlite-shm',
        ]) {
          final path = p.join(directory, name);
          final type = await FileSystemEntity.type(path, followLinks: false);
          if (type != FileSystemEntityType.notFound &&
              type != FileSystemEntityType.file) {
            throw FileSystemException('Invalid account storage lock', path);
          }
        }
        final lock = BackgroundDownloadLock(
          File(p.join(directory, '.bg_lock')),
        );
        var acquired = await lock.acquire('account-storage');
        for (var attempt = 0; !acquired && attempt < 300; attempt++) {
          recovery?.check();
          await lock.requestYield();
          await Future<void>.delayed(const Duration(milliseconds: 100));
          acquired = await lock.acquire('account-storage');
        }
        if (!acquired) {
          throw StateError('Downloads did not release account storage');
        }
        locks.add(lock);
      }
      final claimedRoot = await claimRootAccountStorage(
        offlineRoot: root,
        instanceId: accountId,
        legacyInstanceId: legacyInstanceId,
        accountOwner: accountOwner,
      );
      if (claimedRoot == null &&
          legacyInstanceId == accountId &&
          !await accountStorageCleared(
            offlineRoot: root,
            instanceId: accountId,
          )) {
        final source = File(p.join(root, 'catalog.sqlite'));
        final type = await FileSystemEntity.type(
          source.path,
          followLinks: false,
        );
        if (type == FileSystemEntityType.file) {
          if (recovery == null) throw AccountStorageRecoveryRequired();
          recovery.check();
          for (final suffix in ['-wal', '-shm']) {
            final sidecarType = await FileSystemEntity.type(
              '${source.path}$suffix',
              followLinks: false,
            );
            if (sidecarType != FileSystemEntityType.notFound &&
                sidecarType != FileSystemEntityType.file) {
              throw FileSystemException(
                'Invalid catalogue sidecar',
                '${source.path}$suffix',
              );
            }
          }
          final database = sqlite3.open(source.path, mode: OpenMode.readWrite);
          try {
            final result = database.select('PRAGMA wal_checkpoint(TRUNCATE)');
            if (result.single.values.first != 0) {
              throw StateError('Catalogue checkpoint is busy');
            }
          } finally {
            database.close();
          }
        }
      }
      baseDir =
          claimedRoot ??
          await prepareAccountStorage(
            offlineRoot: root,
            instanceId: accountId,
            legacyInstanceId: legacyInstanceId,
            accountOwner: accountOwner,
            recovery: recovery,
          );
    }
    if (accountId == null) {
      await vetOfflineStorage(path: baseDir, offlineRoot: root);
    }
    await Directory(baseDir).create(recursive: true);
    final paths = resolveOfflinePaths(baseDir);
    // An unclaimed root catalogue may later be copied into account storage,
    // which expects a single file; every other catalogue stays where it is.
    final wal =
        !p.equals(baseDir, root) || await rootAccountStorageId(root) != null;
    final db = OfflineDatabase(
      NativeDatabase.createInBackground(
        File(p.join(baseDir, 'catalog.sqlite')),
        setup: wal ? _writeAheadCatalogue : _rollbackCatalogue,
        readPool: wal ? catalogueReaders : 0,
      ),
    );
    recordDiagnostic(
      '[${DateTime.now().toIso8601String()}] offline-db: open '
      'journal=${wal ? 'wal' : 'delete'} '
      'readers=${wal ? catalogueReaders : 0}\n',
    );
    return (db: db, paths: paths, store: IoOfflinePageStore(paths));
  } finally {
    for (final lock in locks.reversed) {
      await lock.release();
    }
  }
}

Future<bool> accountStorageWasCleared(OfflinePaths paths) async {
  if (isNonAccountStoragePath(paths.baseDir)) return false;
  final root = offlineControlRoot(paths.baseDir);
  final id = root == paths.baseDir
      ? await rootAccountStorageId(root)
      : p.basename(paths.baseDir);
  return id != null &&
      await accountStorageCleared(offlineRoot: root, instanceId: id);
}

/// Reader isolates beside the writer. Write-ahead logging lets them read the
/// last commit while a write runs, instead of queueing behind it on one
/// connection. Selects inside a transaction still use the writer.
const catalogueReaders = 2;

// Runs in every connection's isolate, so it must stay top-level.
void _writeAheadCatalogue(Database database) {
  // Readers can briefly wait on a checkpoint or crash recovery of the log.
  database.execute('PRAGMA busy_timeout = 5000');
  final mode = database.select('PRAGMA journal_mode').single.values.single;
  if (mode != 'wal') database.execute('PRAGMA journal_mode = WAL');
}

void _rollbackCatalogue(Database database) {
  final mode = database.select('PRAGMA journal_mode').single.values.single;
  if (mode == 'wal') database.execute('PRAGMA journal_mode = DELETE');
}

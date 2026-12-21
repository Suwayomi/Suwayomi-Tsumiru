// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import 'account_storage_paths.dart';
import 'background/background_download_lock.dart';
import 'offline_database.dart';
import 'offline_media_storage.dart';
import 'offline_storage_location.dart';

const _storageChannel = MethodChannel('tsumiru/storage');

Future<List<OfflineStorageVolume>> listAndroidStorageVolumes() async {
  if (!Platform.isAndroid) return const [];
  try {
    final raw = await _storageChannel.invokeListMethod<dynamic>('listVolumes');
    if (raw == null) return const [];
    return [
      for (final item in raw)
        ?OfflineStorageVolume.tryFromMap(item),
    ];
  } catch (_) {
    return const [];
  }
}

Future<List<String>> _allCatalogueDirs(String internalOfflineRoot) async {
  final dirs = <String>{internalOfflineRoot};
  final nonAccount = nonAccountStoragePath(internalOfflineRoot);
  if (await FileSystemEntity.type(nonAccount, followLinks: false) ==
      FileSystemEntityType.directory) {
    dirs.add(nonAccount);
  }
  final accounts = Directory(p.join(internalOfflineRoot, 'accounts'));
  if (await FileSystemEntity.type(accounts.path, followLinks: false) ==
      FileSystemEntityType.directory) {
    await for (final entry in accounts.list(followLinks: false)) {
      if (entry is Directory) dirs.add(entry.path);
    }
  }
  final sorted = dirs.toList()..sort();
  return sorted;
}

Future<int> totalDeviceDownloadBytesAcrossCatalogues({
  required String internalOfflineRoot,
  required OfflineDatabase activeDb,
  required String activeBaseDir,
}) async {
  var total = await activeDb.totalDownloadedBytes();
  for (final dir in await _allCatalogueDirs(internalOfflineRoot)) {
    if (p.equals(dir, activeBaseDir)) continue;
    final dbFile = File(p.join(dir, 'catalog.sqlite'));
    if (await FileSystemEntity.type(dbFile.path, followLinks: false) !=
        FileSystemEntityType.file) {
      continue;
    }
    try {
      final db = sqlite3.open(dbFile.path, mode: OpenMode.readOnly);
      try {
        db.execute('PRAGMA busy_timeout = 3000');
        final rows = db.select(
          "SELECT COALESCE(SUM(bytes), 0) FROM offline_chapters "
          "WHERE device_state = 'downloaded'",
        );
        if (rows.isNotEmpty) {
          total += (rows.first.values.first as num?)?.toInt() ?? 0;
        }
      } finally {
        db.close();
      }
    } catch (_) {}
  }
  return total;
}

String? _buildInactiveResetSql(Database db) {
  final cols = {
    for (final row in db.select('PRAGMA table_info(offline_chapters)'))
      row['name'] as String,
  };
  if (!cols.contains('device_state')) return null;
  final assignments = <String>[
    "device_state = 'none'",
    if (cols.contains('bytes')) 'bytes = 0',
    if (cols.contains('failure_reason')) 'failure_reason = NULL',
    if (cols.contains('downloaded_at')) 'downloaded_at = NULL',
    if (cols.contains('pinned')) 'pinned = 0',
    if (cols.contains('download_generation'))
      'download_generation = download_generation + 1',
  ];
  final where = cols.contains('pinned')
      ? "device_state != 'none' OR pinned != 0"
      : "device_state != 'none'";
  return 'UPDATE offline_chapters SET ${assignments.join(', ')} WHERE $where';
}

bool _tableExists(Database db, String table) => db
    .select(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
      [table],
    )
    .isNotEmpty;

Future<void> applyStorageLocationSwitch({
  required String internalOfflineRoot,
  required OfflineDatabase activeDb,
  required String activeBaseDir,
  required OfflineStorageVolume target,
  String? ownedLockDir,
  Future<void> Function()? onReadyToCommit,
  String Function()? nextMediaId,
}) async {
  final dirs = await _allCatalogueDirs(internalOfflineRoot);
  final locks = <BackgroundDownloadLock>[];
  try {
    for (final dir in dirs) {
      if (ownedLockDir != null && p.equals(dir, ownedLockDir)) continue;
      final lock = BackgroundDownloadLock(File(p.join(dir, '.bg_lock')));
      var acquired = await lock.acquire('storage-switch');
      for (var i = 0; !acquired && i < 100; i++) {
        await lock.requestYield();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        acquired = await lock.acquire('storage-switch');
      }
      if (!acquired) {
        throw StateError('Downloads did not release storage lock');
      }
      locks.add(lock);
    }

    final previous = resolveOfflineMediaState(internalOfflineRoot);

    // Prepare destination and validate inactive DBs before mutating any state.
    final inactivePlans = <({String path, String? resetSql, bool hasPages})>[];
    for (final dir in dirs) {
      if (p.equals(dir, activeBaseDir)) continue;
      final dbFile = File(p.join(dir, 'catalog.sqlite'));
      if (await FileSystemEntity.type(dbFile.path, followLinks: false) !=
          FileSystemEntityType.file) {
        continue;
      }
      final db = sqlite3.open(dbFile.path, mode: OpenMode.readOnly);
      try {
        db.execute('PRAGMA busy_timeout = 5000');
        inactivePlans.add((
          path: dbFile.path,
          resetSql: _buildInactiveResetSql(db),
          hasPages: _tableExists(db, 'offline_pages'),
        ));
      } finally {
        db.close();
      }
    }

    String? newMediaId;
    if (target.isExternal) {
      await wipeMediaRootDownloads(target.path);
      newMediaId = (nextMediaId ?? const Uuid().v4)();
      await writeMediaMarker(target.path, newMediaId);
    }

    await onReadyToCommit?.call();

    for (final dir in dirs) {
      final log = File(p.join(dir, '.bg_completion.log'));
      try {
        if (await log.exists()) await log.delete();
      } catch (_) {}
    }

    await activeDb.resetDownloadedFilesPreservingProgress();

    for (final plan in inactivePlans) {
      if (plan.resetSql == null && !plan.hasPages) continue;
      final db = sqlite3.open(plan.path, mode: OpenMode.readWrite);
      try {
        db.execute('PRAGMA busy_timeout = 5000');
        db.execute('BEGIN IMMEDIATE');
        try {
          if (plan.resetSql != null) db.execute(plan.resetSql!);
          if (plan.hasPages) db.execute('DELETE FROM offline_pages');
          db.execute('COMMIT');
        } catch (_) {
          db.execute('ROLLBACK');
          rethrow;
        }
      } finally {
        db.close();
      }
    }

    if (target.isExternal) {
      await writeOfflineMediaConfig(
        internalOfflineRoot,
        OfflineMediaConfig(
          location: OfflineStorageLocation.sdCard,
          mediaRoot: target.path,
          mediaId: newMediaId,
          volumeUuid: target.id,
          volumeLabel: target.label,
        ),
      );
    } else {
      await writeOfflineMediaConfig(internalOfflineRoot, null);
    }

    if (previous.available && !p.equals(previous.mediaRoot, target.path)) {
      await wipeMediaRootDownloads(previous.mediaRoot);
      if (previous.isExternal) {
        final oldMarker = File(
          p.join(previous.mediaRoot, kMediaMarkerFileName),
        );
        try {
          if (await oldMarker.exists()) await oldMarker.delete();
        } catch (_) {}
      }
    }
  } finally {
    for (final lock in locks.reversed) {
      await lock.release();
    }
  }
}

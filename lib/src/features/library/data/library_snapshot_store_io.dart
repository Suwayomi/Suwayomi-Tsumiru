// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../../utils/crash/diagnostics.dart';
import '../../manga_book/domain/manga/manga_model.dart';
import 'library_snapshot_store.dart';

LibrarySnapshotStore? createLibrarySnapshotStore() => FileLibrarySnapshotStore(
  () async => File(
    '${(await getApplicationSupportDirectory()).path}/library_snapshot.json',
  ),
);

/// Encodes and decodes off the UI isolate; a list is ~1.5 MB for 360 series.
class FileLibrarySnapshotStore implements LibrarySnapshotStore {
  FileLibrarySnapshotStore(this._file);

  final Future<File> Function() _file;
  ({String scope, List<MangaDto> mangas})? _pending;
  Future<void>? _writing;

  @override
  Future<List<MangaDto>?> read(String scope) async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      return await _decodeOffUiIsolate(raw, scope);
    } catch (_) {
      return null;
    }
  }

  ({String scope, List<MangaDto> mangas})? _written;

  /// Lists arriving during a write replace each other; only the last is written
  /// next. The library refetches often (downloads, reader exits), mostly unchanged.
  @override
  void scheduleWrite(String scope, List<MangaDto> mangas) {
    final written = _written;
    if (_pending == null &&
        written != null &&
        written.scope == scope &&
        sameLibrarySnapshot(written.mangas, mangas)) {
      return;
    }
    _pending = (scope: scope, mangas: mangas);
    _writing ??= _drain();
  }

  @override
  Future<void> clear() async {
    _pending = null;
    await _writing;
    _written = null;
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// Completes once every scheduled list has been written.
  @visibleForTesting
  Future<void> idle() => _writing ?? Future.value();

  Future<void> _drain() async {
    try {
      while (_pending != null) {
        final next = _pending!;
        _pending = null;
        await _write(next);
      }
    } finally {
      _writing = null;
    }
  }

  Future<void> _write(({String scope, List<MangaDto> mangas}) pending) async {
    try {
      final raw = await _encodeOffUiIsolate(pending.scope, pending.mangas);
      final file = await _file();
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(raw, flush: true);
      // Rename keeps a reader from seeing a half-written snapshot.
      await temp.rename(file.path);
      _written = pending;
    } catch (error) {
      recordDiagnostic(
        '[${DateTime.now().toIso8601String()}] library-snapshot: '
        'write failed error=${error.runtimeType}\n',
      );
    }
  }
}

// Top-level so the isolate closures capture only their arguments, never the store.
Future<List<MangaDto>?> _decodeOffUiIsolate(String raw, String scope) =>
    Isolate.run(() => decodeLibrarySnapshot(raw, scope));

Future<String> _encodeOffUiIsolate(String scope, List<MangaDto> mangas) =>
    Isolate.run(() => encodeLibrarySnapshot(scope, mangas));

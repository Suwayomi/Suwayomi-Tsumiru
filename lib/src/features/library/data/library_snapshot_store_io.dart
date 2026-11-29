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
import '../domain/category/category_model.dart';
import 'library_snapshot_store.dart';

LibrarySnapshotStore? createLibrarySnapshotStore() {
  Future<File> file(String name) async =>
      File('${(await getApplicationSupportDirectory()).path}/$name');
  return FileLibrarySnapshotStore(
    () => file('library_snapshot.json'),
    categoriesFile: () => file('library_categories_snapshot.json'),
  );
}

/// Encodes and decodes off the UI isolate; a list is ~1.5 MB for 360 series.
class FileLibrarySnapshotStore implements LibrarySnapshotStore {
  FileLibrarySnapshotStore(
    Future<File> Function() file, {
    Future<File> Function()? categoriesFile,
  }) : _mangas = SnapshotFile(
         file,
         encode: encodeLibrarySnapshot,
         decode: decodeLibrarySnapshot,
         same: sameLibrarySnapshot,
       ),
       _categories = SnapshotFile(
         categoriesFile ??
             () async => File('${(await file()).path}.categories'),
         encode: encodeCategorySnapshot,
         decode: decodeCategorySnapshot,
       );

  final SnapshotFile<MangaDto> _mangas;
  final SnapshotFile<CategoryDto> _categories;

  @override
  Future<List<MangaDto>?> read(String scope) => _mangas.read(scope);

  @override
  void scheduleWrite(String scope, List<MangaDto> mangas) =>
      _mangas.scheduleWrite(scope, mangas);

  @override
  Future<List<CategoryDto>?> readCategories(String scope) =>
      _categories.read(scope);

  @override
  void scheduleCategoriesWrite(String scope, List<CategoryDto> categories) =>
      _categories.scheduleWrite(scope, categories);

  @override
  Future<void> clear() => Future.wait([_mangas.clear(), _categories.clear()]);

  /// Completes once every scheduled list has been written.
  @visibleForTesting
  Future<void> idle() => Future.wait([_mangas.idle(), _categories.idle()]);
}

/// One snapshot file; [encode] and [decode] must be top-level or static
/// functions, since they run on another isolate.
class SnapshotFile<T> {
  SnapshotFile(
    this._file, {
    required this.encode,
    required this.decode,
    bool Function(List<T> a, List<T> b)? same,
  }) : _same = same ?? listEquals;

  final Future<File> Function() _file;
  final String Function(String scope, List<T> items) encode;
  final List<T>? Function(String raw, String scope) decode;
  final bool Function(List<T> a, List<T> b) _same;
  ({String scope, List<T> items})? _pending;
  ({String scope, List<T> items})? _written;
  Future<void>? _writing;

  Future<List<T>?> read(String scope) async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      return await _decodeOffUiIsolate(decode, raw, scope);
    } catch (_) {
      return null;
    }
  }

  /// Lists arriving during a write replace each other; only the last is written
  /// next. The library refetches often (downloads, reader exits), mostly unchanged.
  void scheduleWrite(String scope, List<T> items) {
    final written = _written;
    if (_pending == null &&
        written != null &&
        written.scope == scope &&
        _same(written.items, items)) {
      return;
    }
    _pending = (scope: scope, items: items);
    _writing ??= _drain();
  }

  Future<void> idle() => _writing ?? Future.value();

  Future<void> clear() async {
    _pending = null;
    await _writing;
    _written = null;
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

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

  Future<void> _write(({String scope, List<T> items}) pending) async {
    try {
      final raw = await _encodeOffUiIsolate(
        encode,
        pending.scope,
        pending.items,
      );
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

// Top-level so the isolate closures capture only their arguments, never a store.
Future<List<T>?> _decodeOffUiIsolate<T>(
  List<T>? Function(String raw, String scope) decode,
  String raw,
  String scope,
) => Isolate.run(() => decode(raw, scope));

Future<String> _encodeOffUiIsolate<T>(
  String Function(String scope, List<T> items) encode,
  String scope,
  List<T> items,
) => Isolate.run(() => encode(scope, items));

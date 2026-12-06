// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

// Trim past maxBytes to keepBytes on a line boundary; normal writes only append.
// A few MB keeps hours of diagnostics; a trim rewrites the file about once per MB.
const int _maxBytes = 4 * 1024 * 1024;
const int _keepBytes = 3 * 1024 * 1024;

/// Prepare a path for synchronous error handlers; null on failure, never blocks startup.
Future<String?> initCrashLog() async {
  try {
    final dir = await getApplicationSupportDirectory();
    final logDir = Directory('${dir.path}/logs');
    logDir.createSync(recursive: true);
    final path = '${logDir.path}/crash.log';
    _trimIfOversized(File(path));
    return path;
  } catch (_) {
    return null;
  }
}

/// No-op on missing path or write failure; crash reporting must never throw.
// No fsync: an appended line is in the kernel cache and survives an app crash.
void writeCrashLog(String? path, String content) {
  if (path == null) return;
  try {
    final file = File(path);
    file.writeAsStringSync(content, mode: FileMode.append);
    _trimIfOversized(file);
  } catch (_) {}
}

/// Trim at maxBytes to the last keepBytes on a line boundary; never throws.
void _trimIfOversized(File file) {
  try {
    if (!file.existsSync() || file.lengthSync() <= _maxBytes) return;
    final bytes = file.readAsBytesSync();
    var start = bytes.length - _keepBytes;
    final nl = bytes.indexOf(0x0A, start); // '\n'
    if (nl != -1 && nl + 1 < bytes.length) start = nl + 1;
    file.writeAsBytesSync(bytes.sublist(start), flush: true);
  } catch (_) {}
}

/// Read the crash log; null when missing or empty. With [maxBytes], only the
/// newest whole lines that fit are returned.
String? readCrashLog(String? path, {int? maxBytes}) {
  if (path == null) return null;
  try {
    final file = File(path);
    if (!file.existsSync()) return null;
    final length = file.lengthSync();
    if (maxBytes == null || length <= maxBytes) {
      final content = file.readAsStringSync();
      return content.isEmpty ? null : content;
    }
    final raf = file.openSync();
    try {
      raf.setPositionSync(length - maxBytes);
      final bytes = raf.readSync(maxBytes);
      // Drop the partial first line so the tail starts on an entry.
      final nl = bytes.indexOf(0x0A);
      final start = nl != -1 && nl + 1 < bytes.length ? nl + 1 : 0;
      final content = utf8.decode(bytes.sublist(start), allowMalformed: true);
      return content.isEmpty ? null : content;
    } finally {
      raf.closeSync();
    }
  } catch (_) {
    return null;
  }
}

/// Delete the log; no-op for a missing path/file and never throws.
void clearCrashLog(String? path) {
  if (path == null) return;
  try {
    final file = File(path);
    if (file.existsSync()) file.deleteSync();
  } catch (_) {}
}

/// Whether detailed diagnostics are on: a marker beside the log, so every
/// isolate that opens the log reads the same choice. Never throws.
bool detailedCrashLogEnabled(String? path) {
  if (path == null) return false;
  try {
    return File('$path.detailed').existsSync();
  } catch (_) {
    return false;
  }
}

/// Turns detailed diagnostics on or off; clearing the log keeps the choice.
void setDetailedCrashLog(String? path, bool enabled) {
  if (path == null) return;
  try {
    final marker = File('$path.detailed');
    if (enabled) {
      marker.writeAsStringSync('', flush: true);
    } else if (marker.existsSync()) {
      marker.deleteSync();
    }
  } catch (_) {}
}

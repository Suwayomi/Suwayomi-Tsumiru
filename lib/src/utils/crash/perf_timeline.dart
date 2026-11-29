// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'diagnostics.dart';

/// Startup timing breadcrumbs: one `perf:` line per milestone, all measured on
/// one monotonic clock started in main(), so launches can be compared offline.
///
/// Line shape: `[iso] perf: boot=<id> t=<ms since main> <event> key=value...`.
/// `boot` groups the lines of one launch; it is the launch's epoch seconds.
class PerfTimeline {
  PerfTimeline._();

  static final Stopwatch _clock = Stopwatch();
  static int _bootId = 0;
  static final Set<String> _once = {};
  static final List<String> _buffer = [];
  static Timer? _windowEnd;
  static Timer? _quiet;
  static var _windowClosed = false;
  static var _requests = 0;
  static var _failedRequests = 0;
  static var _failedMs = 0;
  static var _bytes = 0;
  static var _maxDecodeMs = 0;

  /// Per-request detail and buffering stop this long after launch.
  static const verboseWindow = Duration(seconds: 90);

  /// One line per request is kept only on request; otherwise they are
  /// summed into one `gql-summary` line, so the crash log is not flooded.
  static const verbose = bool.fromEnvironment('TSUMIRU_PERF_VERBOSE');

  /// Lines wait in memory and reach the crash log in one write, so startup
  /// does no synchronous file I/O per milestone.
  static const _maxBuffered = 200;

  /// Starts the launch clock; later calls are ignored.
  static void start({DateTime? now}) {
    if (_clock.isRunning) return;
    _bootId = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    _clock.start();
    _windowEnd = Timer(verboseWindow, endWindow);
  }

  /// Closes the per-request window and writes everything with its summary.
  static void endWindow() {
    _windowClosed = true;
    flush();
  }

  /// Writes buffered lines, and the request summary once the window is over.
  static void flush() {
    if (!_clock.isRunning) return;
    _quiet?.cancel();
    _quiet = null;
    if (!inVerboseWindow) {
      _windowEnd?.cancel();
      _windowEnd = null;
      if (_requests > 0) {
        _buffer.add(
          formatLine('gql-summary', {
            'requests': _requests,
            'failed': _failedRequests,
            'failedMs': _failedMs,
            'bytes': _bytes,
            'maxDecodeMs': _maxDecodeMs,
          }),
        );
        _requests = 0;
      }
    }
    if (_buffer.isEmpty) return;
    final lines = _buffer.join();
    _buffer.clear();
    recordDiagnostic(lines);
  }

  /// Counts one GraphQL operation; its own line is kept only when [verbose].
  static void recordRequest(Map<String, Object?> fields, {required bool ok}) {
    if (!inVerboseWindow) return;
    _requests++;
    if (!ok) {
      _failedRequests++;
      _failedMs += (fields['ms'] as int?) ?? 0;
    }
    if (verbose) record('gql', fields);
  }

  /// Counts one response body; its own line is kept only when [verbose].
  static void recordResponse(Map<String, Object?> fields) {
    if (!inVerboseWindow) return;
    _bytes += (fields['bytes'] as int?) ?? 0;
    final decodeMs = (fields['decodeMs'] as int?) ?? 0;
    if (decodeMs > _maxDecodeMs) _maxDecodeMs = decodeMs;
    if (verbose) record('gql-body', fields);
  }

  static int get elapsedMs => _clock.elapsedMilliseconds;

  static bool get inVerboseWindow =>
      _clock.isRunning && !_windowClosed && _clock.elapsed < verboseWindow;

  static void record(String event, [Map<String, Object?> fields = const {}]) {
    if (!_clock.isRunning) return;
    final line = formatLine(event, fields);
    // After the window, milestones are rare and go straight to the log.
    if (!inVerboseWindow) {
      recordDiagnostic(line);
      return;
    }
    _buffer.add(line);
    if (_buffer.length >= _maxBuffered) {
      flush();
      return;
    }
    // One write per burst, once startup has gone quiet for a moment.
    _quiet?.cancel();
    _quiet = Timer(const Duration(seconds: 2), flush);
  }

  /// Records [event] the first time [key] is seen in this launch.
  static void recordOnce(
    String key,
    String event, [
    Map<String, Object?> fields = const {},
  ]) {
    if (!_clock.isRunning || !_once.add(key)) return;
    record(event, fields);
  }

  /// Records [event] after the next frame paints, the first time [key] is seen.
  static void recordAfterFrameOnce(
    String key,
    String event, [
    Map<String, Object?> fields = const {},
    void Function()? then,
  ]) {
    if (!_clock.isRunning || !_once.add(key)) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      record(event, fields);
      then?.call();
    });
  }

  /// Forgets [key] so the next [recordOnce]/[recordAfterFrameOnce] fires again.
  static void forget(String key) => _once.remove(key);

  @visibleForTesting
  static String formatLine(String event, Map<String, Object?> fields) {
    final buffer = StringBuffer(
      '[${DateTime.now().toIso8601String()}] perf: '
      'boot=$_bootId t=$elapsedMs $event',
    );
    for (final entry in fields.entries) {
      if (entry.value == null) continue;
      buffer.write(' ${entry.key}=${entry.value}');
    }
    buffer.write('\n');
    return buffer.toString();
  }

  /// Counts slow frames for [window] after the first call, once per launch.
  static void watchJankOnce({Duration window = const Duration(seconds: 5)}) {
    if (!_clock.isRunning || !_once.add('jank-watch')) return;
    final startedAt = elapsedMs;
    var frames = 0;
    var slow = 0;
    var worstMs = 0;
    late final TimingsCallback callback;
    callback = (List<FrameTiming> timings) {
      for (final timing in timings) {
        frames++;
        final ms = timing.totalSpan.inMilliseconds;
        if (ms > 32) slow++;
        if (ms > worstMs) worstMs = ms;
      }
      if (elapsedMs - startedAt >= window.inMilliseconds) {
        SchedulerBinding.instance.removeTimingsCallback(callback);
        record('jank', {
          'windowMs': window.inMilliseconds,
          'frames': frames,
          'over32ms': slow,
          'worstMs': worstMs,
        });
      }
    };
    SchedulerBinding.instance.addTimingsCallback(callback);
  }

  @visibleForTesting
  static void resetForTest() {
    _clock
      ..stop()
      ..reset();
    _once.clear();
    _bootId = 0;
    _buffer.clear();
    _windowEnd?.cancel();
    _windowEnd = null;
    _quiet?.cancel();
    _quiet = null;
    _windowClosed = false;
    _requests = 0;
    _failedRequests = 0;
    _failedMs = 0;
    _bytes = 0;
    _maxDecodeMs = 0;
  }
}

/// Reads the GraphQL operation name from a request body without decoding it.
String? graphQlOperationName(String body) {
  final named = RegExp(r'"operationName"\s*:\s*"(\w+)"').firstMatch(body);
  if (named != null) return named.group(1);
  final inline = RegExp(
    r'(?:query|mutation|subscription)\s+(\w+)',
  ).firstMatch(body);
  return inline?.group(1);
}

// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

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

  /// Per-request lines are only written this long after launch.
  static const verboseWindow = Duration(seconds: 90);

  /// Starts the launch clock; later calls are ignored.
  static void start({DateTime? now}) {
    if (_clock.isRunning) return;
    _bootId = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    _clock.start();
  }

  static int get elapsedMs => _clock.elapsedMilliseconds;

  static bool get inVerboseWindow =>
      _clock.isRunning && _clock.elapsed < verboseWindow;

  static void record(String event, [Map<String, Object?> fields = const {}]) {
    if (!_clock.isRunning) return;
    recordDiagnostic(formatLine(event, fields));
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

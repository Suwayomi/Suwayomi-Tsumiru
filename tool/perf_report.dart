// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// Summarises the `perf:` lines of one or more crash logs, one column per log.
//
//   dart run tool/perf_report.dart before=base.log after=fix.log
//
// Pull a log with:
//   adb exec-out run-as io.github.aaronbamblett.tsumiru.dev \
//     cat files/logs/crash.log > base.log
//
// Each launch (`boot=` id) becomes one sample; a column shows the median and
// the worst sample over every launch in that log. Repeat one scenario per log.

import 'dart:io';

final _line = RegExp(r'perf: boot=(\d+) t=(\d+) (\S+)(.*)$');
final _field = RegExp(r'(\w+)=(\S+)');

class _Event {
  _Event(this.t, this.name, this.fields);
  final int t;
  final String name;
  final Map<String, String> fields;
  int? n(String key) => int.tryParse(fields[key] ?? '');
}

/// One metric per launch; null when the launch never reached it.
typedef _Metric = num? Function(List<_Event> events);

_Event? _first(List<_Event> e, String name, [bool Function(_Event)? where]) {
  for (final event in e) {
    if (event.name == name && (where == null || where(event))) return event;
  }
  return null;
}

Iterable<_Event> _all(List<_Event> e, String name) =>
    e.where((event) => event.name == name);

final Map<String, _Metric> _metrics = {
  'first frame (t ms)': (e) => _first(e, 'first-frame')?.t,
  'library content frame (t ms)': (e) => _first(e, 'library-content-frame')?.t,
  'library first data (fetch ms)': (e) =>
      _first(e, 'library-data', (x) => x.fields['result'] == 'ok')?.n('ms'),
  'library first data source=cache (0/1)': (e) {
    final first = _first(e, 'library-data', (x) => x.fields['result'] == 'ok');
    if (first == null) return null;
    return first.fields['source'] == 'server' ? 0 : 1;
  },
  'library fetches started': (e) => _all(e, 'library-fetch-start').length,
  'library fetches discarded': (e) => _all(
    e,
    'library-data',
  ).where((x) => x.fields['result'] == 'discarded').length,
  'library server responses': (e) => _all(e, 'library-data')
      .where(
        (x) => x.fields['result'] == 'ok' && x.fields['source'] == 'server',
      )
      .length,
  'categories ready (t ms)': (e) => _first(e, 'categories-ready')?.t,
  'categories wait on default id (ms)': (e) =>
      _first(e, 'categories-ready')?.n('defaultWaitMs'),
  'endpoint final (t ms)': (e) {
    final all = _all(e, 'endpoint').toList();
    return all.isEmpty ? null : all.last.t;
  },
  'endpoint switches': (e) =>
      _all(e, 'endpoint').where((x) => x.fields['switched'] == 'yes').length,
  'endpoint switch cost (ms, max)': (e) {
    final costs = _all(e, 'endpoint').map((x) => x.n('switchMs')).nonNulls;
    return costs.isEmpty ? null : costs.reduce((a, b) => a > b ? a : b);
  },
  'endpoint refresh skipped (in-flight)': (e) =>
      _all(e, 'endpoint-skip').length,
  // Detail lines exist only in TSUMIRU_PERF_VERBOSE builds; otherwise the
  // 90 s gql-summary line carries the totals.
  'gql failed time (ms; verbose: before content)': (e) {
    final summary = _first(e, 'gql-summary');
    if (_all(e, 'gql').isEmpty) return summary?.n('failedMs');
    final content = _first(e, 'library-content-frame')?.t;
    return _all(e, 'gql')
        .where(
          (x) =>
              x.fields['result']?.startsWith('error') == true &&
              (content == null || x.t <= content),
        )
        .fold<int>(0, (sum, x) => sum + (x.n('ms') ?? 0));
  },
  'gql requests (first 90 s)': (e) => _all(e, 'gql').isEmpty
      ? _first(e, 'gql-summary')?.n('requests')
      : _all(e, 'gql').length,
  'gql bytes (first 90 s, KB)': (e) {
    final bytes = _all(e, 'gql-body').isEmpty
        ? _first(e, 'gql-summary')?.n('bytes')
        : _all(
            e,
            'gql-body',
          ).fold<int>(0, (sum, x) => sum + (x.n('bytes') ?? 0));
    return bytes == null ? null : bytes ~/ 1024;
  },
  'gql max decode on UI isolate (ms)': (e) {
    final all = _all(e, 'gql-body').map((x) => x.n('decodeMs')).nonNulls;
    if (all.isEmpty) return _first(e, 'gql-summary')?.n('maxDecodeMs');
    return all.reduce((a, b) => a > b ? a : b);
  },
  'library sync after fetch (ms)': (e) =>
      _first(e, 'library-sync-done')?.n('ms'),
  'library covers warmed (ms)': (e) =>
      _first(e, 'library-covers-warmed')?.n('ms'),
  'jank frames >32ms (5 s after content)': (e) =>
      _first(e, 'jank')?.n('over32ms'),
  'jank worst frame (ms)': (e) => _first(e, 'jank')?.n('worstMs'),
  'updates content after open (ms)': (e) =>
      _first(e, 'updates-content-frame')?.n('sinceOpenMs'),
  'updates page 0 (ms)': (e) =>
      _first(e, 'updates-page', (x) => x.fields['page'] == '0')?.n('ms'),
};

Map<String, List<_Event>> _readBoots(String path) {
  final boots = <String, List<_Event>>{};
  for (final raw in File(path).readAsLinesSync()) {
    final match = _line.firstMatch(raw);
    if (match == null) continue;
    final fields = {
      for (final f in _field.allMatches(match.group(4)!))
        f.group(1)!: f.group(2)!,
    };
    boots
        .putIfAbsent(match.group(1)!, () => [])
        .add(_Event(int.parse(match.group(2)!), match.group(3)!, fields));
  }
  return boots;
}

String _summary(List<num> values) {
  if (values.isEmpty) return '-';
  final sorted = [...values]..sort();
  final mid = sorted.length ~/ 2;
  final median = sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) / 2;
  String fmt(num v) => v is int || v == v.roundToDouble()
      ? v.round().toString()
      : v.toStringAsFixed(1);
  return '${fmt(median)} / ${fmt(sorted.last)}';
}

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln('usage: dart run tool/perf_report.dart label=crash.log ...');
    exit(64);
  }
  final columns = <String, Map<String, List<_Event>>>{};
  for (final arg in args) {
    final split = arg.indexOf('=');
    final label = split > 0 ? arg.substring(0, split) : arg;
    final path = split > 0 ? arg.substring(split + 1) : arg;
    columns[label] = _readBoots(path);
  }

  final header = ['metric (median / worst)', ...columns.keys];
  final rows = <List<String>>[
    ['launches', ...columns.values.map((b) => '${b.length}')],
    for (final metric in _metrics.entries)
      [
        metric.key,
        for (final boots in columns.values)
          _summary(boots.values.map(metric.value).nonNulls.toList()),
      ],
  ];
  final widths = [
    for (var i = 0; i < header.length; i++)
      [header, ...rows].map((r) => r[i].length).reduce((a, b) => a > b ? a : b),
  ];
  String render(List<String> row) => [
    for (var i = 0; i < row.length; i++)
      i == 0 ? row[i].padRight(widths[i]) : row[i].padLeft(widths[i]),
  ].join(' | ');
  stdout.writeln(render(header));
  stdout.writeln(widths.map((w) => '-' * w).join('-|-'));
  rows.map(render).forEach(stdout.writeln);
}

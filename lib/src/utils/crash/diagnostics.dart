// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

/// Shared crash-log sink; callers cannot await the log path resolved at startup.
typedef DiagnosticSink = void Function(String line);

DiagnosticSink? _sink;

void setDiagnosticSink(DiagnosticSink? sink) => _sink = sink;

void recordDiagnostic(String line) => _sink?.call(line);

bool _detailed = false;

/// Whether [recordDetail] lines reach the sink. Each isolate sets it from the
/// crash-log marker when it installs its sink.
bool get detailedDiagnostics => _detailed;

void setDetailedDiagnostics(bool enabled) => _detailed = enabled;

/// Timings and fine-grained traces, kept only while detailed diagnostics are
/// on; [recordDiagnostic] is for what a bug report always needs.
void recordDetail(String line) {
  if (_detailed) _sink?.call(line);
}

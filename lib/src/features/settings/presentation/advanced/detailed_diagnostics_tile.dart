// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../utils/crash/crash_log.dart';
import '../../../../utils/crash/diagnostics.dart';
import '../../../../utils/extensions/custom_extensions.dart';

/// Adds timings and traces to the debug log; background work picks the
/// choice up on its next start.
class DetailedDiagnosticsTile extends HookWidget {
  const DetailedDiagnosticsTile({super.key});

  @override
  Widget build(BuildContext context) {
    final enabled = useState(detailedDiagnostics);
    return SwitchListTile(
      title: Text(context.l10n.detailedDiagnostics),
      subtitle: Text(context.l10n.detailedDiagnosticsSubtitle),
      value: enabled.value,
      onChanged: (value) async {
        enabled.value = value;
        setDetailedCrashLog(await initCrashLog(), value);
        setDetailedDiagnostics(value);
        recordDiagnostic(
          '[${DateTime.now().toIso8601String()}] diagnostics: '
          'detailed=${value ? 'on' : 'off'}\n',
        );
      },
    );
  }
}

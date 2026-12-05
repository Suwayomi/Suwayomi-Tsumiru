import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../onboarding/data/server_resolver.dart';

final hostedWebProvider = Provider<bool>((ref) => false);

class HostedWebProbeResult extends Notifier<HostedProbeResult> {
  HostedWebProbeResult([this._initial = HostedProbeResult.unknown]);

  final HostedProbeResult _initial;

  @override
  HostedProbeResult build() => _initial;

  void update(HostedProbeResult value) => state = value;
}

final hostedWebProbeResultProvider =
    NotifierProvider<HostedWebProbeResult, HostedProbeResult>(
      HostedWebProbeResult.new,
    );

bool isTsumiruTag(String? tag) =>
    tag != null && RegExp(r'^v\d+\.\d+\.\d+').hasMatch(tag);

bool installedTsumiruDiffers(String? tag, String running, {String? flavor}) {
  if (flavor != null && flavor != 'TSUMIRU') return false;
  if (!isTsumiruTag(tag) || running.isEmpty) return false;
  final current = running.startsWith('v') ? running : 'v$running';
  return tag != current;
}

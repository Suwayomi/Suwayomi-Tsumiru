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

bool installedTsumiruDiffers(String? tag, String version, {String? flavor}) {
  if (flavor != null && flavor != 'TSUMIRU') return false;
  return isTsumiruTag(tag) && tag != 'v$version';
}

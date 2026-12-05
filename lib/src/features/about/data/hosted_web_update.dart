import 'package:hooks_riverpod/hooks_riverpod.dart';

final hostedWebProvider = Provider<bool>((ref) => false);

bool isTsumiruTag(String? tag) =>
    tag != null && RegExp(r'^v\d+\.\d+\.\d+').hasMatch(tag);

bool installedTsumiruDiffers(String? tag, String version, {String? flavor}) {
  if (flavor != null && flavor != 'TSUMIRU') return false;
  return isTsumiruTag(tag) && tag != 'v$version';
}

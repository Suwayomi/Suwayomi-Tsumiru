import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../global_providers/global_providers.dart';
import '../../offline/data/offline_server_identity.dart';
import '../../settings/presentation/server/widget/client/server_port_tile/server_port_tile.dart';
import '../../settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';

final signedOutProvider = NotifierProvider<SignedOut, bool>(SignedOut.new);

class SignedOut extends Notifier<bool> {
  late String _key;

  @override
  bool build() {
    _key =
        'auth.signedOut/${serverAddress(baseUrl: ref.watch(serverExternalUrlProvider), port: ref.watch(serverPortProvider), addPort: ref.watch(serverPortToggleProvider) ?? false)}';
    return ref.watch(sharedPreferencesProvider).getBool(_key) ?? false;
  }

  Future<void> set(bool value) async {
    await ref.read(sharedPreferencesProvider).setBool(_key, value);
    if (ref.mounted) state = value;
  }
}

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../global_providers/global_providers.dart';
import '../../local_server/data/local_server_controller.dart';

const kLocalSignedOutPrefKey = 'local.auth.signedOut';

final signedOutProvider = NotifierProvider<SignedOut, bool>(SignedOut.new);

class SignedOut extends Notifier<bool> {
  late String _key;

  @override
  bool build() {
    final local = ref.watch(localServerEnabledProvider);
    _key = local ? kLocalSignedOutPrefKey : 'auth.signedOut';
    return ref.watch(sharedPreferencesProvider).getBool(_key) ?? false;
  }

  Future<void> set(bool value) async {
    await ref.read(sharedPreferencesProvider).setBool(_key, value);
    if (ref.mounted) state = value;
  }
}

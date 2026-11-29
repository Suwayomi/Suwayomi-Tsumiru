import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/about/data/about_repository.dart';
import 'package:tsumiru/src/features/about/presentation/about/controllers/about_controller.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'checkUpdate survives the provider being disposed after a read',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          packageInfoProvider.overrideWithValue(
            PackageInfo(
              appName: 'Tsumiru',
              packageName: 'test',
              version: '1.0.0',
              buildNumber: '1',
            ),
          ),
          graphQlClientProvider.overrideWithValue(
            GraphQLClient(
              link: Link.function((request, [forward]) => const Stream.empty()),
              cache: GraphQLCache(),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      // The navigation shell reads the repository once, with no listener.
      final repository = container.read(aboutRepositoryProvider);
      await Future<void>.delayed(Duration.zero);

      final result = await http.runWithClient(
        repository.checkUpdate,
        () => MockClient(
          (request) async => http.Response('{"tag_name":"v1.0.0"}', 200),
        ),
      );
      expect(result.hasError, isFalse);
    },
  );
}

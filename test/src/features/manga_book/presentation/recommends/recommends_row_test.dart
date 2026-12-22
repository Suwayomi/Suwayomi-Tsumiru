
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/app_theme.dart';
import 'package:tsumiru/src/features/account/domain/account_binding.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/manga_book/data/recommendations/recommendation_provider.dart';
import 'package:tsumiru/src/features/manga_book/data/recommendations/recommendation_repository.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/widgets/recommends_row.dart';
import 'package:tsumiru/src/features/offline/data/server_reachability.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/theme/app_theme_builder.dart';

const _one = Recommendation(title: 'First result', category: 'test');
const _two = Recommendation(title: 'Later result', category: 'test');
final _results = NotifierProvider<_Results, AsyncValue<List<Recommendation>>>(
  _Results.new,
);

class _Results extends Notifier<AsyncValue<List<Recommendation>>> {
  @override
  AsyncValue<List<Recommendation>> build() => const AsyncLoading();
  void set(AsyncValue<List<Recommendation>> value) => state = value;
}

final _lookupIds = NotifierProvider<_LookupIds, Map<String, String>>(
  _LookupIds.new,
);

class _LookupIds extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const {'mangaupdates': '1', 'anilist': '7'};
  void set(Map<String, String> value) => state = value;
}

class _Auth extends AuthCredentialsStore {
  @override
  Future<AuthCredentialsState> build() async =>
      const AuthCredentialsState.empty();
  void switchAccount() => state = const AsyncData(
    AuthCredentialsState(
      sessionEpoch: 1,
      accountBinding: AccountBinding(
        address: 'https://one',
        userId: 2,
        username: 'second',
        catalogId: 'second',
      ),
    ),
  );
}

class _Server extends ServerUrl {
  @override
  String? build() => 'https://one';
  void switchServer() => state = 'https://two';
}

class _FetchProvider extends RecommendationProvider {
  _FetchProvider(this.load);
  final Future<List<Recommendation>> Function(RecommendationContext) load;
  @override
  String get name => 'Test service';
  @override
  String get category => 'test';
  @override
  Future<List<Recommendation>> fetch(RecommendationContext context) =>
      load(context);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/inter/Inter-Regular.ttf'));
    await loader.load();
  });
  late ProviderContainer container;
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });
  Future<void> pump(
    WidgetTester tester, {
    Future<List<Recommendation>> Function()? fetch,
    Future<List<Recommendation>> Function(RecommendationContext)? lookupFetch,
    ValueNotifier<int>? manga,
    double scale = 1,
    VoidCallback? onSetup,
    bool offline = false,
  }) async {
    final client = http.Client();
    addTearDown(client.close);
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authCredentialsStoreProvider.overrideWith(_Auth.new),
        serverUrlProvider.overrideWith(_Server.new),
        for (final id in [1, 2])
          recommendationSetupProvider(id).overrideWith((ref) async {
            onSetup?.call();
            return (
              ctx: RecommendationContext(
                title: 'Example',
                remoteIdByTracker: ref.watch(_lookupIds),
                sourceName: '',
                mangaUrl: null,
                client: client,
              ),
              providers: [
                if (fetch != null) _FetchProvider((_) => fetch()),
                if (lookupFetch != null) _FetchProvider(lookupFetch),
              ],
            );
          }),
        if (fetch == null && lookupFetch == null)
          mangaRecommendationsProvider(
            1,
          ).overrideWith((ref) => ref.watch(_results)),
        mangaRecommendationsProvider(
          2,
        ).overrideWith((ref) => ref.watch(_results)),
      ],
    );
    addTearDown(container.dispose);
    if (offline) container.read(serverUnreachableProvider.notifier).set(true);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(
            theme: AppTheme.indigoNight,
            brightness: Brightness.dark,
            customSeed: const Color(0xFF7C7BFF),
            amoled: false,
          ),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: manga == null
              ? const Scaffold(body: RecommendsRow(mangaId: 1))
              : ValueListenableBuilder<int>(
                  valueListenable: manga,
                  builder: (context, id, child) =>
                      Scaffold(body: RecommendsRow(mangaId: id)),
                ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  for (final account in [false, true]) {
    testWidgets('switching ${account ? 'account' : 'server'} does not show the old suggestions', (
      tester,
    ) async {
      await pump(tester);
      container.read(_results.notifier).set(const AsyncData([_one]));
      await tester.pump();
      container.read(_results.notifier).set(const AsyncData([_two]));
      if (account) {
        (container.read(authCredentialsStoreProvider.notifier) as _Auth)
            .switchAccount();
      } else {
        (container.read(serverUrlProvider.notifier) as _Server).switchServer();
      }
      await tester.pump();
      expect(find.text('Later result'), findsOneWidget);
      expect(find.text('First result'), findsNothing);
    });
  }

}

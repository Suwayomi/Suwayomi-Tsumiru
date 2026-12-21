import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/app_distribution.dart';
import 'package:tsumiru/src/features/about/data/about_repository.dart';
import 'package:tsumiru/src/features/about/data/app_update.dart';
import 'package:tsumiru/src/features/about/data/hosted_web_update.dart';
import 'package:tsumiru/src/features/about/data/macos_app_updater.dart';
import 'package:tsumiru/src/features/about/presentation/about/about_screen.dart';
import 'package:tsumiru/src/features/about/presentation/about/controllers/about_controller.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/platform/platform_runtime.dart';

const _channel = MethodChannel('tsumiru/sparkle_updater');

class _CannedAboutRepository extends AboutRepository {
  _CannedAboutRepository({required super.client, required super.packageInfo});

  int calls = 0;

  @override
  Future<AsyncValue<AppUpdateInfo?>> checkUpdate() async {
    calls++;
    return AsyncData(AppUpdateInfo(version: Version(9, 0, 0)));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late bool nativeHandled;
  late int nativeChecks;

  setUp(() {
    nativeHandled = true;
    nativeChecks = 0;
    debugMacOSOverride = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          return switch (call.method) {
            'initialize' => true,
            'checkForUpdates' => () {
              nativeChecks++;
              return nativeHandled;
            }(),
            'setAutomaticChecks' => null,
            _ => throw MissingPluginException(),
          };
        });
    addTearDown(() {
      debugMacOSOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null);
    });
  });

  Future<void> tapCheckForUpdates(WidgetTester tester) async {
    final label = AppLocalizations.of(
      tester.element(find.byType(AboutScreen)),
    )!.checkForUpdates;
    final tile = find.text(label);
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
  }

  Future<_CannedAboutRepository> pumpAbout(
    WidgetTester tester,
    MacOSAppUpdater updater,
  ) async {
    SharedPreferences.setMockInitialValues(const {});
    final prefs = await SharedPreferences.getInstance();
    final packageInfo = PackageInfo(
      appName: 'Tsumiru',
      packageName: 'test',
      version: '1.0.0',
      buildNumber: '1',
    );
    final repository = _CannedAboutRepository(
      client: GraphQLClient(
        link: Link.function(
          (request, [forward]) => const Stream.empty(),
        ),
        cache: GraphQLCache(),
      ),
      packageInfo: packageInfo,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          packageInfoProvider.overrideWithValue(packageInfo),
          sharedPreferencesProvider.overrideWithValue(prefs),
          aboutProvider.overrideWith((ref) async => null),
          aboutWebUIProvider.overrideWith((ref) async => null),
          aboutRepositoryProvider.overrideWithValue(repository),
          hostedWebProvider.overrideWithValue(false),
          macOSAppUpdaterProvider.overrideWithValue(updater),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AboutScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return repository;
  }

  testWidgets(
    'About check uses the native updater when available, GitHub otherwise',
    (tester) async {
      final updater = MacOSAppUpdater();
      expect(await updater.initialize(), isTrue);
      final repository = await pumpAbout(tester, updater);

      await tapCheckForUpdates(tester);
      expect(nativeChecks, 1);
      expect(repository.calls, 0);
      expect(find.byType(AlertDialog), findsNothing);

      nativeHandled = false;
      await tapCheckForUpdates(tester);
      expect(nativeChecks, 2);
      expect(updater.isAvailable, isFalse);
      expect(repository.calls, 1);
      expect(find.textContaining('v9.0.0'), findsWidgets);
      expect(find.byType(AlertDialog), findsOneWidget);
    },
    skip: isGooglePlayBuild,
  );
}

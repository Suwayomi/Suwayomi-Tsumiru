import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/account/data/account_providers.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';
import 'package:tsumiru/src/features/offline/data/background/background_endpoint.dart';
import 'package:tsumiru/src/features/offline/data/other_server_at_address.dart';
import 'package:tsumiru/src/features/offline/data/server_reachability.dart';
import 'package:tsumiru/src/features/offline/presentation/other_server_banner.dart';
import 'package:tsumiru/src/features/offline/presentation/server_unreachable_banner.dart';
import 'package:tsumiru/src/features/settings/controller/server_controller.dart';
import 'package:tsumiru/src/features/settings/domain/settings/settings.dart';
import 'package:tsumiru/src/features/settings/presentation/server/server_sign_in_screen.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/network/endpoint_selection.dart';
import 'package:tsumiru/src/utils/network/server_instance_lock.dart';
import 'package:tsumiru/src/utils/network/server_instance_pin.dart';
import 'package:tsumiru/src/utils/platform/web_auth_mode.dart';
import 'package:tsumiru/src/widgets/server_unreachable_view.dart';

const _url = 'http://192.168.1.10:4567';
final _l10n = lookupAppLocalizations(const Locale('en'));

class _RefusedSettings extends Settings {
  static bool refused = true;

  @override
  Future<SettingsDto?> build() async =>
      refused ? throw http.ClientException('Another Suwayomi server') : null;
}

/// The binding's own answers 400 to every request.
class _RealHttp extends HttpOverrides {}

/// Shows [banner] while another server answers at the address.
Future<({ProviderContainer container, SharedPreferences preferences})> _pump(
  WidgetTester tester,
  Widget banner, {
  String external = _url,
  String? lan,
  bool web = false,
}) async {
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({
    'serverUrl': external,
    'serverExternalUrl': external,
    'serverLanUrl': ?lan,
    'serverPortToggle': false,
  });
  final preferences = await SharedPreferences.getInstance();
  await pinServerInstanceId(preferences, external, 'server-a');
  final lock = ServerInstanceLock.instance
    ..configure(preferences: preferences)
    ..record(_url, const ServerProbe(confirmed: true, instanceId: 'server-b'));
  addTearDown(lock.reset);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      isWebProvider.overrideWithValue(web),
      settledAccountAccessProvider.overrideWithValue(
        AccountAccess(capability: AccountCapability.unsupported),
      ),
      settingsProvider.overrideWith(_RefusedSettings.new),
    ],
  );
  addTearDown(container.dispose);
  container.read(serverUnreachableProvider.notifier).set(true);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(body: banner),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (container: container, preferences: preferences);
}

void main() {
  testWidgets(
    'the unreachable banner names another server, until ours is back',
    (tester) async {
      var retries = 0;
      final (:container, preferences: _) = await _pump(
        tester,
        ServerUnreachableBanner(onRetry: () => retries++),
      );
      expect(find.text(_l10n.otherServerAtAddress), findsOneWidget);
      expect(find.text(_l10n.serverUnreachableTitle), findsNothing);
      // The device is probably on another network: accepting is not offered here
      expect(find.text(_l10n.otherServerUse), findsNothing);

      await tester.tap(find.text(_l10n.refresh));
      expect(retries, 1);
      expect(container.read(serverUnreachableProvider), isFalse);

      ServerInstanceLock.instance.record(
        _url,
        const ServerProbe(confirmed: true, instanceId: 'server-a'),
      );
      await tester.pumpAndSettle();
      expect(find.text(_l10n.otherServerAtAddress), findsNothing);
    },
  );

  testWidgets('offline, the banner gives way to the unreachable one', (
    tester,
  ) async {
    await _pump(tester, const ServerUnreachableBanner());
    expect(find.text(_l10n.otherServerAtAddress), findsOneWidget);

    // The test binding answers every request with a plain 400.
    ServerInstanceLock.instance.networkChanged();
    await tester.pumpAndSettle();
    expect(find.text(_l10n.otherServerAtAddress), findsNothing);
    expect(find.text(_l10n.serverUnreachableTitle), findsOneWidget);
  });

  testWidgets('another server at the LAN address shows only once nothing '
      'answers outside', (tester) async {
    const external = 'https://server.example';
    final (:container, preferences: _) = await _pump(
      tester,
      const OtherServerBanner(canAccept: true),
      external: external,
      lan: _url,
    );
    expect(find.text(_l10n.otherServerUse), findsOneWidget);

    container.read(serverUnreachableProvider.notifier).set(false);
    await tester.pumpAndSettle();
    expect(find.text(_l10n.otherServerAtAddress), findsNothing);
  });

  testWidgets('Refresh notices the server is back outside', (tester) async {
    final server = (await tester.runAsync(() async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((request) async {
        await request.drain<void>();
        request.response.write(
          '{"data":{"aboutServer":{"name":"Suwayomi-Server",'
          '"instanceId":"server-a"}}}',
        );
        await request.response.close();
      });
      return server;
    }))!;
    addTearDown(() => server.close(force: true));
    final (:container, preferences: _) = await _pump(
      tester,
      const OtherServerBanner(canAccept: true),
      external: 'http://127.0.0.1:${server.port}',
      lan: _url,
    );
    expect(find.text(_l10n.otherServerAtAddress), findsOneWidget);

    await tester.runAsync(
      () => HttpOverrides.runWithHttpOverrides(
        container.read(otherServerAtAddressProvider.notifier).checkAgain,
        _RealHttp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(container.read(serverUnreachableProvider), isFalse);
    expect(find.text(_l10n.otherServerAtAddress), findsNothing);
  });

  testWidgets('the web, which withholds nothing, never says it did', (
    tester,
  ) async {
    await _pump(tester, const OtherServerBanner(), web: true);
    expect(find.text(_l10n.otherServerAtAddress), findsNothing);
  });

  testWidgets('the sign-in settings name another server that refused them', (
    tester,
  ) async {
    await _pump(tester, const ServerSignInScreen());
    expect(find.text(_l10n.otherServerAtAddress), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('pulling a server settings page down asks again', (tester) async {
    _RefusedSettings.refused = false;
    addTearDown(() => _RefusedSettings.refused = true);
    await _pump(tester, const ServerSignInScreen());
    final lock = ServerInstanceLock.instance..reset();
    await tester.pumpAndSettle();
    var checks = 0;
    final portal = MockClient((_) async {
      checks++;
      return http.Response('', 302);
    });
    Future<void> refused() => expectLater(
      lock.admit(Uri.parse(_url), () => portal),
      throwsA(isA<ServerInstanceRefusedException>()),
    );
    await refused();
    await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    await refused();
    expect(checks, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  test('a background isolate follows the network changes', () async {
    final network = StreamController<List<ConnectivityResult>>();
    addTearDown(network.close);
    followNetworkChanges(changes: network.stream);
    final changed = ServerInstanceLock.instance.networkChanges.first;
    network.add([ConnectivityResult.wifi]);
    await changed.timeout(const Duration(seconds: 1));
  });

  for (final (name, screen) in [
    ('banner', (VoidCallback retry) => ServerUnreachableBanner(onRetry: retry)),
    ('screen', (VoidCallback retry) => ServerUnreachableView(onRetry: retry)),
  ]) {
    testWidgets('Refresh on the unreachable $name asks the address again', (
      tester,
    ) async {
      final lock = ServerInstanceLock.instance;
      var retries = 0;
      await _pump(tester, screen(() => retries++));
      lock.reset();
      await tester.pumpAndSettle();
      var checks = 0;
      final portal = MockClient((_) async {
        checks++;
        return http.Response('', 302);
      });
      Future<void> refused() => expectLater(
        lock.admit(Uri.parse(_url), () => portal),
        throwsA(isA<ServerInstanceRefusedException>()),
      );
      await refused();
      await refused();
      expect(checks, 1);

      await tester.tap(find.text(_l10n.refresh));
      expect(retries, 1);
      await refused();
      expect(checks, 2);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('the connection settings accept it only once confirmed', (
    tester,
  ) async {
    final (container: _, :preferences) = await _pump(
      tester,
      const OtherServerBanner(canAccept: true),
    );
    expect(find.text(_l10n.refresh), findsOneWidget);

    await tester.tap(find.text(_l10n.otherServerUse));
    await tester.pumpAndSettle();
    expect(find.text(_l10n.otherServerConfirmMessage), findsOneWidget);

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(pinnedServerInstanceId(preferences, _url), 'server-a');
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/offline/data/server_reachability.dart';
import 'package:tsumiru/src/features/offline/presentation/server_unreachable_banner.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/network/endpoint_selection.dart';
import 'package:tsumiru/src/utils/network/server_instance_lock.dart';
import 'package:tsumiru/src/utils/network/server_instance_pin.dart';

const _url = 'http://192.168.1.10:4567';

void main() {
  testWidgets('the unreachable banner names another server, until it is ours', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'serverUrl': _url,
      'serverExternalUrl': _url,
      'serverPortToggle': false,
    });
    final preferences = await SharedPreferences.getInstance();
    await pinServerInstanceId(preferences, _url, 'server-a');
    final lock = ServerInstanceLock.instance
      ..configure(preferences: preferences)
      ..record(
        _url,
        const ServerProbe(confirmed: true, instanceId: 'server-b'),
      );
    addTearDown(lock.reset);
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
    );
    addTearDown(container.dispose);
    container.read(serverUnreachableProvider.notifier).set(true);
    var retries = 0;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: ServerUnreachableBanner(onRetry: () => retries++),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.otherServerAtAddress), findsOneWidget);
    expect(find.text(l10n.serverUnreachableTitle), findsNothing);

    await tester.tap(find.text(l10n.otherServerUse));
    await tester.pumpAndSettle();
    expect(find.text(l10n.otherServerConfirmMessage), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(pinnedServerInstanceId(preferences, _url), 'server-a');

    await tester.tap(find.text(l10n.refresh));
    expect(retries, 1);
    expect(container.read(serverUnreachableProvider), isFalse);

    lock.record(
      _url,
      const ServerProbe(confirmed: true, instanceId: 'server-a'),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.otherServerAtAddress), findsNothing);
  });
}

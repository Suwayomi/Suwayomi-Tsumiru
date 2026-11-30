import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/utils/mixin/shared_preferences_client_mixin.dart';

class _JsonPref extends Notifier<Map<String, String>?>
    with SharedPreferenceClientMixin<Map<String, String>> {
  @override
  Map<String, String>? build() => initialize(
    DBKeys.l10n,
    initial: null,
    toJson: (v) => v,
    fromJson: (json) => json is Map<String, dynamic>
        ? json.map((k, v) => MapEntry(k, v.toString()))
        : null,
  );
}

class _StringPref extends Notifier<String?>
    with SharedPreferenceClientMixin<String> {
  @override
  String? build() => initialize(DBKeys.serverUrl);
}

class _IntPref extends Notifier<int?> with SharedPreferenceClientMixin<int> {
  @override
  int? build() => initialize(DBKeys.serverPort);
}

final _jsonPrefProvider = NotifierProvider<_JsonPref, Map<String, String>?>(
  _JsonPref.new,
);
final _stringPrefProvider =
    NotifierProvider.autoDispose<_StringPref, String?>(_StringPref.new);
final _intPrefProvider = NotifierProvider<_IntPref, int?>(_IntPref.new);

void main() {
  test('persists JSON settings and avoids rewriting unchanged values', () async {
    SharedPreferences.setMockInitialValues({
      DBKeys.serverUrl.name: 'http://stored.example',
    });
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);

    container.read(_jsonPrefProvider.notifier).update({'languageCode': 'ja'});
    await Future<void>.delayed(Duration.zero);

    await prefs.reload();
    final fresh = await SharedPreferences.getInstance();
    expect(
      jsonDecode(fresh.getString(DBKeys.l10n.name)!),
      {'languageCode': 'ja'},
    );
    final freshContainer = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(fresh)],
    );
    addTearDown(freshContainer.dispose);
    expect(freshContainer.read(_jsonPrefProvider), {'languageCode': 'ja'});

    expect(container.read(_stringPrefProvider), 'http://stored.example');
    await Future<void>.delayed(Duration.zero);
    expect(container.read(_stringPrefProvider), 'http://stored.example');
    await Future<void>.delayed(Duration.zero);
    expect(prefs.getString(DBKeys.serverUrl.name), 'http://stored.example');

    expect(prefs.containsKey(DBKeys.serverPort.name), isFalse);
    expect(container.read(_intPrefProvider), 4567);
    await Future<void>.delayed(Duration.zero);
    expect(prefs.containsKey(DBKeys.serverPort.name), isTrue);
    expect(prefs.getInt(DBKeys.serverPort.name), 4567);
  });
}

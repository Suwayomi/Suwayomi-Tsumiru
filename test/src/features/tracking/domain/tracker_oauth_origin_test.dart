import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/tracking/domain/tracker_oauth_origin.dart';

void main() {
  test(
    'configured origin strips secrets but preserves path, port, auth and username case',
    () {
      final first = trackerOAuthOrigin(
        mode: AuthType.basic,
        configuredServer:
            'HTTPS://user:password@Example.test:8443/base?token=secret#fragment',
        username: ' Reader ',
      );
      expect(first, '["basic","https://example.test:8443/base","Reader"]');
      expect(first, isNot(contains('password')));
      expect(first, isNot(contains('secret')));
      expect(
        trackerOAuthOrigin(
          mode: AuthType.basic,
          configuredServer: 'https://example.test:8443/base',
          username: 'reader',
        ),
        isNot(first),
      );
    },
  );
}

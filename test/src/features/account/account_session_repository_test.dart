import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:graphql/client.dart';
import 'package:tsumiru/src/features/account/data/account_repository.dart';
import 'package:tsumiru/src/features/account/data/account_session_repository.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';

import 'accountless_server.dart';

class _Replies extends Link {
  _Replies(this.responses, {this.accounts = true});
  final List<Response> responses;
  final operations = <String?>[];

  /// Whether the server has accounts; without, it rejects CurrentAccount.
  final bool accounts;
  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    operations.add(
      request.operation.document.definitions
          .whereType<OperationDefinitionNode>()
          .single
          .name
          ?.value,
    );
    if (!accounts && operations.last == 'CurrentAccount') {
      yield Response(
        response: {},
        errors: [
          for (final message in accountlessServerErrors(
            printNode(request.operation.document),
          ))
            GraphQLError(message: message),
        ],
      );
      return;
    }
    yield responses.removeAt(0);
  }
}

void main() {
  Response data(Map<String, dynamic> value) =>
      Response(response: {}, data: {'__typename': 'Query', ...value});
  Response identity(String id) => data({
    'metas': {
      '__typename': 'MetaTypeConnection',
      'nodes': [
        {
          '__typename': 'GlobalMetaType',
          'key': 'tsumiru_server_instance_id',
          'value': id,
        },
      ],
    },
  });
  final user = {
    '__typename': 'UserType',
    'id': 2,
    'username': 'Canonical',
    'roles': ['USER'],
    'permissions': <String>[],
  };
  test('binds canonical identity, supports legacy validation and refuses '
      'unsafe metadata', () async {
    final canonical = _Replies([
      data({'user': user}),
      identity('user-2-root'),
    ]);
    final result = await AccountSessionRepository(
      GraphQLClient(link: canonical, cache: GraphQLCache()),
    ).resolve(address: 'https://server:443', loginUsername: 'canonical');
    expect(result.userId, 2);
    expect(result.username, 'Canonical');
    expect(result.catalogId, 'user-2-root');
    expect(canonical.operations, ['CurrentAccount', 'OfflineServerIdentity']);

    // Legacy validation uses the shared identity without a current-user query.
    final legacy = _Replies([identity('legacy-root')], accounts: false);
    final legacyResult = await AccountSessionRepository(
      GraphQLClient(link: legacy, cache: GraphQLCache()),
    ).resolve(address: 'https://server:443', loginUsername: 'legacy');
    expect(legacyResult.userId, isNull);
    expect(legacyResult.catalogId, 'legacy-root');
    expect(legacy.operations, ['CurrentAccount', 'OfflineServerIdentity']);

    // Unsafe account metadata cannot become a directory.
    final unsafe = _Replies([
      data({'user': user}),
      identity('../other'),
    ]);
    await expectLater(
      AccountSessionRepository(
        GraphQLClient(link: unsafe, cache: GraphQLCache()),
      ).resolve(address: 'https://server:443', loginUsername: 'reader'),
      throwsArgumentError,
    );
  });

  test(
    'account support and the signed-in account come from one request',
    () async {
      Future<(AccountCapability, int?, String)> check(_Replies link) async {
        final result = await AccountRepository(
          GraphQLClient(link: link, cache: GraphQLCache()),
        ).checkAccount();
        return (result.capability, result.user?.id, link.operations.join());
      }

      expect(
        await check(
          _Replies([
            data({'user': user}),
          ]),
        ),
        (AccountCapability.supported, 2, 'CurrentAccount'),
      );
      // A server without accounts knows neither the user field nor its type.
      expect(await check(_Replies([], accounts: false)), (
        AccountCapability.unsupported,
        null,
        'CurrentAccount',
      ));
      expect(
        await check(
          _Replies([
            Response(
              response: {},
              errors: [const GraphQLError(message: 'Unauthorized')],
            ),
          ]),
        ),
        (AccountCapability.unknown, null, 'CurrentAccount'),
      );
    },
  );
}

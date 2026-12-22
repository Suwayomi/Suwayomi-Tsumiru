import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:graphql/client.dart';
import 'package:tsumiru/src/features/account/data/account_repository.dart';
import 'package:tsumiru/src/features/account/data/account_session_repository.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';

class _Replies extends Link {
  _Replies(this.responses);
  final List<Response> responses;
  final operations = <String?>[];
  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    operations.add(
      request.operation.document.definitions
          .whereType<OperationDefinitionNode>()
          .single
          .name
          ?.value,
    );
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
    final legacy = _Replies([
      Response(
        response: {},
        errors: [
          const GraphQLError(
            message: 'Cannot query field "user" on type "Query".',
            extensions: {'classification': 'ValidationError'},
          ),
        ],
      ),
      identity('legacy-root'),
    ]);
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
      Future<(AccountCapability, int?, String)> check(Response reply) async {
        final link = _Replies([reply]);
        final result = await AccountRepository(
          GraphQLClient(link: link, cache: GraphQLCache()),
        ).checkAccount();
        return (result.capability, result.user?.id, link.operations.join());
      }

      expect(await check(data({'user': user})), (
        AccountCapability.supported,
        2,
        'CurrentAccount',
      ));
      // A server without accounts does not know the user field.
      expect(
        await check(
          Response(
            response: {},
            errors: [
              const GraphQLError(
                message: 'Cannot query field "user" on type "Query".',
                extensions: {'classification': 'ValidationError'},
              ),
            ],
          ),
        ),
        (AccountCapability.unsupported, null, 'CurrentAccount'),
      );
      expect(
        await check(
          Response(
            response: {},
            errors: [const GraphQLError(message: 'Unauthorized')],
          ),
        ),
        (AccountCapability.unknown, null, 'CurrentAccount'),
      );
    },
  );
}

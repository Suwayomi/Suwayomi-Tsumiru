import 'package:graphql/client.dart';

import '../extensions/custom_extensions.dart';

Future<bool> hasGraphQLField(
  GraphQLClient client,
  String type,
  String collection,
  String field,
) async {
  final result = await client.query(
    QueryOptions(
      document: gql(
        'query GraphQLFieldSupport { '
        '__type(name: "$type") { $collection { name } } }',
      ),
      fetchPolicy: FetchPolicy.noCache,
    ),
  );
  if (result.hasException) {
    throw OperationMessageException(result.exception!);
  }
  final fields = result.data?['__type']?[collection] as List<dynamic>?;
  return fields?.any((entry) => entry['name'] == field) ?? false;
}

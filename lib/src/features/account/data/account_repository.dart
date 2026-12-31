import 'package:graphql/client.dart';

import '../../../graphql/__generated__/schema.graphql.dart';
import '../../../utils/crash/diagnostics.dart';
import '../../../utils/crash/redact_tokens.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../domain/account_access.dart';
import 'account_permission.dart';
import 'graphql/__generated__/account.graphql.dart';

class AccountRepository {
  const AccountRepository(this.client, {this.access});

  final AccountAccess Function()? access;

  Future<T> _admin<T>(Future<T> Function() action) async {
    final current = access?.call();
    if (current?.canManageUsers != true) {
      throw const AccountPermissionDenied(Enum$UserPermission.MANAGE_USERS);
    }
    return AccountPermissionGuard(
      () => access!(),
    ).run(Enum$UserPermission.MANAGE_USERS, action);
  }

  final GraphQLClient client;

  Future<({bool registration, bool user, bool codes})>
  creationPermissionCapability() => _admin(() async {
    Future<bool> hasField(String type, String collection, String field) async {
      final result = await client.query(
        QueryOptions(
          document: gql(
            'query AccountPermissionCapability { '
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

    return (
      registration: await hasField(
        'CreateRegistrationCodeInput',
        'inputFields',
        'permissions',
      ),
      user: await hasField('RegisterInput', 'inputFields', 'userPermissions'),
      codes: await hasField('UserCodeType', 'fields', 'permissions'),
    );
  });

  Future<Map<int, List<Enum$UserPermission>?>> codePermissions() =>
      _admin(() async {
        final permissions = await client
            .query$AccountCodePermissions(
              Options$Query$AccountCodePermissions(
                fetchPolicy: FetchPolicy.networkOnly,
              ),
            )
            .getData(
              (data) => {
                for (final code in data.userCodes) code.id: code.permissions,
              },
            );
        if (permissions == null) {
          throw StateError('Missing code permissions response');
        }
        return permissions;
      });

  /// [stillWanted] suppresses obsolete results when an endpoint switch disposes the original client.
  Future<AccountCapability> capability({bool Function()? stillWanted}) async {
    final result = await client.query$AccountCapability();
    final capability = classifyAccountResponse(result);
    if (capability == AccountCapability.unknown &&
        (stillWanted?.call() ?? true)) {
      recordDiagnostic(
        redactTokens(
          '[${DateTime.now().toIso8601String()}] account-capability: unknown '
          '${describeAccountResponse(result)}\n',
        ),
      );
    }
    return capability;
  }

  static Fragment$AccountDto? _account(Query$CurrentAccount$user? user) =>
      user == null ? null : Fragment$AccountDto.fromJson(user.toJson());

  Future<Fragment$AccountDto?> current() =>
      client.query$CurrentAccount().getData((data) => _account(data.user));

  /// Account support and the signed-in account from one `user` query, which
  /// [capability] followed by [current] would ask the server twice.
  /// [stillWanted] as in [capability].
  Future<({AccountCapability capability, Fragment$AccountDto? user})>
  checkAccount({bool Function()? stillWanted}) async {
    final result = await client.query$CurrentAccount();
    final capability = classifyAccountResponse(result);
    if (capability == AccountCapability.unknown &&
        (stillWanted?.call() ?? true)) {
      recordDiagnostic(
        redactTokens(
          '[${DateTime.now().toIso8601String()}] account-capability: unknown '
          '${describeAccountResponse(result)}\n',
        ),
      );
    }
    return (
      capability: capability,
      user: capability == AccountCapability.supported
          ? _account(result.parsedData?.user)
          : null,
    );
  }

  Future<Query$Accounts$users?> users({
    required int first,
    int? after,
    String? search,
  }) => _admin(() => _users(first: first, after: after, search: search));

  Future<Query$Accounts$users?> usersForSignInPreflight({
    required int first,
    int? after,
    required String search,
  }) async {
    final current = access?.call();
    if (current == null || !current.allows(Enum$UserPermission.MANAGE_USERS)) {
      throw const AccountPermissionDenied(Enum$UserPermission.MANAGE_USERS);
    }
    return _users(first: first, after: after, search: search);
  }

  Future<Query$Accounts$users?> _users({
    required int first,
    int? after,
    String? search,
  }) => client
        .query$Accounts(
          Options$Query$Accounts(
            fetchPolicy: FetchPolicy.networkOnly,
            variables: Variables$Query$Accounts(
              first: first,
              after: after,
              filter: search == null || search.trim().isEmpty
                  ? null
                  : Input$UserFilterInput(
                      username: Input$StringFilterInput(
                        includesInsensitive: search.trim(),
                      ),
                    ),
            ),
          ),
        )
        .getData((data) => data.users);

  Future<List<Fragment$AccountCodeDto>?> codes({int? forUserId}) => _admin(
    () => client
        .query$AccountCodes(
          Options$Query$AccountCodes(
            fetchPolicy: FetchPolicy.networkOnly,
            variables: Variables$Query$AccountCodes(forUserId: forUserId),
          ),
        )
        .getData((data) => data.userCodes),
  );

  Future<Fragment$AccountSettingsDto?> settings() =>
      client.query$AccountSettings().getData((data) => data.userSettings);

  Future<void> register(Input$RegisterInput input) => _admin(
    () => client
        .mutate$RegisterAccount(
          Options$Mutation$RegisterAccount(
            fetchPolicy: FetchPolicy.noCache,
            variables: Variables$Mutation$RegisterAccount(input: input),
          ),
        )
        .getData((data) {}),
  );

  Future<Mutation$CreateRegistrationCode$createRegistrationCode?>
  createRegistrationCode(Input$CreateRegistrationCodeInput input) => _admin(
    () => client
        .mutate$CreateRegistrationCode(
          Options$Mutation$CreateRegistrationCode(
            fetchPolicy: FetchPolicy.noCache,
            variables: Variables$Mutation$CreateRegistrationCode(input: input),
          ),
        )
        .getData((data) => data.createRegistrationCode),
  );

  Future<Mutation$RedeemRegistrationCode$redeemRegistrationCode?>
  redeemRegistrationCode(Input$RedeemRegistrationCodeInput input) => client
      .mutate$RedeemRegistrationCode(
        Options$Mutation$RedeemRegistrationCode(
          variables: Variables$Mutation$RedeemRegistrationCode(input: input),
        ),
      )
      .getData((data) => data.redeemRegistrationCode);

  Future<Mutation$CreateRecoveryCode$createRecoveryCode?> createRecoveryCode(
    Input$CreateRecoveryCodeInput input,
  ) => _admin(() {
    if (input.userId == 1) {
      throw const AccountPermissionDenied(Enum$UserPermission.MANAGE_USERS);
    }
    return client
        .mutate$CreateRecoveryCode(
          Options$Mutation$CreateRecoveryCode(
            fetchPolicy: FetchPolicy.noCache,
            variables: Variables$Mutation$CreateRecoveryCode(input: input),
          ),
        )
        .getData((data) => data.createRecoveryCode);
  });

  Future<Mutation$RedeemRecoveryCode$redeemRecoveryCode?> redeemRecoveryCode(
    Input$RedeemRecoveryCodeInput input,
  ) => client
      .mutate$RedeemRecoveryCode(
        Options$Mutation$RedeemRecoveryCode(
          variables: Variables$Mutation$RedeemRecoveryCode(input: input),
        ),
      )
      .getData((data) => data.redeemRecoveryCode);

  Future<void> revokeCode(Input$RevokeUserCodeInput input) => _admin(
    () => client
        .mutate$RevokeAccountCode(
          Options$Mutation$RevokeAccountCode(
            variables: Variables$Mutation$RevokeAccountCode(input: input),
          ),
        )
        .getData((data) {}),
  );

  Future<Fragment$AccountDto?> updateAccount(Input$UpdateUserInput input) =>
      _admin(() {
        if (input.userId == 1 ||
            (input.role != null && access?.call().canEditRoles != true)) {
          throw const AccountPermissionDenied(Enum$UserPermission.MANAGE_USERS);
        }
        return client
            .mutate$UpdateAccount(
              Options$Mutation$UpdateAccount(
                variables: Variables$Mutation$UpdateAccount(input: input),
              ),
            )
            .getData((data) => data.updateUser.user);
      });

  Future<void> setPassword(Input$SetPasswordInput input) => client
      .mutate$SetAccountPassword(
        Options$Mutation$SetAccountPassword(
          variables: Variables$Mutation$SetAccountPassword(input: input),
        ),
      )
      .getData((data) {});

  Future<Fragment$AccountSettingsDto?> setSettings(
    Input$SetUserSettingsInput input,
  ) => client
      .mutate$SetAccountSettings(
        Options$Mutation$SetAccountSettings(
          variables: Variables$Mutation$SetAccountSettings(input: input),
        ),
      )
      .getData((data) => data.setUserSettings.userSettings);

  Future<Fragment$AccountSettingsDto?> resetSettings(
    Input$ResetUserSettingsInput input,
  ) => client
      .mutate$ResetAccountSettings(
        Options$Mutation$ResetAccountSettings(
          variables: Variables$Mutation$ResetAccountSettings(input: input),
        ),
      )
      .getData((data) => data.resetUserSettings.userSettings);
}

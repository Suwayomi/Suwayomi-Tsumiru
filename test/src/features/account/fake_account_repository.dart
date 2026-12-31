import 'package:graphql/client.dart';
import 'package:tsumiru/src/features/account/data/account_repository.dart';
import 'package:tsumiru/src/features/account/data/graphql/__generated__/account.graphql.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';

class FakeAccountRepository extends AccountRepository {
  FakeAccountRepository({
    this.support = AccountCapability.supported,
    this.user,
    this.error,
  }) : super(
         GraphQLClient(
           link: Link.function((request, [forward]) => const Stream.empty()),
           cache: GraphQLCache(),
         ),
       );
  AccountCapability support;
  final Fragment$AccountDto? user;
  final Object? error;
  int probes = 0;
  int currentCalls = 0;

  @override
  Future<AccountCapability> capability({bool Function()? stillWanted}) async {
    probes++;
    return support;
  }

  @override
  Future<({AccountCapability capability, Fragment$AccountDto? user})>
  checkAccount({bool Function()? stillWanted}) async {
    probes++;
    if (support != AccountCapability.supported) {
      return (capability: support, user: null);
    }
    return (capability: support, user: await current());
  }

  @override
  Future<Fragment$AccountDto?> current() async {
    currentCalls++;
    if (error != null) throw error!;
    return user;
  }
}

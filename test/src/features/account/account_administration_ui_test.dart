import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumiru/src/features/account/data/account_providers.dart';
import 'package:tsumiru/src/features/account/data/account_repository.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';
import 'package:tsumiru/src/features/account/presentation/account_admin_dialogs.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';

import 'account_administration_test.dart' show AdminLink, adminAccess;

void main() {
  late AdminLink link;
  late AccountAccess access;
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    bool admin = false,
    bool granted = true,
  }) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    access = adminAccess(admin: admin, granted: granted);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settledAccountAccessProvider.overrideWithValue(access),
          accountRepositoryProvider.overrideWithValue(
            AccountRepository(
              GraphQLClient(link: link, cache: GraphQLCache()),
              access: () => access,
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: child,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() => link = AdminLink());

  testWidgets('the last user manager cannot remove their own access', (
    tester,
  ) async {
    final user = adminAccess(admin: true, granted: false).user!;
    link.respond = (_) => Response(
      response: {},
      data: {
        '__typename': 'Query',
        'users': {
          '__typename': 'UserNodeList',
          'nodes': [user.toJson()],
          'totalCount': 1,
          'pageInfo': {
            '__typename': 'PageInfo',
            'hasNextPage': false,
            'hasPreviousPage': false,
            'startCursor': null,
            'endCursor': null,
          },
        },
      },
    );
    await pump(
      tester,
      Scaffold(body: EditAccountDialog(user: user)),
      admin: true,
      granted: false,
    );
    await tester.tap(find.byType(DropdownButtonFormField<Enum$UserRole>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('User').last);
    await tester.pumpAndSettle();
    expect(
      find.text('At least one account must keep access to manage users.'),
      findsOneWidget,
    );
    expect(
      tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
      isNull,
    );
    expect(
      link.requests.where(
        (request) => request.operation.operationName == 'UpdateAccount',
      ),
      isEmpty,
    );
  });

}

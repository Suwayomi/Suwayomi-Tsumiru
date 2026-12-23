import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumiru/src/features/account/data/account_administration.dart';
import 'package:tsumiru/src/features/account/data/account_providers.dart';
import 'package:tsumiru/src/features/account/data/account_repository.dart';
import 'package:tsumiru/src/features/account/data/graphql/__generated__/account.graphql.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';
import 'package:tsumiru/src/features/account/presentation/account_admin_dialogs.dart';
import 'package:tsumiru/src/features/account/presentation/manage_users_screen.dart';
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
    bool? deletion,
  }) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    access = adminAccess(admin: admin, granted: granted);
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          settledAccountAccessProvider.overrideWithValue(access),
          if (deletion != null)
            accountCreationPermissionsProvider.overrideWith(
              (ref) async => (
                registration: false,
                user: false,
                codes: false,
                deleteUser: deletion,
              ),
            ),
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
        (request) => request.variables['input'] is Map,
      ),
      isEmpty,
    );
  });

  testWidgets('managers delete only accounts they may remove', (tester) async {
    Fragment$AccountDto account(int id, String name, Enum$UserRole role) =>
        Fragment$AccountDto(
          id: id,
          username: name,
          permissions: const [],
          roles: [role],
        );
    final nodes = [
      account(1, 'root', Enum$UserRole.ADMIN),
      account(3, 'manager', Enum$UserRole.USER),
      account(5, 'reader', Enum$UserRole.USER),
      account(7, 'other-admin', Enum$UserRole.ADMIN),
    ];
    link.respond = (request) {
      if (request.variables['input'] is Map) {
        nodes.removeWhere((user) => user.id == 5);
        return Response(
          response: {},
          data: {
            '__typename': 'Mutation',
            'deleteUser': {
              '__typename': 'DeleteUserPayload',
              'clientMutationId': null,
            },
          },
        );
      }
      return Response(
        response: {},
        data: {
          '__typename': 'Query',
          'users': {
            '__typename': 'UserNodeList',
            'nodes': [for (final user in nodes) user.toJson()],
            'totalCount': nodes.length,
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
    };
    Iterable<Request> deletes() => link.requests.where(
      (request) => request.variables['input'] is Map,
    );

    await pump(tester, const ManageUsersScreen(), deletion: true);
    expect(find.byTooltip('Delete'), findsOneWidget);

    await pump(
      tester,
      const ManageUsersScreen(),
      admin: true,
      deletion: true,
    );
    expect(find.byTooltip('Delete'), findsNWidgets(2));

    await pump(tester, const ManageUsersScreen(), deletion: false);
    expect(find.byTooltip('Delete'), findsNothing);

    await pump(tester, const ManageUsersScreen(), deletion: true);
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete reader?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(deletes(), isEmpty);

    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(deletes(), hasLength(1));
    expect(deletes().single.variables, {
      'input': {'userId': 5},
    });
    await tester.pumpAndSettle();
    expect(find.text('reader'), findsNothing);
  });

}

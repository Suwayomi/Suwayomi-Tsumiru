part of '../router_config.dart';

class UpdatesBranch extends StatefulShellBranchData {
  const UpdatesBranch();
}

class UpdatesRoute extends GoRouteData with $UpdatesRoute {
  const UpdatesRoute();
  @override
  Widget build(context, state) => const UpdatesScreen();
}

// Push hidden Updates full-screen so it is not retained inside the More branch.
class MoreUpdatesRoute extends GoRouteData with $MoreUpdatesRoute {
  const MoreUpdatesRoute();

  static final $parentNavigatorKey = _quickOpenNavigatorKey;

  Widget get _screen => const UpdatesScreen(markSeenOnLifecycle: true);

  @override
  Widget build(context, state) =>
      DetailNavigationShellScreen(child: _screen);

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) =>
      detailNavigationPage(context, state, _screen);
}

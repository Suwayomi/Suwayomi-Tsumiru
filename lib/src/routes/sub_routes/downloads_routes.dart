part of '../router_config.dart';

class DownloadsBranch extends StatefulShellBranchData {
  const DownloadsBranch();
}

class DownloadsRoute extends GoRouteData with $DownloadsRoute {
  const DownloadsRoute();
  @override
  Widget build(context, state) => const DownloadsScreen();
}

// Push hidden Downloads full-screen so it is not retained inside the More branch.
class MoreDownloadsRoute extends GoRouteData with $MoreDownloadsRoute {
  const MoreDownloadsRoute();

  static final $parentNavigatorKey = _quickOpenNavigatorKey;

  Widget get _screen => const DownloadsScreen();

  @override
  Widget build(context, state) =>
      DetailNavigationShellScreen(child: _screen);

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) =>
      detailNavigationPage(context, state, _screen);
}

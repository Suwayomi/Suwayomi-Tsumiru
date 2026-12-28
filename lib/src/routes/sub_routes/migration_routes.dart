part of '../router_config.dart';

class MigrationGlobalSearchRoute extends DetailShellRouteData
    with $MigrationGlobalSearchRoute {
  const MigrationGlobalSearchRoute({this.$extra});

  final MigrationRouteData? $extra;

  @override
  Widget build(BuildContext context, GoRouterState state) {
    final extra = $extra;
    if (extra == null) return const _MigrationDataUnavailable();
    return MigrationGlobalSearchScreen(
      sourceManga: extra.sourceManga,
      targetSourceIds: extra.targetSourceIds,
    );
  }
}

class MigrationSourcePickerRoute extends DetailShellRouteData
    with $MigrationSourcePickerRoute {
  const MigrationSourcePickerRoute();

  @override
  Widget build(BuildContext context, GoRouterState state) =>
      const MigrationSourcePickerScreen();
}

class MigrationSourceMangaRoute extends DetailShellRouteData
    with $MigrationSourceMangaRoute {
  const MigrationSourceMangaRoute({this.$extra});

  final MigrationSourceMangaData? $extra;

  @override
  Widget build(BuildContext context, GoRouterState state) {
    final extra = $extra;
    if (extra == null) return const _MigrationDataUnavailable();
    return MigrationSourceMangaScreen(data: extra);
  }
}

List<int> _resolveMigrationIds(MigrationBulkConfigData? extra, String? ids) {
  final fromExtra = extra?.mangaIds;
  if (fromExtra != null && fromExtra.isNotEmpty) return fromExtra;
  if (ids == null || ids.isEmpty) return const [];
  return [for (final part in ids.split(',')) ?int.tryParse(part.trim())];
}

class MigrationBulkConfigRoute extends DetailShellRouteData
    with $MigrationBulkConfigRoute {
  const MigrationBulkConfigRoute({this.ids, this.$extra});

  final String? ids;
  final MigrationBulkConfigData? $extra;

  @override
  Widget build(BuildContext context, GoRouterState state) {
    final mangaIds = _resolveMigrationIds($extra, ids);
    if (mangaIds.isEmpty) return const _MigrationDataUnavailable();
    return MigrationBulkConfigScreen(mangaIds: mangaIds);
  }
}

class MigrationBulkRunRoute extends DetailShellRouteData
    with $MigrationBulkRunRoute {
  const MigrationBulkRunRoute({this.$extra});

  final MigrationBulkRunData? $extra;

  @override
  Widget build(BuildContext context, GoRouterState state) {
    final extra = $extra;
    if (extra == null || extra.mangaIds.isEmpty) {
      return const _MigrationDataUnavailable();
    }
    return MigrationBulkRunScreen(data: extra);
  }
}

class MigrationWindowRoute extends GoRouteData with $MigrationWindowRoute {
  const MigrationWindowRoute({this.ids, this.$extra});

  final String? ids;
  final MigrationBulkConfigData? $extra;

  static final $parentNavigatorKey = _quickOpenNavigatorKey;

  List<int> _resolvedIds() => _resolveMigrationIds($extra, ids);

  @override
  bool onExit(BuildContext context, GoRouterState state) =>
      !ProviderScope.containerOf(
        context,
        listen: false,
      ).read(migrationWindowBusyProvider);

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    final mangaIds = _resolvedIds();
    if (mangaIds.isEmpty) {
      return MaterialPage<void>(
        key: state.pageKey,
        child: const _MigrationDataUnavailable(),
      );
    }
    return CustomTransitionPage<void>(
      key: state.pageKey,
      opaque: false,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      transitionsBuilder: (context, animation, secondaryAnimation, child) =>
          child,
      child: MigrationWindowBody(
        mangaIds: mangaIds,
        onClose: ([int? migratedToId]) => Future<void>.microtask(() {
          if (context.mounted &&
              context.location == Routes.migrationWindow) {
            leaveMigrationPage(context, migratedToId);
          }
        }),
      ),
    );
  }
}

class MigrationMangaPreviewRoute extends GoRouteData
    with $MigrationMangaPreviewRoute {
  const MigrationMangaPreviewRoute({required this.mangaId});

  final int mangaId;

  static final $parentNavigatorKey = _quickOpenNavigatorKey;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) =>
      detailNavigationPage(
        context,
        state,
        MangaDetailsScreen(mangaId: mangaId, allowMigration: false),
      );
}

/// URL restoration cannot serialize migration extras; show a fallback when they are missing.
class _MigrationDataUnavailable extends StatelessWidget {
  const _MigrationDataUnavailable();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.l10n.migrationDataUnavailable,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: () {
                  final router = GoRouter.of(context);
                  if (router.canPop()) {
                    router.pop();
                  } else {
                    const LibraryRoute(categoryId: 0).go(context);
                  }
                },
                child: Text(context.l10n.back),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

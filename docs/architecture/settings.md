# Settings

The largest feature area (~103 files). Uses client-local preferences plus server-global and per-account GraphQL settings.

## Structure & routing

Entry is the "More" tab (`more_screen.dart`, a shell-nav destination) — it inlines `ServerUrlTile`, links to Categories/History, an **Appearance** shortcut (`AppearanceSettingsRoute` — theming lives there, not inline), then `BackupRoute` and `SettingsRoute`. `SettingsScreen` is the hub for eight sections:

| Section | Screen |
|---|---|
| General | `presentation/general/general_screen.dart` |
| Appearance | `presentation/appearance/` (see [theming-l10n.md](theming-l10n.md)) |
| Library | `presentation/library/library_settings_screen.dart` |
| Downloads | `presentation/downloads/downloads_settings_screen.dart` |
| Reader | `presentation/reader/reader_settings_screen.dart` |
| Browse | `presentation/browse/browse_settings_screen.dart` |
| Backup & Restore | `presentation/backup/backup_screen.dart` |
| Server | `presentation/server/server_screen.dart` |

## Notable subsystems

- **Hosted local server (desktop)** (`features/local_server/`): optional "Host server" toggle (off by default) in Connection settings and first-run onboarding. `LocalServerController` lives above `AccountSessionHost` (`lib/main.dart`), downloads Adoptium Temurin 25 JRE and the latest verified `Suwayomi-Server` JAR (Stable or Preview channel) in a background isolate on demand, starts on `127.0.0.1` by default (configurable port `1024–65535` with live bind failsafe and optional "Allow local network access" binding `0.0.0.0`), probes server readiness across all auth modes, stages background updates cleanly for next launch, and stops gracefully on window/app exit after flushing reader progress. Enabling it overlays `serverUrlProvider`, `serverExternalUrlProvider`, `serverLanUrlProvider`, `serverPortToggleProvider`, and `customHttpHeadersProvider`, switches `authTypeKeyProvider`, `authUsernameProvider`, `signedOutProvider`, and `CredentialSnapshot` onto a dedicated local-server credential slot (so Sign in and multi-user work without touching saved remote server settings), disables Tsumiru's on-device offline storage while hosted so downloads stay unified in Suwayomi-Server, and hides overridden server settings (Web interface, Server bindings, System tray, and Flatpak KCEF switch) while restoring them automatically when turned off. Supports a custom Data folder on all desktop platforms (including Flatpak via XDG Desktop Portal) with an H2-on-NAS warning, plus folder pickers on Downloads, Local source, and Backups.
- **Server connection** (`server/widget/client/`): `serverUrlProvider` (web defaults to `Uri.base.origin`, strips trailing `/`), `serverPortProvider` + `serverPortToggleProvider` (port appended to URLs only when toggle on), `ServerSearchButton` (LAN /24 scan via `network_info_plus` + `Socket.connect`). **Timeout settings live in General**, not Server (`serverRequestTimeout` 5000ms, `autoRefreshOnTimeout`, `autoRefreshRetryDelay` 1000ms).
- **Authentication** (`server/widget/authentication/` + `credential_popup/`): see [auth.md](auth.md). Auth type in SharedPreferences; credentials in secure storage; Test Connection surfaces typed failures.
- **Server screen** (GraphQL-backed): `ServerBindingSection`, `SocksProxySection`, `CloudFlareSection`, `MiscSettingsSection` — all watch `settingsProvider` and only render when `valueOrNull != null`; mutations return `SettingsDto` → `updateState(result)`.
- **Backup & Restore**: manual create (flags + returns URL) / restore (file picker → validate → missing-sources dialog → async restore polled via `RestoreStatusProgress`); automatic backup (server-side path/time/interval/TTL).
- **Reader/Library/Downloads/Browse settings**: Reader is all client-local (~14 tiles); Library/Downloads/Browse are mostly server-side via `settingsProvider`.

## Persistence (two tiers)

**Client-local:** the `DBKeys` + `SharedPreference[Enum]ClientMixin` pattern — see [shared-infrastructure.md](shared-infrastructure.md). `DBKeys` is the single registry; key string = enum case `.name`.

**Server-side:** fetch once via `Query$ServerSettings` → `settingsProvider`; each typed `setSettings` mutation returns the full `SettingsDto` → `settingsProvider.notifier.updateState(result)` (no refetch). DTOs are `typedef`s over codegen fragments.

`SettingsPropTile` is the universal tile (a `SettingsPropType` union: textField / numberPicker / numberSlider / switchTile).

## Gotchas

- **Two distinct "server port" concepts:** `serverPortProvider` (client connects TO, SharedPreferences, default 4567) vs `ServerBindingSection` (the port the server LISTENS ON, GraphQL). Independent.
- **`serverPortToggleProvider` is architecture-critical** — it globally gates whether the port is appended to all API URLs (`Endpoints.baseApi(..., addPort:)`). Defaults `true` (non-web).
- **`backup_settings_repository.dart:47` copy-paste bug** — `includeChapters` is set to `includeCategories`; the user's `includeChapters` choice is never sent.
- **`reader_continuous_reading_tile.dart` is an empty (0-byte) file** — dead placeholder.
- **`more_screen.dart` ≠ `settings_screen.dart`** — MoreScreen is a main tab with an inline `ServerUrlTile` (same provider as the Server section) plus an Appearance shortcut; the old duplicate theme-mode tile was removed so theming lives only under Appearance.
- **Server-side sections silently show nothing if the server is offline** (no error UI).

## Account settings

`data/user_settings.dart` reads the account-only settings document on supported
UI Login servers and overlays seven fields for the Library and Downloads screens:
`updateMangas`, `excludeCompleted`, `excludeNotStarted`, `excludeUnreadChapters`,
`autoDownloadNewChapters`, `autoDownloadNewChaptersLimit`, and
`excludeEntryWithUnreadChapters`. The existing automatic-add category preference
remains independent.

The Library and Downloads repositories require `UserSettingsRouting`. Supported
accounts write those seven fields with `setUserSettings`; legacy and non-UI Login
servers keep the existing mutations. Unknown account capability blocks writes.
The shared update interval, download directory and CBZ format require
`MANAGE_SETTINGS` at the repository boundary and appear disabled with an
explanation for other accounts. Device download settings remain separate.

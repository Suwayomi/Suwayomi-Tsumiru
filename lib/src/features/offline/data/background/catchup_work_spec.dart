// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../../constants/db_keys.dart';
import '../../../notifications/data/notification_state_store.dart';
import '../../../notifications/domain/new_chapter_detection.dart';
import '../account_storage_paths.dart';
import '../offline_server_identity.dart';
import '../offline_storage_identity.dart';
import '../offline_types.dart';
import 'background_schedule.dart';

/// Read-only foreground snapshot; background workers must never open drift.
class CatchupMangaSpec {
  const CatchupMangaSpec({
    required this.mangaId,
    required this.keepRule,
    required this.keepUnreadCount,
    required this.onDeviceChapterIds,
    required this.pinnedChapterIds,
    this.chapterGenerations = const {},
    this.serverFetchAttempts = const {},
    this.failedChapterIds = const {},
    this.chapterSortMode,
  });

  final int mangaId;
  final OfflineKeepRule keepRule;
  final int keepUnreadCount;
  final Set<int> onDeviceChapterIds;
  final Set<int> pinnedChapterIds;
  final Set<int> failedChapterIds;
  final Map<int, int> serverFetchAttempts;

  /// Null falls back to chapter number, then source order.
  final ChapterSortAxis? chapterSortMode;

  /// Missing ids have generation 0; worker staging must carry the catalog generation.
  final Map<int, int> chapterGenerations;

  int generationOf(int chapterId) => chapterGenerations[chapterId] ?? 0;

  Map<String, Object?> toJson() => {
    'mangaId': mangaId,
    // Persist enum names: specs may outlive the app version that wrote them.
    'keepRule': keepRule.name,
    'keepUnreadCount': keepUnreadCount,
    'onDevice': onDeviceChapterIds.toList(),
    'pinned': pinnedChapterIds.toList(),
    'failedChapterIds': failedChapterIds.toList(),
    'gens': {for (final e in chapterGenerations.entries) '${e.key}': e.value},
    'serverFetchAttempts': {
      for (final e in serverFetchAttempts.entries) '${e.key}': e.value,
    },
    'chapterSortMode': chapterSortMode?.name,
  };

  factory CatchupMangaSpec.fromJson(Map<String, Object?> j) => CatchupMangaSpec(
    mangaId: (j['mangaId'] as num).toInt(),
    keepRule:
        OfflineKeepRule.values.asNameMap()[j['keepRule']] ??
        OfflineKeepRule.off,
    keepUnreadCount: (j['keepUnreadCount'] as num?)?.toInt() ?? 0,
    onDeviceChapterIds: {
      for (final id in (j['onDevice'] as List? ?? const []))
        (id as num).toInt(),
    },
    pinnedChapterIds: {
      for (final id in (j['pinned'] as List? ?? const [])) (id as num).toInt(),
    },
    failedChapterIds: {
      for (final id in (j['failedChapterIds'] as List? ?? const []))
        (id as num).toInt(),
    },
    serverFetchAttempts: {
      for (final e in (j['serverFetchAttempts'] as Map? ?? const {}).entries)
        ?int.tryParse('${e.key}'): (e.value as num).toInt(),
    },
    chapterGenerations: {
      for (final e in (j['gens'] as Map? ?? const {}).entries)
        ?int.tryParse('${e.key}'): (e.value as num).toInt(),
    },
    chapterSortMode: ChapterSortAxis.values.asNameMap()[j['chapterSortMode']],
  );
}

class QueuedChapterSpec {
  const QueuedChapterSpec({
    required this.chapterId,
    required this.mangaId,
    required this.generation,
    this.serverFetchAttempts = 0,
  });

  final int chapterId;
  final int mangaId;
  final int generation;
  final int serverFetchAttempts;

  String get key => '$chapterId:$generation';

  Map<String, Object?> toJson() => {
    'chapterId': chapterId,
    'mangaId': mangaId,
    'generation': generation,
    'serverFetchAttempts': serverFetchAttempts,
  };

  factory QueuedChapterSpec.fromJson(Map<String, Object?> j) =>
      QueuedChapterSpec(
        chapterId: (j['chapterId'] as num).toInt(),
        mangaId: (j['mangaId'] as num).toInt(),
        generation: (j['generation'] as num).toInt(),
        serverFetchAttempts: (j['serverFetchAttempts'] as num?)?.toInt() ?? 0,
      );
}

class CatchupWorkSpec {
  const CatchupWorkSpec({
    required this.serverId,
    this.accountScoped = false,
    this.nonAccountScoped = false,
    required this.wifiOnly,
    required this.storageCapEnabled,
    required this.storageCapBytes,
    required this.manga,
    this.usedBytes = 0,
    this.queuedChapters = const [],
  });

  final String serverId;
  final bool accountScoped;
  final bool nonAccountScoped;

  String storagePath(String offlineRoot) => nonAccountScoped
      ? nonAccountStoragePath(offlineRoot)
      : accountScoped
      ? accountStoragePath(offlineRoot, serverId)
      : offlineRoot;
  final bool wifiOnly;
  final bool storageCapEnabled;
  final int storageCapBytes;
  final List<CatchupMangaSpec> manga;
  final List<QueuedChapterSpec> queuedChapters;

  final int usedBytes;

  Set<int> get keepRuleMangaIds => {for (final m in manga) m.mangaId};

  Map<String, Object?> toJson() => {
    'serverId': serverId,
    'accountScoped': accountScoped,
    'nonAccountScoped': nonAccountScoped,
    'wifiOnly': wifiOnly,
    'storageCapEnabled': storageCapEnabled,
    'storageCapBytes': storageCapBytes,
    'usedBytes': usedBytes,
    'manga': [for (final m in manga) m.toJson()],
    'queuedChapters': [for (final chapter in queuedChapters) chapter.toJson()],
  };

  factory CatchupWorkSpec.fromJson(Map<String, Object?> j) => CatchupWorkSpec(
    serverId: j['serverId'] as String,
    accountScoped: j['accountScoped'] as bool? ?? false,
    nonAccountScoped: j['nonAccountScoped'] as bool? ?? false,
    wifiOnly: (j['wifiOnly'] as bool?) ?? true,
    storageCapEnabled: (j['storageCapEnabled'] as bool?) ?? false,
    storageCapBytes: (j['storageCapBytes'] as num?)?.toInt() ?? 0,
    usedBytes: (j['usedBytes'] as num?)?.toInt() ?? 0,
    queuedChapters: [
      for (final chapter in (j['queuedChapters'] as List? ?? const []))
        QueuedChapterSpec.fromJson((chapter as Map).cast<String, Object?>()),
    ],
    manga: [
      for (final m in (j['manga'] as List? ?? const []))
        CatchupMangaSpec.fromJson((m as Map).cast<String, Object?>()),
    ],
  );
}

// Retry budget per chapter and per hop.
const catchupMaxChapterAttempts = 5;

class CatchupLedger {
  const CatchupLedger({
    this.cursor = const NewChapterWatermark(),
    this.pendingDownloads = const {},
    this.chapterGenerations = const {},
    this.pendingServerFetch = const {},
    this.serverFetchRetries = const {},
    this.downloadRetries = const {},
    this.queuedServerRetries = const {},
    this.queuedDownloadRetries = const {},
    this.backfilledMangaIds = const {},
    this.idleServerFetchRuns = 0,
  });

  final NewChapterWatermark cursor;
  final Map<int, int> chapterGenerations;

  /// chapterId → mangaId, awaiting device download.
  final Map<int, int> pendingDownloads;

  /// chapterId → mangaId, awaiting server fetch.
  final Map<int, int> pendingServerFetch;

  /// chapterId → server-fetch attempts; exhausted entries surface at launch.
  final Map<int, int> serverFetchRetries;

  /// Separate device-hop budget so server retries cannot exhaust device attempts.
  final Map<int, int> downloadRetries;
  final Map<String, int> queuedServerRetries;
  final Map<String, int> queuedDownloadRetries;

  /// Manga with a completed full-list pass; pre-existing backlog is absent from the feed cursor.
  final Set<int> backfilledMangaIds;

  /// Consecutive runs that ended with a server fetch pending and downloaded nothing.
  final int idleServerFetchRuns;

  bool get hasActionableServerFetch =>
      pendingServerFetch.isNotEmpty &&
      idleServerFetchRuns < catchupMaxChapterAttempts;

  CatchupLedger copyWith({
    NewChapterWatermark? cursor,
    Map<int, int>? pendingDownloads,
    Map<int, int>? chapterGenerations,
    Map<int, int>? pendingServerFetch,
    Map<int, int>? serverFetchRetries,
    Map<int, int>? downloadRetries,
    Map<String, int>? queuedServerRetries,
    Map<String, int>? queuedDownloadRetries,
    Set<int>? backfilledMangaIds,
    int? idleServerFetchRuns,
  }) => CatchupLedger(
    cursor: cursor ?? this.cursor,
    chapterGenerations: chapterGenerations ?? this.chapterGenerations,
    pendingDownloads: pendingDownloads ?? this.pendingDownloads,
    pendingServerFetch: pendingServerFetch ?? this.pendingServerFetch,
    serverFetchRetries: serverFetchRetries ?? this.serverFetchRetries,
    downloadRetries: downloadRetries ?? this.downloadRetries,
    queuedServerRetries: queuedServerRetries ?? this.queuedServerRetries,
    queuedDownloadRetries: queuedDownloadRetries ?? this.queuedDownloadRetries,
    backfilledMangaIds: backfilledMangaIds ?? this.backfilledMangaIds,
    idleServerFetchRuns: idleServerFetchRuns ?? this.idleServerFetchRuns,
  );

  Map<String, Object?> toJson() => {
    'cursor': cursor.toJson(),
    'chapterGenerations': _mapToJson(chapterGenerations),
    'pendingDownloads': _mapToJson(pendingDownloads),
    'pendingServerFetch': _mapToJson(pendingServerFetch),
    'serverFetchRetries': _mapToJson(serverFetchRetries),
    'downloadRetries': _mapToJson(downloadRetries),
    'queuedServerRetries': queuedServerRetries,
    'queuedDownloadRetries': queuedDownloadRetries,
    'backfilledMangaIds': backfilledMangaIds.toList(),
    'idleServerFetchRuns': idleServerFetchRuns,
  };

  factory CatchupLedger.fromJson(Map<String, Object?> j) => CatchupLedger(
    cursor: NewChapterWatermark.fromJson(
      (j['cursor'] as Map? ?? const {}).cast<String, dynamic>(),
    ),
    chapterGenerations: _mapFromJson(j['chapterGenerations']),
    pendingDownloads: _mapFromJson(j['pendingDownloads']),
    pendingServerFetch: _mapFromJson(j['pendingServerFetch']),
    serverFetchRetries: _mapFromJson(j['serverFetchRetries']),
    downloadRetries: _mapFromJson(j['downloadRetries']),
    queuedServerRetries: {
      for (final e in (j['queuedServerRetries'] as Map? ?? const {}).entries)
        e.key as String: (e.value as num).toInt(),
    },
    queuedDownloadRetries: {
      for (final e in (j['queuedDownloadRetries'] as Map? ?? const {}).entries)
        e.key as String: (e.value as num).toInt(),
    },
    backfilledMangaIds: {
      for (final id in (j['backfilledMangaIds'] as List? ?? const []))
        (id as num).toInt(),
    },
    idleServerFetchRuns: (j['idleServerFetchRuns'] as num?)?.toInt() ?? 0,
  );

  static Map<String, Object?> _mapToJson(Map<int, int> m) => {
    for (final e in m.entries) '${e.key}': e.value,
  };

  static Map<int, int> _mapFromJson(Object? raw) => {
    for (final e in (raw as Map? ?? const {}).entries)
      int.parse('${e.key}'): (e.value as num).toInt(),
  };
}

/// Cursor and obligations use atomic JSON writes shared with WorkManager.
class CatchupStateStore {
  CatchupStateStore(this._prefs);
  final SharedPreferences _prefs;
  String? _cachedSpecRaw;
  CatchupWorkSpec? _cachedSpec;

  Map<String, dynamic> _downloadPermission(String catalogId) {
    final raw = _prefs.getString('offline.downloadPermission/$catalogId');
    return raw == null ? const {} : jsonDecode(raw) as Map<String, dynamic>;
  }

  bool downloadPermissionPaused(String catalogId) =>
      _downloadPermission(catalogId)['paused'] as bool? ?? false;

  int downloadPermissionRevision(String catalogId) =>
      _downloadPermission(catalogId)['denialRevision'] as int? ?? 0;

  Future<bool> recordDownloadPermission(
    String catalogId, {
    required bool allowed,
    required int expectedRevision,
    required bool Function() isCurrent,
    String? baseDir,
  }) => withBackgroundScheduleLock(
    () async {
      await reload();
      if (!isCurrent()) return false;
      final revision = downloadPermissionRevision(catalogId);
      if (allowed && revision != expectedRevision) return false;
      if (!await _prefs.setString(
        'offline.downloadPermission/$catalogId',
        jsonEncode({
          'paused': !allowed,
          'denialRevision': allowed ? revision : revision + 1,
        }),
      )) {
        throw StateError('Failed to save download permission');
      }
      return true;
    },
    baseDir: baseDir,
    lockName: '.bg_permission',
  );

  Future<void> reload() => _prefs.reload();

  bool get paused =>
      _prefs.getBool(DBKeys.offlineDownloadsPaused.name) ?? false;

  static const _specKey = 'catchup_work_spec';
  static const _ledgerKey = 'catchup_ledger';
  static const _enabledKey = 'catchup_bg_enabled';
  static const _downloadEnabledKey = 'catchup_bg_download_enabled';

  // Reload per-isolate preference caches before planning or writing shared state.
  static Future<CatchupStateStore> open() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return CatchupStateStore(prefs);
  }

  bool get enabled => _prefs.getBool(_enabledKey) ?? true;
  Future<void> setEnabled(bool v) => _prefs.setBool(_enabledKey, v);

  /// Disabling file downloads keeps detection and queueing scheduled.
  bool get downloadEnabled => _prefs.getBool(_downloadEnabledKey) ?? true;
  Future<void> setDownloadEnabled(bool v) =>
      _prefs.setBool(_downloadEnabledKey, v);

  /// Catalog server-instance id; differs from the notification cursor URL/port id.
  String? get catalogServerId =>
      _prefs.getString(offlineCatalogServerIdKey(_prefs));

  static const identityChangingKey = 'offline_background_identity_changing';
  bool get identityChanging => _prefs.getBool(identityChangingKey) ?? false;
  Future<void> setIdentityChanging(bool value) async {
    if (!await _prefs.setBool(identityChangingKey, value)) {
      throw StateError('Failed to save identity transition');
    }
  }

  static const identityEpochKey = 'offline_background_identity_epoch';
  int get identityEpoch => _prefs.getInt(identityEpochKey) ?? 0;
  static const identityAuthorizedKey = 'offline_background_identity_authorized';
  bool get identityAuthorized =>
      !identityChanging && (_prefs.getBool(identityAuthorizedKey) ?? true);
  Future<void> setIdentityAuthorized(bool value) async {
    if (!value && !await _prefs.setInt(identityEpochKey, identityEpoch + 1)) {
      throw StateError('Failed to invalidate background identity');
    }
    if (!await _prefs.setBool(identityAuthorizedKey, value)) {
      throw StateError('Failed to save background identity control');
    }
  }

  /// Set at launch until the foreground verifies the server: background work
  /// may not start meanwhile, but work already running goes on. Unlike a
  /// revocation, it leaves the epoch alone, so running work stays current.
  static const launchHoldKey = 'offline_background_launch_hold';
  bool get launchHold => _prefs.getBool(launchHoldKey) ?? false;
  Future<void> setLaunchHold(bool value) async {
    if (!await _prefs.setBool(launchHoldKey, value)) {
      throw StateError('Failed to save background launch hold');
    }
  }

  bool matchesIdentity(NotificationWorkerConfig config) {
    final address = serverAddress(
      baseUrl: config.endpoint.baseUrl,
      port: config.endpoint.port,
      addPort: config.endpoint.addPort,
    );
    return identityAuthorized &&
        config.identityEpoch == identityEpoch &&
        catalogServerId != null &&
        catalogServerId == config.catalogServerId &&
        _prefs.getString(offlineLastServerIdKey(_prefs)) == catalogServerId &&
        _prefs.getString(offlineLastServerAddressKey(_prefs)) == address &&
        config.verifiedAddress == address;
  }

  /// False when the stored spec is already identical and nothing was written.
  Future<bool> writeSpec(CatchupWorkSpec spec) async {
    final raw = jsonEncode(spec.toJson());
    if (_prefs.getString(_specKey) == raw) return false;
    if (!await _prefs.setString(_specKey, raw)) {
      throw StateError('Failed to save background download spec');
    }
    return true;
  }

  CatchupWorkSpec? readSpec() {
    final raw = _prefs.getString(_specKey);
    if (raw == _cachedSpecRaw) return _cachedSpec;
    final parsed = raw == null
        ? null
        : CatchupWorkSpec.fromJson(
            (jsonDecode(raw) as Map).cast<String, Object?>(),
          );
    _cachedSpecRaw = raw;
    _cachedSpec = parsed;
    return parsed;
  }

  CatchupLedger readLedger(String serverId) {
    final raw =
        _prefs.getString('$_ledgerKey/$serverId') ??
        _prefs.getString(_ledgerKey);
    if (raw == null) return const CatchupLedger();
    final j = (jsonDecode(raw) as Map).cast<String, Object?>();
    if (j['serverId'] != serverId) return const CatchupLedger();
    return CatchupLedger.fromJson((j['ledger'] as Map).cast<String, Object?>());
  }

  Future<void> writeLedger(String serverId, CatchupLedger ledger) async {
    if (!await _prefs.setString(
      '$_ledgerKey/$serverId',
      jsonEncode({'serverId': serverId, 'ledger': ledger.toJson()}),
    )) {
      throw StateError('Failed to save background download ledger');
    }
  }

  Future<void> clearState({bool preserveLedger = false}) async {
    if (preserveLedger) await reload();
    final id = catalogServerId;
    if (preserveLedger && id != null) {
      await writeLedger(id, readLedger(id));
    }
    await _prefs.remove(_specKey);
    if (!preserveLedger) {
      if (id != null) await _prefs.remove('$_ledgerKey/$id');
      final legacy = _prefs.getString(_ledgerKey);
      if (legacy != null && (jsonDecode(legacy) as Map)['serverId'] == id) {
        await _prefs.remove(_ledgerKey);
      }
    }
  }
}

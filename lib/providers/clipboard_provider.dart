import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/clipboard_item.dart';
import '../models/clipboard_group.dart';
import '../models/tag.dart';
import '../services/diagnostics_service.dart';
import '../services/pocketbase_service.dart';
import '../services/clipboard_service.dart';
import '../services/url_metadata_service.dart';
import '../services/vector_search_service.dart';
import '../services/rerank_service.dart';
import '../utils/content_type_detector.dart';

/// Paste-stack order mode.
enum PasteStackOrder {
  /// First in, first out — oldest copy pastes first (sequential refactoring).
  fifo,

  /// Last in, first out — most recent copy pastes first (undo-style).
  lifo,
}

/// Trims [items] (assumed sorted newest-first) down to [limit] entries by
/// dropping the oldest tail. Mutates [items] in place and returns the number
/// of removed entries.
///
/// Pass [limit] <= 0 to disable pruning (unlimited in-memory history).
///
/// This bounds in-memory growth — without it, the realtime subscription keeps
/// appending clipboard items and memory grows linearly over time (the same
/// memory leak Maccy users have reported for years:
/// https://github.com/p0deje/Maccy/issues/384).
int pruneOldestTail<T>(List<T> items, int limit) {
  if (limit <= 0) return 0;
  if (items.length <= limit) return 0;
  final removed = items.length - limit;
  items.removeRange(limit, items.length);
  return removed;
}

/// Whether [item] matches the content-type filter.
///
/// Extracted from the provider so the image/text/json/code/url rules can be
/// regression tested directly. Image detection accepts any non-empty `file`
/// value, including the list form PocketBase returns for multi-file fields.
bool matchesContentTypeFilter(ClipboardItem item, ContentTypeFilter filter) {
  final file = item.file;
  final hasFile = file != null && file.isNotEmpty;
  final hasJson = item.json != null && item.json!.isNotEmpty;

  switch (filter) {
    case ContentTypeFilter.images:
      return hasFile;
    case ContentTypeFilter.text:
      return !hasFile && !hasJson;
    case ContentTypeFilter.json:
      return hasJson;
    case ContentTypeFilter.code:
      final text = item.displayContent;
      return text.contains('{') &&
          (text.contains('function') ||
              text.contains('def ') ||
              text.contains('class ') ||
              text.contains('import '));
    case ContentTypeFilter.urls:
      return item.displayContent.startsWith('http://') ||
          item.displayContent.startsWith('https://');
    case ContentTypeFilter.all:
      return true;
  }
}

/// Keeps the first occurrence of each record id. The server returns newest
/// items first, so the first copy is always the authoritative one.
@visibleForTesting
List<ClipboardItem> uniqueItemsById(Iterable<ClipboardItem> items) {
  final seenIds = <String>{};
  return items.where((item) => seenIds.add(item.id)).toList();
}

/// Names are user-facing identifiers, so duplicate detection ignores
/// surrounding whitespace and casing before creating a PocketBase record.
bool isDuplicateTagName(Iterable<Tag> tags, String candidate) {
  final normalizedCandidate = candidate.trim().toLowerCase();
  return normalizedCandidate.isNotEmpty &&
      tags.any((tag) => tag.name.trim().toLowerCase() == normalizedCandidate);
}

/// Tags created on first run so grouping works immediately.
///
/// `Favorites` is functional (it backs the star toggle); the rest are starter
/// buckets users commonly want, such as `Skills`. All are ordinary tags the
/// user can rename or delete.
const Map<String, String> kDefaultTags = {
  'Favorites': '#FFD700',
  'Skills': '#8B5CF6',
  'Ideas': '#10B981',
  'References': '#06B6D4',
};

/// Ensures all [kDefaultTags] exist. Returns the id of the Favorites tag.
///
/// Names are matched case-insensitively so an existing user-created tag is
/// reused instead of duplicated.
///
/// Only one fetch happens up front. When a create fails because another engine
/// created the same tag first (the server rejects duplicates), the store is
/// re-read once to adopt that tag rather than treating it as an error.
Future<String?> ensureDefaultTags({
  required Future<List<Tag>> Function() fetchTags,
  required Future<Tag> Function(String name, String color) createTag,
}) async {
  var existing = await fetchTags();
  final byName = {
    for (final tag in existing) tag.name.trim().toLowerCase(): tag,
  };

  String? favoritesId = byName['favorites']?.id;
  for (final entry in kDefaultTags.entries) {
    if (byName.containsKey(entry.key.toLowerCase())) continue;
    try {
      final created = await createTag(entry.key, entry.value);
      byName[entry.key.toLowerCase()] = created;
      if (entry.key == 'Favorites') favoritesId = created.id;
    } catch (e) {
      // Most likely a concurrent engine already created this tag. Re-read once
      // and adopt whatever exists so seeding still converges.
      existing = await fetchTags();
      final adopted = existing
          .where(
            (tag) => tag.name.trim().toLowerCase() == entry.key.toLowerCase(),
          )
          .firstOrNull;
      if (adopted != null) {
        byName[entry.key.toLowerCase()] = adopted;
        if (entry.key == 'Favorites') favoritesId = adopted.id;
      } else {
        print('Could not create default tag "${entry.key}": $e');
      }
    }
  }
  return favoritesId;
}

class ClipboardProvider with ChangeNotifier {
  final PocketBaseService _pocketBaseService;
  final ClipboardService _clipboardService;
  final bool _serverFilteringEnabled;

  List<ClipboardItem> _items = [];
  List<Tag> _tags = [];
  List<ClipboardGroup> _groups = [];
  bool _isLoading = false;
  String? _error;
  String? _searchQuery;
  bool _isSemanticSearch = false;
  bool _isSearchingSemantic = false;
  List<ClipboardItem>? _semanticResults;
  UnsubscribeFunc? _realtimeSubscription;
  bool _realtimeReady = false; // Track if realtime is ready
  String _sortMode = 'date_desc';
  String? _favoritesTagId; // Cache the Favorites tag ID

  // Cached filtered and sorted items list (memoized to prevent redundant compute)
  List<ClipboardItem>? _cachedFilteredList;

  @override
  void notifyListeners() {
    _cachedFilteredList = null;
    super.notifyListeners();
  }

  // In-memory history cap; the server-side prune job applies this same
  // configured value to persisted history. 0 = unlimited.
  // Prevents the linear memory growth reported by Maccy users (#384, #1080).
  int _historyLimit = 500;

  // Time-based retention: auto-delete clipboard items older than N days
  // from PocketBase on startup. 0 = keep forever (disabled by default).
  int _retentionDays = 0;

  // Batch selection state
  bool _selectionMode = false;
  final Set<String> _selectedIds = {};

  // Advanced search filters
  String? _filterTagId; // Filter by a specific tag
  String? _filterAiTag; // Filter by an AI-suggested tag (ai.tags JSON array)
  String? _filterGroupId; // Filter by a specific group
  String?
      _filterSourceApp; // Filter by source application (e.g. "Terminal", "VS Code")
  String?
      _filterTriageCategory; // Filter by Jev triage category (e.g. "CODE", "URL", "TRANSIENT")
  ContentTypeFilter _filterContentType = ContentTypeFilter.all;
  DateTime? _filterDateFrom;
  DateTime? _filterDateTo;
  bool _filterAiAnalyzed = false; // Only items with AI analysis
  bool _filterFavorites = false; // Only favorited items

  // Pagination state
  int _currentPage = 1;
  bool _hasMore = true;
  bool _isLoadingMore = false;
  int _loadGeneration = 0;
  Timer? _searchDebounce;
  Timer? _filterDebounce;
  int _semanticSearchGeneration = 0;
  static const int _perPage = 200;

  ClipboardProvider(
    this._pocketBaseService,
    this._clipboardService, {
    bool startMonitoring = true,
    bool? prefetchUrlMetadata,
    bool serverFilteringEnabled = true,
  }) : _serverFilteringEnabled = serverFilteringEnabled {
    // Secondary engines (e.g. the settings window) must NOT run their own
    // clipboard watcher: it races the main window's monitor and re-reads the
    // pasteboard on a second 1s timer.
    if (startMonitoring) {
      _clipboardService.startMonitoring();
    }
    if (prefetchUrlMetadata != null) {
      // Explicit engine-level override wins. Previously the async prefs load
      // below could overwrite the settings window's "do not prefetch" flag a
      // few milliseconds later, silently doubling outbound requests per copy.
      _clipboardService.prefetchUrlMetadata = prefetchUrlMetadata;
    } else {
      _initPrefetchSetting();
    }
  }

  Future<void> _initPrefetchSetting() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _clipboardService.prefetchUrlMetadata =
          prefs.getBool('prefetch_url_metadata') ?? true;
    } catch (_) {}
  }

  void updatePrefetchUrlMetadata(bool enabled) {
    _clipboardService.prefetchUrlMetadata = enabled;
  }

  List<ClipboardItem> get items => _items;

  /// Test-only helper to set items directly without a server round-trip.
  @visibleForTesting
  void setItemsForTest(List<ClipboardItem> items) {
    _items = List.from(items);
    notifyListeners();
  }

  List<Tag> get tags => _tags;
  List<ClipboardGroup> get groups => _groups;
  String? get favoritesTagId => _favoritesTagId;
  bool get isLoading => _isLoading;
  String? get error => _error;
  ClipboardService get clipboardService => _clipboardService;
  PocketBaseService get pocketBaseService => _pocketBaseService;
  String? get searchQuery => _searchQuery;
  bool get isSemanticSearch => _isSemanticSearch;
  bool get isSearchingSemantic => _isSearchingSemantic;
  String get sortMode => _sortMode;
  int get historyLimit => _historyLimit;
  int get retentionDays => _retentionDays;

  // ── Paste-stack state ──
  bool _pasteStackMode = false;
  final List<ClipboardItem> _pasteStack = [];
  PasteStackOrder _pasteStackOrder = PasteStackOrder.fifo;
  bool get pasteStackMode => _pasteStackMode;
  List<ClipboardItem> get pasteStack => List.unmodifiable(_pasteStack);
  int get pasteStackCount => _pasteStack.length;
  PasteStackOrder get pasteStackOrder => _pasteStackOrder;

  /// Set the paste order for the stack. Persisted via [ViewProvider].
  void setPasteStackOrder(PasteStackOrder order) {
    if (_pasteStackOrder == order) return;
    _pasteStackOrder = order;
    notifyListeners();
  }

  /// Persist and apply a new in-memory history cap. Pass 0 for unlimited.
  /// Immediately prunes the current in-memory list if it exceeds the new cap.
  Future<void> setHistoryLimit(int limit) async {
    final clamped = limit < 0 ? 0 : limit;
    if (clamped == _historyLimit) return;
    try {
      await _pocketBaseService.updateAppSetting('history_limit', clamped);
    } catch (e) {
      // Persist failure shouldn't block applying the cap in-memory for this
      // session — we still want bounded memory even if the DB is unavailable.
      print('Warning: could not persist history_limit: $e');
    }
    _historyLimit = clamped;
    final removed = pruneOldestTail(_items, _historyLimit);
    if (removed > 0) {
      print('History limit set to $clamped, pruned $removed old items');
    }
    notifyListeners();
  }

  /// Persist and apply the time-based retention setting.
  /// Pass 0 to disable auto-cleanup (keep forever).
  Future<void> setRetentionDays(int days) async {
    final clamped = days < 0 ? 0 : days;
    if (clamped == _retentionDays) return;
    try {
      await _pocketBaseService.updateAppSetting('retention_days', clamped);
    } catch (e) {
      print('Warning: could not persist retention_days: $e');
    }
    _retentionDays = clamped;
    if (clamped > 0) {
      // Immediately clean up items older than the configured threshold.
      final deleted =
          await _pocketBaseService.deleteClipboardItemsOlderThan(clamped);
      if (deleted > 0) {
        print('Retention set to $clamped days, deleted $deleted items');
        // Reload items to reflect the deletions.
        await loadItems();
      }
    }
    notifyListeners();
  }

  // Batch selection getters
  bool get selectionMode => _selectionMode;
  Set<String> get selectedIds => _selectedIds;
  int get selectedCount => _selectedIds.length;
  bool get allSelected =>
      _selectedIds.length == _items.length && _items.isNotEmpty;

  /// Load clipboard history from PocketBase.
  ///
  /// The embedded server can report its socket as ready a few milliseconds
  /// before the API is able to serve its first request after a cold boot. A
  /// bounded retry prevents that harmless startup race from leaving the UI in
  /// the permanent empty state until the next window focus event.
  Future<void> loadItems({int retryAttempt = 0, int? generation}) async {
    // A refresh can overlap with startup, window reopen, pull-to-refresh, or a
    // retry from a previous request.  Only the most recent load is allowed to
    // replace the visible source-of-truth list.
    // Retries retain their originating generation. A failed older request must
    // never become "new" again and overwrite a later user refresh.
    final loadGeneration = generation ?? ++_loadGeneration;
    _isLoading = true;
    _error = null;
    _currentPage = 1;
    _hasMore = true;
    notifyListeners();

    try {
      // Fetch first page with larger perPage for initial load
      var fetchedItems = await _pocketBaseService.getClipboardItems(
        page: 1,
        perPage: _perPage,
        filter: _serverFilteringEnabled ? _serverFilter : null,
        search:
            _serverFilteringEnabled && !_isSemanticSearch ? _searchQuery : null,
      );

      // A newer refresh completed while this request was in flight.
      if (loadGeneration != _loadGeneration) return;
      // Debug: log number of items loaded for visibility
      final loadedCount = fetchedItems.length;
      print('ClipboardProvider.loadItems: loaded $loadedCount items');

      // Read persisted in-memory history cap (0 = unlimited).
      try {
        final stored = await _pocketBaseService.getAppSetting('history_limit');
        if (stored is int) {
          _historyLimit = stored < 0 ? 0 : stored;
        } else if (stored is num) {
          _historyLimit = stored.toInt() < 0 ? 0 : stored.toInt();
        }
      } catch (e) {
        print('Warning: could not read history_limit, using default: $e');
      }

      // Read persisted time-based retention setting (0 = disabled).
      try {
        final stored = await _pocketBaseService.getAppSetting('retention_days');
        if (stored is int) {
          _retentionDays = stored < 0 ? 0 : stored;
        } else if (stored is num) {
          _retentionDays = stored.toInt() < 0 ? 0 : stored.toInt();
        }
      } catch (e) {
        print('Warning: could not read retention_days, using default: $e');
      }

      // Apply time-based retention on startup — deletes items older than
      // the configured threshold from PocketBase, preventing unbounded
      // disk growth over months of use (Maccy #1436 blueprint).
      if (_retentionDays > 0) {
        try {
          final deleted = await _pocketBaseService
              .deleteClipboardItemsOlderThan(_retentionDays);
          if (deleted > 0) {
            print('Retention cleanup on startup: deleted $deleted '
                'items older than $_retentionDays days');
            // Re-fetch after cleanup so the loaded list reflects deletions.
            fetchedItems = await _pocketBaseService.getClipboardItems();
          }
        } catch (e) {
          print('Retention cleanup on startup failed (non-fatal): $e');
        }
      }

      // Settings and retention checks above are asynchronous too. Re-check at
      // the actual commit point before replacing the visible source of truth.
      if (loadGeneration != _loadGeneration) return;

      // Replace items with fetched items (this is the source of truth)
      _items = uniqueItemsById(fetchedItems);
      // Seed URL metadata cache and kick off background prefetch for any URLs
      // in history that don't have rich metadata yet
      for (final item in _items) {
        UrlMetadataService.instance.seedFromItem(item);
      }
      UrlMetadataService.instance.prefetchBatch(_items, _pocketBaseService,
          enabled: _clipboardService.prefetchUrlMetadata);

      // Bound memory: drop oldest tail beyond the configured cap.
      final pruned = _searchQuery == null || _isSemanticSearch
          ? pruneOldestTail(_items, _historyLimit)
          : 0;
      if (pruned > 0) {
        print('Pruned $pruned old items to honor historyLimit=$_historyLimit');
      }
      // If we got fewer than _perPage items, there are no more pages.
      _hasMore = fetchedItems.length >= _perPage;
      _isLoading = false;
      notifyListeners();

      // Start realtime subscription after initial load (only once). Every
      // engine that loads history keeps it live, including the Settings window
      // so its sidebar counters stay correct while it is open.
      if (!_realtimeReady) {
        await _startRealtimeSubscription();
        _realtimeReady = true;
      }
    } catch (e) {
      if (loadGeneration != _loadGeneration) return;
      if (retryAttempt < 4) {
        final delay = Duration(milliseconds: 250 * (retryAttempt + 1));
        print('ClipboardProvider.loadItems: retrying after error '
            '(attempt ${retryAttempt + 1}/4) in ${delay.inMilliseconds}ms: $e');
        await Future.delayed(delay);
        return loadItems(
          retryAttempt: retryAttempt + 1,
          generation: loadGeneration,
        );
      }
      _error = e.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _startRealtimeSubscription() async {
    try {
      final pb = _pocketBaseService.client;

      // Unsubscribe existing subscription if any
      if (_realtimeSubscription != null) {
        pb.collection('clipboard').unsubscribe('*');
      }

      // Subscribe to all clipboard changes (no user filter - all items are shared)
      _realtimeSubscription = await pb.collection('clipboard').subscribe(
        '*',
        (e) {
          print('Realtime event: ${e.action} for record ${e.record?.id}');

          if (e.record == null) return;

          try {
            final record = e.record!;
            final item = ClipboardItem.fromRecord(record);
            // Seed cached URL metadata if present, or trigger prefetch for new URL items
            UrlMetadataService.instance.seedFromItem(item);
            if (ContentTypeDetector.detect(item.displayContent) ==
                    ContentType.url &&
                item.urlMetadata == null) {
              UrlMetadataService.instance.prefetch(
                item.displayContent,
                recordId: item.id,
                pbService: _pocketBaseService,
              );
            }

            switch (e.action) {
              case 'create':
                if (_searchQuery != null &&
                    !_isSemanticSearch &&
                    !_matchesSearchQuery(item)) {
                  break;
                }
                if (_serverFilteringEnabled &&
                    _serverFilter != null &&
                    !_matchesServerFilterLocally(item)) {
                  break;
                }
                // Check if item already exists (avoid duplicates)
                final existingIndex = _items.indexWhere((i) => i.id == item.id);
                if (existingIndex == -1) {
                  // Add new item at the beginning
                  _items.insert(0, item);
                  // Bound in-memory growth: this is the hot path that
                  // otherwise grows without limit while the app runs.
                  final removed = pruneOldestTail(_items, _historyLimit);
                  if (removed > 0) {
                    print('Realtime prune: dropped $removed old items '
                        '(limit=$_historyLimit)');
                  }
                  notifyListeners();
                } else {
                  // Item already exists, update it instead
                  _items[existingIndex] = item;
                  notifyListeners();
                }
                break;

              case 'update':
                if (_serverFilteringEnabled &&
                    (_searchQuery != null &&
                            !_isSemanticSearch &&
                            !_matchesSearchQuery(item) ||
                        _serverFilter != null &&
                            !_matchesServerFilterLocally(item))) {
                  _items.removeWhere((existing) => existing.id == item.id);
                  notifyListeners();
                  break;
                }
                // Update existing item and move to top (newest activity / recopy)
                final index = _items.indexWhere((i) => i.id == item.id);
                if (index != -1) {
                  _items.removeAt(index);
                  _items.insert(0, item);
                  notifyListeners();
                } else {
                  // Item not in list yet, add it (might have been created before subscription)
                  _items.insert(0, item);
                  // Bound in-memory growth — same as 'create' case
                  pruneOldestTail(_items, _historyLimit);
                  notifyListeners();
                }
                break;

              case 'delete':
                // Remove item
                _items.removeWhere((i) => i.id == record.id);
                notifyListeners();
                break;
            }
          } catch (e) {
            print('Error processing realtime event: $e');
            // Don't reload on error - just log it
          }
        },
      );

      print(
          'Started realtime subscription for clipboard collection (all items)');
      DiagnosticsService.instance.info(
          'realtime', 'clipboard realtime subscription open');
      // A PocketBase restart drops this stream silently. Re-subscribe once the
      // SDK reports the disconnect; the reason is in the Logs tab.
      if (!_disconnectWired) {
        _disconnectWired = true;
        _pocketBaseService.addRealtimeDisconnectListener('clipboard', () {
          DiagnosticsService.instance.warn('realtime',
              'clipboard realtime stream dropped; re-subscribing. '
              'Usually means PocketBase restarted.');
          _realtimeSubscription = null;
          if (_resubscribePending) return;
          _resubscribePending = true;
          Future<void>.delayed(const Duration(seconds: 3), () {
            _resubscribePending = false;
            if (_realtimeReady) _startRealtimeSubscription();
          });
        });
      }
    } catch (e) {
      print('Error starting realtime subscription: $e');
      DiagnosticsService.instance.error('realtime',
          'clipboard realtime subscription failed; will retry on next load',
          error: e);
    }
  }

  bool _disconnectWired = false;

  /// Single-flight guard: a disconnect burst must schedule ONE re-subscribe,
  /// never one per event (each scheduled attempt subscribed again, and every
  /// failure re-armed the loop — the storm that saturated Dart's GC).
  bool _resubscribePending = false;

  Future<void> loadTags() async {
    try {
      _tags = await _pocketBaseService.getTags();
      // Update favorites tag ID if found
      final favoritesTag = _tags.firstWhere(
        (tag) => tag.name.toLowerCase() == 'favorites',
        orElse: () => Tag(
          id: '',
          name: '',
          color: '#FFD700',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          userId: '',
        ),
      );
      if (favoritesTag.id.isNotEmpty) {
        _favoritesTagId = favoritesTag.id;
      }
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
    }
  }

  Future<void> loadGroups() async {
    try {
      _groups = await _pocketBaseService.getGroups();
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
    }
  }

  Future<ClipboardGroup?> createGroup(
      String name, String color, String description) async {
    try {
      final group =
          await _pocketBaseService.createGroup(name, color, description);
      _groups.add(group);
      _groups.sort((a, b) => a.name.compareTo(b.name));
      notifyListeners();
      return group;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<void> updateGroup(
      String id, String name, String color, String description) async {
    try {
      final updated = await _pocketBaseService.updateGroup(id, {
        'name': name,
        'color': color,
        'description': description,
      });
      final idx = _groups.indexWhere((g) => g.id == id);
      if (idx >= 0) {
        _groups[idx] = updated;
        _groups.sort((a, b) => a.name.compareTo(b.name));
      }
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
    }
  }

  Future<void> deleteGroup(String id) async {
    try {
      await _pocketBaseService.deleteGroup(id);
      _groups.removeWhere((g) => g.id == id);
      // Clear group from items in memory
      for (int i = 0; i < _items.length; i++) {
        if (_items[i].groupId == id) {
          _items[i] = _items[i].copyWith(groupId: null);
        }
      }
      if (_filterGroupId == id) _filterGroupId = null;
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
    }
  }

  Future<void> assignItemToGroup(String itemId, String? groupId) async {
    try {
      await _pocketBaseService.setItemGroup(itemId, groupId);
      final idx = _items.indexWhere((i) => i.id == itemId);
      if (idx >= 0) {
        _items[idx] = _items[idx].copyWith(groupId: groupId);
        notifyListeners();
      }
    } catch (e) {
      _error = e.toString();
      notifyListeners();
    }
  }

  Future<void> refresh() async {
    // Temporarily disable realtime to avoid conflicts during refresh
    final wasRealtimeReady = _realtimeReady;
    _realtimeReady = false;

    // `_ensureFavoritesTag` seeds any missing default tags and then calls
    // `loadTags` itself. Running `loadTags()` alongside it here started two
    // concurrent tag fetches that both assigned `_tags`, so a slow response
    // could publish a pre-seed list and hide the starter tags.
    await Future.wait([
      loadItems(),
      loadGroups(),
      _ensureFavoritesTag(),
    ]);

    // Re-enable realtime after refresh
    _realtimeReady = wasRealtimeReady;
  }

  /// Reloads only tags and workspaces.
  ///
  /// Those live in their own collections and are edited in the Settings window,
  /// which is a separate engine with its own provider. Without a refresh the
  /// panel keeps a stale tag list until restart, so a tag created in Settings
  /// would not appear on cards. History is deliberately not reloaded here: that
  /// was the overlapping full-list load the panel no longer does on focus.
  Future<void> refreshMetadata() async {
    await Future.wait([
      loadTags(),
      loadGroups(),
    ]);
  }

  /// Load the next page of clipboard items and append to _items.
  /// No-op if already loading more or no more items exist.
  Future<void> loadMore() async {
    if (_isLoadingMore || !_hasMore) return;

    _isLoadingMore = true;
    notifyListeners();

    try {
      final nextPage = _currentPage + 1;
      final newItems = await _pocketBaseService.getClipboardItems(
        page: nextPage,
        perPage: _perPage,
        filter: _serverFilteringEnabled ? _serverFilter : null,
        search:
            _serverFilteringEnabled && !_isSemanticSearch ? _searchQuery : null,
      );

      if (newItems.isEmpty) {
        _hasMore = false;
      } else {
        // Realtime may have inserted a record while this page was loading.
        // Never let pagination create duplicate keys or duplicate visual cards.
        _items = uniqueItemsById([..._items, ...newItems]);
        for (final item in newItems) {
          UrlMetadataService.instance.seedFromItem(item);
        }
        UrlMetadataService.instance.prefetchBatch(newItems, _pocketBaseService,
            enabled: _clipboardService.prefetchUrlMetadata);
        _currentPage = nextPage;
        _hasMore = newItems.length >= _perPage;
      }
    } catch (e) {
      print('loadMore error: $e');
    } finally {
      _isLoadingMore = false;
      notifyListeners();
    }
  }

  /// Creates any missing default tags and refreshes the in-memory tag list.
  ///
  /// This is the single owner of tag loading during startup/refresh: it fetches,
  /// seeds, then reloads once, so callers must not also call [loadTags] in
  /// parallel.
  Future<void> _ensureFavoritesTag() async {
    try {
      final favoritesId = await ensureDefaultTags(
        fetchTags: _pocketBaseService.getTags,
        // createTag returns null when the server rejects the name (for example
        // because another engine created it first); rethrow so seeding can
        // re-read and adopt the existing tag instead of silently skipping it.
        createTag: (name, color) async {
          final tag = await createTag(name, color);
          if (tag == null) {
            throw Exception('Could not create tag "$name"');
          }
          return tag;
        },
      );
      _favoritesTagId = favoritesId;
      // Refresh the in-memory list so starter tags appear immediately.
      await loadTags();
    } catch (e) {
      print('Error ensuring default tags: $e');
    }
  }

  Future<void> setSortMode(String mode) async {
    if (_sortMode == mode) return;
    _sortMode = mode;
    notifyListeners();
  }

  Future<void> createItem(String content, {List<String>? tagIds}) async {
    try {
      // Create item - realtime subscription will handle adding it to the list
      await _pocketBaseService.createClipboardItem(
        content,
        tagIds: tagIds,
      );
      // Don't add optimistically - let realtime handle it
      // This prevents duplicates when realtime fires
    } catch (e) {
      _error = e.toString();
      notifyListeners();
    }
  }

  Future<void> updateItem(ClipboardItem item) async {
    // 1. Optimistic update (for immediate UI feedback)
    final index = _items.indexWhere((i) => i.id == item.id);
    if (index != -1) {
      _items[index] = item;
      notifyListeners();
    }

    try {
      // 2. Perform network request
      final updated = await _pocketBaseService.updateClipboardItem(
        item.id,
        item.toJson(),
      );

      // 3. Confirm update (in case server changed something)
      final confirmedIndex = _items.indexWhere((i) => i.id == item.id);
      if (confirmedIndex != -1) {
        _items[confirmedIndex] = updated;
        notifyListeners();
      }
    } catch (e) {
      // 4. Rollback on error
      _error = e.toString();
      // Revert if we can find the original item, or just reload everything
      await loadItems(); // Safest rollback strategy
      notifyListeners();
    }
  }

  Future<void> deleteItem(String id) async {
    // 1. Optimistic update
    final index = _items.indexWhere((item) => item.id == id);
    if (index == -1) return; // Item not found

    final deletedItem = _items[index];
    // Tell clipboard monitor not to re-add this content immediately
    _clipboardService.markContentDeleted(deletedItem.displayContent);
    _items.removeAt(index);
    notifyListeners();

    try {
      // 2. Perform network request
      await _pocketBaseService.deleteClipboardItem(id);
    } catch (e) {
      // 3. Rollback on error
      final errorStr = e.toString();
      if (errorStr.contains('404')) {
        // Item already deleted on server, ignore
        return;
      }

      // Restore item
      _items.insert(index, deletedItem);
      _error = errorStr;
      notifyListeners();
    }
  }

  Future<void> toggleFavorite(ClipboardItem item) async {
    try {
      // Ensure Favorites tag exists
      await _ensureFavoritesTag();
      if (_favoritesTagId == null) {
        print('Favorites tag not available');
        return;
      }

      final currentTagIds = List<String>.from(item.tagIds);
      final isFavorited = currentTagIds.contains(_favoritesTagId);

      if (isFavorited) {
        // Remove from favorites
        currentTagIds.remove(_favoritesTagId);
      } else {
        // Add to favorites
        currentTagIds.add(_favoritesTagId!);
      }

      final updated = item.copyWith(tagIds: currentTagIds);
      await updateItem(updated);
    } catch (e) {
      _error = e.toString();
      notifyListeners();
    }
  }

  bool isFavorited(ClipboardItem item) {
    if (_favoritesTagId == null) return false;
    return item.tagIds.contains(_favoritesTagId);
  }

  // ── Advanced search filters ──────────────────────────────────────

  String? get filterTagId => _filterTagId;
  String? get filterAiTag => _filterAiTag;
  String? get filterGroupId => _filterGroupId;
  String? get filterSourceApp => _filterSourceApp;
  String? get filterTriageCategory => _filterTriageCategory;
  ContentTypeFilter get filterContentType => _filterContentType;
  DateTime? get filterDateFrom => _filterDateFrom;
  DateTime? get filterDateTo => _filterDateTo;
  bool get filterAiAnalyzed => _filterAiAnalyzed;
  bool get filterFavorites => _filterFavorites;

  /// Check if any advanced filter is active (excluding sort)
  bool get hasActiveFilters =>
      _filterTagId != null ||
      _filterAiTag != null ||
      _filterGroupId != null ||
      _filterSourceApp != null ||
      _filterTriageCategory != null ||
      _filterContentType != ContentTypeFilter.all ||
      _filterDateFrom != null ||
      _filterDateTo != null ||
      _filterAiAnalyzed ||
      _filterFavorites;

  void setFilterTagId(String? tagId) {
    _filterTagId = tagId;
    _scheduleServerFilterReload();
  }

  /// Filter by an AI tag shown on the cards (tapping a tag chip toggles it).
  void setFilterAiTag(String? tag) {
    _filterAiTag = tag;
    _scheduleServerFilterReload();
  }

  void setFilterGroupId(String? groupId) {
    _filterGroupId = groupId;
    _scheduleServerFilterReload();
  }

  void setFilterSourceApp(String? app) {
    _filterSourceApp = app;
    _scheduleServerFilterReload();
  }

  void setFilterTriageCategory(String? category) {
    _filterTriageCategory = category;
    _scheduleServerFilterReload();
  }

  void setFilterContentType(ContentTypeFilter type) {
    _filterContentType = type;
    _filterDebounce?.cancel();
    _filterDebounce = Timer(const Duration(milliseconds: 200), loadItems);
    notifyListeners();
  }

  void setFilterDateRange(DateTime? from, DateTime? to) {
    _filterDateFrom = from;
    _filterDateTo = to;
    _scheduleServerFilterReload();
  }

  void setFilterAiAnalyzed(bool value) {
    _filterAiAnalyzed = value;
    _scheduleServerFilterReload();
  }

  void setFilterFavorites(bool value) {
    _filterFavorites = value;
    _scheduleServerFilterReload();
  }

  void _scheduleServerFilterReload() {
    _filterDebounce?.cancel();
    _filterDebounce = Timer(const Duration(milliseconds: 200), loadItems);
    notifyListeners();
  }

  bool _matchesSearchQuery(ClipboardItem item) {
    final query = _searchQuery?.toLowerCase();
    if (query == null || query.isEmpty) return true;
    return item.displayContent.toLowerCase().contains(query) ||
        (item.json?.toString().toLowerCase().contains(query) ?? false);
  }

  String? get _serverFilter {
    final clauses = <String>[];
    if (_filterTagId != null) clauses.add('tags_relation = "$_filterTagId"');
    if (_filterAiTag != null) {
      // Verified against a live database: `ai.tags ?= "x"` matches 0 records
      // for JSON-array tags, while `?~` correctly matches any element
      // (substring semantics; PocketBase has no exact-match JSON element
      // operator, so word-boundary precision is traded for correct recall).
      final quotedTag = jsonEncode(_filterAiTag);
      clauses.add('ai.tags ?~ $quotedTag');
    }
    if (_filterGroupId != null) clauses.add('group = "$_filterGroupId"');
    if (_filterTriageCategory != null) {
      clauses.add('ai._triage.category = "$_filterTriageCategory"');
    }
    if (_filterDateFrom != null) {
      clauses.add('created_at >= "${_pbFilterDateTime(_filterDateFrom!)}"');
    }
    if (_filterDateTo != null) {
      clauses.add('created_at <= "${_pbFilterDateTime(_filterDateTo!)}"');
    }
    if (_filterAiAnalyzed) clauses.add('ai != null && ai != ""');
    if (_filterFavorites && _favoritesTagId != null) {
      clauses.add('tags_relation = "$_favoritesTagId"');
    }
    return clauses.isEmpty ? null : clauses.join(' && ');
  }

  String _pbFilterDateTime(DateTime value) =>
      value.toUtc().toIso8601String().replaceFirst('T', ' ');

  bool _matchesServerFilterLocally(ClipboardItem item) {
    if (_filterTagId != null && !item.tagIds.contains(_filterTagId)) {
      return false;
    }
    if (_filterAiTag != null && !item.aiTags.contains(_filterAiTag)) {
      return false;
    }
    if (_filterGroupId != null && item.groupId != _filterGroupId) return false;
    if (_filterSourceApp != null &&
        !(item.sourceApp
                ?.toLowerCase()
                .contains(_filterSourceApp!.toLowerCase()) ??
            false)) {
      return false;
    }
    if (_filterTriageCategory != null &&
        item.triageCategory != _filterTriageCategory) {
      return false;
    }
    if (_filterDateFrom != null && item.createdAt.isBefore(_filterDateFrom!)) {
      return false;
    }
    if (_filterDateTo != null && item.createdAt.isAfter(_filterDateTo!)) {
      return false;
    }
    if (_filterAiAnalyzed && !item.hasAiAnalysis) return false;
    if (_filterFavorites && !isFavorited(item)) return false;
    return true;
  }

  /// Clear all advanced filters (keep search query and sort mode)
  void clearFilters() {
    _filterTagId = null;
    _filterAiTag = null;
    _filterGroupId = null;
    _filterSourceApp = null;
    _filterTriageCategory = null;
    _filterContentType = ContentTypeFilter.all;
    _filterDateFrom = null;
    _filterDateTo = null;
    _filterAiAnalyzed = false;
    _filterFavorites = false;
    _scheduleServerFilterReload();
  }

  /// Whether more items can be loaded from the server.
  bool get hasMore => _hasMore;

  /// Whether a loadMore() call is in progress.
  bool get isLoadingMore => _isLoadingMore;

  /// Get the number of items matching current filters (for badge display)
  int get filteredCount =>
      (_cachedFilteredList ??= _computeFilteredList()).length;

  List<ClipboardItem> get filteredItems {
    return _cachedFilteredList ??= _computeFilteredList();
  }

  /// Internal: apply all filters + sort, return filtered list
  List<ClipboardItem> _computeFilteredList() {
    List<ClipboardItem> list = List.from(_items);

    // 1. Search filter (text or semantic vector)
    if (_searchQuery != null && _searchQuery!.isNotEmpty) {
      if (_isSemanticSearch &&
          _semanticResults != null &&
          _semanticResults!.isNotEmpty) {
        final itemMap = {for (var item in list) item.id: item};
        list = _semanticResults!
            .where((r) => itemMap.containsKey(r.id))
            .map((r) => itemMap[r.id]!)
            .toList();
      } else if (!_serverFilteringEnabled || _isSemanticSearch) {
        final query = _searchQuery!.toLowerCase();
        list = list.where((item) {
          return item.displayContent.toLowerCase().contains(query);
        }).toList();
      }
    }

    // 2. Tag filter
    if (_filterTagId != null) {
      list = list.where((item) => item.tagIds.contains(_filterTagId)).toList();
    }

    // 2a. AI tag filter (tags rendered as chips on the cards)
    if (_filterAiTag != null) {
      list = list.where((item) => item.aiTags.contains(_filterAiTag)).toList();
    }

    // 2b. Group filter
    if (_filterGroupId != null) {
      list = list.where((item) => item.groupId == _filterGroupId).toList();
    }

    // 2c. Source app filter
    if (_filterSourceApp != null) {
      list = list
          .where((item) =>
              item.sourceApp != null &&
              item.sourceApp!
                  .toLowerCase()
                  .contains(_filterSourceApp!.toLowerCase()))
          .toList();
    }

    // 2d. Triage category filter
    if (_filterTriageCategory != null) {
      list = list
          .where((item) => item.triageCategory == _filterTriageCategory)
          .toList();
    }

    // 3. Content type filter
    if (_filterContentType != ContentTypeFilter.all) {
      list = list
          .where((item) => matchesContentTypeFilter(item, _filterContentType))
          .toList();
    }

    // 4. Date range filter
    if (_filterDateFrom != null) {
      list = list
          .where((item) => !item.createdAt.isBefore(_filterDateFrom!))
          .toList();
    }
    if (_filterDateTo != null) {
      list = list
          .where((item) => !item.createdAt.isAfter(_filterDateTo!))
          .toList();
    }

    // 5. AI analyzed filter
    if (_filterAiAnalyzed) {
      list = list.where((item) => item.hasAiAnalysis).toList();
    }

    // 6. Favorites filter
    if (_filterFavorites) {
      list = list.where((item) => isFavorited(item)).toList();
    }

    // 7. Apply sorting
    switch (_sortMode) {
      case 'date_asc':
        list.sort((a, b) => a.effectiveDate.compareTo(b.effectiveDate));
        break;
      case 'text_asc':
        list.sort((a, b) => a.displayContent.compareTo(b.displayContent));
        break;
      case 'text_desc':
        list.sort((a, b) => b.displayContent.compareTo(a.displayContent));
        break;
      case 'date_desc':
      default:
        list.sort((a, b) => b.effectiveDate.compareTo(a.effectiveDate));
        break;
    }

    return list;
  }

  Future<void> copyItem(ClipboardItem item) async {
    try {
      final existingIndex = _items.indexWhere((i) => i.id == item.id);
      final currentItem = existingIndex != -1 ? _items[existingIndex] : item;

      final now = DateTime.now().toIso8601String();
      final updatedCopiedAt = List<String>.from(currentItem.copiedAt)..add(now);

      if (item.file != null && item.file!.isNotEmpty) {
        await _clipboardService.copyImageFromClipboard(item.id, item.file!);
      } else {
        await _clipboardService.copyToClipboard(item.displayContent);
      }

      // Optimistic local update so UI shows new count immediately and moves to top
      final updatedItem = currentItem.copyWith(
        copiedAt: updatedCopiedAt,
        updatedAt: DateTime.now(),
      );
      if (existingIndex != -1) {
        _items.removeAt(existingIndex);
        _items.insert(0, updatedItem);
        notifyListeners();
      }

      // Persist copied_at to server and refresh from response
      final confirmed = await _pocketBaseService.updateClipboardItem(
        item.id,
        {
          'copied_at': updatedCopiedAt,
          'updated_at': now,
        },
      );
      final confirmedIndex = _items.indexWhere((i) => i.id == item.id);
      if (confirmedIndex != -1) {
        _items[confirmedIndex] = confirmed;
        notifyListeners();
      }
    } catch (e) {
      _error = e.toString();
      notifyListeners();
    }
  }

  void setSearchQuery(
    String? query, {
    String? embeddingBaseUrl,
    String? embeddingApiKey,
    String? embeddingModel,
    bool? rerank,
    String? rerankEndpoint,
    String? rerankModel,
    String? rerankApiKey,
  }) {
    final normalizedQuery = query?.trim();
    final changed = _searchQuery !=
        (normalizedQuery == null || normalizedQuery.isEmpty
            ? null
            : normalizedQuery);
    _searchQuery = normalizedQuery == null || normalizedQuery.isEmpty
        ? null
        : normalizedQuery;
    if (changed && !_isSemanticSearch && _serverFilteringEnabled) {
      _searchDebounce?.cancel();
      _searchDebounce = Timer(const Duration(milliseconds: 300), () {
        loadItems();
      });
    }
    if (_isSemanticSearch && _searchQuery != null) {
      triggerSemanticSearch(
        baseUrl: embeddingBaseUrl,
        apiKey: embeddingApiKey,
        model: embeddingModel,
        rerank: rerank,
        rerankEndpoint: rerankEndpoint,
        rerankModel: rerankModel,
        rerankApiKey: rerankApiKey,
      );
    } else {
      _semanticResults = null;
      notifyListeners();
    }
  }

  void toggleSemanticSearch({
    String? embeddingBaseUrl,
    String? embeddingApiKey,
    String? embeddingModel,
    bool? rerank,
    String? rerankEndpoint,
    String? rerankModel,
    String? rerankApiKey,
  }) {
    _isSemanticSearch = !_isSemanticSearch;
    if (_isSemanticSearch &&
        _searchQuery != null &&
        _searchQuery!.trim().isNotEmpty) {
      triggerSemanticSearch(
        baseUrl: embeddingBaseUrl,
        apiKey: embeddingApiKey,
        model: embeddingModel,
        rerank: rerank,
        rerankEndpoint: rerankEndpoint,
        rerankModel: rerankModel,
        rerankApiKey: rerankApiKey,
      );
    } else {
      _semanticResults = null;
      notifyListeners();
    }
  }

  void setSemanticSearch(
    bool enabled, {
    String? embeddingBaseUrl,
    String? embeddingApiKey,
    String? embeddingModel,
    bool? rerank,
    String? rerankEndpoint,
    String? rerankModel,
    String? rerankApiKey,
  }) {
    if (_isSemanticSearch == enabled) return;
    _isSemanticSearch = enabled;
    if (_isSemanticSearch &&
        _searchQuery != null &&
        _searchQuery!.trim().isNotEmpty) {
      triggerSemanticSearch(
        baseUrl: embeddingBaseUrl,
        apiKey: embeddingApiKey,
        model: embeddingModel,
        rerank: rerank,
        rerankEndpoint: rerankEndpoint,
        rerankModel: rerankModel,
        rerankApiKey: rerankApiKey,
      );
    } else {
      _semanticResults = null;
      notifyListeners();
    }
  }

  Future<void> triggerSemanticSearch({
    String? baseUrl,
    String? apiKey,
    String? model,
    bool? rerank,
    String? rerankEndpoint,
    String? rerankModel,
    String? rerankApiKey,
  }) async {
    final generation = ++_semanticSearchGeneration;
    final query = _searchQuery;
    if (query == null || query.trim().isEmpty) {
      _semanticResults = null;
      notifyListeners();
      return;
    }

    _isSearchingSemantic = true;
    notifyListeners();

    try {
      final queryEmbedding =
          await VectorSearchService.instance.generateEmbedding(
        query.trim(),
        baseUrl: baseUrl ?? 'http://127.0.0.1:11434/v1',
        apiKey: apiKey,
        model: model ?? 'BAAI/bge-m3',
      );

      if (generation != _semanticSearchGeneration) return;
      if (queryEmbedding != null && queryEmbedding.isNotEmpty) {
        final scored = VectorSearchService.instance.rankItems(
          queryEmbedding,
          _items,
          minScore: 0.15,
        );

        List<ClipboardItem> finalItems = scored.map((s) => s.item).toList();

        if (rerank == true && finalItems.isNotEmpty) {
          final rerankedScored = await RerankService.instance.rerank(
            query: query.trim(),
            items: finalItems,
            endpoint: rerankEndpoint ?? 'http://127.0.0.1:11434/v1/rerank',
            model: rerankModel ?? 'BAAI/bge-reranker-v2-m3',
            apiKey: rerankApiKey,
          );
          finalItems = rerankedScored.map((s) => s.item).toList();
        }

        _semanticResults = finalItems;
      } else {
        _semanticResults = null;
      }
    } catch (e) {
      debugPrint('Semantic search error: $e');
      _semanticResults = null;
      if (generation == _semanticSearchGeneration) {
        _isSearchingSemantic = false;
        notifyListeners();
      }
    }
  }

  Future<Tag?> createTag(String name, String color) async {
    try {
      final tag = await _pocketBaseService.createTag(name, color);
      _tags.add(tag);
      _tags.sort((a, b) => a.name.compareTo(b.name));
      _error = null;
      notifyListeners();
      return tag;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<void> deleteTag(String id) async {
    try {
      await _pocketBaseService.deleteTag(id);
      _tags.removeWhere((tag) => tag.id == id);
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
    }
  }

  // ── Batch operations ────────────────────────────────────────────

  void toggleSelectionMode() {
    _selectionMode = !_selectionMode;
    if (!_selectionMode) _selectedIds.clear();
    notifyListeners();
  }

  void toggleItemSelection(String id) {
    if (_selectedIds.contains(id)) {
      _selectedIds.remove(id);
    } else {
      _selectedIds.add(id);
    }
    notifyListeners();
  }

  void toggleSelectAll() {
    if (allSelected) {
      _selectedIds.clear();
    } else {
      _selectedIds.addAll(_items.map((item) => item.id));
    }
    notifyListeners();
  }

  bool isSelected(String id) => _selectedIds.contains(id);

  Future<void> batchDelete() async {
    if (_selectedIds.isEmpty) return;

    final idsToDelete = Set<String>.from(_selectedIds);
    final preservedItems =
        _items.where((item) => !idsToDelete.contains(item.id)).toList();

    // Mark contents as deleted to prevent clipboard re-adds
    for (final item in _items) {
      if (idsToDelete.contains(item.id)) {
        _clipboardService.markContentDeleted(item.displayContent);
      }
    }

    // Optimistic removal
    _items = preservedItems;
    _selectedIds.clear();
    _selectionMode = false;
    notifyListeners();

    // Delete on server
    final errors = <String>[];
    for (final id in idsToDelete) {
      try {
        await _pocketBaseService.deleteClipboardItem(id);
      } catch (e) {
        final errStr = e.toString();
        if (!errStr.contains('404')) {
          errors.add('$id: $errStr');
        }
      }
    }

    if (errors.isNotEmpty) {
      _error = 'Some items failed to delete: ${errors.join(', ')}';
      await loadItems(); // Reload to restore server state
      _error =
          'Some items failed to delete: ${errors.join(', ')}'; // restore: loadItems clears _error
      notifyListeners();
    }
  }

  Future<void> batchSetTag(String tagId, String tagName) async {
    if (_selectedIds.isEmpty) return;

    final idsToTag = Set<String>.from(_selectedIds);

    // Optimistic local update
    for (int i = 0; i < _items.length; i++) {
      if (idsToTag.contains(_items[i].id)) {
        final tags = List<String>.from(_items[i].tagIds);
        if (!tags.contains(tagId)) {
          tags.add(tagId);
          _items[i] = _items[i].copyWith(tagIds: tags);
        }
      }
    }
    _selectedIds.clear();
    _selectionMode = false;
    notifyListeners();

    // Persist to server
    final errors = <String>[];
    for (final id in idsToTag) {
      try {
        final item = _items.firstWhere((i) => i.id == id);
        await _pocketBaseService.updateClipboardItem(id, item.toJson());
      } catch (e) {
        errors.add('$id: ${e.toString()}');
      }
    }

    if (errors.isNotEmpty) {
      _error = 'Some items failed to tag: ${errors.join(', ')}';
      await loadItems(); // Reload to restore server state
      _error =
          'Some items failed to tag: ${errors.join(', ')}'; // restore: loadItems clears _error
      notifyListeners();
    }
  }

  Future<void> batchAssignGroup(String? groupId) async {
    if (_selectedIds.isEmpty) return;

    final idsToGroup = Set<String>.from(_selectedIds);

    // Optimistic local update
    for (int i = 0; i < _items.length; i++) {
      if (idsToGroup.contains(_items[i].id)) {
        _items[i] = _items[i].copyWith(groupId: groupId);
      }
    }
    _selectedIds.clear();
    _selectionMode = false;
    notifyListeners();

    // Persist to server
    final errors = <String>[];
    for (final id in idsToGroup) {
      try {
        await _pocketBaseService.setItemGroup(id, groupId);
      } catch (e) {
        errors.add('$id: ${e.toString()}');
      }
    }

    if (errors.isNotEmpty) {
      _error = 'Some items failed to group: ${errors.join(', ')}';
      await loadItems();
      _error = 'Some items failed to group: ${errors.join(', ')}';
      notifyListeners();
    }
  }

  // ── Paste-stack operations ───────────────────────────────────────

  /// Toggle paste-stack mode. Exits selection mode if active.
  void togglePasteStackMode() {
    _pasteStackMode = !_pasteStackMode;
    if (!_pasteStackMode) _pasteStack.clear();
    // Paste-stack and selection modes are mutually exclusive
    if (_selectionMode) toggleSelectionMode();
    notifyListeners();
  }

  /// Queue an item for sequential pasting. Does nothing outside paste-stack mode.
  void queuePasteItem(ClipboardItem item) {
    if (!_pasteStackMode) return;
    // Avoid duplicates
    if (_pasteStack.any((i) => i.id == item.id)) return;
    _pasteStack.add(item);
    notifyListeners();
  }

  /// Remove an item from the paste-stack queue.
  void removeFromPasteStack(String itemId) {
    _pasteStack.removeWhere((i) => i.id == itemId);
    if (_pasteStack.isEmpty) _pasteStackMode = false;
    notifyListeners();
  }

  /// Paste the next item in the stack. Returns true if there are more remaining.
  /// Respects [pasteStackOrder]: FIFO (oldest first) or LIFO (newest first).
  Future<bool> pasteNext() async {
    if (_pasteStack.isEmpty) return false;
    final item = _pasteStackOrder == PasteStackOrder.lifo
        ? _pasteStack.removeLast()
        : _pasteStack.removeAt(0);
    await copyItem(item);
    if (_pasteStack.isEmpty) _pasteStackMode = false;
    notifyListeners();
    return _pasteStack.isNotEmpty;
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _filterDebounce?.cancel();
    _semanticSearchGeneration++;
    // Unsubscribe from realtime updates
    if (_realtimeSubscription != null) {
      try {
        _pocketBaseService.client.collection('clipboard').unsubscribe('*');
      } catch (e) {
        print('Error unsubscribing from realtime: $e');
      }
    }
    _clipboardService.stopMonitoring();
    super.dispose();
  }
}

/// Filter options for clipboard content types
enum ContentTypeFilter {
  all('All'),
  text('Text'),
  images('Images'),
  json('JSON'),
  code('Code'),
  urls('URLs');

  final String displayName;
  const ContentTypeFilter(this.displayName);
}

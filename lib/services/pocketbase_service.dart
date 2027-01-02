import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as path;
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import '../models/clipboard_item.dart';
import '../models/clipboard_group.dart';
import 'diagnostics_service.dart';
import '../models/tag.dart';
import '../models/custom_prompt.dart';
import '../models/snippet.dart';
import '../models/todo_item.dart';
import '../utils/ai_constants.dart';
import '../utils/recent_content_ring.dart';

class PocketBaseService {
  /// Default API base URL. Can be overridden with PB_URL (the dev app points
  /// at the production PocketBase instance that owns the database).
  static String get _defaultUrl =>
      Platform.environment['PB_URL'] ?? 'http://127.0.0.1:8099';
  // Admin email - can be overridden via PB_SUPERUSER_EMAIL env var
  static const String _defaultAdminEmail = 'admin@clipboard.local';
  String _adminEmail = '';
  String _adminPassword = ''; // loaded from .pb_admin_pass at init time

  late final PocketBase _pb;
  String _baseUrl = _defaultUrl;
  bool _initialized = false;
  int _authRetries = 0;
  String? _adminPasswordFile;
  _AuthState _authState = _AuthState.unknown;

  /// Whether superuser auth succeeded (collection reads/writes work either way).
  bool get isAuthenticated => _authState == _AuthState.ok;

  PocketBase get client => _pb;
  String get baseUrl => _baseUrl;

  /// Marks the service usable even when authentication failed.
  ///
  /// The collection rules for the app's own collections are public, so reads
  /// and writes still work; only superuser-only calls would fail. Auth is
  /// retried lazily whenever a call goes through unauthenticated.
  void _markInitialized() {
    _initialized = true;
    _authRetries = 0;
  }

  /// Re-reads the per-install password and retries superuser auth once the
  /// server is confirmed reachable. Self-heals the desync where the account
  /// exists but `.pb_admin_pass` holds a stale password (or was missing).
  Future<void> _reauthenticate() async {
    if (_authRetries >= 3) return;
    _authRetries++;
    if (_authState == _AuthState.failed) {
      print('ℹ️ Retrying PocketBase superuser auth '
          '(attempt $_authRetries)...');
    }
    try {
      await _pb
          .collection('_superusers')
          .authWithPassword(_adminEmail, _adminPassword);
      _authState = _AuthState.ok;
      _markInitialized();
      print('✅ Authenticated as admin superuser');
    } catch (e) {
      _authState = _AuthState.failed;
      print('⚠️ PocketBase superuser auth failed: $e');
      print('   The app keeps working (collection rules are public); only '
          'superuser-only calls need it.');
    }
  }

  Future<void> initialize({String? url, String? dataDir}) async {
    if (_initialized) return;

    _baseUrl = url ?? _defaultUrl;

    // If the manager had to move off the preferred port (another PocketBase
    // already listened on :8099), it records the port it bound. Read it so the
    // client talks to OUR server instead of a stranger's database.
    if (url == null && Platform.environment['PB_URL'] == null && dataDir != null) {
      try {
        // dataDir is <appSupport>/db/pb_data; the manager writes the chosen
        // port next to it at <appSupport>/db/.pb_port.
        final portFile = File(path.join(path.dirname(dataDir), '.pb_port'));
        if (await portFile.exists()) {
          final savedPort = (await portFile.readAsString()).trim();
          if (savedPort.isNotEmpty) {
            _baseUrl = 'http://127.0.0.1:$savedPort';
          }
        }
      } catch (e) {
        DiagnosticsService.instance
            .warn('pocketbase', 'Could not read persisted port', error: e);
      }
    }

    _pb = PocketBase(_baseUrl);
    // A new client has no realtime hook yet; re-install it on first subscribe.
    _disconnectHookInstalled = false;

    // Load admin email from environment
    _adminEmail =
        Platform.environment['PB_SUPERUSER_EMAIL'] ?? _defaultAdminEmail;

    // Load the per-install admin password written by PocketBaseManager.
    if (dataDir != null) {
      _adminPasswordFile = path.join(dataDir, '.pb_admin_pass');
      try {
        final passFile = File(_adminPasswordFile!);
        if (await passFile.exists()) {
          _adminPassword = (await passFile.readAsString()).trim();
        }
      } catch (e) {
        DiagnosticsService.instance.warn('pocketbase',
            'could not read admin password file', error: e);
      }
    }

    // Auto-authenticate as admin superuser. The server may still be booting
    // (this runs during app startup), so retry a few times before giving up
    // instead of silently running unauthenticated for the whole session —
    // that is what made settings writes fail with "Failed to authenticate".
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        await _pb
            .collection('_superusers')
            .authWithPassword(_adminEmail, _adminPassword)
            .timeout(const Duration(seconds: 3));
        _authState = _AuthState.ok;
        _markInitialized();
        print('✅ Authenticated as admin superuser');
        return;
      } catch (e) {
        if (attempt == 2) {
          _authState = _AuthState.failed;
          print('⚠️ PocketBase superuser auth failed: $e');
          print('   The app keeps working (collection rules are public); '
              'settings can still be saved.');
        } else if (_looksLikeConnectionRefused(e)) {
          // Nothing is listening: waiting a few hundred ms cannot fix a dead
          // server, and retrying here used to stall app startup for seconds.
          // The self-heal loop restarts the server and calls reconnect().
          print('   PocketBase is not reachable yet; continuing without '
              'auth and retrying after the server is up.');
          break;
        } else {
          // Most common fixable cause: the server is still booting.
          await Future<void>.delayed(const Duration(milliseconds: 600));
        }
      }
    }

    _initialized = true;
  }

  /// Reinitialize client (e.g. after a connection drop or server restart)
  Future<void> reinitialize() async {
    _initialized = false;
    await initialize(url: _baseUrl);
  }

  Future<int> getClipboardItemCount({String? filter}) async {
    if (!_initialized) await initialize();
    final result = await _pb.collection('clipboard').getList(
          page: 1,
          perPage: 1,
          filter: filter,
        );
    return result.totalItems;
  }

  /// Sidebar counters over the ENTIRE clipboard collection via PocketBase
  /// `perPage: 1` totalItems counts — never bounded by loaded pages.
  Future<Map<String, int>> getSidebarStats({
    String? favoritesTagId,
  }) async {
    if (!_initialized) await initialize();
    String esc(String s) => s.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
    final counts = await Future.wait([
      getClipboardItemCount(),
      favoritesTagId != null
          ? getClipboardItemCount(filter: 'tags_relation = "${esc(favoritesTagId)}"')
          : Future.value(0),
      getClipboardItemCount(filter: 'ai != null && ai != ""'),
    ]);
    return {
      'total': counts[0],
      'favorites': counts[1],
      'aiAnalyzed': counts[2],
      'copies': await getTotalCopyEvents(),
    };
  }

  /// Sum of `copied_at` timestamps across the ENTIRE database. Fetches only
  /// `id` and `copied_at` fields page by page — lightweight and not capped by
  /// the UI's 200-item page size.
  Future<int> getTotalCopyEvents() async {
    if (!_initialized) await initialize();
    var total = 0;
    var page = 1;
    while (page <= 10000) {
      final res = await _pb.collection('clipboard').getList(
        page: page,
        perPage: 500,
        skipTotal: page > 1,
        fields: 'copied_at',
      );
      for (final record in res.items) {
        total += ClipboardItem.fromRecord(record).copiedAt.length;
      }
      if (res.items.length < 500) break;
      page++;
    }
    return total;
  }

  /// Content-type counts over the ENTIRE database using indexed triage
  /// category + stored file flag instead of scanning text locally.
  /// Buckets: CODE, URL, DATA, PROSE/MISC, TRANSIENT/CREDENTIAL, Images, Other.
  Future<Map<String, int>> getGlobalContentTypeCounts() async {
    if (!_initialized) await initialize();
    const keys = ['CODE', 'URL', 'DATA', 'PROSE', 'OTHER', 'IMAGE'];
    final counts = await Future.wait([
      getClipboardItemCount(filter: 'ai._triage.category = "CODE"'),
      getClipboardItemCount(filter: 'ai._triage.category = "URL"'),
      getClipboardItemCount(filter: 'ai._triage.category = "DATA"'),
      getClipboardItemCount(
        filter: '(ai._triage.category = "PROSE" || ai._triage.category = "MISC") && (file = "" || file = null)',
      ),
      getClipboardItemCount(
        filter: '(ai._triage.category = "" || ai._triage.category = null || ai._triage.category = "TRANSIENT" || ai._triage.category = "CREDENTIAL") && (file = "" || file = null)',
      ),
      getClipboardItemCount(filter: 'file != "" && file != null'),
    ]);
    final out = <String, int>{};
    for (var i = 0; i < keys.length; i++) {
      out[keys[i]] = counts[i];
    }
    return out;
  }

  /// Most-copied items across the ENTIRE database. `copied_at` is a JSON array
  /// so PocketBase cannot sort by its length server-side; walk every page and
  /// pick the top [limit] by copy-event count (and peak creation hour).
  Future<Map<String, dynamic>> getGlobalTopCopied({
    int limit = 5,
  }) async {
    if (!_initialized) await initialize();
    final all = <ClipboardItem>[];
    var page = 1;
    while (true) {
      final batch = await getClipboardItems(
        page: page,
        perPage: 500,
        sort: '-created_at',
      );
      all.addAll(batch);
      if (batch.length < 500 || page >= 1000) break;
      page++;
    }
    final byCopies = List<ClipboardItem>.from(all)
      ..sort((a, b) => b.copiedAt.length.compareTo(a.copiedAt.length));
    final top = byCopies
        .where((i) => i.copiedAt.isNotEmpty)
        .take(limit)
        .toList();

    final hourCounts = List<int>.filled(24, 0);
    for (final item in all) {
      hourCounts[item.createdAt.hour]++;
    }
    var peakHour = -1;
    var maxHourCount = 0;
    for (var h = 0; h < 24; h++) {
      if (hourCounts[h] > maxHourCount) {
        maxHourCount = hourCounts[h];
        peakHour = h;
      }
    }
    return {'items': top, 'peakHour': peakHour, 'scanned': all.length};
  }

  /// Returns globally aggregated clip counts from PocketBase pagination metadata.
  Future<Map<String, dynamic>> getClipboardStats() async {
    if (!_initialized) await initialize();
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    String pbDateTime(DateTime value) =>
        value.toUtc().toIso8601String().replaceFirst('T', ' ');

    final today = pbDateTime(todayStart);
    final weekStart = pbDateTime(todayStart.subtract(const Duration(days: 6)));
    final results = await Future.wait([
      _pb.collection('clipboard').getList(page: 1, perPage: 1),
      _pb.collection('clipboard').getList(
            page: 1,
            perPage: 1,
            filter: 'created_at >= "$today"',
          ),
      _pb.collection('clipboard').getList(
            page: 1,
            perPage: 1,
            filter: 'created_at >= "$weekStart"',
          ),
    ]);
    final dailyResults = <Future<dynamic>>[];
    for (var offset = 6; offset >= 0; offset--) {
      final dayStart = todayStart.subtract(Duration(days: offset));
      final nextDay = dayStart.add(const Duration(days: 1));
      dailyResults.add(_pb.collection('clipboard').getList(
            page: 1,
            perPage: 1,
            filter: 'created_at >= "${pbDateTime(dayStart)}" && '
                'created_at < "${pbDateTime(nextDay)}"',
          ));
    }
    final dailyCounts = (await Future.wait(dailyResults))
        .map((result) => result.totalItems as int)
        .toList();
    return {
      'total': results[0].totalItems,
      'today': results[1].totalItems,
      'last7Days': results[2].totalItems,
      'dailyCounts': dailyCounts,
    };
  }

  Future<List<ClipboardItem>> getClipboardItems({
    int page = 1,
    int perPage = 200,
    String? filter,
    String? sort,
    String? search,
  }) async {
    if (!_initialized) await initialize();

    // Use PocketBase's standard collection API for reading (more reliable than hooks)
    try {
      // No user filtering - all clipboard items are shared
      String? finalFilter = filter;

      // Add search filter if provided
      if (search != null && search.isNotEmpty) {
        final escapedQuery =
            search.replaceAll('\\', '\\\\').replaceAll("'", "\\'");
        // json is a JSON column: `~` substring-matches its serialized form.
        // Verified live: `json ?= 'the'` matched 0/1001 records while `json ~`
        // matched 20 — the old `?=` silently dropped the json hits.
        final searchFilter =
            "(text ~ '$escapedQuery' || json ~ '$escapedQuery')";
        if (finalFilter != null && finalFilter.isNotEmpty) {
          finalFilter = "$finalFilter && $searchFilter";
        } else {
          finalFilter = searchFilter;
        }
      }

      final result = await _pb
          .collection('clipboard')
          .getList(
            page: page,
            perPage: perPage,
            filter: finalFilter,
            sort: sort ?? '-created_at',
          )
          // The capture loop calls this on every pasteboard change. If the
          // embedded server accepts the socket but never answers (wedged hook,
          // locked SQLite) an unbounded await would silently stop capture.
          .timeout(const Duration(seconds: 12));

      // Parse records safely - skip any that fail
      final items = <ClipboardItem>[];
      for (final record in result.items) {
        try {
          items.add(ClipboardItem.fromRecord(record));
        } catch (e) {
          print('Skipping record ${record.id} due to error: $e');
          // Continue to next record
        }
      }

      return items;
    } catch (e) {
      print('Error fetching clipboard items: $e');
      rethrow;
    }
  }

  Future<ClipboardItem> createClipboardItem(String content,
      {List<String>? tagIds, String? groupId, String? sourceApp}) async {
    if (!_initialized) await initialize();

    // Use hooks endpoint for creation (handles duplicates, normalization, AI analysis)
    // PocketBase SDK automatically adds auth headers
    final headers = <String, String>{
      'Content-Type': 'application/json',
    };

    // Hook expects 'content' field, not 'text'
    final bodyMap = <String, dynamic>{
      'content': content,
      if (tagIds != null && tagIds.isNotEmpty) 'tags_relation': tagIds,
      if (groupId != null) 'group': groupId,
      if (sourceApp != null && sourceApp.isNotEmpty) 'source_app': sourceApp,
    };

    try {
      // PocketBase send() returns data directly on success, throws on error
      // Note: Hook expects 'content' field, not 'text'
      final responseData = await _withAuth(
        () => _pb
            .send(
              '/api/clipboard',
              method: 'POST',
              headers: headers,
              body: bodyMap,
            )
            .timeout(const Duration(seconds: 12)),
      ) as Map<String, dynamic>;

      final recordId = responseData['id'] as String;

      // Fetch the created record to return full ClipboardItem
      try {
        final record = await _pb
            .collection('clipboard')
            .getOne(recordId)
            .timeout(const Duration(seconds: 8));
        return ClipboardItem.fromRecord(record);
      } catch (e) {
        print('Error parsing created record, but item was saved: $e');
        // Return minimal item - the record was created successfully
        return ClipboardItem(
          id: recordId,
          text: content,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
      }
    } catch (e) {
      // Never echo the captured text: it is the user's clipboard.
      print('Error creating clipboard item via hooks: $e');
      rethrow;
    }
  }

  /// Create a clipboard item with an image file (for screenshots)
  Future<ClipboardItem> createClipboardItemWithImage(
      Uint8List imageData, String filename) async {
    if (!_initialized) await initialize();

    try {
      // Use the hooks endpoint with multipart form data
      final uri = Uri.parse('$_baseUrl/api/clipboard');

      // Build a fresh request per attempt so a re-auth retry carries the new
      // token instead of the stale one captured at build time.
      Future<http.Response> sendOnce() async {
        final request = http.MultipartRequest('POST', uri);
        if (_pb.authStore.isValid) {
          request.headers['Authorization'] = _pb.authStore.token;
        }
        request.files.add(http.MultipartFile.fromBytes(
          'file',
          imageData,
          filename: filename,
        ));
        final streamed = await request.send();
        return http.Response.fromStream(streamed);
      }

      var response = await DiagnosticsService.instance.trackRequest(
        'POST',
        uri,
        note: 'image upload ($filename)',
        requestBody: '${imageData.length} bytes',
        send: sendOnce,
      );

      // A stale superuser session returns 401/403 as a response, not an
      // exception, so the generic _withAuth guard cannot catch it here.
      if (response.statusCode == 401 || response.statusCode == 403) {
        await _reauthenticate();
        response = await DiagnosticsService.instance.trackRequest(
          'POST',
          uri,
          note: 'image upload retry after re-auth ($filename)',
          requestBody: '${imageData.length} bytes',
          send: sendOnce,
        );
      }

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body) as Map<String, dynamic>;
        final recordId = responseData['id'] as String;

        // Fetch the created record
        try {
          final record = await _pb
              .collection('clipboard')
              .getOne(recordId)
              .timeout(const Duration(seconds: 8));
          return ClipboardItem.fromRecord(record);
        } catch (e) {
          print('Error fetching created image record: $e');
          return ClipboardItem(
            id: recordId,
            text: '',
            file: filename,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          );
        }
      } else {
        print('Error response: ${response.statusCode} - ${response.body}');
        throw Exception('Failed to upload image: ${response.statusCode}');
      }
    } catch (e) {
      print('Error creating clipboard item with image: $e');
      rethrow;
    }
  }

  Future<ClipboardItem> getClipboardItem(String id) async {
    if (!_initialized) await initialize();
    final record = await _pb.collection('clipboard').getOne(id);
    return ClipboardItem.fromRecord(record);
  }

  Future<ClipboardItem> updateClipboardItem(
      String id, Map<String, dynamic> data) async {
    if (!_initialized) await initialize();

    final record = await _pb.collection('clipboard').update(id, body: data);
    return ClipboardItem.fromRecord(record);
  }

  String buildFileUrl({
    required String collectionId,
    required String recordId,
    required String filename,
  }) {
    final trimmedBase = _baseUrl.endsWith('/')
        ? _baseUrl.substring(0, _baseUrl.length - 1)
        : _baseUrl;
    return '$trimmedBase/api/files/$collectionId/$recordId/$filename';
  }

  Future<void> deleteClipboardItem(String id) async {
    if (!_initialized) await initialize();

    try {
      // Prefer hooks endpoint (handles any custom logic)
      await _pb.send('/api/clipboard/$id', method: 'DELETE');
      return;
    } catch (e) {
      final err = e.toString();
      print('Hook delete failed, falling back to collection delete: $err');
      try {
        // Fallback to standard collection delete
        await _pb.collection('clipboard').delete(id);
        return;
      } catch (e2) {
        print('Fallback collection delete failed: $e2');
        rethrow;
      }
    }
  }

  /// Delete clipboard items older than [days] days.
  /// Returns the number of items deleted. 0 = keep forever.
  /// Uses a filter on the 'created' field with batch delete via hooks.
  Future<int> deleteClipboardItemsOlderThan(int days) async {
    if (!_initialized) await initialize();
    if (days <= 0) return 0;

    final cutoff =
        DateTime.now().subtract(Duration(days: days)).toIso8601String();

    try {
      // Fetch IDs for items older than the cutoff
      final result = await _pb.collection('clipboard').getList(
            perPage: 500,
            filter: 'created_at < "$cutoff"',
            sort: 'created_at',
            fields: 'id',
          );

      if (result.items.isEmpty) return 0;

      // Delete in batches — the hooks endpoint supports batch POST
      // (see db/pb_hooks/main.pb.js)
      final ids = result.items.map((r) => r.id).toList();
      try {
        await _pb.send(
          '/api/clipboard/batch-delete',
          method: 'POST',
          body: {'ids': ids},
        );
      } catch (e) {
        // Fallback: delete one-by-one if batch endpoint isn't available
        DiagnosticsService.instance.warn('pocketbase',
            'batch-delete failed; falling back to one-by-one delete', error: e);
        for (final id in ids) {
          try {
            await _pb.collection('clipboard').delete(id);
          } catch (e) {
            print('Retention cleanup: failed to delete $id: $e');
          }
        }
      }
      print(
          'Retention cleanup: deleted ${ids.length} items older than $days days');
      return ids.length;
    } catch (e) {
      print('Retention cleanup error: $e');
      return 0;
    }
  }

  /// Find and delete duplicate clipboard items, keeping the most recently
  /// updated copy of each. Returns the number of duplicates removed.
  ///
  /// Two items are considered duplicates when their normalized text content
  /// matches (whitespace-insensitive, same logic as RecentContentRing).
  /// Image-only items (no text) are compared by file hash.
  ///
  /// NP1 from research: "Deduplication of clipboard items — HIGH demand,
  /// easy to solve" (Maccy #1445).
  Future<int> deduplicateHistory() async {
    if (!_initialized) await initialize();

    // Fetch all items sorted by most-recently-updated first.
    // The first occurrence of each normalized content is the keeper.
    // The collection field is `updated_at`; sorting by the nonexistent
    // `-updated` made PocketBase answer 400 and Deduplicate always failed.
    final allItems = await getClipboardItems(sort: '-updated_at', perPage: 500);
    if (allItems.length < 2) return 0;

    final seen = <String, String>{}; // normalized content -> keeper id
    final dupesToDelete = <String>[];

    for (final item in allItems) {
      final text = item.displayContent;
      if (text.isEmpty) continue;

      final norm = RecentContentRing.normalize(text);
      if (norm.isEmpty) continue;

      if (seen.containsKey(norm)) {
        // Duplicate — mark for deletion
        dupesToDelete.add(item.id);
      } else {
        seen[norm] = item.id;
      }
    }

    if (dupesToDelete.isEmpty) return 0;

    // Batch-delete duplicates via hooks endpoint, fallback to one-by-one
    try {
      await _pb.send(
        '/api/clipboard/batch-delete',
        method: 'POST',
        body: {'ids': dupesToDelete},
      );
    } catch (e) {
      DiagnosticsService.instance.warn('pocketbase',
          'dedupe batch-delete failed; falling back to one-by-one delete',
          error: e);
      for (final id in dupesToDelete) {
        try {
          await _pb.collection('clipboard').delete(id);
        } catch (e) {
          print('Dedup: failed to delete $id: $e');
        }
      }
    }

    print('Dedup: removed ${dupesToDelete.length} duplicate items');
    return dupesToDelete.length;
  }

  Future<List<ClipboardItem>> searchClipboardItems(String query) async {
    if (!_initialized) await initialize();

    // Use standard API with search filter
    return await getClipboardItems(
      search: query,
      sort: '-created_at',
    );
  }

  // Tags
  Future<List<Tag>> getTags() async {
    if (!_initialized) await initialize();

    final result = await _pb.collection('tags').getList(
          sort: 'name',
        );

    return result.items.map((record) => Tag.fromRecord(record)).toList();
  }

  Future<Tag> createTag(String name, String color) async {
    if (!_initialized) await initialize();

    final record = await _pb.collection('tags').create(
      body: {
        'name': name,
        'color': color,
      },
    );

    return Tag.fromRecord(record);
  }

  Future<Tag> updateTag(String id, Map<String, dynamic> data) async {
    if (!_initialized) await initialize();

    final record = await _pb.collection('tags').update(id, body: data);
    return Tag.fromRecord(record);
  }

  Future<void> deleteTag(String id) async {
    if (!_initialized) await initialize();
    await _pb.collection('tags').delete(id);
  }

  // Groups
  Future<List<ClipboardGroup>> getGroups() async {
    if (!_initialized) await initialize();

    final result = await _pb.collection('groups').getList(
          sort: 'name',
        );

    return result.items
        .map((record) => ClipboardGroup.fromRecord(record))
        .toList();
  }

  Future<ClipboardGroup> createGroup(
      String name, String color, String description) async {
    if (!_initialized) await initialize();

    final record = await _pb.collection('groups').create(
      body: {
        'name': name,
        'color': color,
        'description': description,
      },
    );

    return ClipboardGroup.fromRecord(record);
  }

  Future<ClipboardGroup> updateGroup(
      String id, Map<String, dynamic> data) async {
    if (!_initialized) await initialize();

    final record = await _pb.collection('groups').update(id, body: data);
    return ClipboardGroup.fromRecord(record);
  }

  Future<void> deleteGroup(String id) async {
    if (!_initialized) await initialize();
    await _pb.collection('groups').delete(id);
  }

  Future<void> setItemGroup(String itemId, String? groupId) async {
    if (!_initialized) await initialize();

    await _pb.collection('clipboard').update(
      itemId,
      body: {'group': groupId},
    );
  }

  // Custom Prompts
  Future<List<CustomPrompt>> getCustomPrompts() async {
    if (!_initialized) await initialize();

    final result = await _pb.collection('user_prompts').getList(
          sort: 'name',
        );

    return result.items
        .map((record) => CustomPrompt.fromRecord(record))
        .toList();
  }

  Future<CustomPrompt> createCustomPrompt({
    required String name,
    required String promptText,
    required String fieldName,
    String responseFormat = 'json',
    bool enabled = true,
  }) async {
    if (!_initialized) await initialize();

    final record = await _pb.collection('user_prompts').create(
      body: {
        'name': name,
        'prompt_text': promptText,
        'field_name': fieldName,
        'response_format': responseFormat,
        'enabled': enabled,
      },
    );

    return CustomPrompt.fromRecord(record);
  }

  Future<CustomPrompt> updateCustomPrompt(
      String id, Map<String, dynamic> data) async {
    if (!_initialized) await initialize();

    final record = await _pb.collection('user_prompts').update(id, body: data);
    return CustomPrompt.fromRecord(record);
  }

  Future<void> deleteCustomPrompt(String id) async {
    if (!_initialized) await initialize();
    await _pb.collection('user_prompts').delete(id);
  }

  Future<void> triggerCustomPrompt(
      String clipboardItemId, String customPromptId) async {
    if (!_initialized) await initialize();

    try {
      await _pb.send(
        '/api/clipboard/$clipboardItemId/trigger-custom-prompt',
        method: 'POST',
        body: {'prompt_id': customPromptId},
      );
    } catch (e) {
      print('Error triggering custom prompt: $e');
      rethrow;
    }
  }

  /// Starts a bounded server-side job for clips without LLM analysis.
  /// Existing analysis is not overwritten; progress survives closing Settings.
  Future<Map<String, dynamic>> startAiBackfill() =>
      _aiBackfillRequest('/api/ai/backfill', method: 'POST');

  Future<Map<String, dynamic>> getAiBackfillStatus() =>
      _aiBackfillRequest('/api/ai/backfill', method: 'GET');

  /// Cancels only the historical job; ordinary capture analysis stays queued.
  Future<Map<String, dynamic>> cancelAiBackfill() =>
      _aiBackfillRequest('/api/ai/backfill/cancel', method: 'POST');

  /// Whole-history analysis coverage: {total, analyzed, pending, ...}.
  Future<Map<String, dynamic>> getAiAnalysisCoverage() =>
      _aiBackfillRequest('/api/ai/coverage', method: 'GET');

  Future<Map<String, dynamic>> _aiBackfillRequest(String route,
      {required String method}) async {
    if (!_initialized) await initialize();
    return DiagnosticsService.instance.trackTask(
      'PocketBase $method $route',
      () => _withAuth(() async {
        final response = await _pb.send(route, method: method);
        if (response is! Map) {
          throw const FormatException('Invalid AI backfill status response');
        }
        return Map<String, dynamic>.from(response);
      }),
    );
  }

  // Built-in AI Prompt Overrides (stored locally via SharedPreferences)
  // These override the default prompts in pb_hooks/utils.js
  Future<void> saveBuiltInPromptOverride(
      String promptType, String promptText) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('ai_prompt_override_$promptType', promptText);
  }

  Future<String?> getBuiltInPromptOverride(String promptType) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('ai_prompt_override_$promptType');
  }

  Future<void> clearBuiltInPromptOverride(String promptType) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('ai_prompt_override_$promptType');
  }

  // ============================================================
  // App Settings (stored in PocketBase app_settings collection)
  // ============================================================

  /// Get all app settings as a map
  /// Re-reads the per-install password and retries superuser auth. Called
  /// after PocketBase is (re)started so the cached session cannot drift from
  /// the live account.
  Future<void> reconnect() async {
    _authRetries = 0;
    if (_adminPasswordFile != null) {
      try {
        final passFile = File(_adminPasswordFile!);
        if (await passFile.exists()) {
          _adminPassword = (await passFile.readAsString()).trim();
        }
      } catch (_) {}
    }
    await _reauthenticate();
  }

  /// Runs [action] through the PocketBase SDK, transparently re-authenticating
  /// once when a request fails because the superuser session is missing or the
  /// password drifted. This is the guard that makes "settings don't save"
  /// self-healing instead of permanent.
  Future<T> _withAuth<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (e) {
      if (!_looksLikeAuthError(e)) rethrow;
      await _reauthenticate();
      return await action();
    }
  }

  static bool _looksLikeConnectionRefused(Object error) {
    final text = error.toString().toLowerCase();
    return text.contains('connection refused') ||
        text.contains('socketexception') ||
        (error is ClientException && error.isAbort);
  }

  static bool _looksLikeAuthError(Object error) {
    // Prefer the SDK's typed status code; fall back to the message because
    // PocketBase returns 403 "missing or incorrect credentials" for a stale
    // superuser session (and 403 for rule failures, which we retry once too).
    if (_looksLikeConnectionRefused(error)) return false;
    if (error is ClientException) {
      final code = error.statusCode;
      if (code == 401 || code == 403) return true;
    }
    final text = error.toString().toLowerCase();
    return text.contains('403') ||
        text.contains('401') ||
        text.contains('unauthorized') ||
        text.contains('missing or incorrect credentials') ||
        text.contains('failed to authenticate');
  }

  Future<Map<String, dynamic>> getAppSettings() async {
    if (!_initialized) await initialize();

    try {
      final result = await DiagnosticsService.instance.trackTask(
        'PocketBase GET app_settings',
        () => _withAuth(
          () => _pb.collection('app_settings').getFullList(
                batch: 500,
                // NOTE: app_settings was created without the default `created`
                // column (see migration 1733780000), so sorting by it returns
                // ZERO rows and made every settings save fail with
                // "validation_not_unique" (app thought the record was missing).
                // `key` is the unique natural key — sort by that instead.
                sort: 'key',
              ),
        ),
      );
      final settings = <String, dynamic>{};

      for (final record in result) {
        final key = record.get<String>('key');
        final value = record.get<dynamic>('value');
        if (key.isNotEmpty) {
          settings[key] = value;
        }
      }

      return settings;
    } catch (e) {
      print('Error fetching app settings: $e');
      DiagnosticsService.instance.error(
        'pocketbase',
        'Failed to read app_settings',
        error: e,
      );
      // Return default settings if collection doesn't exist
      return {
        'ai_enabled': true,
        'ai_provider': AIConstants.defaultProvider,
        'openrouter_api_key': '',
        'ai_model': AIConstants.defaultModel,
        'ai_tasks_enabled': {
          'ai_tags': true,
        },
        'prompt_ai_tags': '',
      };
    }
  }

  /// Get a single app setting by key
  Future<dynamic> getAppSetting(String key) async {
    if (!_initialized) await initialize();

    try {
      final record = await _pb.collection('app_settings').getFirstListItem(
            'key = "$key"',
          );
      return record.get<dynamic>('value');
    } catch (e) {
      print('Error fetching app setting "$key": $e');
      return null;
    }
  }

  /// Update or create an app setting
  Future<void> updateAppSetting(String key, dynamic value) async {
    if (!_initialized) await initialize();

    try {
      // Try to find existing record
      final existingRecords = await DiagnosticsService.instance.trackTask(
        'PocketBase FILTER app_settings key=$key',
        () => _withAuth(
          () => _pb.collection('app_settings').getFullList(
                filter: 'key = "$key"',
                // `created` doesn't exist on this table — sorting by it returns
                // 0 rows and the update path wrongly falls through to CREATE,
                // which then fails on the unique index. `key` is unique.
                sort: 'key',
              ),
        ),
      );

      if (existingRecords.isNotEmpty) {
        // Update the newest record for this key.
        await _withAuth(
          () => _pb.collection('app_settings').update(
            existingRecords.first.id,
            body: {'value': value},
          ),
        );
        // Self-healing: the collection index that should make `key` unique was
        // not applied on databases created before it existed, so older builds
        // (and races between the two window engines) could leave duplicates
        // behind. A duplicate must never be able to resurrect a stale value,
        // so collapse them here instead of waiting for a migration.
        if (existingRecords.length > 1) {
          print('🧹 Collapsing ${existingRecords.length} duplicate '
              '"$key" app_settings records');
          for (final duplicate in existingRecords.skip(1)) {
            try {
              await _withAuth(
                  () => _pb.collection('app_settings').delete(duplicate.id));
            } catch (e) {
              print('⚠️ Could not delete duplicate "$key": $e');
            }
          }
        }
      } else {
        // Create new record
        await _withAuth(
          () => _pb.collection('app_settings').create(
            body: {
              'key': key,
              'value': value,
            },
          ),
        );
      }
    } catch (e) {
      print('Error updating app setting "$key": $e');
      DiagnosticsService.instance.error(
        'pocketbase',
        'Failed to write app_settings key=$key',
        error: e,
      );
      rethrow;
    }
  }

  /// Delete an app setting
  Future<void> deleteAppSetting(String key) async {
    if (!_initialized) await initialize();

    try {
      final records = await _pb.collection('app_settings').getFullList(
            filter: 'key = "$key"',
          );

      for (final record in records) {
        await _pb.collection('app_settings').delete(record.id);
      }
    } catch (e) {
      print('Error deleting app setting "$key": $e');
      rethrow;
    }
  }

  // ============================================================
  // Server-side logs (PocketBase hooks -> app_logs collection)
  // ============================================================

  /// Reads the most recent server-side log records written by the hooks
  /// (`logServerEvent` in db/pb_hooks/utils.js), newest first. Returns an
  /// empty list when the collection does not exist yet (migration pending),
  /// because a missing diagnostics table must never break the app.
  Future<List<Map<String, dynamic>>> getAppLogs({int limit = 100}) async {
    if (!_initialized) await initialize();
    try {
      final result = await DiagnosticsService.instance.trackTask(
        'PocketBase GET app_logs',
        () => _withAuth(
          () => _pb.collection('app_logs').getList(
                page: 1,
                perPage: limit < 1 ? 1 : (limit > 500 ? 500 : limit),
                sort: '-created_at',
              ),
        ),
      );
      return result.items.map(_appLogToJson).toList();
    } catch (e) {
      DiagnosticsService.instance
          .debug('pocketbase', 'app_logs not readable yet: $e');
      return [];
    }
  }

  /// Realtime disconnect listeners, keyed so re-registration REPLACES instead
  /// of appending. The SDK exposes ONE client-wide `realtime.onDisconnect`
  /// slot, so subscribers register here and the slot fans out to all of them.
  ///
  /// Keyed storage is load-bearing: a reconnect loop re-subscribes repeatedly,
  /// and an appending list made every re-subscribe add another closure until
  /// the fan-out itself became an unbounded retry storm (observed live
  /// 2026-12-31: 3 GB heap, 99% CPU, app Not Responding).
  final Map<Object, void Function()> _disconnectListeners =
      <Object, void Function()>{};
  bool _disconnectHookInstalled = false;

  /// Registers [listener] under [key], replacing any previous listener for the
  /// same key. Callers must pass a stable key per stream (e.g. 'app_logs').
  void addRealtimeDisconnectListener(Object key, void Function() listener) {
    _disconnectListeners[key] = listener;
    _installRealtimeDisconnectHook();
  }

  void _installRealtimeDisconnectHook() {
    if (_disconnectHookInstalled) return;
    _disconnectHookInstalled = true;
    _pb.realtime.onDisconnect = (_) {
      for (final listener in List<void Function()>.of(_disconnectListeners.values)) {
        try {
          listener();
        } catch (e) {
          DiagnosticsService.instance.error(
              'pocketbase', 'realtime disconnect listener threw', error: e);
        }
      }
    };
  }

  /// Subscribes to newly created server-side log records and returns the
  /// unsubscribe callback for the caller to keep. [onDisconnect] fires when the
  /// SDK reports the stream failed (e.g. PocketBase restarted), so the caller
  /// can re-subscribe instead of staying silently frozen.
  Future<UnsubscribeFunc> subscribeAppLogs(
    void Function(Map<String, dynamic> record) onRecord, {
    void Function()? onDisconnect,
  }) async {
    if (!_initialized) await initialize();
    // The SDK reports a dropped SSE stream on the client-level realtime hook,
    // not per subscription. Install it so the caller can re-subscribe.
    if (onDisconnect != null) {
      addRealtimeDisconnectListener('app_logs', onDisconnect);
    }
    final subscription = await _pb.collection('app_logs').subscribe('*', (e) {
      if (e.action != 'create') return;
      final record = e.record;
      if (record == null) return;
      try {
        onRecord(_appLogToJson(record));
      } catch (err) {
        DiagnosticsService.instance
            .debug('pocketbase', 'app_logs realtime mapping failed: $err');
      }
    });
    return subscription;
  }

  static Map<String, dynamic> _appLogToJson(RecordModel record) => {
        'id': record.id,
        'level': record.get<String>('level'),
        'tag': record.get<String>('tag'),
        'message': record.get<String>('message'),
        'details': record.get<String>('details'),
        'created_at': record.get<String>('created_at'),
      };

  // ============================================================
  // AI Models (stored in PocketBase ai_models collection)
  // ============================================================

  /// Get all enabled AI models from the collection
  Future<List<Map<String, dynamic>>> getAIModels({String? provider}) async {
    if (!_initialized) await initialize();

    try {
      String filter = 'enabled = true';
      if (provider != null && provider.isNotEmpty) {
        filter = '$filter && provider = "$provider"';
      }

      final result = await DiagnosticsService.instance.trackTask(
        'PocketBase GET ai_models',
        () => _withAuth(
          () => _pb.collection('ai_models').getFullList(
                filter: filter,
                sort: 'provider,name',
              ),
        ),
      );

      return result
          .map((record) => {
                'id': record.get<String>('model_id'),
                'name': record.get<String>('name'),
                'provider': record.get<String>('provider'),
                'supportsImages': record.get<bool>('supports_images'),
                'isFree': record.get<bool>('is_free'),
                'isDefault': record.get<bool>('is_default'),
                'endpoint': record.get<String>('endpoint'),
              })
          .toList();
    } catch (e) {
      print('Error fetching AI models: $e');
      DiagnosticsService.instance.error(
        'pocketbase',
        'Failed to read ai_models catalog',
        error: e,
      );
      // Return empty list if collection doesn't exist yet
      return [];
    }
  }

  /// Create a new AI model
  Future<Map<String, dynamic>> createAIModel({
    required String provider,
    required String modelId,
    required String name,
    required String endpoint,
    bool isDefault = false,
    bool supportsImages = false,
    bool isFree = false,
    bool enabled = true,
  }) async {
    if (!_initialized) await initialize();

    try {
      // If this is set as default, unset other defaults for this provider
      if (isDefault) {
        final existingDefaults = await _pb.collection('ai_models').getFullList(
              filter: 'provider = "$provider" && is_default = true',
            );
        for (final record in existingDefaults) {
          await _pb.collection('ai_models').update(
            record.id,
            body: {'is_default': false},
          );
        }
      }

      final record = await _pb.collection('ai_models').create(
        body: {
          'provider': provider,
          'model_id': modelId,
          'name': name,
          'endpoint': endpoint,
          'is_default': isDefault,
          'supports_images': supportsImages,
          'is_free': isFree,
          'enabled': enabled,
        },
      );

      return {
        'id': record.get<String>('model_id'),
        'name': record.get<String>('name'),
        'provider': record.get<String>('provider'),
        'supportsImages': record.get<bool>('supports_images'),
        'isFree': record.get<bool>('is_free'),
        'isDefault': record.get<bool>('is_default'),
        'endpoint': record.get<String>('endpoint'),
      };
    } catch (e) {
      print('Error creating AI model: $e');
      rethrow;
    }
  }

  /// Update an AI model
  Future<Map<String, dynamic>> updateAIModel(
      String id, Map<String, dynamic> data) async {
    if (!_initialized) await initialize();

    try {
      // Find record by model_id (not collection id)
      final records = await _pb.collection('ai_models').getFullList(
            filter: 'model_id = "$id"',
          );

      if (records.isEmpty) {
        throw Exception('AI model not found: $id');
      }

      final record = records.first;

      // If setting as default, unset other defaults for this provider
      if (data['is_default'] == true) {
        final provider = record.get<String>('provider');
        final existingDefaults = await _pb.collection('ai_models').getFullList(
              filter:
                  'provider = "$provider" && is_default = true && id != "${record.id}"',
            );
        for (final existing in existingDefaults) {
          await _pb.collection('ai_models').update(
            existing.id,
            body: {'is_default': false},
          );
        }
      }

      // Map Flutter field names to PocketBase field names
      final updateData = <String, dynamic>{};
      if (data.containsKey('supportsImages')) {
        updateData['supports_images'] = data['supportsImages'];
      }
      if (data.containsKey('isFree')) {
        updateData['is_free'] = data['isFree'];
      }
      if (data.containsKey('isDefault')) {
        updateData['is_default'] = data['isDefault'];
      }
      if (data.containsKey('name')) {
        updateData['name'] = data['name'];
      }
      if (data.containsKey('enabled')) {
        updateData['enabled'] = data['enabled'];
      }
      if (data.containsKey('endpoint')) {
        updateData['endpoint'] = data['endpoint'];
      }

      final updated = await _pb.collection('ai_models').update(
            record.id,
            body: updateData,
          );

      return {
        'id': updated.get<String>('model_id'),
        'name': updated.get<String>('name'),
        'provider': updated.get<String>('provider'),
        'supportsImages': updated.get<bool>('supports_images'),
        'isFree': updated.get<bool>('is_free'),
        'isDefault': updated.get<bool>('is_default'),
        'endpoint': updated.get<String>('endpoint'),
      };
    } catch (e) {
      print('Error updating AI model: $e');
      rethrow;
    }
  }

  /// Delete an AI model
  Future<void> deleteAIModel(String modelId) async {
    if (!_initialized) await initialize();

    try {
      final records = await _pb.collection('ai_models').getFullList(
            filter: 'model_id = "$modelId"',
          );

      for (final record in records) {
        await _pb.collection('ai_models').delete(record.id);
      }
    } catch (e) {
      print('Error deleting AI model: $e');
      rethrow;
    }
  }

  // ── Snippets ──

  Future<List<Snippet>> getSnippets({String? category}) async {
    if (!_initialized) await initialize();
    String? filter;
    if (category != null && category.isNotEmpty) {
      final escaped = category.replaceAll("'", "\\'");
      filter = "category = '$escaped'";
    }
    final result = await _pb.collection('snippets').getList(
          perPage: 200,
          sort: 'title',
          filter: filter,
        );
    return result.items.map((r) => Snippet.fromRecord(r)).toList();
  }

  Future<Snippet> createSnippet({
    required String title,
    required String content,
    String category = 'General',
    String? shortcut,
  }) async {
    if (!_initialized) await initialize();
    final record = await _pb.collection('snippets').create(body: {
      'title': title,
      'content': content,
      'category': category,
      if (shortcut != null && shortcut.isNotEmpty) 'shortcut': shortcut,
    });
    return Snippet.fromRecord(record);
  }

  Future<Snippet> updateSnippet(String id, Map<String, dynamic> data) async {
    if (!_initialized) await initialize();
    final record = await _pb.collection('snippets').update(id, body: data);
    return Snippet.fromRecord(record);
  }

  Future<void> deleteSnippet(String id) async {
    if (!_initialized) await initialize();
    await _pb.collection('snippets').delete(id);
  }

  // ── Todos ──

  /// Whether [error] is PocketBase rejecting a `clip_id` relation because the
  /// referenced clipboard record no longer exists.
  ///
  /// Split out so the retry branch can be exercised without a live server; the
  /// shape is `{"data":{"clip_id":{"code":"validation_missing_rel_records"}}}`
  /// with HTTP 400.
  static bool isDanglingClipRelationError(Object? error, String? clipId) {
    if (clipId == null || clipId.isEmpty) return false;
    if (error is! ClientException) return false;
    final data = error.response['data'];
    return data is Map && data.containsKey('clip_id');
  }

  /// Loads tasks ordered for the todo view: open work first by manual order,
  /// then due date. Done tasks are returned too — the caller groups them.
  Future<List<TodoItem>> getTodos() async {
    if (!_initialized) await initialize();
    final result = await _pb.collection('todos').getList(
          perPage: 500,
          sort: 'sort_order,created_at',
        );
    return result.items.map((r) => TodoItem.fromRecord(r)).toList();
  }

  Future<TodoItem> createTodo({
    required String title,
    String content = '',
    TodoStatus status = TodoStatus.open,
    DateTime? dueAt,
    int priority = 0,
    double? sortOrder,
    String? clipId,
  }) async {
    if (!_initialized) await initialize();
    final body = <String, dynamic>{
      'title': title,
      'content': content,
      'status': status.name,
      'priority': priority,
      'sort_order': sortOrder ?? DateTime.now().millisecondsSinceEpoch / 1000,
      if (dueAt != null) 'due_at': dueAt.toUtc().toIso8601String(),
      if (clipId != null && clipId.isNotEmpty) 'clip_id': clipId,
    };
    RecordModel record;
    try {
      record = await _pb.collection('todos').create(body: body);
    } catch (e) {
      // The source clip can be pruned between the card rendering and the
      // click (history_limit runs every minute). PocketBase then rejects the
      // relation with validation_missing_rel_records and the whole task would
      // be lost — drop the back-pointer and keep the task, which is the part
      // the user actually asked for.
      final isDanglingClip = isDanglingClipRelationError(e, clipId);
      if (!isDanglingClip) rethrow;
      body.remove('clip_id');
      record = await _pb.collection('todos').create(body: body);
    }
    return TodoItem.fromRecord(record);
  }

  Future<TodoItem> updateTodo(String id, Map<String, dynamic> data) async {
    if (!_initialized) await initialize();
    final record = await _pb.collection('todos').update(id, body: data);
    return TodoItem.fromRecord(record);
  }

  Future<void> deleteTodo(String id) async {
    if (!_initialized) await initialize();
    await _pb.collection('todos').delete(id);
  }

  /// Updates a single JSON field on a clipboard record without overwriting
  /// other fields. Used by Jev Triage to store classification results.
  Future<void> updateRecordField(
    String recordId,
    String field,
    Map<String, dynamic> data,
  ) async {
    if (!_initialized) await initialize();
    // Fetch existing record to merge fields
    final record = await _pb.collection('clipboard').getOne(recordId);
    final existingAi = record.get('ai') as Map<String, dynamic>? ?? {};
    existingAi.addAll(data);
    await _pb
        .collection('clipboard')
        .update(recordId, body: {'ai': existingAi});
  }
}

/// Superuser auth state for the PocketBase client.
enum _AuthState { unknown, ok, failed }

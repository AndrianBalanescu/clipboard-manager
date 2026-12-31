import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pocketbase/pocketbase.dart' show ClientException;
import 'package:provider/provider.dart';

import '../providers/settings_provider.dart';
import '../services/pocketbase_service.dart';
import '../utils/theme.dart';
import 'compact_switch.dart';
import 'model_picker.dart';

/// AI history backfill + vision opt-in settings card for the AI pane.
///
/// Standalone [StatefulWidget]; the pane only needs to place it inside its
/// ListView. All server access goes through [PocketBaseService]:
///
///   - `getAiBackfillStatus()` → GET  `/api/ai/backfill`
///   - `startAiBackfill()`     → POST `/api/ai/backfill`
///   - `cancelAiBackfill()`    → POST `/api/ai/backfill/cancel`
///     (all return `Map<String, dynamic>` and throw on transport/route errors)
///   - `getAppSetting(key)` / `updateAppSetting(key, value)` for the vision
///     opt-in keys:
///       `ai_vision_enabled` (bool) and `ai_vision_model` (String).
///
/// Status map fields (all optional; parsed tolerantly because the backend may
/// refine its shape): `total`, `completed`, `failed`, `skipped`, `pending`
/// (numbers) and `running` / `cancelling` (bools). `message`, `note` or
/// `last_error` are shown verbatim when present.
class AiHistorySettings extends StatefulWidget {
  const AiHistorySettings({
    super.key,
    this.showBackfill = true,
    this.showVision = true,
    this.compactVision = false,
  });

  final bool showBackfill;
  final bool showVision;

  /// Compact two-column layout used when the card sits under the main model
  /// configuration instead of standing alone.
  final bool compactVision;

  @override
  State<AiHistorySettings> createState() => _AiHistorySettingsState();
}

class _AiHistorySettingsState extends State<AiHistorySettings> {
  // ------------------------------------------------------------------
  // app_settings keys owned by this widget. The endpoint in the start
  // notice is resolved via SettingsProvider.effectiveBaseUrl (preset-aware);
  // the raw ai_base_url record may be stale under preset providers.
  static const _visionEnabledKey = 'ai_vision_enabled';
  static const _visionModelKey = 'ai_vision_model';
  static const _visionPromptKey = 'ai_image_prompt';

  static const _pollInterval = Duration(seconds: 3);
  static const _maxConsecutivePollErrors = 4;

  late final PocketBaseService _pb;

  // ── Backfill status state ──
  _BackfillStatus? _status;
  _AiCoverage? _coverage;
  bool _loadingStatus = false;
  bool _starting = false;
  bool _cancelling = false;
  String? _statusError; // transport / route error banner
  Timer? _pollTimer;
  bool _pollInFlight = false; // sequential-only guard: never two GETs at once
  int _consecutivePollErrors = 0;
  DateTime? _gracePollUntil; // keep polling briefly after Start

  // ── Vision settings state ──
  final _visionModelController = TextEditingController();
  final _visionPromptController = TextEditingController();
  bool _loadingVision = true;
  bool _savingVision = false;
  bool? _visionEnabledSaved;
  String? _visionModelSaved;
  String? _visionPromptSaved;
  bool _visionDraftEnabled = false; // toggle edits the draft until Save
  String? _visionMessage; // save result banner
  bool? _visionOk;

  @override
  void initState() {
    super.initState();
    // read() (listen:false) is safe inside initState; the settings window
    // engine provides the shared service (main.dart MultiProvider).
    _pb = context.read<PocketBaseService>();
    if (widget.showBackfill) unawaited(_refreshStatus());
    if (widget.showVision) unawaited(_loadVision());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _visionModelController.dispose();
    _visionPromptController.dispose();
    super.dispose();
  }

  // ==================================================================
  // Backfill: status fetch + 3s sequential polling while running
  // ==================================================================

  Future<void> _refreshStatus() async {
    if (!mounted) return;
    setState(() {
      _loadingStatus = true;
      _statusError = null;
    });
    try {
      final data = await _pb.getAiBackfillStatus();
      if (!mounted) return;
      setState(() {
        _status = _BackfillStatus.fromMap(data);
        _loadingStatus = false;
        _consecutivePollErrors = 0;
      });
      _syncPolling(_status?.running ?? false);
      unawaited(_refreshCoverage());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingStatus = false;
        _statusError = _describeRouteError(e);
      });
      // No polling without a successful read; Refresh tries again manually.
    }
  }

  /// Whole-history coverage. Independent of the backfill job; a failure here
  /// must never break the status card.
  Future<void> _refreshCoverage() async {
    try {
      final data = await _pb.getAiAnalysisCoverage();
      if (!mounted) return;
      setState(() => _coverage = _AiCoverage.fromMap(data));
    } catch (_) {
      // Coverage is supplementary; keep the last good value silently.
    }
  }

  bool get _graceActive =>
      _gracePollUntil != null && DateTime.now().isBefore(_gracePollUntil!);

  void _syncPolling(bool running) {
    if (!mounted) return;
    if (running || _graceActive) {
      // Fresh progress restarts the failure streak.
      _consecutivePollErrors = 0;
      _pollTimer ??= Timer.periodic(_pollInterval, (_) => _pollTick());
    } else {
      _gracePollUntil = null;
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  /// Timer tick — sequential only: skips when the previous status GET is
  /// still in flight or an action is running, so requests never pile up.
  Future<void> _pollTick() async {
    if (!mounted ||
        _pollInFlight ||
        _loadingStatus ||
        _starting ||
        _cancelling) {
      return;
    }
    _pollInFlight = true;
    try {
      final data = await _pb.getAiBackfillStatus();
      if (!mounted) return;
      setState(() {
        _status = _BackfillStatus.fromMap(data);
        _statusError = null;
        _consecutivePollErrors = 0;
      });
      _syncPolling(_status?.running ?? false);
    } catch (e) {
      if (!mounted) return;
      _consecutivePollErrors++;
      setState(() {
        _statusError = _describeRouteError(e);
      });
      // Back off after repeated failures (e.g. server stopped mid-job) so
      // the window is not flooded; Refresh/start re-arms polling.
      if (_consecutivePollErrors >= _maxConsecutivePollErrors) {
        _gracePollUntil = null;
        _pollTimer?.cancel();
        _pollTimer = null;
      }
    } finally {
      _pollInFlight = false;
    }
  }

  Future<void> _start() async {
    if (_starting || _cancelling || !mounted) return;
    final confirmed = await _confirmStart();
    if (!mounted || !confirmed) return;

    setState(() {
      _starting = true;
      _statusError = null;
    });
    try {
      final response = await _pb.startAiBackfill();
      if (!mounted) return;
      setState(() => _status = _BackfillStatus.fromMap(response));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _statusError = _describeRouteError(e);
      });
      return;
    }
    if (!mounted) return;
    setState(() => _starting = false);
    // The job may report running on its first status poll slightly later;
    // keep polling for a short grace window even before `running` flips.
    _syncPolling(_status?.running ?? false);
  }

  Future<void> _cancel() async {
    if (_cancelling || _starting || !mounted) return;
    setState(() {
      _cancelling = true;
      _statusError = null;
    });
    try {
      await _pb.cancelAiBackfill();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _cancelling = false;
        _statusError = _describeRouteError(e);
      });
      return;
    }
    if (!mounted) return;
    setState(() => _cancelling = false);
    // Let the immediate refresh decide when to stop the timer (still running
    // => keep polling; stopped => timer is cleared by _syncPolling).
    _gracePollUntil = null;
    await _refreshStatus();
  }

  /// Start confirmation with privacy + cost notice. The endpoint comes from
  /// SettingsProvider.effectiveBaseUrl with a loading guard (while settings
  /// are loading the resolved endpoint can lag behind the real value).
  Future<bool> _confirmStart() async {
    if (!mounted) return false;
    final settings = context.read<SettingsProvider>();
    final loading = settings.isLoading;
    final endpoint = loading ? '' : settings.effectiveBaseUrl;
    if (!mounted) return false;

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Start AI history backfill?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Clipboard history items without AI analysis will be sent to '
                'the AI endpoint in batches.',
                style:
                    TextStyle(fontSize: 12.5, color: AppTheme.textPrimary),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.primaryColor.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                      color: AppTheme.primaryColor.withValues(alpha: 0.25)),
                ),
                child: Text(
                  loading
                      ? 'Settings are still loading — verify the endpoint in '
                          'Settings → AI'
                      : 'Endpoint: $endpoint (uses the API key configured in '
                          'Settings → AI)',
                  style: const TextStyle(
                      fontSize: 11.5, fontFamily: 'monospace'),
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                '• Privacy: historical clipboard content may include '
                'sensitive text; it leaves your machine and goes to the '
                'endpoint above using the API key stored in Settings.\n'
                '• Cost: requests are billed by your provider plan.\n'
                '• The PocketBase server must stay running while the job is '
                'active; stopping or cancelling does not guarantee every '
                'pending item gets analyzed.',
                style: TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textSecondary,
                    height: 1.5),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton.icon(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              icon: const Icon(Icons.play_arrow_rounded, size: 16),
              label: const Text('Start backfill'),
            ),
          ],
        );
      },
    );
    return result == true;
  }

  // ==================================================================
  // Vision opt-in (ai_vision_enabled / ai_vision_model)
  // ==================================================================

  /// Loads the vision keys with a direct app_settings query.
  /// getAppSetting/getAppSettings swallow server errors (null/default), so a
  /// "load failed" state would be indistinguishable from "not set"; the
  /// direct query throws and keeps the failure representable.
  Future<void> _loadVision() async {
    try {
      final records = await _pb.client.collection('app_settings').getFullList(
            filter: 'key = "$_visionEnabledKey" || key = "$_visionModelKey" || '
                'key = "$_visionPromptKey" || key = "ai_image_model"',
          );
      bool? enabled;
      String? model;
      String? prompt;
      String? legacyImageModel;
      for (final record in records) {
        final key = record.get<String>('key');
        final value = record.get<dynamic>('value');
        if (key == _visionEnabledKey) {
          enabled = _statusBool(value);
        } else if (key == _visionModelKey) {
          model = _statusString(value);
        } else if (key == _visionPromptKey) {
          prompt = _statusString(value);
        } else if (key == 'ai_image_model') {
          legacyImageModel = _statusString(value);
        }
      }
      if (!mounted) return;
      setState(() {
        _visionEnabledSaved = enabled ?? false;
        // Legacy installs stored the image model under ai_image_model; the
        // server falls back to it, so surface the same value here instead of
        // showing an empty field.
        _visionModelSaved = (model != null && model.isNotEmpty)
            ? model
            : (legacyImageModel ?? '');
        _visionPromptSaved = prompt ?? '';
        // Seed the draft only on first load — never clobber in-progress edits.
        if (_loadingVision) {
          _visionDraftEnabled = _visionEnabledSaved ?? false;
          _visionModelController.text = _visionModelSaved ?? '';
          _visionPromptController.text = _visionPromptSaved ?? '';
        }
        _loadingVision = false;
        // A successful (re)load clears the "could not load" banner.
        if (_visionMessage != null && _visionOk == false) {
          _visionMessage = null;
          _visionOk = null;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingVision = false;
        _visionOk = false;
        _visionMessage =
            'Could not load vision settings: ${_describeRouteError(e)}';
      });
    }
  }

  bool get _visionDirty {
    if (_visionEnabledSaved == null) return false;
    return _visionDraftEnabled != (_visionEnabledSaved ?? false) ||
        _visionModelController.text.trim() != (_visionModelSaved ?? '') ||
        _visionPromptController.text.trim() != (_visionPromptSaved ?? '');
  }

  Future<void> _saveVision() async {
    if (_savingVision || _loadingVision || !mounted) return;
    final enabled = _visionDraftEnabled;
    final model = _visionModelController.text.trim();

    setState(() {
      _savingVision = true;
      _visionMessage = null;
      _visionOk = null;
    });
    try {
      // Write order matters: when enabling, the model lands first so there
      // is no window where an enabled flag points at an empty/old model.
      final prompt = _visionPromptController.text.trim();
      if (enabled) {
        await _pb.updateAppSetting(_visionModelKey, model);
        await _pb.updateAppSetting(_visionPromptKey, prompt);
        await _pb.updateAppSetting(_visionEnabledKey, enabled);
      } else {
        await _pb.updateAppSetting(_visionEnabledKey, enabled);
        await _pb.updateAppSetting(_visionModelKey, model);
        await _pb.updateAppSetting(_visionPromptKey, prompt);
      }
      if (!mounted) return;
      setState(() {
        _savingVision = false;
        _visionEnabledSaved = enabled;
        _visionModelSaved = model;
        _visionPromptSaved = prompt;
        _visionOk = true;
        _visionMessage = 'Vision settings saved.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _savingVision = false;
        _visionOk = false;
        _visionMessage =
            'Could not save vision settings: ${_describeRouteError(e)}';
      });
    }
  }

  String _primaryModelHint(SettingsProvider settings) {
    final primary = settings.selectedModel.trim();
    return primary.isEmpty
        ? 'Same as primary model'
        : 'Same as primary model ($primary)';
  }

  void _discardVisionEdits() {
    setState(() {
      _visionDraftEnabled = _visionEnabledSaved ?? false;
      _visionModelController.text = _visionModelSaved ?? '';
      _visionPromptController.text = _visionPromptSaved ?? '';
      _visionMessage = null;
      _visionOk = null;
    });
  }

  // ==================================================================
  // Error rendering helper
  // ==================================================================

  /// Maps transport failures to actionable copy. A 404 from
  /// /api/ai/backfill means the running PocketBase server binary predates
  /// the hooks route — a restart picks up the bundled routes.
  static String _describeRouteError(Object error) {
    final text = error.toString().toLowerCase();
    final is404 = (error is ClientException && error.statusCode == 404) ||
        text.contains('404') ||
        text.contains('not found');
    if (is404) {
      return 'This route is not available on the running PocketBase server '
          '(404) — it is likely an older build. Restart the app (or the '
          'bundled PocketBase service) so the updated server hooks start, '
          'then retry.';
    }
    if (text.contains('connection refused') ||
        text.contains('socketexception') ||
        text.contains('failed host lookup')) {
      return 'The PocketBase server is not reachable right now. Start the '
          'server (or reopen Settings) and try again.';
    }
    if (text.contains('401') ||
        text.contains('403') ||
        text.contains('unauthorized') ||
        text.contains('failed to authenticate')) {
      return 'The server rejected the request (authentication/rule error). '
          'Restart the app so the per-install credentials re-sync, then '
          'retry.';
    }
    return 'Request failed: $error';
  }

  // ==================================================================
  // Build
  // ==================================================================

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showBackfill)
        _section(
          context,
          title: 'History backfill',
          children: [
            const Text(
              'Analyzes clipboard history items that have no AI analysis yet. '
              'The job runs on the PocketBase server (hooks + cron batches), '
              'so it keeps going while Settings is closed — but the server '
              'must stay running. Stopping the server or cancelling leaves '
              'the remaining items unprocessed; run the backfill again '
              'later to resume.',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 10),
            _statusBody(),
            if (_statusError != null) ...[
              const SizedBox(height: 4),
              _banner(
                ok: false,
                message: 'Backfill request failed',
                details: _statusError,
                onDismiss: () => setState(() => _statusError = null),
              ),
            ],
          ],
        ),
        if (widget.showBackfill && widget.showVision)
          const SizedBox(height: 16),
        if (widget.showVision)
          _section(
            context,
            title: 'Vision (opt-in)',
            children: _visionSectionChildren(),
          ),
      ],
    );
  }

  // ── Backfill section body ──

  Widget _statusBody() {
    final status = _status;
    final running = status?.running ?? false;
    final cancelling = status?.cancelling ?? false;
    final serverNote = _serverNote(status);

    if (_loadingStatus && status == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 8),
            Text('Checking backfill status…',
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textSecondary)),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              running
                  ? Icons.autorenew_rounded
                  : (status == null
                      ? Icons.help_outline_rounded
                      : Icons.check_circle_outline_rounded),
              size: 15,
              color: running ? AppTheme.amberColor : AppTheme.textSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              status == null
                  ? 'No backfill run yet'
                  : running
                      ? (cancelling ? 'Cancel requested…' : 'Running')
                      : 'Idle',
              style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary),
            ),
            const Spacer(),
            _iconButton(
              icon: Icons.refresh_rounded,
              tooltip: 'Refresh status',
              busy: _loadingStatus,
              onTap: _refreshStatus,
            ),
          ],
        ),
        if (_coverage != null) ...[
          const SizedBox(height: 8),
          Text(
            'History coverage: ${_coverage!.analyzed} of ${_coverage!.total} '
            'analyzed · ${_coverage!.pending} pending'
            '${_coverage!.truncated ? ' (scan capped)' : ''}',
            style: const TextStyle(
                fontSize: 11.5, color: AppTheme.textSecondary),
          ),
        ],
        // Any counter reported? Inline the whole test (not an intermediate
        // boolean variable) so `status` promotes inside this branch.
        if (status != null &&
            (status.total != null ||
                status.completed != null ||
                status.failed != null ||
                status.skipped != null ||
                status.pending != null)) ...[
          const SizedBox(height: 10),
          _progressBar(status),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _counterChip('Total', status.total),
              _counterChip('Completed', status.completed,
                  color: AppTheme.emeraldColor),
              _counterChip('Failed', status.failed,
                  color: AppTheme.coralColor),
              _counterChip('Skipped', status.skipped,
                  color: AppTheme.amberColor),
              _counterChip('Pending', status.pending),
            ],
          ),
        ] else if (status != null) ...[
          const SizedBox(height: 8),
          const Text('The server has not reported counters yet.',
              style: TextStyle(
                  fontSize: 11.5, color: AppTheme.textSecondary)),
        ],
        if (serverNote != null) ...[
          const SizedBox(height: 8),
          Text(serverNote,
              style: const TextStyle(
                  fontSize: 10.5,
                  fontFamily: 'monospace',
                  color: AppTheme.textSecondary)),
        ],
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!running)
              ElevatedButton.icon(
                onPressed:
                    (_starting || _cancelling || _pollInFlight || _loadingStatus)
                        ? null
                        : _start,
                icon: _starting
                    ? const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.play_arrow_rounded, size: 16),
                label: const Text('Start backfill'),
              )
            else
              OutlinedButton.icon(
                onPressed: _cancelling ? null : _cancel,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.coralColor,
                  side: BorderSide(
                      color: AppTheme.coralColor.withValues(alpha: 0.6)),
                ),
                icon: _cancelling
                    ? const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.stop_rounded, size: 16),
                label: Text(_cancelling ? 'Cancelling…' : 'Cancel'),
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                running
                    ? 'The job runs server-side; progress is polled every 3 '
                        'seconds. Cancelling stops new batches after the '
                        'current request.'
                    : 'Existing analysis is never overwritten; already-'
                        'analyzed items are skipped.',
                style: const TextStyle(
                    fontSize: 10.5,
                    color: AppTheme.textSecondary,
                    height: 1.4),
              ),
            ),
          ],
        ),
      ],
    );
  }

  String? _serverNote(_BackfillStatus? status) {
    if (status == null) return null;
    final notes = <String>[];
    for (final key in const ['message', 'note', 'last_error', 'last_skip']) {
      final v = _statusString(status.raw[key]);
      if (v.isNotEmpty) notes.add('$key: $v');
    }
    return notes.isEmpty ? null : notes.join('\n');
  }

  Widget _progressBar(_BackfillStatus status) {
    final total = status.total ?? 0;
    final done = (status.completed ?? 0) +
        (status.failed ?? 0) +
        (status.skipped ?? 0);
    if (total <= 0) {
      return const ClipRRect(
        borderRadius: BorderRadius.all(Radius.circular(4)),
        child: SizedBox(
          height: 4,
          child: LinearProgressIndicator(minHeight: 4),
        ),
      );
    }
    final value = (done / total).clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: const BorderRadius.all(Radius.circular(4)),
          child: LinearProgressIndicator(
            value: value,
            minHeight: 4,
            backgroundColor: AppTheme.borderDark.withValues(alpha: 0.35),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '$done of $total processed'
          '${status.pending != null ? ' · ${status.pending} pending' : ''}',
          style:
              const TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
        ),
      ],
    );
  }

  Widget _counterChip(String label, int? value, {Color? color}) {
    final text = value == null ? '—' : '$value';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevatedDark.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.borderDark),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                fontFamily: 'monospace',
                color: color ?? AppTheme.textPrimary,
              )),
          const SizedBox(width: 5),
          Text(label,
              style: const TextStyle(
                  fontSize: 10.5, color: AppTheme.textSecondary)),
        ],
      ),
    );
  }

  // ── Vision section body ──

  List<Widget> _visionSectionChildren() {
    if (_loadingVision) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: 8),
              Text('Loading vision settings…',
                  style: TextStyle(
                      fontSize: 11.5, color: AppTheme.textSecondary)),
            ],
          ),
        ),
      ];
    }

    return [
      Row(
        children: [
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Enable vision analysis',
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary)),
                SizedBox(height: 2),
                Text(
                  'Explicit opt-in. When off, image pixels are not sent; '
                  'saved OCR/text may still be analyzed.',
                  style:
                      TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          CompactSwitch(
            value: _visionDraftEnabled,
            onChanged: (_savingVision || _visionEnabledSaved == null)
                ? null
                : (v) => setState(() {
                      _visionDraftEnabled = v;
                      _visionMessage = null;
                      _visionOk = null;
                    }),
          ),
        ],
      ),
      const SizedBox(height: 10),
      const Text('Vision model',
          style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary)),
      const SizedBox(height: 4),
      const Text(
        'Pick a vision-capable model, or leave empty to reuse the primary '
        'text model configured above (most modern models see images).',
        style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
      ),
      const SizedBox(height: 6),
      Consumer<SettingsProvider>(
        builder: (context, settings, _) {
          return ModelPickerField(
            settings: settings,
            value: _visionModelController.text.trim(),
            hint: _primaryModelHint(settings),
            allowClear: true,
            showTest: true,
            onChanged: (id) {
              setState(() {
                _visionModelController.text = id;
                _visionMessage = null;
                _visionOk = null;
              });
            },
          );
        },
      ),
      const SizedBox(height: 10),
      TextField(
        controller: _visionPromptController,
        enabled: !_savingVision,
        maxLines: 2,
        minLines: 1,
        style: const TextStyle(fontSize: 12),
        decoration: const InputDecoration(
          isDense: true,
          labelText: 'Vision prompt (optional)',
          labelStyle: TextStyle(fontSize: 11.5),
          hintText: 'e.g. Describe what is in this screenshot.',
          hintStyle: TextStyle(fontSize: 10.5),
          contentPadding:
              EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 8),
      if (_visionMessage != null && _visionEnabledSaved == null)
        TextButton.icon(
          onPressed: _loadingVision ? null : _loadVision,
          icon: const Icon(Icons.refresh_rounded, size: 14),
          label: const Text('Retry load'),
        ),
      const Text(
        '• Vision runs on the same endpoint and API key as your text '
        'configuration above — the app never auto-switches providers.\n'
        '• If no vision model is picked, the primary model is used.\n'
        '• Server-supported formats (e.g. png/jpeg): images that are '
        'oversized or unsupported for the endpoint are skipped.',
        style: TextStyle(
            fontSize: 10.5, height: 1.45, color: AppTheme.textSecondary),
      ),
      const SizedBox(height: 10),
      if (_visionMessage != null)
        _banner(
          ok: _visionOk,
          message: _visionMessage!,
          onDismiss: () => setState(() {
            _visionMessage = null;
            _visionOk = null;
          }),
        ),
      Row(
        children: [
          ElevatedButton.icon(
            onPressed: (!_savingVision && _visionDirty) ? _saveVision : null,
            icon: _savingVision
                ? const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.save_outlined, size: 15),
            label: const Text('Save vision settings'),
          ),
          if (_visionDirty) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: _savingVision ? null : _discardVisionEdits,
              child: const Text('Discard changes'),
            ),
            const SizedBox(width: 6),
            Container(
              width: 7,
              height: 7,
              decoration: const BoxDecoration(
                  shape: BoxShape.circle, color: AppTheme.amberColor),
            ),
            const SizedBox(width: 5),
            const Text('Unsaved changes',
                style: TextStyle(
                    fontSize: 10.5, color: AppTheme.textSecondary)),
          ],
        ],
      ),
    ];
  }

  // ── Shared chrome ──

  Widget _section(BuildContext context,
      {required String title, required List<Widget> children}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: isDark
          ? AppTheme.glassyDark(context)
          : AppTheme.glassyLight(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textBright)),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }

  Widget _banner({
    bool? ok,
    required String message,
    String? details,
    VoidCallback? onDismiss,
  }) {
    final isOk = ok ?? true;
    final color = isOk ? Colors.green : Colors.red;
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isOk
                    ? Icons.check_circle_outline_rounded
                    : Icons.error_outline_rounded,
                size: 15,
                color: color,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color:
                        isOk ? Colors.green.shade400 : Colors.red.shade400,
                  ),
                ),
              ),
              if (onDismiss != null)
                InkWell(
                  onTap: onDismiss,
                  child: const Icon(Icons.close_rounded,
                      size: 13, color: AppTheme.textSecondary),
                ),
            ],
          ),
          if (details != null && details.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              details,
              style: const TextStyle(
                fontSize: 10.5,
                fontFamily: 'monospace',
                color: AppTheme.textSecondary,
                height: 1.35,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _iconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    bool busy = false,
  }) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: busy
              ? const SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(icon, size: 15, color: AppTheme.textSecondary),
        ),
      ),
    );
  }

}

/// Tolerant view of the server's backfill status map. Every field is
/// optional; unknown shapes degrade to "no counters reported yet".
class _BackfillStatus {
  final Map<String, dynamic> raw;
  final int? total;
  final int? completed;
  final int? failed;
  final int? skipped;
  final int? pending;
  final bool running;
  final bool cancelling;

  const _BackfillStatus({
    required this.raw,
    this.total,
    this.completed,
    this.failed,
    this.skipped,
    this.pending,
    required this.running,
    required this.cancelling,
  });

  factory _BackfillStatus.fromMap(Map<String, dynamic> map) {
    // The backend may refine the envelope; prefer a nested `status` map when
    // the top level carries none of the known fields itself.
    var data = map;
    final nested = map['status'];
    if (nested is Map && map['running'] == null && map['total'] == null) {
      data = Map<String, dynamic>.from(nested.cast<String, dynamic>());
    }

    int? pick(List<String> keys) {
      for (final k in keys) {
        final v = _statusInt(data[k]);
        if (v != null) return v;
      }
      return null;
    }

    return _BackfillStatus(
      raw: data,
      total: pick(['total', 'total_items', 'totalCount']),
      completed: pick(['completed', 'processed', 'done']),
      failed: pick(['failed', 'errors', 'errorCount']),
      skipped: pick(['skipped', 'skips', 'skipCount']),
      pending: pick(['pending', 'remaining', 'queue']),
      running: _statusBool(data['running'] ?? data['in_progress']) ?? false,
      cancelling:
          _statusBool(data['cancelling'] ?? data['cancel_requested']) ?? false,
    );
  }
}

// Top-level so both the State and _BackfillStatus share one implementation.
int? _statusInt(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.round();
  if (v is bool) return v ? 1 : 0;
  if (v is String) {
    final trimmed = v.trim();
    final parsed = int.tryParse(trimmed) ?? double.tryParse(trimmed);
    return parsed?.round();
  }
  return null;
}

bool? _statusBool(dynamic v) {
  if (v == null) return null;
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    final t = v.trim().toLowerCase();
    if (t == 'true' || t == '1' || t == 'yes') return true;
    if (t == 'false' || t == '0' || t == 'no' || t.isEmpty) return false;
  }
  return null;
}

String _statusString(dynamic v) {
  if (v == null) return '';
  if (v is String) return v.trim();
  return '$v';
}


class _AiCoverage {
  const _AiCoverage({
    required this.total,
    required this.analyzed,
    required this.pending,
    required this.truncated,
  });

  final int total;
  final int analyzed;
  final int pending;
  final bool truncated;

  factory _AiCoverage.fromMap(Map<String, dynamic> data) {
    int asInt(Object? value) => value is num ? value.toInt() : 0;
    return _AiCoverage(
      total: asInt(data['total']),
      analyzed: asInt(data['analyzed']),
      pending: asInt(data['pending']),
      truncated: data['truncated'] == true,
    );
  }
}

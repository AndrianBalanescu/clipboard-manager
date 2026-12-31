import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import 'diagnostics_service.dart';

/// Native desktop notifications for failures the user must not miss.
///
/// The dock is often hidden or behind other windows, so an in-app log entry is
/// not enough when clipboard capture breaks. On macOS this posts a real
/// Notification Center banner (the channel is implemented in
/// `macos/Runner/AppDelegate.swift`). On other platforms it is a no-op — the
/// Diagnostics → Logs tab remains the source of truth there.
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  static const MethodChannel _channel =
      MethodChannel('clipboard_app/notifications');

  bool _permissionRequested = false;

  /// Asks macOS for notification permission once per process. The user can
  /// reject it; later [show] calls then simply do nothing.
  Future<void> ensurePermission() async {
    if (!Platform.isMacOS || _permissionRequested) return;
    _permissionRequested = true;
    try {
      final granted = await _channel.invokeMethod<bool>('requestAuthorization');
      DiagnosticsService.instance.info(
        'notifications',
        granted == true
            ? 'macOS notification permission granted'
            : 'macOS notification permission denied; capture failures will only appear in Diagnostics',
      );
    } catch (e) {
      DiagnosticsService.instance.warn(
          'notifications', 'Could not request macOS notification permission',
          error: e);
    }
  }

  /// Posts a notification. Best-effort: never throws into the capture path.
  Future<void> show({required String title, required String body}) async {
    if (!Platform.isMacOS) return;
    try {
      final delivered = await _channel.invokeMethod<bool>('show', {
        'title': title,
        'body': body,
      });
      if (delivered != true) {
        DiagnosticsService.instance.warn(
            'notifications', 'macOS declined notification delivery: $title');
      }
    } catch (e) {
      DiagnosticsService.instance.warn(
          'notifications', 'Failed to deliver macOS notification: $title',
          error: e);
    }
  }
}

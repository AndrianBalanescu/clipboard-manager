import 'dart:io' show Platform;

import 'package:flutter/services.dart';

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
      await _channel.invokeMethod<bool>('requestAuthorization');
    } catch (_) {
      // Missing plugin (non-macOS or a stripped build) — non-fatal.
    }
  }

  /// Posts a notification. Best-effort: never throws into the capture path.
  Future<void> show({required String title, required String body}) async {
    if (!Platform.isMacOS) return;
    try {
      await _channel.invokeMethod<bool>('show', {
        'title': title,
        'body': body,
      });
    } catch (_) {}
  }
}

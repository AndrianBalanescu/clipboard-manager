import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:clipboard_manager/providers/view_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ViewProvider Pin feature', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('defaults to unpinned (isPinned = false)', () {
      final vp = ViewProvider();
      expect(vp.isPinned, isFalse);
    });

    test('togglePin toggles state and notifies listeners', () {
      final vp = ViewProvider();
      bool notified = false;
      vp.addListener(() => notified = true);

      vp.togglePin();
      expect(vp.isPinned, isTrue);
      expect(notified, isTrue);

      notified = false;
      vp.togglePin();
      expect(vp.isPinned, isFalse);
      expect(notified, isTrue);
    });

    test('setPinned explicitly sets pinned state', () {
      final vp = ViewProvider();
      vp.setPinned(true);
      expect(vp.isPinned, isTrue);

      vp.setPinned(true); // redundant set
      expect(vp.isPinned, isTrue);

      vp.setPinned(false);
      expect(vp.isPinned, isFalse);
    });

    test('toggleFullScreen and setFullScreen update isFullScreen state', () {
      final vp = ViewProvider();
      expect(vp.isFullScreen, isFalse);

      vp.toggleFullScreen();
      expect(vp.isFullScreen, isTrue);

      vp.toggleFullScreen();
      expect(vp.isFullScreen, isFalse);

      vp.setFullScreen(true);
      expect(vp.isFullScreen, isTrue);

      vp.setFullScreen(false);
      expect(vp.isFullScreen, isFalse);
    });
  });
}

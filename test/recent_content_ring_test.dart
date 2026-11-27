import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/utils/recent_content_ring.dart';

void main() {
  group('RecentContentRing', () {
    test('remembers a value after markSeen', () {
      final ring = RecentContentRing(8);
      ring.markSeen('hello');
      expect(ring.contains('hello'), isTrue);
      expect(ring.length, 1);
    });

    test('does not contain unseen values', () {
      final ring = RecentContentRing(8);
      ring.markSeen('a');
      expect(ring.contains('b'), isFalse);
    });

    test('ignores empty / whitespace-only values', () {
      final ring = RecentContentRing(8);
      ring.markSeen('   ');
      ring.markSeen('');
      expect(ring.length, 0);
      expect(ring.contains(''), isFalse);
    });

    test('normalizes whitespace so trivial differences still dedup', () {
      final ring = RecentContentRing(8);
      ring.markSeen('foo  bar\nbaz');
      // Same content with different whitespace must be recognized.
      expect(ring.contains('foo bar baz'), isTrue);
      expect(ring.contains('  foo   bar   baz  '), isTrue);
      expect(ring.contains('foo bar\tbaz'), isTrue);
    });

    test('normalizes CRLF and CR the same as LF', () {
      final ring = RecentContentRing(8);
      ring.markSeen('a\r\nb\rc');
      expect(ring.contains('a b c'), isTrue);
    });

    test('detects A → B → A re-copy (the Maccy #1445 scenario)', () {
      // The single most-recent-DB-row check fails here because after B is
      // saved the most recent row is B, so A would be saved again. The ring
      // must remember A and suppress the re-save.
      final ring = RecentContentRing(64);
      ring.markSeen('A');
      ring.markSeen('B');
      expect(ring.contains('A'), isTrue,
          reason: 'A must still be remembered after B is seen');
      expect(ring.contains('B'), isTrue);
    });

    test('evicts the oldest entry when capacity is exceeded', () {
      final ring = RecentContentRing(3);
      ring.markSeen('one');
      ring.markSeen('two');
      ring.markSeen('three');
      expect(ring.length, 3);
      // Adding a fourth evicts the least-recently-seen ('one').
      ring.markSeen('four');
      expect(ring.length, 3);
      expect(ring.contains('one'), isFalse);
      expect(ring.contains('two'), isTrue);
      expect(ring.contains('three'), isTrue);
      expect(ring.contains('four'), isTrue);
    });

    test('move-to-front keeps frequently copied content alive', () {
      // If 'a' is re-seen, it bubbles to the front and is not the oldest
      // anymore, so a subsequent eviction removes a different entry.
      final ring = RecentContentRing(3);
      ring.markSeen('a');
      ring.markSeen('b');
      ring.markSeen('c');
      // Re-see 'a' -> moves to front; oldest is now 'b'.
      ring.markSeen('a');
      expect(ring.length, 3);
      ring.markSeen('d'); // evicts 'b'
      expect(ring.contains('a'), isTrue);
      expect(ring.contains('b'), isFalse);
      expect(ring.contains('c'), isTrue);
      expect(ring.contains('d'), isTrue);
    });

    test('capacity 0 never remembers anything', () {
      final ring = RecentContentRing(0);
      ring.markSeen('x');
      expect(ring.length, 0);
      expect(ring.contains('x'), isFalse);
    });

    test('clear empties the ring', () {
      final ring = RecentContentRing(8);
      ring.markSeen('a');
      ring.markSeen('b');
      expect(ring.length, 2);
      ring.clear();
      expect(ring.length, 0);
      expect(ring.contains('a'), isFalse);
    });

    test('simulates a long clipboard session staying bounded', () {
      // Mirrors the realistic usage: hundreds of distinct copies, but the
      // ring must never grow beyond its capacity.
      const cap = 32;
      final ring = RecentContentRing(cap);
      for (var i = 0; i < 1000; i++) {
        ring.markSeen('item-$i');
        expect(ring.length, lessThanOrEqualTo(cap));
      }
      // Only the last `cap` distinct items survive.
      expect(ring.length, cap);
      expect(ring.contains('item-0'), isFalse);
      expect(ring.contains('item-999'), isTrue);
      expect(ring.contains('item-${1000 - cap}'), isTrue);
    });

    test('detects re-copied image hashes (img1 → img2 → img1)', () {
      // Image dedup analogue: _lastImageHash alone would miss the second
      // img1 after img2 is seen, but the ring catches it.
      final ring = RecentContentRing(32);
      ring.markSeen('hash-img1');
      ring.markSeen('hash-img2');
      expect(ring.contains('hash-img1'), isTrue);
    });

    test('distinct values with same prefix are not conflated', () {
      final ring = RecentContentRing(8);
      ring.markSeen('foo');
      ring.markSeen('foobar');
      expect(ring.contains('foo'), isTrue);
      expect(ring.contains('foobar'), isTrue);
      expect(ring.contains('foob'), isFalse);
    });

    test('forget allows a value to be handled again after a failure', () {
      // Reproduces the failed-image-upload path: the hash was marked seen,
      // the upload then failed, so the marker must be released or the image
      // could never be saved on a later attempt.
      final ring = RecentContentRing(8);
      ring.markSeen('hash-img1');
      expect(ring.contains('hash-img1'), isTrue);

      ring.forget('hash-img1');

      expect(ring.contains('hash-img1'), isFalse);
      // Forgetting is idempotent and safe for unknown values.
      ring.forget('hash-img1');
      expect(ring.contains('hash-img1'), isFalse);
    });

    test('forget normalizes like markSeen', () {
      final ring = RecentContentRing(8);
      ring.markSeen('multi\n  line');
      expect(ring.contains('multi line'), isTrue);

      ring.forget('multi  line');

      expect(ring.contains('multi line'), isFalse);
    });
  });
}

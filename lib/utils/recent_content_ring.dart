/// A bounded "move-to-front" ring that remembers the most recently seen
/// normalized values. Used by [ClipboardService] to implement
/// dedup-on-recopy: when the user copies A → B → A, the second A is
/// recognized as a duplicate and skipped, instead of being saved again.
///
/// This closes the gap that a single "compare against the most recent DB
/// row" check leaves open — that check only compares against the latest
/// record, so interleaving a different copy (B) defeats it. Maccy users
/// report exactly this: "same content copied multiple times creates
/// duplicate entries" (https://github.com/p0deje/Maccy/issues/1445).
///
/// The ring is bounded by [capacity]; when it overflows, the oldest entry
/// (least-recently-seen) is evicted. Memory is therefore O(capacity)
/// regardless of how many distinct items pass through the clipboard.
class RecentContentRing {
  final int capacity;
  final List<String> _seen = [];

  RecentContentRing(this.capacity);

  /// Normalizes whitespace so trivial formatting differences (extra spaces,
  /// CRLF vs LF) don't defeat the dedup.
  static String normalize(String input) => input
      .replaceAll(RegExp(r'(\r\n|\n|\r)'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Adds [value] to the ring (normalized). If already present, it is moved
  /// to the front (most-recently-seen). The oldest entry is evicted when
  /// the ring exceeds [capacity]. Empty values (after normalization) are
  /// ignored.
  void markSeen(String value) {
    final norm = normalize(value);
    if (norm.isEmpty) return;
    _seen.remove(norm);
    _seen.add(norm);
    while (_seen.length > capacity) {
      _seen.removeAt(0);
    }
  }

  /// Returns true if [value] (normalized) is currently in the ring.
  bool contains(String value) {
    final norm = normalize(value);
    if (norm.isEmpty) return false;
    return _seen.contains(norm);
  }

  /// Removes [value] from the ring so it can be handled again.
  ///
  /// Needed when a value was marked seen but the work after it failed. Without
  /// this, the failure is permanent: every later attempt would treat the value
  /// as an already-handled duplicate and skip it.
  void forget(String value) => _seen.remove(normalize(value));

  /// Number of entries currently held.
  int get length => _seen.length;

  /// Clears the ring.
  void clear() => _seen.clear();
}

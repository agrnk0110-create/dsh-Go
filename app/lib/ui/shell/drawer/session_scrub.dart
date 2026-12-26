// Relative stepping for the drawer's hold-and-push conversation switcher.
//
// The focus only moves by accumulated vertical travel (one row per [step]),
// not by where the finger lands: a shift of 22 on a 44-high row is half a row.

enum ScrubTier { rest, near, focus }

enum ScrubMove { none, step, edge }

class SessionScrub {
  SessionScrub({required List<String> ids, String? currentId})
    : ids = List.unmodifiable(ids),
      focusIndex = _initialIndex(ids, currentId);

  /// Vertical travel for one row: half of [SessionTile.height].
  static const step = 22.0;

  final List<String> ids;
  int focusIndex;
  double _anchorY = 0;
  bool _edgeLatched = false;

  /// Whether this grip has moved focus at least once. A grip that only held
  /// still keeps the original long-press menu.
  bool stepped = false;

  static int _initialIndex(List<String> ids, String? currentId) {
    if (ids.isEmpty) return 0;
    final index = currentId == null ? -1 : ids.indexOf(currentId);
    return index < 0 ? 0 : index;
  }

  String? get focusId => ids.isEmpty ? null : ids[focusIndex];

  void begin(double y) {
    _anchorY = y;
    _edgeLatched = false;
    stepped = false;
  }

  ScrubMove move(double y) {
    if (ids.isEmpty) return ScrubMove.none;
    final start = focusIndex;
    var edge = false;
    while ((y - _anchorY).abs() >= step) {
      final direction = y > _anchorY ? 1 : -1;
      final next = focusIndex + direction;
      if (next < 0 || next >= ids.length) {
        // Extra travel past the end is not saved up for a step back.
        if (!_edgeLatched) edge = true;
        _edgeLatched = true;
        _anchorY = y;
        break;
      }
      focusIndex = next;
      _edgeLatched = false;
      _anchorY += direction * step;
      stepped = true;
    }
    if (focusIndex != start) {
      _edgeLatched = false;
      return ScrubMove.step;
    }
    if (edge) return ScrubMove.edge;
    // At a boundary, following further pushes in the blocked direction keeps
    // the travel from accumulating; reversing still needs a full step.
    if (_edgeLatched) {
      final blocked = (focusIndex == 0 && y < _anchorY) || (focusIndex == ids.length - 1 && y > _anchorY);
      if (blocked) _anchorY = y;
    }
    return ScrubMove.none;
  }

  ScrubTier tierAt(int index) {
    final distance = (index - focusIndex).abs();
    return distance == 0
        ? ScrubTier.focus
        : distance == 1
        ? ScrubTier.near
        : ScrubTier.rest;
  }
}

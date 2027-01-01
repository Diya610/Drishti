import 'location_service.dart';

/// Decides when the map should move to the user. Pure logic, so it is testable.
class FollowCamera {
  bool following = true;
  Fix? _shown;

  /// The fix to move to, or null to leave the camera alone.
  Fix? onFix(Fix? fix) {
    if (!following || fix == null) return null;
    final last = _shown;
    // About 5 m: ignores GPS jitter while standing still.
    if (last != null && (fix.lat - last.lat).abs() < 0.000045 && (fix.lon - last.lon).abs() < 0.000045) {
      return null;
    }
    return _shown = fix;
  }

  bool get hasCentred => _shown != null;

  /// The user panned away. Returns true if this changed anything.
  bool stop() {
    final was = following;
    following = false;
    return was;
  }

  Fix? resume(Fix? fix) {
    following = true;
    _shown = null;
    return onFix(fix);
  }
}

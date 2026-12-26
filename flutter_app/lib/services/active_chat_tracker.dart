/// Tracks which shift chat (`applicationId`) is currently open on screen
/// so foreground native push notifications for that exact chat are suppressed.
class ActiveChatTracker {
  ActiveChatTracker._();

  static String? _activeApplicationId;

  static String? get activeApplicationId => _activeApplicationId;

  static void enter(String applicationId) {
    if (applicationId.isEmpty) return;
    _activeApplicationId = applicationId;
  }

  static void leave(String applicationId) {
    if (_activeApplicationId == applicationId) {
      _activeApplicationId = null;
    }
  }

  static bool isViewing(String? applicationId) {
    if (applicationId == null || applicationId.isEmpty) return false;
    return _activeApplicationId == applicationId;
  }

  static void clear() {
    _activeApplicationId = null;
  }
}

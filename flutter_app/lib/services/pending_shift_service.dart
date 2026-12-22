import 'package:shared_preferences/shared_preferences.dart';
import '../models/shift_model.dart';

/// Remembers the shift a guest tapped "Apply" on so they return directly
/// to that exact shift after Google/Email sign-up and 3-step onboarding.
/// Persists the shift ID in SharedPreferences so it survives Web OAuth redirects.
class PendingShiftService {
  PendingShiftService._();
  static final PendingShiftService instance = PendingShiftService._();

  static const _prefsKey = 'earnzi_pending_apply_shift_id';
  ShiftModel? _memoryShift;

  Future<void> savePendingShift(ShiftModel shift) async {
    _memoryShift = shift;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, shift.id);
    } catch (_) {}
  }

  Future<void> savePendingShiftId(String shiftId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, shiftId);
    } catch (_) {}
  }

  Future<({String? shiftId, ShiftModel? cachedShift})> consumePendingShift() async {
    final cached = _memoryShift;
    _memoryShift = null;
    String? id = cached?.id;
    try {
      final prefs = await SharedPreferences.getInstance();
      id ??= prefs.getString(_prefsKey);
      await prefs.remove(_prefsKey);
    } catch (_) {}
    return (shiftId: id, cachedShift: cached);
  }

  Future<void> clear() async {
    _memoryShift = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } catch (_) {}
  }
}

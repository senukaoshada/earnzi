import 'dart:math' as math;
import 'package:geolocator/geolocator.dart';
import '../models/town_model.dart';
import '../models/user_profile.dart';

class GpsFetchResult {
  final double? lat;
  final double? lng;
  final String? errorMessage;

  const GpsFetchResult._({this.lat, this.lng, this.errorMessage});

  bool get isSuccess => lat != null && lng != null;

  factory GpsFetchResult.success(double lat, double lng) =>
      GpsFetchResult._(lat: lat, lng: lng);

  factory GpsFetchResult.failed(String message) =>
      GpsFetchResult._(errorMessage: message);
}

/// Foreground-only, one-time GPS & 3-tier location resolver.
/// Strictly NO background location requests or continuous tracking.
class LocationService {
  LocationService._();
  static final LocationService instance = LocationService._();

  /// One-time foreground GPS fetch ("While using the app" only).
  /// Never blocks or throws when GPS is off or permission is denied.
  Future<GpsFetchResult> fetchOneTimeForegroundGps({
    bool requestPermission = true,
  }) async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        return GpsFetchResult.failed(
          'Location services are off. Showing shifts near your saved town.',
        );
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied && requestPermission) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return GpsFetchResult.failed(
          'Location permission not granted. Showing shifts near your town.',
        );
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 8),
        ),
      ).timeout(const Duration(seconds: 10));
      if (!pos.latitude.isFinite ||
          !pos.longitude.isFinite ||
          pos.latitude.abs() > 90 ||
          pos.longitude.abs() > 180 ||
          (pos.latitude == 0 && pos.longitude == 0)) {
        return GpsFetchResult.failed(
          'Could not get a valid GPS fix right now. Using saved town instead.',
        );
      }
      return GpsFetchResult.success(pos.latitude, pos.longitude);
    } catch (_) {
      return GpsFetchResult.failed(
        'Could not get GPS fix right now. Using saved town instead.',
      );
    }
  }

  /// Resolves the active worker feed location following strict priority:
  /// 1. Manual Selection (temporary session override — never overwrites Home Town)
  /// 2. One-Time Foreground GPS (when allowed and enabled)
  /// 3. Saved Home Town fallback (or Colombo + non-blocking picker hint if unset)
  Future<ActiveLocation> resolveFeedLocation({
    UserProfile? profile,
    ActiveLocation? manualOverride,
    required List<SriLankaTown> towns,
    bool tryGps = true,
    bool requestPermission = true,
  }) async {
    // Priority 1: Manual session selection
    if (manualOverride != null) {
      return manualOverride;
    }

    // Priority 2: One-time foreground GPS
    if (tryGps) {
      final gps = await fetchOneTimeForegroundGps(
        requestPermission: requestPermission,
      );
      if (gps.isSuccess) {
        return ActiveLocation(
          lat: gps.lat!,
          lng: gps.lng!,
          label: 'Current Location (GPS)',
          source: LocationSource.gps,
        );
      }
    }

    // Priority 3: Saved Home Town fallback (never blocks the app!)
    return resolveSavedHomeTown(profile: profile, towns: towns);
  }

  ActiveLocation resolveSavedHomeTown({
    UserProfile? profile,
    required List<SriLankaTown> towns,
  }) {
    if (profile == null) {
      return const ActiveLocation(
        lat: 6.9271,
        lng: 79.8612,
        label: 'Colombo',
        source: LocationSource.defaultFallback,
      );
    }

    final pool =
        towns.isNotEmpty ? towns : SriLankaTown.builtInFallbackTowns;

    if (profile.hasSavedHomeCoords) {
      final townName = profile.city.trim().isNotEmpty
          ? profile.city.trim().split(',').first.trim()
          : 'Home Town';
      return ActiveLocation(
        lat: profile.homeLat!,
        lng: profile.homeLng!,
        label: townName,
        source: LocationSource.homeTown,
      );
    }

    final cityQuery = profile.city.trim().split(',').first.trim().toLowerCase();
    if (cityQuery.isNotEmpty) {
      // Pass 1: exact match first so shorter names aren't shadowed by substrings
      for (final t in pool) {
        if (t.nameEn.toLowerCase() == cityQuery) {
          return ActiveLocation(
            lat: t.lat,
            lng: t.lng,
            label: t.nameEn,
            source: LocationSource.homeTown,
          );
        }
      }
      // Pass 2: partial match fallback
      for (final t in pool) {
        if (t.nameEn.toLowerCase().contains(cityQuery)) {
          return ActiveLocation(
            lat: t.lat,
            lng: t.lng,
            label: t.nameEn,
            source: LocationSource.homeTown,
          );
        }
      }
    }

    return const ActiveLocation(
      lat: 6.9271,
      lng: 79.8612,
      label: 'Colombo',
      source: LocationSource.defaultFallback,
      needsHomeTownPrompt: true,
    );
  }

  /// Haversine distance in kilometers (used for Demo Mode & live recalc).
  static double distanceKm(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    const earthRadiusKm = 6371.0;
    final dLat = _degToRad(lat2 - lat1);
    final dLng = _degToRad(lng2 - lng1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_degToRad(lat1)) *
            math.cos(_degToRad(lat2)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return double.parse((earthRadiusKm * c).toStringAsFixed(2));
  }

  static double _degToRad(double deg) => deg * (math.pi / 180.0);
}

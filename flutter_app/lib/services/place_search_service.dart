import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

/// A single Sri Lankan place, street, landmark, or town returned by
/// [PlaceSearchService] (100% free OpenStreetMap Photon + Nominatim).
class PlaceSuggestion {
  final String name;
  final String subtitle;
  final double lat;
  final double lng;
  final String osmValue; // e.g. 'school', 'cafe', 'city', 'road'

  const PlaceSuggestion({
    required this.name,
    required this.subtitle,
    required this.lat,
    required this.lng,
    this.osmValue = '',
  });

  /// Short label suitable for location chips (e.g. "One Galle Face").
  String get shortLabel => name;
}

/// Zero-cost, CORS-safe, Google Maps-style place autocomplete for Sri Lanka.
///
/// Strategy:
/// 1. Primary: Photon by Komoot (`photon.komoot.io/api`) — built for fast
///    as-you-type autocomplete, biased to Sri Lanka (`lat=6.9271, lon=79.8612`).
/// 2. Fallback: OpenStreetMap Nominatim (`nominatim.openstreetmap.org/search`)
///    strictly restricted to `countrycodes=lk`.
/// 3. Smart multi-word fallback: if a multi-word query like "lycium avissawella"
///    returns 0 hits, retries with the locality token ("avissawella") so the
///    user still gets useful nearby suggestions instead of a dead end.
class PlaceSearchService {
  PlaceSearchService._();
  static final PlaceSearchService instance = PlaceSearchService._();

  // Sri Lanka bounding box (minLon, minLat, maxLon, maxLat)
  static const double _lkMinLat = 5.80;
  static const double _lkMaxLat = 9.95;
  static const double _lkMinLng = 79.45;
  static const double _lkMaxLng = 81.95;

  final Map<String, List<PlaceSuggestion>> _cache = {};
  DateTime? _lastNominatimCallAt;

  /// Searches Sri Lankan places, streets, landmarks, and towns.
  /// Returns an empty list on network errors (never throws into UI) and never
  /// poisons the cache when all upstream requests failed.
  Future<List<PlaceSuggestion>> searchSriLanka(
    String rawQuery, {
    int limit = 6,
  }) async {
    final query = rawQuery.trim();
    if (query.length < 2) return const [];

    final cacheKey = '${query.toLowerCase()}::$limit';
    final cached = _cache[cacheKey];
    if (cached != null) return cached;

    bool anyUpstreamSucceeded = false;
    List<PlaceSuggestion> results = const [];

    final photonRes = await _searchPhoton(query, limit: limit);
    if (photonRes != null) {
      anyUpstreamSucceeded = true;
      results = photonRes;
    }

    if (results.isEmpty) {
      final nomRes = await _searchNominatim(query, limit: limit);
      if (nomRes != null) {
        anyUpstreamSucceeded = true;
        results = nomRes;
      }
    }

    // Smart multi-word fallback (only if network appears reachable)
    if (results.isEmpty && anyUpstreamSucceeded) {
      final parts = query
          .split(RegExp(r'\s+'))
          .where((p) => p.length >= 3)
          .toList();
      if (parts.length >= 2) {
        final tailRes = await _searchPhoton(parts.last, limit: limit);
        if (tailRes != null && tailRes.isNotEmpty) {
          results = tailRes;
        } else {
          final headRes = await _searchPhoton(parts.first, limit: limit);
          if (headRes != null) results = headRes;
        }
      }
    }

    final deduped = deduplicate(results).take(limit).toList();
    if (anyUpstreamSucceeded) {
      if (_cache.length > 80) _cache.clear();
      _cache[cacheKey] = deduped;
    }
    return deduped;
  }

  Map<String, String> get _headers => kIsWeb
      ? const {'Accept': 'application/json'}
      : const {
          'Accept': 'application/json',
          'User-Agent': 'EarnZI/1.0 (https://earnzi.pages.dev)',
        };

  Future<List<PlaceSuggestion>?> _searchPhoton(
    String query, {
    required int limit,
  }) async {
    try {
      final uri = Uri.https('photon.komoot.io', '/api/', {
        'q': query,
        'limit': '${limit + 4}',
        'lat': '6.9271',
        'lon': '79.8612',
      });
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is! Map<String, dynamic>) return null;
      return parsePhotonResponse(decoded);
    } catch (_) {
      return null;
    }
  }

  Future<List<PlaceSuggestion>?> _searchNominatim(
    String query, {
    required int limit,
  }) async {
    try {
      // Respect Nominatim 1 req/sec usage policy
      final now = DateTime.now();
      if (_lastNominatimCallAt != null) {
        final elapsedMs = now.difference(_lastNominatimCallAt!).inMilliseconds;
        if (elapsedMs < 1100) {
          await Future<void>.delayed(Duration(milliseconds: 1100 - elapsedMs));
        }
      }
      _lastNominatimCallAt = DateTime.now();

      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'q': query,
        'countrycodes': 'lk',
        'format': 'jsonv2',
        'addressdetails': '1',
        'limit': '$limit',
      });
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is! List) return null;
      return parseNominatimResponse(decoded);
    } catch (_) {
      return null;
    }
  }

  static bool isInSriLanka(double lat, double lng, {String? countryCode}) {
    if (!lat.isFinite || !lng.isFinite) return false;
    final inBox = lat >= _lkMinLat &&
        lat <= _lkMaxLat &&
        lng >= _lkMinLng &&
        lng <= _lkMaxLng;
    if (!inBox) return false;
    if (countryCode != null && countryCode.isNotEmpty) {
      return countryCode.toUpperCase() == 'LK';
    }
    return true;
  }

  /// Parses a Photon GeoJSON response, keeping only Sri Lankan results.
  static List<PlaceSuggestion> parsePhotonResponse(Map<String, dynamic> json) {
    final features = json['features'];
    if (features is! List) return const [];
    final out = <PlaceSuggestion>[];
    for (final raw in features) {
      if (raw is! Map) continue;
      final props = raw['properties'];
      final geom = raw['geometry'];
      if (props is! Map || geom is! Map) continue;
      final coords = geom['coordinates'];
      if (coords is! List || coords.length < 2) continue;
      final lng = (coords[0] as num?)?.toDouble();
      final lat = (coords[1] as num?)?.toDouble();
      if (lat == null || lng == null) continue;
      final cc = props['countrycode']?.toString() ?? '';
      if (!isInSriLanka(lat, lng, countryCode: cc)) continue;

      final name = (props['name'] ??
              props['street'] ??
              props['city'] ??
              props['county'] ??
              '')
          .toString()
          .trim();
      if (name.isEmpty) continue;

      final subParts = <String>[];
      for (final key in ['street', 'district', 'city', 'county', 'state']) {
        final v = props[key]?.toString().trim() ?? '';
        if (v.isNotEmpty &&
            v.toLowerCase() != name.toLowerCase() &&
            !subParts.any((s) => s.toLowerCase() == v.toLowerCase())) {
          subParts.add(v);
        }
      }
      final subtitle = subParts.isNotEmpty ? subParts.take(3).join(', ') : 'Sri Lanka';
      out.add(
        PlaceSuggestion(
          name: name,
          subtitle: subtitle,
          lat: lat,
          lng: lng,
          osmValue: (props['osm_value'] ?? '').toString().toLowerCase(),
        ),
      );
    }
    return out;
  }

  /// Parses a Nominatim JSONv2 array response.
  static List<PlaceSuggestion> parseNominatimResponse(List<dynamic> list) {
    final out = <PlaceSuggestion>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final lat = double.tryParse((raw['lat'] ?? '').toString());
      final lng = double.tryParse((raw['lon'] ?? '').toString());
      if (lat == null || lng == null || !isInSriLanka(lat, lng)) continue;

      final display = (raw['display_name'] ?? '').toString().trim();
      final rawName = (raw['name'] ?? '').toString().trim();
      final parts = display
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final name = rawName.isNotEmpty
          ? rawName
          : (parts.isNotEmpty ? parts.first : '');
      if (name.isEmpty) continue;

      final subParts = parts
          .where((p) => p.toLowerCase() != name.toLowerCase())
          .take(3)
          .toList();
      out.add(
        PlaceSuggestion(
          name: name,
          subtitle: subParts.isNotEmpty ? subParts.join(', ') : 'Sri Lanka',
          lat: lat,
          lng: lng,
          osmValue: (raw['type'] ?? '').toString().toLowerCase(),
        ),
      );
    }
    return out;
  }

  /// Removes near-duplicate suggestions (same normalized name + close coordinates).
  static List<PlaceSuggestion> deduplicate(List<PlaceSuggestion> input) {
    final out = <PlaceSuggestion>[];
    for (final item in input) {
      final norm = '${item.name.toLowerCase()}|${item.subtitle.toLowerCase()}';
      final exists = out.any(
        (e) =>
            '${e.name.toLowerCase()}|${e.subtitle.toLowerCase()}' == norm ||
            (e.name.toLowerCase() == item.name.toLowerCase() &&
                (e.lat - item.lat).abs() < 0.002 &&
                (e.lng - item.lng).abs() < 0.002),
      );
      if (!exists) out.add(item);
    }
    return out;
  }
}

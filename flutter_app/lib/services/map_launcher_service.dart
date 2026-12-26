import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/shift_model.dart';
import '../theme/app_theme.dart';

/// 100% Free ($0, zero API keys, zero credits) external navigation launcher.
/// - Inside the app: OpenStreetMap (`flutter_map`) handles previews cleanly.
/// - Outside the app:
///   - Android & Desktop: Launches Google Maps directly (no `canLaunchUrl` gate
///     that fails on Android 11+ package visibility, never falls back to OSM).
///   - iPhone / iOS (Web PWA & native): Lets user open in Google Maps (if installed
///     via Universal Link) or native Apple Maps in 1 tap.
class MapLauncherService {
  MapLauncherService._();

  static Future<void> openShiftDirections(
    BuildContext context,
    ShiftModel shift,
  ) {
    return openExternalMaps(
      context,
      lat: shift.lat,
      lng: shift.lng,
      label: shift.venueName.isNotEmpty ? shift.venueName : shift.title,
      address: shift.address,
      city: shift.city,
      mapUrl: shift.mapUrl,
    );
  }

  static Future<void> openExternalMaps(
    BuildContext context, {
    double? lat,
    double? lng,
    String? label,
    String? address,
    String? city,
    String? mapUrl,
  }) async {
    final hasCoords = lat != null &&
        lng != null &&
        lat.isFinite &&
        lng.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lng >= -180 &&
        lng <= 180;
    final cleanLabel = (label ?? '').trim();
    final queryParts = [
      if (cleanLabel.isNotEmpty) cleanLabel,
      if ((address ?? '').trim().isNotEmpty) address!.trim(),
      if ((city ?? '').trim().isNotEmpty) city!.trim(),
      'Sri Lanka',
    ].join(', ');
    final encodedQuery = Uri.encodeComponent(queryParts);
    final encodedLabel = Uri.encodeComponent(
      cleanLabel.isNotEmpty ? cleanLabel : 'Shift Location',
    );

    final parsedMapUrl = (mapUrl != null && mapUrl.trim().isNotEmpty)
        ? Uri.tryParse(mapUrl.trim())
        : null;
    final validMapUrl = parsedMapUrl != null &&
            (parsedMapUrl.scheme == 'https' || parsedMapUrl.scheme == 'http')
        ? parsedMapUrl
        : null;

    final Uri googleMapsUri;
    if (hasCoords) {
      googleMapsUri = Uri.parse(
        'https://www.google.com/maps/dir/?api=1&destination=$lat,$lng',
      );
    } else if (validMapUrl != null) {
      googleMapsUri = validMapUrl;
    } else {
      googleMapsUri = Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=$encodedQuery',
      );
    }

    final Uri appleMapsUri = hasCoords
        ? Uri.parse('https://maps.apple.com/?daddr=$lat,$lng&dirflg=d')
        : Uri.parse('https://maps.apple.com/?q=$encodedQuery');

    final isIos = defaultTargetPlatform == TargetPlatform.iOS;

    // On iPhone / iPad (Safari PWA or iOS app), give a 1-tap choice between
    // Google Maps (opens Google Maps app if installed) and Apple Maps.
    if (isIos && context.mounted) {
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: AppColors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Open Directions In',
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  cleanLabel.isNotEmpty ? cleanLabel : 'Workplace Destination',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: AppColors.border),
                  ),
                  leading: const Icon(
                    Icons.directions_rounded,
                    color: AppColors.primary,
                  ),
                  title: const Text(
                    'Google Maps',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text('Opens Google Maps app if installed'),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () {
                    Navigator.pop(ctx);
                    _launchDirect(googleMapsUri);
                  },
                ),
                const SizedBox(height: 8),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: AppColors.border),
                  ),
                  leading: const Icon(
                    Icons.map_rounded,
                    color: AppColors.emerald,
                  ),
                  title: const Text(
                    'Apple Maps',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text('Built-in iPhone navigation'),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () {
                    Navigator.pop(ctx);
                    _launchDirect(appleMapsUri);
                  },
                ),
              ],
            ),
          ),
        ),
      );
      return;
    }

    // Android & Desktop: launch Google Maps directly without `canLaunchUrl`
    // (Android 11+ hides packages from `canLaunchUrl` unless declared in <queries>).
    final launched = await _launchDirect(googleMapsUri);
    if (!launched && hasCoords && !kIsWeb) {
      final geoUri = Uri.parse('geo:$lat,$lng?q=$lat,$lng($encodedLabel)');
      await _launchDirect(geoUri);
    }
  }

  static Future<bool> _launchDirect(Uri uri) async {
    try {
      final ok = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (ok) return true;
    } catch (_) {}
    try {
      return await launchUrl(uri, mode: LaunchMode.platformDefault);
    } catch (_) {
      return false;
    }
  }
}

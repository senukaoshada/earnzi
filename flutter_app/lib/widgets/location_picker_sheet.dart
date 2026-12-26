import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../models/town_model.dart';
import '../theme/app_theme.dart';
import 'ez_components.dart';

/// Result returned when the worker picks a location in [LocationPickerSheet].
class LocationPickerResult {
  final ActiveLocation? manualLocation;
  final bool useCurrentGps;
  final SriLankaTown? savedHomeTown;

  const LocationPickerResult({
    this.manualLocation,
    this.useCurrentGps = false,
    this.savedHomeTown,
  });
}

/// Zero-cost Sri Lankan Town search + OpenStreetMap Pin Drop bottom sheet.
/// Selecting a town or dropping a pin updates the session only (never overwrites
/// the worker's saved Home Town unless they explicitly tap "Save as Home").
class LocationPickerSheet extends StatefulWidget {
  final List<SriLankaTown> towns;
  final ActiveLocation activeLocation;
  final String savedHomeCity;

  const LocationPickerSheet({
    super.key,
    required this.towns,
    required this.activeLocation,
    required this.savedHomeCity,
  });

  @override
  State<LocationPickerSheet> createState() => _LocationPickerSheetState();
}

class _LocationPickerSheetState extends State<LocationPickerSheet> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _openPinDropMap() async {
    final pinned = await Navigator.push<LatLng>(
      context,
      MaterialPageRoute(
        builder: (_) => _OsmPinDropScreen(
          initialCenter: LatLng(
            widget.activeLocation.lat,
            widget.activeLocation.lng,
          ),
          title: 'Drop Pin to Search Nearby',
          subtitle: 'Tap anywhere on the map to find shifts near that spot.',
        ),
      ),
    );
    if (pinned != null && mounted) {
      Navigator.pop(
        context,
        LocationPickerResult(
          manualLocation: ActiveLocation(
            lat: pinned.latitude,
            lng: pinned.longitude,
            label: 'Pinned Spot',
            source: LocationSource.manualPin,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = widget.towns.where((t) => t.matchesQuery(_query)).toList();

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      expand: false,
      builder: (ctx, scrollCtrl) => Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Choose Search Location',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const Text(
                    'Search any Sri Lankan town (English or සිංහල) or drop a pin. Manual picks stay for this session only.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Action Row: Use Current Location + Drop Map Pin
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () => Navigator.pop(
                            context,
                            const LocationPickerResult(useCurrentGps: true),
                          ),
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 11),
                          ),
                          icon: const Icon(Icons.my_location_rounded, size: 18),
                          label: const Text(
                            'Use Current Location',
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _openPinDropMap,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 11,
                          ),
                          foregroundColor: AppColors.primaryDark,
                          side: const BorderSide(color: AppColors.primaryBorder),
                        ),
                        icon: const Icon(Icons.add_location_alt_outlined,
                            size: 18),
                        label: const Text(
                          'Map Pin',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Zero-cost Town Search Field
                  TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _query = v),
                    decoration: InputDecoration(
                      hintText: 'Search town (e.g. Nugegoda, නුගේගොඩ, Kandy...)',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear_rounded, size: 18),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _query = '');
                              },
                            )
                          : null,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            Expanded(
              child: filtered.isEmpty
                  ? const Center(
                      child: Text(
                        'No matching town found. Try "Map Pin" above!',
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                    )
                  : ListView.separated(
                      controller: scrollCtrl,
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, color: AppColors.border),
                      itemBuilder: (_, i) {
                        final town = filtered[i];
                        final isHome = town.nameEn.toLowerCase() ==
                            widget.savedHomeCity
                                .trim()
                                .split(',')
                                .first
                                .trim()
                                .toLowerCase();
                        return ListTile(
                          leading: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: isHome
                                  ? AppColors.emeraldSoft
                                  : AppColors.primarySoft,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              isHome
                                  ? Icons.home_rounded
                                  : Icons.location_on_outlined,
                              size: 19,
                              color: isHome
                                  ? AppColors.emerald
                                  : AppColors.primary,
                            ),
                          ),
                          title: Text(
                            '${town.nameEn}  •  ${town.nameSi}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: Text(
                            '${town.district} District${isHome ? ' • Saved Home Town' : ''}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          trailing: Tooltip(
                            message: 'Save as Home Town',
                            child: IconButton(
                              icon: Icon(
                                isHome
                                    ? Icons.home_filled
                                    : Icons.home_outlined,
                                size: 20,
                                color: isHome
                                    ? AppColors.emerald
                                    : AppColors.textMuted,
                              ),
                              onPressed: () {
                                Navigator.pop(
                                  context,
                                  LocationPickerResult(
                                    savedHomeTown: town,
                                    manualLocation: ActiveLocation(
                                      lat: town.lat,
                                      lng: town.lng,
                                      label: town.nameEn,
                                      source: LocationSource.homeTown,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                          onTap: () {
                            // Session-only manual town override (does NOT overwrite Home Town)
                            Navigator.pop(
                              context,
                              LocationPickerResult(
                                manualLocation: ActiveLocation(
                                  lat: town.lat,
                                  lng: town.lng,
                                  label: town.nameEn,
                                  source: LocationSource.manualTown,
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OsmPinDropScreen extends StatefulWidget {
  final LatLng initialCenter;
  final String title;
  final String subtitle;

  const _OsmPinDropScreen({
    required this.initialCenter,
    required this.title,
    required this.subtitle,
  });

  @override
  State<_OsmPinDropScreen> createState() => _OsmPinDropScreenState();
}

class _OsmPinDropScreenState extends State<_OsmPinDropScreen> {
  late LatLng _pin;
  final _mapCtrl = MapController();

  @override
  void initState() {
    super.initState();
    _pin = widget.initialCenter;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapCtrl,
            options: MapOptions(
              initialCenter: _pin,
              initialZoom: 13.5,
              onTap: (_, latLng) => setState(() => _pin = latLng),
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.earnzi.earnzi',
              ),
              MarkerLayer(
                markers: [
                  Marker(
                    point: _pin,
                    width: 48,
                    height: 48,
                    alignment: Alignment.topCenter,
                    child: const Icon(
                      Icons.location_pin,
                      size: 46,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
            ],
          ),
          Positioned(
            top: 12,
            left: 16,
            right: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.surface.withAlpha(242),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: Text(
                '${widget.subtitle}\nPin: ${_pin.latitude.toStringAsFixed(5)}, ${_pin.longitude.toStringAsFixed(5)}',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ),
          const Positioned(
            left: 12,
            bottom: 84,
            child: OsmAttributionBadge(),
          ),
          Positioned(
            bottom: 24,
            left: 16,
            right: 16,
            child: SafeArea(
              child: SizedBox(
                height: 50,
                child: ElevatedButton.icon(
                  onPressed: () => Navigator.pop(context, _pin),
                  icon: const Icon(Icons.check_circle_outline_rounded),
                  label: const Text('Use This Pinned Location'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

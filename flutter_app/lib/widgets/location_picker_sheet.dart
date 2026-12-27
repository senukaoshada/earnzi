import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../models/town_model.dart';
import '../services/place_search_service.dart';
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
  Timer? _debounce;
  List<PlaceSuggestion> _livePlaces = const [];
  bool _searchingPlaces = false;
  int _searchSeq = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    setState(() => _query = value);
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.length < 2) {
      _searchSeq++;
      setState(() {
        _livePlaces = const [];
        _searchingPlaces = false;
      });
      return;
    }

    final seq = ++_searchSeq;
    setState(() => _searchingPlaces = true);
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      final hits = await PlaceSearchService.instance.searchSriLanka(trimmed);
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _livePlaces = hits;
        _searchingPlaces = false;
      });
    });
  }

  IconData _iconForPlace(String osmValue) {
    switch (osmValue) {
      case 'school':
      case 'college':
      case 'university':
        return Icons.school_outlined;
      case 'cafe':
      case 'restaurant':
      case 'fast_food':
        return Icons.local_cafe_outlined;
      case 'hospital':
      case 'clinic':
      case 'pharmacy':
        return Icons.local_hospital_outlined;
      case 'mall':
      case 'supermarket':
      case 'shop':
        return Icons.storefront_outlined;
      case 'bus_stop':
      case 'station':
      case 'halt':
        return Icons.directions_bus_outlined;
      case 'residential':
      case 'tertiary':
      case 'secondary':
      case 'primary':
      case 'road':
        return Icons.signpost_outlined;
      default:
        return Icons.place_outlined;
    }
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
                    'Search any place, school, road, or town in Sri Lanka — or drop a pin. Manual picks stay for this session only.',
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

                  // Google Maps-style live place & town autocomplete search field
                  TextField(
                    controller: _searchCtrl,
                    onChanged: _onQueryChanged,
                    decoration: InputDecoration(
                      hintText:
                          'Search any place, road, or town (e.g. Lyceum, Nugegoda...)',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _searchingPlaces
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Ez.primary,
                                ),
                              ),
                            )
                          : (_query.isNotEmpty
                              ? IconButton(
                                  icon:
                                      const Icon(Icons.clear_rounded, size: 18),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    _onQueryChanged('');
                                  },
                                )
                              : null),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            Expanded(
              child: _buildResultsList(scrollCtrl, filtered),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResultsList(
    ScrollController scrollCtrl,
    List<SriLankaTown> filteredTowns,
  ) {
    final hasQuery = _query.trim().length >= 2;
    // Avoid duplicating a live suggestion that matches an already-shown town
    final townNames =
        filteredTowns.map((t) => t.nameEn.trim().toLowerCase()).toSet();
    final uniquePlaces = _livePlaces
        .where((p) => !townNames.contains(p.name.trim().toLowerCase()))
        .toList();

    if (filteredTowns.isEmpty && uniquePlaces.isEmpty) {
      if (_searchingPlaces) {
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: Ez.primary, strokeWidth: 2.5),
                SizedBox(height: 12),
                Text(
                  'Searching Sri Lanka places…',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
        );
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.location_off_outlined,
                size: 36,
                color: Ez.inkMuted,
              ),
              const SizedBox(height: 8),
              const Text(
                'No matching place found. Try a nearby town name or "Map Pin" above!',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      controller: scrollCtrl,
      children: [
        if (hasQuery && uniquePlaces.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
            child: Row(
              children: [
                const Text(
                  'Suggested Places',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Ez.inkSecondary,
                  ),
                ),
                const Spacer(),
                Text(
                  'OpenStreetMap',
                  style: TextStyle(
                    fontSize: 11,
                    color: Ez.inkMuted.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
          ),
          for (final place in uniquePlaces) ...[
            ListTile(
              leading: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Ez.tint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  _iconForPlace(place.osmValue),
                  size: 19,
                  color: Ez.primaryDeep,
                ),
              ),
              title: Text(
                place.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
              subtitle: Text(
                place.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
              trailing: const Icon(
                Icons.north_west_rounded,
                size: 17,
                color: Ez.inkMuted,
              ),
              onTap: () {
                Navigator.pop(
                  context,
                  LocationPickerResult(
                    manualLocation: ActiveLocation(
                      lat: place.lat,
                      lng: place.lng,
                      label: place.shortLabel,
                      source: LocationSource.manualTown,
                    ),
                  ),
                );
              },
            ),
            const Divider(height: 1, color: AppColors.border),
          ],
        ],
        if (filteredTowns.isNotEmpty) ...[
          if (hasQuery && uniquePlaces.isNotEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(18, 12, 18, 4),
              child: Text(
                'Sri Lanka Towns',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: Ez.inkSecondary,
                ),
              ),
            ),
          for (final town in filteredTowns) ...[
            Builder(
              builder: (_) {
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
                      isHome ? Icons.home_rounded : Icons.location_on_outlined,
                      size: 19,
                      color: isHome ? AppColors.emerald : AppColors.primary,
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
                        isHome ? Icons.home_filled : Icons.home_outlined,
                        size: 20,
                        color: isHome ? AppColors.emerald : AppColors.textMuted,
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
            const Divider(height: 1, color: AppColors.border),
          ],
        ],
      ],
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
  void dispose() {
    _mapCtrl.dispose();
    super.dispose();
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

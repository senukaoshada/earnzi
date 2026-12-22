import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_marker_cluster/flutter_map_marker_cluster.dart';
import 'package:latlong2/latlong.dart';
import '../models/shift_model.dart';
import '../models/town_model.dart';
import '../theme/app_theme.dart';
import 'shift_card.dart';

/// OpenStreetMap Map View with marker clustering and debounced pan fetches
/// (zero paid map APIs; works cleanly on both Android APK and Flutter Web).
class ShiftMapView extends StatefulWidget {
  final ActiveLocation activeLocation;
  final List<ShiftModel> shifts;
  final Set<String> appliedShiftIds;
  final void Function(double lat, double lng) onMapPanned;
  final ValueChanged<ShiftModel> onOpenShift;
  final ValueChanged<ShiftModel> onApplyShift;

  const ShiftMapView({
    super.key,
    required this.activeLocation,
    required this.shifts,
    required this.appliedShiftIds,
    required this.onMapPanned,
    required this.onOpenShift,
    required this.onApplyShift,
  });

  @override
  State<ShiftMapView> createState() => _ShiftMapViewState();
}

class _ShiftMapViewState extends State<ShiftMapView> {
  final _mapCtrl = MapController();
  Timer? _panDebounce;
  ShiftModel? _selectedShift;
  bool _panning = false;

  @override
  void didUpdateWidget(covariant ShiftMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeLocation.lat != widget.activeLocation.lat ||
        oldWidget.activeLocation.lng != widget.activeLocation.lng) {
      try {
        _mapCtrl.move(
          LatLng(widget.activeLocation.lat, widget.activeLocation.lng),
          12.8,
        );
      } catch (_) {}
    }
    if (_selectedShift != null) {
      for (final s in widget.shifts) {
        if (s.id == _selectedShift!.id) {
          _selectedShift = s;
          break;
        }
      }
    }
  }

  @override
  void dispose() {
    _panDebounce?.cancel();
    super.dispose();
  }

  void _handlePositionChanged(MapCamera camera, bool hasGesture) {
    if (!hasGesture) return;
    setState(() => _panning = true);
    _panDebounce?.cancel();
    _panDebounce = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      setState(() => _panning = false);
      widget.onMapPanned(camera.center.latitude, camera.center.longitude);
    });
  }

  Color _markerColor(ShiftModel s) {
    if (s.isFull) return AppColors.danger;
    final d = s.distanceKm;
    if (d != null && d < 5.0) return AppColors.emerald;
    if (d != null && d > 15.0) return AppColors.amber;
    return AppColors.primary;
  }

  @override
  Widget build(BuildContext context) {
    final geoShifts = widget.shifts.where((s) => s.hasCoordinates).toList();
    final refPoint =
        LatLng(widget.activeLocation.lat, widget.activeLocation.lng);

    final shiftMarkers = geoShifts.map((s) {
      final isSelected = _selectedShift?.id == s.id;
      final bg = _markerColor(s);
      return Marker(
        point: LatLng(s.lat!, s.lng!),
        width: isSelected ? 104 : 90,
        height: isSelected ? 40 : 34,
        child: GestureDetector(
          onTap: () => setState(() => _selectedShift = s),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: isSelected ? AppColors.textPrimary : bg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white, width: 2),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withAlpha(45),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Center(
              child: Text(
                s.isFull
                    ? 'FULL'
                    : 'Rs.${s.payAmount.round()}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      );
    }).toList();

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapCtrl,
          options: MapOptions(
            initialCenter: refPoint,
            initialZoom: 12.5,
            minZoom: 7.0,
            maxZoom: 18.0,
            onPositionChanged: _handlePositionChanged,
            onTap: (_, __) {
              if (_selectedShift != null) {
                setState(() => _selectedShift = null);
              }
            },
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.earnzi.earnzi',
            ),
            // Active reference point dot
            MarkerLayer(
              markers: [
                Marker(
                  point: refPoint,
                  width: 26,
                  height: 26,
                  child: Container(
                    decoration: BoxDecoration(
                      color: AppColors.primary.withAlpha(55),
                      shape: BoxShape.circle,
                    ),
                    padding: const EdgeInsets.all(5),
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.primary,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            // Clustered shift markers
            MarkerClusterLayerWidget(
              options: MarkerClusterLayerOptions(
                maxClusterRadius: 48,
                size: const Size(42, 42),
                alignment: Alignment.center,
                padding: const EdgeInsets.all(40),
                maxZoom: 15,
                markers: shiftMarkers,
                builder: (context, markers) {
                  return Container(
                    decoration: BoxDecoration(
                      color: AppColors.primaryDark,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2.5),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withAlpha(45),
                          blurRadius: 6,
                        ),
                      ],
                    ),
                    child: Center(
                      child: Text(
                        '${markers.length}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),

        // Panning indicator
        if (_panning)
          Positioned(
            top: 12,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.textPrimary.withAlpha(220),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'Updating shifts for this map area...',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),

        // Re-center button + OSM attribution
        Positioned(
          right: 12,
          bottom: _selectedShift != null ? 210 : 16,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              FloatingActionButton.small(
                heroTag: 'recenter_map',
                backgroundColor: AppColors.surface,
                foregroundColor: AppColors.primary,
                onPressed: () => _mapCtrl.move(refPoint, 13.0),
                child: const Icon(Icons.my_location_rounded),
              ),
              const SizedBox(height: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white.withAlpha(210),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  '© OpenStreetMap',
                  style: TextStyle(fontSize: 10, color: AppColors.textSecondary),
                ),
              ),
            ],
          ),
        ),

        // Bottom preview card when a marker is tapped
        if (_selectedShift != null)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: ShiftCard(
              shift: _selectedShift!,
              alreadyApplied:
                  widget.appliedShiftIds.contains(_selectedShift!.id),
              onTap: () => widget.onOpenShift(_selectedShift!),
              onApply: () => widget.onApplyShift(_selectedShift!),
            ),
          ),
      ],
    );
  }
}

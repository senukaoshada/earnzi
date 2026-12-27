import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_marker_cluster/flutter_map_marker_cluster.dart';
import 'package:latlong2/latlong.dart';
import '../models/shift_model.dart';
import '../models/town_model.dart';
import '../theme/app_theme.dart';
import 'ez_components.dart';
import 'shift_card.dart';

/// Full-bleed OpenStreetMap Explore Map View matching the EarnZI Blueprint:
/// - Floating search & chip overlay passed via [topOverlay]
/// - Category-coloured price pins ("Rs. 3.2k", surge bolt pins) clustered when close
/// - DraggableScrollableSheet snapping at 0.14, 0.45, and 0.90
/// - Peek shows "N shifts within X km" or "No shifts here yet" with "Widen to 25 km" / "Show all"
/// - Tapping a pin opens a focused shift card with Chat (left) and Apply (right)
/// - Locate button & "© OpenStreetMap" credit stay visible above the sheet
class ShiftMapView extends StatefulWidget {
  final ActiveLocation activeLocation;
  final List<ShiftModel> shifts;
  final Set<String> appliedShiftIds;
  final double? radiusKm;
  final Widget? topOverlay;
  final VoidCallback? onWidenRadius;
  final VoidCallback? onLocateMe;
  final void Function(double lat, double lng) onMapPanned;
  final ValueChanged<ShiftModel> onOpenShift;
  final ValueChanged<ShiftModel> onApplyShift;
  final ValueChanged<ShiftModel>? onChatShift;

  const ShiftMapView({
    super.key,
    required this.activeLocation,
    required this.shifts,
    required this.appliedShiftIds,
    this.radiusKm,
    this.topOverlay,
    this.onWidenRadius,
    this.onLocateMe,
    required this.onMapPanned,
    required this.onOpenShift,
    required this.onApplyShift,
    this.onChatShift,
  });

  @override
  State<ShiftMapView> createState() => _ShiftMapViewState();
}

class _ShiftMapViewState extends State<ShiftMapView> {
  final _mapCtrl = MapController();
  final _sheetCtrl = DraggableScrollableController();
  Timer? _panDebounce;
  ShiftModel? _selectedShift;
  bool _panning = false;
  double _sheetFraction = 0.28;

  @override
  void initState() {
    super.initState();
    _sheetFraction = widget.shifts.isEmpty ? 0.22 : 0.34;
    _sheetCtrl.addListener(_onSheetChanged);
  }

  void _onSheetChanged() {
    if (!mounted || !_sheetCtrl.isAttached) return;
    final sz = _sheetCtrl.size;
    if ((sz - _sheetFraction).abs() > 0.01) {
      setState(() => _sheetFraction = sz);
    }
  }

  LatLng _safeLatLng(double lat, double lng) {
    final valid = lat.isFinite &&
        lng.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lng >= -180 &&
        lng <= 180;
    return valid ? LatLng(lat, lng) : const LatLng(6.9271, 79.8612);
  }

  @override
  void didUpdateWidget(covariant ShiftMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeLocation.lat != widget.activeLocation.lat ||
        oldWidget.activeLocation.lng != widget.activeLocation.lng) {
      // Do not snap zoom back to 12.6 when the location update came from user map pan
      if (widget.activeLocation.source != LocationSource.manualPin) {
        try {
          _mapCtrl.move(
            _safeLatLng(widget.activeLocation.lat, widget.activeLocation.lng),
            12.6,
          );
        } catch (_) {}
      }
    }
    if (_selectedShift != null) {
      final match = widget.shifts.where((s) => s.id == _selectedShift!.id);
      _selectedShift = match.isNotEmpty ? match.first : null;
    }
  }

  @override
  void dispose() {
    _panDebounce?.cancel();
    _sheetCtrl.removeListener(_onSheetChanged);
    _sheetCtrl.dispose();
    _mapCtrl.dispose();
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

  void _selectShift(ShiftModel s) {
    HapticFeedback.selectionClick();
    setState(() => _selectedShift = s);
    if (_sheetCtrl.isAttached && _sheetFraction < 0.38) {
      _sheetCtrl.animateTo(
        0.45,
        duration: ezMotion(context, 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Color _pinColor(ShiftModel s) {
    if (s.isFull) return Ez.ink3;
    if (s.isUrgent || s.standbyActive) return Ez.rose;
    return EzCategoryStyle.of(s.category, workMode: s.workMode).fg;
  }

  String _headerCountLabel(int count) {
    final area = widget.radiusKm != null
        ? 'within ${widget.radiusKm!.round()} km'
        : 'in this area';
    if (count == 0) return 'No shifts here yet';
    return '$count shift${count == 1 ? '' : 's'} $area';
  }

  String _widenLabel() {
    if (widget.radiusKm == null) return 'Reset filters';
    if (widget.radiusKm! < 25) return 'Widen to 25 km';
    return 'Show all of Sri Lanka';
  }

  @override
  Widget build(BuildContext context) {
    final geoShifts = widget.shifts.where((s) => s.hasCoordinates).toList();
    final refPoint =
        _safeLatLng(widget.activeLocation.lat, widget.activeLocation.lng);

    final shiftMarkers = geoShifts.map((s) {
      final isSelected = _selectedShift?.id == s.id;
      final isSurge = s.isUrgent || s.standbyActive;
      final bg = _pinColor(s);
      return Marker(
        point: LatLng(s.lat!, s.lng!),
        width: isSelected ? 104 : 92,
        height: isSelected ? 40 : 34,
        child: GestureDetector(
          onTap: () => _selectShift(s),
          child: AnimatedScale(
            scale: isSelected ? 1.08 : 1.0,
            duration: ezMotion(context, 180),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: isSelected ? Ez.ink : bg,
                borderRadius: BorderRadius.circular(Ez.rPill),
                border: Border.all(color: Colors.white, width: 2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withAlpha(55),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isSurge && !s.isFull) ...[
                    const Icon(Icons.bolt_rounded, size: 12, color: Colors.white),
                    const SizedBox(width: 2),
                  ],
                  Flexible(
                    child: Text(
                      s.isFull ? 'FULL' : Formatters.compactK(s.payAmount),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        fontFeatures: EzText.tabular,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalH = constraints.maxHeight;
        final sheetPx = (totalH * _sheetFraction).clamp(90.0, totalH * 0.72);

        return Stack(
          children: [
            // Full-bleed OpenStreetMap
            Positioned.fill(
              child: FlutterMap(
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
                    urlTemplate:
                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.earnzi.earnzi',
                  ),
                  // User reference location dot with soft blue halo
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: refPoint,
                        width: 44,
                        height: 44,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Ez.blue.withAlpha(48),
                            shape: BoxShape.circle,
                          ),
                          padding: const EdgeInsets.all(12),
                          child: Container(
                            decoration: BoxDecoration(
                              color: Ez.blue,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2.5),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  // Clustered price markers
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
                            color: Ez.blue,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2.5),
                            boxShadow: [
                              BoxShadow(
                                color: Ez.blue.withAlpha(80),
                                blurRadius: 8,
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
            ),

            // Floating Search & Filter Chips Overlay on top of full-bleed map
            if (widget.topOverlay != null)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: widget.topOverlay!,
                ),
              ),

            // Panning status pill
            if (_panning)
              Positioned(
                top: widget.topOverlay != null ? 168 : 16,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Ez.ink.withAlpha(225),
                      borderRadius: BorderRadius.circular(Ez.rPill),
                    ),
                    child: const Text(
                      'Updating shifts for this area...',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),

            // Locate button & © OpenStreetMap credit floating cleanly above the sheet
            Positioned(
              right: 14,
              bottom: sheetPx + 12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Material(
                    color: Ez.surface,
                    elevation: 3,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        try {
                          _mapCtrl.move(refPoint, 13.0);
                        } catch (_) {}
                        widget.onLocateMe?.call();
                      },
                      child: const SizedBox(
                        width: 44,
                        height: 44,
                        child: Icon(
                          Icons.my_location_rounded,
                          color: Ez.blue,
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  const OsmAttributionBadge(),
                ],
              ),
            ),

            // DraggableScrollableSheet snapping at 0.14, 0.45, and 0.90
            DraggableScrollableSheet(
              controller: _sheetCtrl,
              initialChildSize: widget.shifts.isEmpty ? 0.22 : 0.34,
              minChildSize: 0.14,
              maxChildSize: 0.90,
              snap: true,
              snapSizes: const [0.14, 0.45, 0.90],
              builder: (context, scrollController) {
                return Material(
                  color: Ez.surface,
                  elevation: 8,
                  shadowColor: Colors.black26,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(Ez.rHero)),
                  clipBehavior: Clip.antiAlias,
                  child: ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                    children: [
                      // Drag Handle
                      Center(
                        child: Container(
                          width: 38,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Ez.border,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Peek Header: "3 shifts within 10 km" or "No shifts here yet"
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _headerCountLabel(widget.shifts.length),
                              style: EzText.cardTitle,
                            ),
                          ),
                          if (_selectedShift != null)
                            TextButton(
                              onPressed: () =>
                                  setState(() => _selectedShift = null),
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 36),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              child: const Text('All'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      if (widget.shifts.isEmpty) ...[
                        Text(
                          'Try zooming out or widening your distance filter to discover shifts nearby.',
                          style: EzText.meta,
                        ),
                        if (widget.onWidenRadius != null) ...[
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              widget.onWidenRadius!();
                            },
                            child: Text(_widenLabel()),
                          ),
                        ],
                      ] else if (_selectedShift != null) ...[
                        // Focused tapped-pin card with Chat left & Apply right
                        ShiftCard(
                          shift: _selectedShift!,
                          alreadyApplied: widget.appliedShiftIds
                              .contains(_selectedShift!.id),
                          onTap: () => widget.onOpenShift(_selectedShift!),
                          onApply: () => widget.onApplyShift(_selectedShift!),
                          onChat: widget.onChatShift != null
                              ? () => widget.onChatShift!(_selectedShift!)
                              : null,
                        ),
                      ] else ...[
                        // Nearby shifts list inside draggable sheet
                        for (int i = 0; i < widget.shifts.length; i++) ...[
                          ShiftCard(
                            shift: widget.shifts[i],
                            alreadyApplied: widget.appliedShiftIds
                                .contains(widget.shifts[i].id),
                            onTap: () => widget.onOpenShift(widget.shifts[i]),
                            onApply: () =>
                                widget.onApplyShift(widget.shifts[i]),
                            onChat: widget.onChatShift != null
                                ? () => widget.onChatShift!(widget.shifts[i])
                                : null,
                          ),
                          if (i < widget.shifts.length - 1)
                            const SizedBox(height: Ez.s12),
                        ],
                      ],
                    ],
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }
}

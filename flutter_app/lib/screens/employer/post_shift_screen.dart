import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../../models/shift_model.dart';
import '../../models/town_model.dart';
import '../../models/user_profile.dart';
import '../../services/location_service.dart';
import '../../services/place_search_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/ez_components.dart';
import '../../widgets/shift_card.dart';

/// Employer "Post a Shift" Screen.
/// Enforces exact workplace destination coordinates (NO generic town-center posting):
/// 1. One-tap "Use Current Location" GPS button when posting from the workplace.
/// 2. Town selector ONLY quick-zooms OpenStreetMap — employer must tap/drag pin
///    onto the exact workplace destination (+ optional street address / landmark).
class PostShiftScreen extends StatefulWidget {
  final UserProfile profile;
  final VoidCallback onShiftPosted;
  final VoidCallback? onCancel;

  const PostShiftScreen({
    super.key,
    required this.profile,
    required this.onShiftPosted,
    this.onCancel,
  });

  @override
  State<PostShiftScreen> createState() => _PostShiftScreenState();
}

class _PostShiftScreenState extends State<PostShiftScreen> {
  static const _roles = [
    ('Cafe Barista', 'Cafe', Icons.local_cafe_outlined),
    ('Event Crew', 'Events', Icons.celebration_outlined),
    ('Retail Cashier', 'Retail', Icons.point_of_sale_outlined),
    ('Delivery Rider / Helper', 'Delivery', Icons.delivery_dining_outlined),
    ('Brand Promoter', 'Promotions', Icons.campaign_outlined),
    ('Home / Online Tutor', 'Tutoring', Icons.menu_book_outlined),
    ('Online / Remote Micro-Job', 'Online', Icons.laptop_mac_outlined),
    ('Other Part-Time Shift', 'Other', Icons.work_outline_rounded),
  ];

  int _stepIndex = 0; // 0 = Role, 1 = When & Where, 2 = Pay & Review
  String _selectedRole = 'Cafe Barista';
  String _selectedCategory = 'Cafe';
  String _workMode = 'physical';
  String _bookingMode = 'manual'; // 'manual' (default) or 'instant'
  String _visibilityMode = 'public'; // 'public', 'favorites_first', 'private_favorites'
  int _favoritesPriorityHours = 2; // 1 or 2 hours
  bool _autoReleaseUnconfirmed = false; // Off by default (Safest)
  int _favoriteCrewCount = -1; // -1 = loading, 0 = empty warning
  String _payRateType = 'daily'; // 'daily' or 'hourly'

  DateTime _shiftDate = DateTime.now();
  TimeOfDay _startTod = const TimeOfDay(hour: 8, minute: 0);
  TimeOfDay _endTod = const TimeOfDay(hour: 16, minute: 0);
  String _startTime = '08:00 AM';
  String _endTime = '04:00 PM';
  double _durationHours = 8.0;

  final _customTitleCtrl = TextEditingController();
  final _payCtrl = TextEditingController(text: '3200');
  final _slotsCtrl = TextEditingController(text: '3');
  final _venueCtrl = TextEditingController();
  final _landmarkCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _reqCtrl = TextEditingController();
  final _transportAmountCtrl = TextEditingController();

  // Exact workplace coordinates state (town only quick-zooms the map!)
  List<SriLankaTown> _towns = SriLankaTown.builtInFallbackTowns;
  SriLankaTown _zoomTown = SriLankaTown.defaultColombo;
  final _mapCtrl = MapController();
  LatLng? _exactWorkplacePin;
  bool _hasExactWorkplacePin = false;
  bool _fetchingGps = false;

  bool _mealsIncluded = false;
  bool _transportAllowance = false;
  bool _instantPayout = false;
  bool _isUrgent = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _applyNextValidSlot();
    _loadTowns();
    _loadFavoriteCrewCount();
  }

  /// Default to the next valid start (top of the next hour), never a time in the past.
  void _applyNextValidSlot() {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day, now.hour + 1);
    final end = start.add(const Duration(hours: 8));
    _shiftDate = DateTime(start.year, start.month, start.day);
    _startTod = TimeOfDay(hour: start.hour, minute: 0);
    _endTod = TimeOfDay(hour: end.hour, minute: 0);
    _startTime = _fmtTod(_startTod);
    _endTime = _fmtTod(_endTod);
    _durationHours = 8.0;
  }

  String _fmtTod(TimeOfDay t) {
    final h12 = t.hourOfPeriod == 0 ? 12 : t.hourOfPeriod;
    final period = t.period == DayPeriod.am ? 'AM' : 'PM';
    return '${h12.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} $period';
  }

  DateTime get _startDateTime => DateTime(
        _shiftDate.year,
        _shiftDate.month,
        _shiftDate.day,
        _startTod.hour,
        _startTod.minute,
      );

  bool get _startInPast => !_startDateTime.isAfter(DateTime.now());

  Future<void> _loadFavoriteCrewCount() async {
    try {
      final favs = await EarnziService.instance.fetchFavoriteCrew();
      if (mounted) {
        setState(() => _favoriteCrewCount = favs.length);
      }
    } catch (_) {
      if (mounted) setState(() => _favoriteCrewCount = 0);
    }
  }

  Future<void> _loadTowns() async {
    final towns = await EarnziService.instance.fetchSriLankaTowns();
    if (!mounted) return;
    setState(() => _towns = towns);
  }

  @override
  void dispose() {
    _customTitleCtrl.dispose();
    _payCtrl.dispose();
    _slotsCtrl.dispose();
    _venueCtrl.dispose();
    _landmarkCtrl.dispose();
    _descCtrl.dispose();
    _reqCtrl.dispose();
    _transportAmountCtrl.dispose();
    _mapCtrl.dispose();
    super.dispose();
  }

  void _showTierInfoDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text(
          'Gold & Pro Workers',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        content: const Text(
          'Pro and Gold workers have completed verified shifts on EarnZI with high on-time attendance.\n\n'
          '• Manual Approve: Pro workers list first, then Gold, then by time applied.\n'
          '• Instant Book: Gold & Pro workers book straight into open slots, while other applicants still wait for your approval.',
          style: TextStyle(fontSize: 13.5, height: 1.45),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final initial = _shiftDate.isBefore(today) ? today : _shiftDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: today,
      lastDate: today.add(const Duration(days: 60)),
    );
    if (picked != null && mounted) {
      setState(() => _shiftDate = picked);
    }
  }

  Future<void> _pickTime(bool isStart) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart ? _startTod : _endTod,
    );
    if (picked != null && mounted) {
      final candidateStart = isStart ? picked : _startTod;
      final candidateEnd = isStart ? _endTod : picked;
      final startMins = candidateStart.hour * 60 + candidateStart.minute;
      var endMins = candidateEnd.hour * 60 + candidateEnd.minute;
      if (startMins == endMins) {
        _snack(
          'End time must be different from start time.',
          isError: true,
        );
        return;
      }
      if (endMins < startMins) endMins += 24 * 60;
      setState(() {
        // Always emit strict ASCII HH:MM AM/PM (never locale \u202F narrow spaces)
        final formatted = _fmtTod(picked);
        if (isStart) {
          _startTod = picked;
          _startTime = formatted;
        } else {
          _endTod = picked;
          _endTime = formatted;
        }
        _durationHours = ((endMins - startMins) / 60.0).clamp(0.5, 24.0);
      });
    }
  }

  /// One-tap foreground GPS for employers posting directly from their workplace.
  Future<void> _useCurrentGpsForWorkplace() async {
    setState(() => _fetchingGps = true);
    final gps = await LocationService.instance.fetchOneTimeForegroundGps(
      requestPermission: true,
    );
    if (!mounted) return;
    setState(() => _fetchingGps = false);

    if (!gps.isSuccess) {
      _snack(
        gps.errorMessage ??
            'Could not get GPS location. Quick-zoom a town and tap your exact spot on the map.',
        isError: true,
      );
      return;
    }

    final exact = LatLng(gps.lat!, gps.lng!);
    // Match nearest Sri Lankan town name for city label only (exact pin stays GPS)
    SriLankaTown nearestTown = _zoomTown;
    double bestDist = double.infinity;
    for (final t in _towns) {
      final d = LocationService.distanceKm(gps.lat!, gps.lng!, t.lat, t.lng);
      if (d < bestDist) {
        bestDist = d;
        nearestTown = t;
      }
    }

    setState(() {
      _zoomTown = nearestTown;
      _exactWorkplacePin = exact;
      _hasExactWorkplacePin = true;
    });
    try {
      _mapCtrl.move(exact, 16.8);
    } catch (_) {}
    _snack('Exact workplace GPS coordinates captured!');
  }

  /// Google Maps-style Sri Lanka place + town search to zoom/pin the map cleanly.
  void _pickTownToQuickZoom() {
    final searchCtrl = TextEditingController();
    Timer? debounce;
    List<PlaceSuggestion> livePlaces = const [];
    bool searching = false;
    int seq = 0;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final query = searchCtrl.text.trim();
          final filtered =
              _towns.where((t) => t.matchesQuery(query)).toList();

          void onSearchChanged(String val) {
            setModalState(() {});
            debounce?.cancel();
            final trimmed = val.trim();
            if (trimmed.length < 2) {
              seq++;
              setModalState(() {
                livePlaces = const [];
                searching = false;
              });
              return;
            }
            final mySeq = ++seq;
            setModalState(() => searching = true);
            debounce = Timer(const Duration(milliseconds: 350), () async {
              final hits =
                  await PlaceSearchService.instance.searchSriLanka(trimmed);
              if (!ctx.mounted || mySeq != seq) return;
              setModalState(() {
                livePlaces = hits;
                searching = false;
              });
            });
          }

          return SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.78,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Search Place or Town',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Search any Sri Lankan venue, street, school, or town — then confirm the pin on your exact entrance.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: searchCtrl,
                        onChanged: onSearchChanged,
                        decoration: InputDecoration(
                          hintText:
                              'Search place or town (e.g. One Galle Face, Kandy...)',
                          prefixIcon: const Icon(Icons.search_rounded),
                          suffixIcon: searching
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
                              : (query.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(
                                        Icons.clear_rounded,
                                        size: 18,
                                      ),
                                      onPressed: () {
                                        searchCtrl.clear();
                                        onSearchChanged('');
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
                  child: ListView(
                    children: [
                      if (query.length >= 2 && livePlaces.isNotEmpty) ...[
                        const Padding(
                          padding: EdgeInsets.fromLTRB(18, 10, 18, 4),
                          child: Text(
                            'Suggested Places',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Ez.inkSecondary,
                            ),
                          ),
                        ),
                        for (final p in livePlaces) ...[
                          ListTile(
                            leading: const Icon(
                              Icons.place_outlined,
                              color: Ez.primaryDeep,
                            ),
                            title: Text(
                              p.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                              p.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () {
                              Navigator.pop(ctx);
                              SriLankaTown nearestTown = _zoomTown;
                              double bestDist = double.infinity;
                              for (final t in _towns) {
                                final d = LocationService.distanceKm(
                                  p.lat,
                                  p.lng,
                                  t.lat,
                                  t.lng,
                                );
                                if (d < bestDist) {
                                  bestDist = d;
                                  nearestTown = t;
                                }
                              }
                              final target = LatLng(p.lat, p.lng);
                              setState(() {
                                _zoomTown = nearestTown;
                                _exactWorkplacePin = target;
                                _hasExactWorkplacePin = true;
                                if (_venueCtrl.text.trim().isEmpty) {
                                  _venueCtrl.text = p.name;
                                }
                              });
                              try {
                                _mapCtrl.move(target, 16.5);
                              } catch (_) {}
                            },
                          ),
                          const Divider(height: 1, color: AppColors.border),
                        ],
                      ],
                      if (filtered.isNotEmpty) ...[
                        if (query.length >= 2 && livePlaces.isNotEmpty)
                          const Padding(
                            padding: EdgeInsets.fromLTRB(18, 10, 18, 4),
                            child: Text(
                              'Sri Lanka Towns',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: Ez.inkSecondary,
                              ),
                            ),
                          ),
                        for (final t in filtered) ...[
                          ListTile(
                            leading: const Icon(
                              Icons.location_city_rounded,
                              color: AppColors.primary,
                            ),
                            title: Text(
                              '${t.nameEn} • ${t.nameSi}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text('${t.district} District'),
                            onTap: () {
                              Navigator.pop(ctx);
                              setState(() {
                                _zoomTown = t;
                                // Clear exact confirmation so generic town center can NEVER be posted
                                _exactWorkplacePin = null;
                                _hasExactWorkplacePin = false;
                              });
                              try {
                                _mapCtrl.move(LatLng(t.lat, t.lng), 14.5);
                              } catch (_) {}
                            },
                          ),
                          const Divider(height: 1, color: AppColors.border),
                        ],
                      ],
                      if (filtered.isEmpty && livePlaces.isEmpty && !searching)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(
                            child: Text(
                              'No matching place found. Try a nearby town name.',
                              style: TextStyle(color: AppColors.textSecondary),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ).whenComplete(() {
      debounce?.cancel();
      Future<void>.delayed(
        const Duration(milliseconds: 350),
        searchCtrl.dispose,
      );
    });
  }

  /// Opens a full-screen interactive OSM pin picker for fine-grained pin placement.
  Future<void> _openFullScreenPinPicker() async {
    final startPoint = _exactWorkplacePin ??
        LatLng(_zoomTown.lat, _zoomTown.lng);
    final picked = await Navigator.push<LatLng>(
      context,
      MaterialPageRoute(
        builder: (_) => _WorkplacePinPickerScreen(
          initialCenter: startPoint,
          hasInitialPin: _hasExactWorkplacePin,
          townName: _zoomTown.nameEn,
        ),
      ),
    );
    if (picked != null && mounted) {
      SriLankaTown nearestTown = _zoomTown;
      double bestDist = double.infinity;
      for (final t in _towns) {
        final d = LocationService.distanceKm(
          picked.latitude,
          picked.longitude,
          t.lat,
          t.lng,
        );
        if (d < bestDist) {
          bestDist = d;
          nearestTown = t;
        }
      }
      setState(() {
        _zoomTown = nearestTown;
        _exactWorkplacePin = picked;
        _hasExactWorkplacePin = true;
      });
      try {
        _mapCtrl.move(picked, 16.5);
      } catch (_) {}
    }
  }

  Future<void> _submit() async {
    final enteredAmount =
        double.tryParse(_payCtrl.text.replaceAll(',', '').trim()) ?? 0;
    final slots = int.tryParse(_slotsCtrl.text.trim()) ?? 0;

    if (enteredAmount <= 0) {
      _snack('Please enter a valid positive pay amount in LKR.', isError: true);
      return;
    }
    if (slots <= 0) {
      _snack('Please enter at least 1 available crew slot.', isError: true);
      return;
    }
    if (_startInPast) {
      _snack(
        'Start time is in the past. Please choose a later date or time.',
        isError: true,
      );
      return;
    }
    if (_workMode == 'physical' && _venueCtrl.text.trim().length < 3) {
      _snack(
        'Please enter a Venue / Business name (at least 3 characters).',
        isError: true,
      );
      return;
    }
    // Strictly block posting without exact workplace destination coordinates!
    if (_workMode == 'physical' &&
        (!_hasExactWorkplacePin || _exactWorkplacePin == null)) {
      _snack(
        'Exact workplace pin required! Tap "Use GPS" or place the pin directly on your workplace on the map.',
        isError: true,
      );
      return;
    }

    if (_transportAllowance) {
      final transportAmt =
          double.tryParse(_transportAmountCtrl.text.replaceAll(',', '').trim()) ??
              0;
      if (transportAmt <= 0) {
        _snack(
          'Please enter the Transport Allowance amount in LKR (or turn the toggle off).',
          isError: true,
        );
        return;
      }
    }

    final city = _zoomTown.nameEn;
    final title = _customTitleCtrl.text.trim().isNotEmpty
        ? _customTitleCtrl.text.trim()
        : '$_selectedRole - $city';
    if (title.trim().length < 4) {
      _snack(
        'Shift title must be at least 4 characters.',
        isError: true,
      );
      return;
    }

    final transportAmt =
        double.tryParse(_transportAmountCtrl.text.replaceAll(',', '').trim()) ??
            0;
    final rawDesc = _descCtrl.text.trim();
    final fullDesc = (_transportAllowance && transportAmt > 0)
        ? (rawDesc.isEmpty
            ? 'Transport allowance: ${Formatters.lkr(transportAmt)}'
            : '$rawDesc\nTransport allowance: ${Formatters.lkr(transportAmt)}')
        : rawDesc;

    final double totalPay;
    final double hourlyRate;
    if (_payRateType == 'hourly') {
      hourlyRate = enteredAmount;
      totalPay = enteredAmount * _durationHours;
    } else {
      totalPay = enteredAmount;
      hourlyRate = _durationHours > 0 ? (enteredAmount / _durationHours) : enteredAmount;
    }

    setState(() => _submitting = true);
    try {
      final DateTime? releaseAt = _visibilityMode == 'favorites_first'
          ? DateTime.now().add(Duration(hours: _favoritesPriorityHours))
          : null;
      await EarnziService.instance.createShift(
        title: title,
        category: _selectedCategory,
        workMode: _workMode,
        bookingMode: _bookingMode,
        visibilityMode: _visibilityMode,
        publicReleaseAt: releaseAt,
        autoReleaseUnconfirmed: _autoReleaseUnconfirmed,
        venueName: _workMode == 'online'
            ? 'Remote • Work from Home'
            : _venueCtrl.text.trim(),
        city: city,
        address: _landmarkCtrl.text.trim().isNotEmpty
            ? _landmarkCtrl.text.trim()
            : city,
        lat: _workMode == 'physical' ? _exactWorkplacePin!.latitude : null,
        lng: _workMode == 'physical' ? _exactWorkplacePin!.longitude : null,
        shiftDate: _shiftDate,
        startTime: _startTime,
        endTime: _endTime,
        durationHours: _durationHours,
        payRateType: _payRateType,
        payAmount: totalPay,
        hourlyRate: hourlyRate,
        slotsTotal: slots,
        mealsIncluded: _mealsIncluded,
        transportAllowance: _transportAllowance,
        instantPayout: _instantPayout,
        isUrgent: _isUrgent,
        description: fullDesc,
        requirements: _reqCtrl.text.trim(),
      );
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      _snack(
        widget.profile.isVerified
            ? 'Shift posted LIVE on EarnZI!'
            : 'Shift submitted! Unverified employer shifts show an "Unverified employer" label once approved.',
      );
      widget.onShiftPosted();
    } catch (e) {
      HapticFeedback.heavyImpact();
      _snack('Could not post shift: $e', isError: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _snack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? AppColors.danger : AppColors.emerald,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _handleContinue() {
    if (_stepIndex == 0) {
      if (_startInPast) {
        _snack(
          'Start time is in the past. Choose a later date or time.',
          isError: true,
        );
        return;
      }
      HapticFeedback.selectionClick();
      setState(() => _stepIndex = 1);
      return;
    }
    if (_stepIndex == 1) {
      final enteredAmount =
          double.tryParse(_payCtrl.text.replaceAll(',', '').trim()) ?? 0;
      final slots = int.tryParse(_slotsCtrl.text.trim()) ?? 0;
      if (_workMode == 'physical' && _venueCtrl.text.trim().isEmpty) {
        _snack('Please enter the Venue / Business name.', isError: true);
        return;
      }
      if (_workMode == 'physical' &&
          (!_hasExactWorkplacePin || _exactWorkplacePin == null)) {
        _snack(
          'Place the exact workplace pin on the map (or tap Use GPS).',
          isError: true,
        );
        return;
      }
      if (enteredAmount <= 0) {
        _snack('Please enter a valid positive pay amount in LKR.', isError: true);
        return;
      }
      if (slots <= 0) {
        _snack('Please enter at least 1 worker slot.', isError: true);
        return;
      }
      HapticFeedback.selectionClick();
      setState(() => _stepIndex = 2);
      return;
    }
    _submit();
  }

  @override
  Widget build(BuildContext context) {
    final mapCenter = _exactWorkplacePin ?? LatLng(_zoomTown.lat, _zoomTown.lng);
    final rawPay = double.tryParse(_payCtrl.text.replaceAll(',', '').trim()) ?? 0;
    final slots = (int.tryParse(_slotsCtrl.text.trim()) ?? 1).clamp(1, 999);
    final perWorkerPay =
        _payRateType == 'hourly' ? rawPay * _durationHours : rawPay;
    final totalShiftCost = perWorkerPay * slots;
    final durationLabel =
        '${_durationHours.toStringAsFixed(_durationHours % 1 == 0 ? 0 : 1)}h shift';
    const stepNames = ['Role & time', 'Place & pay', 'Workers & perks'];

    final previewTitle = _customTitleCtrl.text.trim().isNotEmpty
        ? _customTitleCtrl.text.trim()
        : '$_selectedRole - ${_zoomTown.nameEn}';
    final previewShift = ShiftModel(
      id: 'preview',
      employerId: widget.profile.id,
      employerName: widget.profile.businessName?.isNotEmpty == true
          ? widget.profile.businessName!
          : widget.profile.fullName,
      employerVerified: widget.profile.isVerified,
      title: previewTitle,
      category: _selectedCategory,
      workMode: _workMode,
      bookingMode: _bookingMode,
      visibilityMode: _visibilityMode,
      autoReleaseUnconfirmed: _autoReleaseUnconfirmed,
      venueName: _workMode == 'online'
          ? 'Remote · Work from Home'
          : (_venueCtrl.text.trim().isNotEmpty
              ? _venueCtrl.text.trim()
              : 'Your Venue Name'),
      city: _zoomTown.nameEn,
      address: _landmarkCtrl.text.trim(),
      shiftDate: _shiftDate,
      startTime: _startTime,
      endTime: _endTime,
      durationHours: _durationHours,
      payRateType: _payRateType,
      payAmount: perWorkerPay,
      hourlyRate: _payRateType == 'hourly'
          ? rawPay
          : (_durationHours > 0 ? perWorkerPay / _durationHours : perWorkerPay),
      slotsTotal: slots,
      mealsIncluded: _mealsIncluded,
      transportAllowance: _transportAllowance,
      instantPayout: _instantPayout,
      isUrgent: _isUrgent,
      status: 'open',
    );

    return Scaffold(
      backgroundColor: Ez.canvas,
      appBar: AppBar(
        backgroundColor: Ez.surface,
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        leading: IconButton(
          tooltip: _stepIndex > 0 ? 'Previous step' : 'Close',
          onPressed: _submitting
              ? null
              : () {
                  if (_stepIndex > 0) {
                    setState(() => _stepIndex -= 1);
                  } else {
                    widget.onCancel?.call();
                  }
                },
          icon: const Icon(Icons.arrow_back_rounded, color: Ez.ink),
        ),
        title: const Text(
          'Post a Shift',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: Ez.ink,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'About posting & worker tiers',
            onPressed: _showTierInfoDialog,
            icon: const Icon(
              Icons.info_outline_rounded,
              color: Ez.inkSecondary,
            ),
          ),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: Ez.surface,
          border: const Border(top: BorderSide(color: Ez.divider)),
          boxShadow: Ez.e2,
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text.rich(
                  TextSpan(
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      fontFeatures: EzText.tabular,
                      color: Ez.inkSecondary,
                    ),
                    children: [
                      TextSpan(
                        text:
                            '$slots worker${slots == 1 ? '' : 's'} × ${Formatters.lkr(perWorkerPay)} = ',
                      ),
                      TextSpan(
                        text: Formatters.lkr(totalShiftCost),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Ez.money,
                        ),
                      ),
                    ],
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: OutlinedButton(
                        onPressed: _submitting
                            ? null
                            : () {
                                if (_stepIndex > 0) {
                                  setState(() => _stepIndex -= 1);
                                } else {
                                  widget.onCancel?.call();
                                }
                              },
                        child: Text(_stepIndex == 0 ? 'Cancel' : 'Back'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 3,
                      child: FilledButton(
                        onPressed: (_submitting || (_stepIndex == 0 && _startInPast))
                            ? null
                            : _handleContinue,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(double.infinity, 48),
                        ),
                        child: _submitting
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2.5,
                                ),
                              )
                            : Text(_stepIndex == 2 ? 'Post Shift' : 'Continue'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          // Numbered Circle Stepper (1. Role & Time — 2. Place & Pay — 3. Workers & Perks)
          Row(
            children: [
              for (int i = 0; i < 3; i++) ...[
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _stepIndex = i),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Container(
                                height: 2,
                                color: i == 0
                                    ? Colors.transparent
                                    : (i <= _stepIndex
                                        ? Ez.primary
                                        : Ez.divider),
                              ),
                            ),
                            Container(
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                color: i < _stepIndex
                                    ? Ez.money
                                    : (i == _stepIndex
                                        ? Ez.primary
                                        : Ez.divider),
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: i < _stepIndex
                                  ? const Icon(
                                      Icons.check_rounded,
                                      size: 16,
                                      color: Colors.white,
                                    )
                                  : Text(
                                      '${i + 1}',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800,
                                        color: i == _stepIndex
                                            ? Colors.white
                                            : Ez.inkSecondary,
                                      ),
                                    ),
                            ),
                            Expanded(
                              child: Container(
                                height: 2,
                                color: i == 2
                                    ? Colors.transparent
                                    : (i < _stepIndex
                                        ? Ez.primary
                                        : Ez.divider),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '${i + 1}. ${stepNames[i]}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: i == _stepIndex
                                ? FontWeight.w800
                                : FontWeight.w600,
                            color: i == _stepIndex
                                ? Ez.primaryDeep
                                : (i < _stepIndex
                                    ? Ez.money
                                    : Ez.inkMuted),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),

            // STEP 1: ROLE & TIME (Category tiles, optional title, date, start/end, computed duration)
            if (_stepIndex == 0) ...[
              const _FieldLabel('Category'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in _roles)
                    Builder(
                      builder: (_) {
                        final selected = _selectedRole == r.$1;
                        final style = EzCategoryStyle.of(
                          r.$2,
                          workMode: r.$2 == 'Online' ? 'online' : 'physical',
                        );
                        return InkWell(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _selectedRole = r.$1;
                              _selectedCategory = r.$2;
                              _workMode =
                                  r.$2 == 'Online' ? 'online' : 'physical';
                            });
                          },
                          borderRadius: BorderRadius.circular(Ez.rControl),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: selected ? Ez.tint : Ez.surface,
                              borderRadius: BorderRadius.circular(Ez.rControl),
                              border: Border.all(
                                color: selected ? Ez.primary : Ez.divider,
                                width: selected ? 1.8 : 1,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: style.bg,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    style.icon,
                                    size: 18,
                                    color: style.fg,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  r.$1,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: selected ? Ez.primaryDeep : Ez.ink,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _customTitleCtrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Shift Title (Optional)',
                  hintText: 'e.g. $_selectedRole - Weekend Shift',
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Expanded(child: _FieldLabel('Date & Time')),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Ez.tint,
                      borderRadius: BorderRadius.circular(Ez.rChip),
                    ),
                    child: Text(
                      durationLabel,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        fontFeatures: EzText.tabular,
                        color: Ez.primaryDeep,
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: _pickDate,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 13,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.calendar_today_outlined, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                Formatters.shortDate(_shiftDate),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: () => _pickTime(true),
                    child: _TimePill(_startTime),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4),
                    child: Text('–'),
                  ),
                  InkWell(
                    onTap: () => _pickTime(false),
                    child: _TimePill(_endTime),
                  ),
                ],
              ),
              if (_startInPast) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Ez.warningSoft,
                    borderRadius: BorderRadius.circular(Ez.rControl),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.schedule_rounded, size: 17, color: Ez.warningFg),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'This start time has already passed. Choose a later date or time.',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Ez.warningFg,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],

            // STEP 2: PLACE & PAY (Card 1: Pay & Slots | Card 2: Exact Workplace Location | Card 3: Details)
            if (_stepIndex == 1) ...[
              // Card 1: Pay Type (Joined Segmented Toggle) + Amount & Slots
              _SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _FieldLabel('Pay Type (LKR)'),
                    Container(
                      decoration: BoxDecoration(
                        color: Ez.canvas,
                        borderRadius: BorderRadius.circular(Ez.rControl),
                        border: Border.all(color: Ez.divider),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _payRateType = 'daily';
                                  if (_payCtrl.text == '500') {
                                    _payCtrl.text = '3200';
                                  }
                                });
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 11),
                                color: _payRateType == 'daily'
                                    ? Ez.primary
                                    : Ez.surface,
                                alignment: Alignment.center,
                                child: Text(
                                  'Daily Shift Pay',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: _payRateType == 'daily'
                                        ? Colors.white
                                        : Ez.ink,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: InkWell(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _payRateType = 'hourly';
                                  if (_payCtrl.text == '3200') {
                                    _payCtrl.text = '500';
                                  }
                                });
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 11),
                                color: _payRateType == 'hourly'
                                    ? Ez.primary
                                    : Ez.surface,
                                alignment: Alignment.center,
                                child: Text(
                                  'Hourly Rate',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: _payRateType == 'hourly'
                                        ? Colors.white
                                        : Ez.ink,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _payRateType == 'hourly'
                          ? 'Hourly: pro-rated by hours worked. Employer-edited hours require worker confirmation.'
                          : 'Daily: a flat fee per worker. Never pro-rated by minutes.',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Ez.inkSecondary,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: _payCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: _payRateType == 'hourly'
                                  ? 'Hourly Rate'
                                  : 'Daily Pay',
                              prefixText: 'Rs.\u00A0',
                              hintText: _payRateType == 'hourly' ? '500' : '3200',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _slotsCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Slots Needed',
                              hintText: '3',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              if (_workMode == 'online')
                _SectionCard(
                  child: const Row(
                    children: [
                      Icon(Icons.laptop_mac_rounded, color: Ez.primaryDeep),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Remote shift — no workplace pin needed.',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: Ez.primaryDeep,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

              // Card 2: Exact Workplace Location
              if (_workMode == 'physical')
                _SectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _FieldLabel('Exact Workplace Location'),
                      TextField(
                        controller: _venueCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.location_on_outlined),
                          labelText: 'Venue Name',
                          hintText: 'e.g. Coffee Bean Nugegoda',
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _fetchingGps
                                  ? null
                                  : _useCurrentGpsForWorkplace,
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 9),
                                minimumSize: const Size(0, 40),
                              ),
                              icon: _fetchingGps
                                  ? const SizedBox(
                                      width: 15,
                                      height: 15,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.my_location_rounded,
                                      size: 16,
                                    ),
                              label: const Text(
                                'Use GPS',
                                style: TextStyle(fontSize: 12.5),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _pickTownToQuickZoom,
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 9),
                                minimumSize: const Size(0, 40),
                              ),
                              icon: const Icon(Icons.search_rounded, size: 16),
                              label: Text(
                                'Zoom: ${_zoomTown.nameEn}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          height: 185,
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: _hasExactWorkplacePin
                                  ? Ez.money
                                  : Ez.warning,
                              width: 1.4,
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Stack(
                            children: [
                              FlutterMap(
                                mapController: _mapCtrl,
                                options: MapOptions(
                                  initialCenter: mapCenter,
                                  initialZoom:
                                      _hasExactWorkplacePin ? 16.2 : 14.2,
                                  onTap: (_, latLng) {
                                    setState(() {
                                      _exactWorkplacePin = latLng;
                                      _hasExactWorkplacePin = true;
                                    });
                                  },
                                ),
                                children: [
                                  TileLayer(
                                    urlTemplate:
                                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                                    userAgentPackageName: 'com.earnzi.earnzi',
                                  ),
                                  if (_exactWorkplacePin != null)
                                    MarkerLayer(
                                      markers: [
                                        Marker(
                                          point: _exactWorkplacePin!,
                                          width: 44,
                                          height: 44,
                                          alignment: Alignment.topCenter,
                                          child: const Icon(
                                            Icons.location_pin,
                                            size: 42,
                                            color: Ez.money,
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                              Positioned(
                                top: 10,
                                left: 10,
                                right: 10,
                                child: Center(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _hasExactWorkplacePin
                                          ? Ez.money
                                          : Ez.warningSoft,
                                      borderRadius: BorderRadius.circular(999),
                                      boxShadow: Ez.e1,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          _hasExactWorkplacePin
                                              ? Icons.check_rounded
                                              : Icons.pin_drop_outlined,
                                          size: 14,
                                          color: _hasExactWorkplacePin
                                              ? Colors.white
                                              : Ez.warningFg,
                                        ),
                                        const SizedBox(width: 5),
                                        Flexible(
                                          child: Text(
                                            _hasExactWorkplacePin
                                                ? 'Pin set'
                                                : 'Tap map to set workplace pin',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: _hasExactWorkplacePin
                                                  ? Colors.white
                                                  : Ez.warningFg,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const Positioned(
                                right: 8,
                                bottom: 8,
                                child: OsmAttributionBadge(),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: _openFullScreenPinPicker,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(double.infinity, 44),
                          ),
                          icon: const Icon(
                            Icons.location_on_outlined,
                            size: 18,
                          ),
                          label: const Text('Full-Screen Pin'),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _landmarkCtrl,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.signpost_outlined),
                          labelText: 'Street Address / Landmark (Optional)',
                          hintText: 'e.g. No. 45, High Level Rd, near Bo Tree',
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),

              // Card 3: Optional Duties & Requirements
              _SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _FieldLabel('Shift Notes (Optional)'),
                    TextField(
                      controller: _descCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Shift Duties',
                        hintText: 'Brief duties for the shift...',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _reqCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Dress Code & Requirements',
                        hintText: 'e.g. Smart casual attire, uni students welcome',
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // STEP 3: WORKERS & PERKS (Grouped white cards matching mockup)
            if (_stepIndex == 2) ...[
              // Card 1: Shift Visibility
              _SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _FieldLabel('Shift Visibility'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('Public'),
                          selected: _visibilityMode == 'public',
                          selectedColor: Ez.primary,
                          checkmarkColor: Colors.white,
                          shape: const StadiumBorder(),
                          labelStyle: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: _visibilityMode == 'public'
                                ? Colors.white
                                : Ez.ink,
                          ),
                          onSelected: (_) {
                            HapticFeedback.selectionClick();
                            setState(() => _visibilityMode = 'public');
                          },
                        ),
                        ChoiceChip(
                          label: Text(
                            'Favorites First (${_favoritesPriorityHours}h)',
                          ),
                          selected: _visibilityMode == 'favorites_first',
                          selectedColor: Ez.primary,
                          checkmarkColor: Colors.white,
                          shape: const StadiumBorder(),
                          labelStyle: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: _visibilityMode == 'favorites_first'
                                ? Colors.white
                                : (_favoriteCrewCount == 0
                                    ? Ez.inkMuted
                                    : Ez.ink),
                          ),
                          onSelected: _favoriteCrewCount == 0
                              ? null
                              : (_) {
                                  HapticFeedback.selectionClick();
                                  setState(
                                    () => _visibilityMode = 'favorites_first',
                                  );
                                },
                        ),
                        ChoiceChip(
                          label: const Text('Private Only'),
                          selected: _visibilityMode == 'private_favorites',
                          selectedColor: Ez.primary,
                          checkmarkColor: Colors.white,
                          shape: const StadiumBorder(),
                          labelStyle: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: _visibilityMode == 'private_favorites'
                                ? Colors.white
                                : (_favoriteCrewCount == 0
                                    ? Ez.inkMuted
                                    : Ez.ink),
                          ),
                          onSelected: _favoriteCrewCount == 0
                              ? null
                              : (_) {
                                  HapticFeedback.selectionClick();
                                  setState(
                                    () => _visibilityMode = 'private_favorites',
                                  );
                                },
                        ),
                      ],
                    ),
                    if (_favoriteCrewCount == 0) ...[
                      const SizedBox(height: 8),
                      const Row(
                        children: [
                          Text(
                            'Add a favorite first',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Ez.inkSecondary,
                            ),
                          ),
                          SizedBox(width: 4),
                          Icon(
                            Icons.info_outline_rounded,
                            size: 14,
                            color: Ez.inkMuted,
                          ),
                        ],
                      ),
                    ],
                    if (_visibilityMode == 'favorites_first') ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Text(
                            'Priority window:',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Ez.inkSecondary,
                            ),
                          ),
                          const SizedBox(width: 8),
                          for (final hrs in [1, 2]) ...[
                            ChoiceChip(
                              label: Text('${hrs}h'),
                              selected: _favoritesPriorityHours == hrs,
                              selectedColor: Ez.tint,
                              onSelected: (_) => setState(
                                () => _favoritesPriorityHours = hrs,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Card 2: Booking Mode
              _SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _FieldLabel('Booking Mode'),
                    Row(
                      children: [
                        Expanded(
                          child: _BookingModeCard(
                            title: 'Manual Approve',
                            subtitle: 'Review & accept each applicant',
                            selected: _bookingMode == 'manual',
                            accent: Ez.primary,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _bookingMode = 'manual');
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _BookingModeCard(
                            title: 'Instant Book',
                            subtitle: 'Auto-book qualified workers',
                            selected: _bookingMode == 'instant',
                            accent: Ez.primary,
                            onInfoTap: _showTierInfoDialog,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _bookingMode = 'instant');
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Pro workers list first, then Gold, then by time applied.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: Ez.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Card 3: Perks (inline Transport Allowance Rs. ___ box!)
              _SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(
                          Icons.auto_awesome_outlined,
                          size: 17,
                          color: Ez.primaryDeep,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Perks',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: Ez.ink,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Meals Included',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Switch(
                          value: _mealsIncluded,
                          activeTrackColor: Ez.primary,
                          thumbColor:
                              const WidgetStatePropertyAll(Colors.white),
                          onChanged: (v) {
                            HapticFeedback.selectionClick();
                            setState(() => _mealsIncluded = v);
                          },
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Transport Allowance',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 96,
                          child: TextField(
                            controller: _transportAmountCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (val) {
                              if (val.trim().isNotEmpty &&
                                  !_transportAllowance) {
                                setState(() => _transportAllowance = true);
                              }
                            },
                            decoration: const InputDecoration(
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              prefixText: 'Rs.\u00A0',
                              hintText: '500',
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Switch(
                          value: _transportAllowance,
                          activeTrackColor: Ez.primary,
                          thumbColor:
                              const WidgetStatePropertyAll(Colors.white),
                          onChanged: (v) {
                            HapticFeedback.selectionClick();
                            setState(() => _transportAllowance = v);
                          },
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Same-day pay',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Switch(
                          value: _instantPayout,
                          activeTrackColor: Ez.primary,
                          thumbColor:
                              const WidgetStatePropertyAll(Colors.white),
                          onChanged: (v) {
                            HapticFeedback.selectionClick();
                            setState(() => _instantPayout = v);
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Card 4: Safeguards
              _SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(
                          Icons.shield_outlined,
                          size: 17,
                          color: Ez.primaryDeep,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Safeguards',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: Ez.ink,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Urgent Shift Alert',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Switch(
                          value: _isUrgent,
                          activeTrackColor: Ez.primary,
                          thumbColor:
                              const WidgetStatePropertyAll(Colors.white),
                          onChanged: (v) {
                            HapticFeedback.selectionClick();
                            setState(() => _isUrgent = v);
                          },
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Auto-Release',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Unconfirmed workers lose their spot 2 hours before start.',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: Ez.inkSecondary,
                                  height: 1.3,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: _autoReleaseUnconfirmed,
                          activeTrackColor: Ez.primary,
                          thumbColor:
                              const WidgetStatePropertyAll(Colors.white),
                          onChanged: (v) {
                            HapticFeedback.selectionClick();
                            setState(() => _autoReleaseUnconfirmed = v);
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Live preview of the worker's shift card
              const _FieldLabel('Worker Card Preview'),
              IgnorePointer(
                child: ShiftCard(
                  shift: previewShift,
                  onTap: () {},
                  onApply: () {},
                ),
              ),
            ],
          ],
        ),
    );
  }
}

/// Full-screen interactive OpenStreetMap pin-drag screen so employers can
/// move the map under a centered crosshair pin or tap any exact building.
class _WorkplacePinPickerScreen extends StatefulWidget {
  final LatLng initialCenter;
  final bool hasInitialPin;
  final String townName;

  const _WorkplacePinPickerScreen({
    required this.initialCenter,
    required this.hasInitialPin,
    required this.townName,
  });

  @override
  State<_WorkplacePinPickerScreen> createState() =>
      _WorkplacePinPickerScreenState();
}

class _WorkplacePinPickerScreenState extends State<_WorkplacePinPickerScreen> {
  final _mapCtrl = MapController();
  late LatLng _center;
  late bool _movedOrTapped;

  @override
  void initState() {
    super.initState();
    _center = widget.initialCenter;
    _movedOrTapped = widget.hasInitialPin;
  }

  @override
  void dispose() {
    _mapCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Pin Exact Workplace (${widget.townName})')),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapCtrl,
            options: MapOptions(
              initialCenter: _center,
              initialZoom: widget.hasInitialPin ? 16.5 : 15.0,
              onPositionChanged: (camera, hasGesture) {
                if (hasGesture) {
                  setState(() {
                    _center = camera.center;
                    _movedOrTapped = true;
                  });
                }
              },
              onTap: (_, latLng) {
                setState(() {
                  _center = latLng;
                  _movedOrTapped = true;
                });
                _mapCtrl.move(latLng, _mapCtrl.camera.zoom);
              },
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.earnzi.earnzi',
              ),
            ],
          ),
          const Positioned(
            left: 12,
            bottom: 86,
            child: OsmAttributionBadge(),
          ),
          // Fixed center crosshair pin (drag map smoothly beneath it)
          const IgnorePointer(
            child: Center(
              child: Padding(
                padding: EdgeInsets.only(bottom: 36),
                child: Icon(
                  Icons.location_pin,
                  size: 48,
                  color: AppColors.primary,
                ),
              ),
            ),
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
                'Drag the map or tap directly on your exact shop/venue entrance.\nCoordinates: ${_center.latitude.toStringAsFixed(5)}, ${_center.longitude.toStringAsFixed(5)}',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 24,
            left: 16,
            right: 16,
            child: SafeArea(
              child: SizedBox(
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: _movedOrTapped
                      ? () => Navigator.pop(context, _center)
                      : null,
                  icon: const Icon(Icons.check_circle_rounded),
                  label: Text(
                    _movedOrTapped
                        ? 'Confirm Exact Workplace Pin'
                        : 'Move Map or Tap Exact Workplace First',
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
        ),
      ),
    );
  }
}

class _TimePill extends StatelessWidget {
  final String time;
  const _TimePill(this.time);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        time,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final Widget child;
  const _SectionCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Ez.surface,
        borderRadius: BorderRadius.circular(Ez.rCard),
        border: Border.all(color: Ez.divider),
        boxShadow: Ez.e1,
      ),
      child: child,
    );
  }
}

class _BookingModeCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;
  final VoidCallback? onInfoTap;

  const _BookingModeCard({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.accent,
    required this.onTap,
    this.onInfoTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.06) : AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? accent : AppColors.border,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 18,
                  color: selected ? accent : Ez.inkMuted,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: selected ? Ez.ink : Ez.inkSecondary,
                    ),
                  ),
                ),
                if (onInfoTap != null)
                  GestureDetector(
                    onTap: onInfoTap,
                    child: const Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: Ez.inkMuted,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppColors.textSecondary,
                height: 1.25,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

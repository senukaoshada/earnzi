import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../logic/shift_action_resolver.dart';
import '../../models/application_model.dart';
import '../../models/shift_invite_model.dart';
import '../../models/shift_model.dart';
import '../../models/standby_alert_model.dart';
import '../../models/town_model.dart';
import '../../models/user_profile.dart';
import '../../services/location_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/earnzi_logo.dart';
import '../../widgets/ez_components.dart';
import '../../widgets/location_picker_sheet.dart';
import '../../widgets/phase2_worker_cards.dart';
import '../../widgets/quick_signup_sheet.dart';
import '../../widgets/shift_card.dart';
import '../../widgets/shift_chat_sheet.dart';
import '../../widgets/shift_map_view.dart';
import '../../widgets/shift_stepper.dart';
import '../../widgets/trust_badges.dart';
import 'shift_detail_screen.dart';

/// Worker Smart Shift Discovery & Location Filter Screen.
/// - Supports Guest Browsing First with a clean header Sign In button.
/// - Defaults to fast, low-data List View with a toggle to OpenStreetMap Map View.
/// - 3-tier location priority: Manual Session -> One-Time Foreground GPS -> Saved Home Town.
/// - Hybrid nearest-first PostGIS feed with 20-item infinite scroll & 15 km distance divider.
/// - Live Supabase Realtime slot & FULL status updates.
class ExploreScreen extends StatefulWidget {
  final UserProfile? profile;
  final VoidCallback onOpenProfile;
  final VoidCallback? onProfileChanged;
  final void Function({bool signUp}) onOpenAuth;
  final ValueChanged<UserProfile> onAuthenticated;

  const ExploreScreen({
    super.key,
    required this.profile,
    required this.onOpenProfile,
    required this.onOpenAuth,
    required this.onAuthenticated,
    this.onProfileChanged,
  });

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> {
  static const _pageSize = 20;
  static const _categories = [
    'All',
    'Events',
    'Retail',
    'Cafe',
    'Delivery',
    'Promotions',
    'Tutoring',
    'Online',
  ];

  // View mode (List View default for fast loading & low data)
  bool _showMap = false;

  // Location state (3-tier priority)
  List<SriLankaTown> _towns = SriLankaTown.builtInFallbackTowns;
  ActiveLocation? _manualOverride; // Temporary session-only manual selection
  ActiveLocation _activeLocation = const ActiveLocation(
    lat: 6.9271,
    lng: 79.8612,
    label: 'Colombo',
    source: LocationSource.defaultFallback,
  );
  bool _dismissedHomeBanner = false;

  // Filters
  double? _radiusKm; // null = All (no cutoff, hybrid nearest-first)
  bool _mealsOnly = false;
  bool _transportOnly = false;
  bool _urgentOnly = false;
  String _selectedCategory = 'All';
  String? _workMode;
  double? _minPay;
  final _searchCtrl = TextEditingController();

  // Feed & Pagination state
  final _scrollCtrl = ScrollController();
  List<ShiftModel> _shifts = [];
  List<ApplicationModel> _myApps = [];
  List<ShiftInviteModel> _invites = [];
  List<StandbyAlertModel> _standbyAlerts = [];
  Set<String> _appliedShiftIds = {};
  final Set<String> _busyPhase2Ids = {};
  bool _togglingStandby = false;
  bool _standbyOptInLocal = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _loadError;

  // Realtime channels
  RealtimeChannel? _shiftsChannel;
  RealtimeChannel? _invitesChannel;
  RealtimeChannel? _standbyChannel;

  @override
  void initState() {
    super.initState();
    _standbyOptInLocal = widget.profile?.standbyAlertsEnabled == true;
    _scrollCtrl.addListener(_onScroll);
    _initLocationAndFeed();
    _subscribeRealtime();
  }

  @override
  void didUpdateWidget(covariant ExploreScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldP = oldWidget.profile;
    final newP = widget.profile;
    if (oldP?.standbyAlertsEnabled != newP?.standbyAlertsEnabled) {
      _standbyOptInLocal = newP?.standbyAlertsEnabled == true;
    }
    final profileChanged = oldP?.id != newP?.id ||
        oldP?.homeTownId != newP?.homeTownId ||
        oldP?.homeLat != newP?.homeLat ||
        oldP?.city != newP?.city;
    if (profileChanged) {
      _subscribePhase2Realtime();
      _initLocationAndFeed(requestPermission: false);
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    EarnziService.instance.unsubscribeChannel(_shiftsChannel);
    EarnziService.instance.unsubscribeChannel(_invitesChannel);
    EarnziService.instance.unsubscribeChannel(_standbyChannel);
    super.dispose();
  }

  void _subscribePhase2Realtime() {
    EarnziService.instance.unsubscribeChannel(_invitesChannel);
    EarnziService.instance.unsubscribeChannel(_standbyChannel);
    _invitesChannel = null;
    _standbyChannel = null;
    final uid = widget.profile?.id;
    if (uid == null || uid.isEmpty) return;
    _invitesChannel = EarnziService.instance.subscribeToShiftInvitesRealtime(
      uid,
      _reloadPhase2Banners,
    );
    _standbyChannel = EarnziService.instance.subscribeToStandbyAlertsRealtime(
      uid,
      _reloadPhase2Banners,
    );
  }

  Future<void> _reloadPhase2Banners() async {
    if (widget.profile == null) return;
    try {
      final results = await Future.wait([
        EarnziService.instance.fetchMyApplications(),
        EarnziService.instance.fetchMyShiftInvites(),
        EarnziService.instance.fetchMyStandbyAlerts(),
      ]);
      if (!mounted) return;
      final apps = results[0] as List<ApplicationModel>;
      setState(() {
        _myApps = apps;
        _appliedShiftIds = apps.map((a) => a.shiftId).toSet();
        _invites = results[1] as List<ShiftInviteModel>;
        _standbyAlerts = results[2] as List<StandbyAlertModel>;
      });
    } catch (_) {}
  }

  Future<void> _toggleStandbyOptIn(bool enabled) async {
    setState(() {
      _togglingStandby = true;
      _standbyOptInLocal = enabled;
    });
    try {
      await EarnziService.instance.setStandbyAlertsEnabled(enabled);
      widget.onProfileChanged?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              enabled
                  ? '⚡ Urgent Standby Alerts enabled! You\'ll be notified of nearby surge-pay shifts.'
                  : 'Urgent Standby Alerts turned off.',
            ),
            backgroundColor: enabled ? AppColors.emerald : AppColors.primaryDark,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _standbyOptInLocal = !enabled);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _togglingStandby = false);
    }
  }

  Future<void> _confirmAttendance(ApplicationModel app) async {
    setState(() => _busyPhase2Ids.add(app.id));
    try {
      await EarnziService.instance.workerConfirmAttendance(app.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Attendance confirmed! Employer notified.'),
            backgroundColor: AppColors.emerald,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      await _reloadPhase2Banners();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyPhase2Ids.remove(app.id));
    }
  }

  Future<void> _markHeadingToWorkplace(ApplicationModel app) async {
    setState(() => _busyPhase2Ids.add(app.id));
    try {
      await EarnziService.instance.workerMarkHeadingToWorkplace(app.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Status updated to En Route! Employer notified.'),
            backgroundColor: AppColors.primaryDark,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      await _reloadPhase2Banners();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyPhase2Ids.remove(app.id));
    }
  }


  Future<void> _respondInvite(ShiftInviteModel invite, bool accept) async {
    setState(() => _busyPhase2Ids.add(invite.id));
    try {
      await EarnziService.instance.workerRespondShiftInvite(
        invite.id,
        accept: accept,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              accept
                  ? 'Private shift invite accepted! View it in My Shifts.'
                  : 'Private shift invite declined.',
            ),
            backgroundColor: accept ? AppColors.emerald : AppColors.primaryDark,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      await _loadFeed(reset: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyPhase2Ids.remove(invite.id));
    }
  }

  Future<void> _respondStandby(StandbyAlertModel alert) async {
    setState(() => _busyPhase2Ids.add(alert.id));
    try {
      final res =
          await EarnziService.instance.workerRespondStandbyShift(alert.shiftId);
      final instant = res['instant_accepted'] == true;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              instant
                  ? '⚡ Urgent Standby Shift confirmed immediately! View it in My Shifts.'
                  : 'Response sent! Employer can approve you in 1 tap from their Urgent Standby list.',
            ),
            backgroundColor: instant ? AppColors.emerald : AppColors.primaryDark,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      await _loadFeed(reset: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyPhase2Ids.remove(alert.id));
    }
  }

  void _subscribeRealtime() {
    _subscribePhase2Realtime();
    _shiftsChannel = EarnziService.instance.subscribeToShiftsRealtime((row) {
      if (!mounted) return;
      final shiftId = row['id']?.toString();
      if (shiftId == null) return;
      final idx = _shifts.indexWhere((s) => s.id == shiftId);
      if (idx == -1) return;

      final newFilled = (row['slots_filled'] as num?)?.toInt();
      final newTotal = (row['slots_total'] as num?)?.toInt();
      final newStatus = row['status']?.toString();

      setState(() {
        _shifts[idx] = _shifts[idx].copyWith(
          slotsFilled: newFilled ?? _shifts[idx].slotsFilled,
          slotsTotal: newTotal ?? _shifts[idx].slotsTotal,
          status: newStatus ?? _shifts[idx].status,
        );
      });
    });
  }

  Future<void> _initLocationAndFeed({bool requestPermission = true}) async {
    setState(() => _loading = true);
    final towns = await EarnziService.instance.fetchSriLankaTowns();
    final resolved = await LocationService.instance.resolveFeedLocation(
      profile: widget.profile,
      manualOverride: _manualOverride,
      towns: towns,
      tryGps: _manualOverride == null,
      requestPermission: requestPermission,
    );
    if (!mounted) return;
    setState(() {
      _towns = towns;
      _activeLocation = resolved;
    });
    await _loadFeed(reset: true);
  }

  Future<void> _refreshFeed() async {
    // Re-fetch one-time foreground GPS on pull-to-refresh if no manual override
    if (_manualOverride == null) {
      final resolved = await LocationService.instance.resolveFeedLocation(
        profile: widget.profile,
        manualOverride: null,
        towns: _towns,
        tryGps: true,
        requestPermission: false,
      );
      if (mounted) {
        setState(() => _activeLocation = resolved);
      }
    }
    await _loadFeed(reset: true);
  }

  Future<void> _loadFeed({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _hasMore = true;
        _loadError = null;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    final offset = reset ? 0 : _shifts.length;

    try {
      final shiftsFuture = EarnziService.instance.discoverShifts(
        lat: _activeLocation.lat,
        lng: _activeLocation.lng,
        radiusKm: _radiusKm,
        category: _selectedCategory,
        search: _searchCtrl.text,
        minPay: _minPay,
        mealsOnly: _mealsOnly,
        transportOnly: _transportOnly,
        urgentOnly: _urgentOnly,
        workMode: _workMode,
        limit: _pageSize,
        offset: offset,
      );

      if (reset) {
        final results = await Future.wait([
          shiftsFuture,
          widget.profile != null
              ? EarnziService.instance.fetchMyApplications()
              : Future.value(<ApplicationModel>[]),
          widget.profile != null
              ? EarnziService.instance.fetchMyShiftInvites()
              : Future.value(<ShiftInviteModel>[]),
          widget.profile != null
              ? EarnziService.instance.fetchMyStandbyAlerts()
              : Future.value(<StandbyAlertModel>[]),
        ]);
        if (!mounted) return;
        final batch = results[0] as List<ShiftModel>;
        final apps = results[1] as List<ApplicationModel>;
        final invites = results[2] as List<ShiftInviteModel>;
        final standbys = results[3] as List<StandbyAlertModel>;
        setState(() {
          _shifts = batch;
          _myApps = apps;
          _invites = invites;
          _standbyAlerts = standbys;
          _appliedShiftIds = apps.map((a) => a.shiftId).toSet();
          _hasMore = batch.length >= _pageSize;
          _loading = false;
        });
      } else {
        final batch = await shiftsFuture;
        if (!mounted) return;
        setState(() {
          final existingIds = _shifts.map((s) => s.id).toSet();
          _shifts.addAll(batch.where((s) => !existingIds.contains(s.id)));
          _hasMore = batch.length >= _pageSize;
          _loadingMore = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (reset && _shifts.isEmpty) {
          _loadError = 'Could not load nearby shifts. Check your connection and retry.';
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not load shifts: $e'),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _onScroll() {
    if (!_hasMore || _loading || _loadingMore) return;
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 280) {
      _loadFeed(reset: false);
    }
  }

  Future<void> _useCurrentLocation() async {
    setState(() {
      _manualOverride = null;
      _loading = true;
    });
    final gps = await LocationService.instance.fetchOneTimeForegroundGps(
      requestPermission: true,
    );
    if (!mounted) return;
    if (gps.isSuccess) {
      setState(() {
        _activeLocation = ActiveLocation(
          lat: gps.lat!,
          lng: gps.lng!,
          label: 'Current Location (GPS)',
          source: LocationSource.gps,
        );
      });
    } else {
      final fallback = LocationService.instance.resolveSavedHomeTown(
        profile: widget.profile,
        towns: _towns,
      );
      setState(() => _activeLocation = fallback);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            gps.errorMessage ?? 'GPS unavailable. Using ${fallback.label}.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    await _loadFeed(reset: true);
  }

  Future<void> _openLocationPicker() async {
    final result = await showModalBottomSheet<LocationPickerResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => LocationPickerSheet(
        towns: _towns,
        activeLocation: _activeLocation,
        savedHomeCity: widget.profile?.city ?? 'Colombo',
      ),
    );
    if (result == null || !mounted) return;

    if (result.useCurrentGps) {
      await _useCurrentLocation();
      return;
    }

    if (result.savedHomeTown != null) {
      if (widget.profile != null) {
        try {
          await EarnziService.instance.saveHomeTown(result.savedHomeTown!);
          widget.onProfileChanged?.call();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Home Town saved as ${result.savedHomeTown!.nameEn}!',
                ),
                backgroundColor: AppColors.emerald,
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        } catch (_) {}
      }
      setState(() {
        _manualOverride = null;
        _dismissedHomeBanner = true;
        _activeLocation = ActiveLocation(
          lat: result.savedHomeTown!.lat,
          lng: result.savedHomeTown!.lng,
          label: result.savedHomeTown!.nameEn,
          source: LocationSource.homeTown,
        );
      });
      await _loadFeed(reset: true);
      return;
    }

    if (result.manualLocation != null) {
      // Temporary session-only override (never modifies saved Home Town)
      setState(() {
        _manualOverride = result.manualLocation;
        _activeLocation = result.manualLocation!;
      });
      await _loadFeed(reset: true);
    }
  }

  Future<void> _quickApply(ShiftModel shift) async {
    if (widget.profile == null) {
      await showQuickSignUpSheet(
        context: context,
        shift: shift,
        onChooseEmailSignUp: () => widget.onOpenAuth(signUp: true),
        onChooseSignIn: () => widget.onOpenAuth(signUp: false),
        onDemoAuthenticated: widget.onAuthenticated,
      );
      return;
    }

    try {
      final res = await EarnziService.instance.bookShiftSlot(shift.id);
      if (!mounted) return;
      final autoBooked = res['auto_booked'] == true;
      final showNudge = res['instant_book_nudge'] == true;
      final shiftsNeeded = (res['shifts_needed_for_gold'] as num?)?.toInt() ?? 10;
      final idx = _shifts.indexWhere((s) => s.id == shift.id);
      setState(() {
        _appliedShiftIds.add(shift.id);
        if (idx != -1) {
          final filled = (res['slots_filled'] as num?)?.toInt() ??
              (autoBooked
                  ? _shifts[idx].slotsFilled + 1
                  : _shifts[idx].slotsFilled);
          final status = res['status']?.toString() ??
              (filled >= _shifts[idx].slotsTotal ? 'filled' : 'open');
          _shifts[idx] = _shifts[idx].copyWith(
            slotsFilled: filled,
            status: status,
          );
        }
      });
      final String msg;
      if (autoBooked) {
        msg =
            'Instant Booked for "${shift.title}"! Your slot is confirmed immediately.';
      } else if (showNudge) {
        msg = shiftsNeeded > 0
            ? 'Applied to Pending Review! Complete $shiftsNeeded more shift${shiftsNeeded == 1 ? '' : 's'} with 90%+ Reliability to unlock Gold Tier & Instant Booking.'
            : 'Applied to Pending Review! Reach 90%+ Reliability to unlock Gold Tier & Instant Booking.';
      } else {
        msg = 'Application sent for "${shift.title}"! Check My Shifts.';
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: autoBooked ? AppColors.emerald : AppColors.primaryDark,
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: showNudge ? 5 : 4),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _openShiftDetails(ShiftModel shift) async {
    final applied = _appliedShiftIds.contains(shift.id);
    final didApply = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ShiftDetailScreen(
          shift: shift,
          alreadyApplied: applied,
          isGuest: widget.profile == null,
          onOpenAuth: widget.onOpenAuth,
          onAuthenticated: widget.onAuthenticated,
        ),
      ),
    );
    if (didApply == true && mounted) {
      setState(() => _appliedShiftIds.add(shift.id));
      _loadFeed(reset: true);
    }
  }

  void _openFilterSheet() {
    final minPayCtrl = TextEditingController(
      text: _minPay != null && _minPay! > 0 ? _minPay!.round().toString() : '',
    );
    String tempCat = _selectedCategory;
    String? tempMode = _workMode;
    bool tempUrgent = _urgentOnly;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            20 + MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'More Filters',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        minPayCtrl.clear();
                        setModalState(() {
                          tempCat = 'All';
                          tempMode = null;
                          tempUrgent = false;
                        });
                      },
                      child: const Text('Reset'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Minimum Pay (LKR)
                const Text(
                  'Minimum Pay (LKR)',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: minPayCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    prefixText: 'Rs. ',
                    hintText: 'e.g. 2000',
                  ),
                ),
                const SizedBox(height: 14),

                // Category
                const Text(
                  'Category',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: _categories.map((cat) {
                    return ChoiceChip(
                      label: Text(cat),
                      selected: tempCat == cat,
                      selectedColor: AppColors.primarySoft,
                      onSelected: (_) => setModalState(() => tempCat = cat),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),

                // Work Mode
                const Text(
                  'Work Mode',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('All'),
                      selected: tempMode == null,
                      selectedColor: AppColors.primarySoft,
                      onSelected: (_) => setModalState(() => tempMode = null),
                    ),
                    ChoiceChip(
                      label: const Text('Physical / On-site'),
                      selected: tempMode == 'physical',
                      selectedColor: AppColors.primarySoft,
                      onSelected: (_) =>
                          setModalState(() => tempMode = 'physical'),
                    ),
                    ChoiceChip(
                      label: const Text('Online / Remote'),
                      selected: tempMode == 'online',
                      selectedColor: AppColors.primarySoft,
                      onSelected: (_) =>
                          setModalState(() => tempMode = 'online'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  activeTrackColor: AppColors.primary,
                  thumbColor: const WidgetStatePropertyAll(Colors.white),
                  title: const Text(
                    'Urgent Shifts Only',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  value: tempUrgent,
                  onChanged: (v) => setModalState(() => tempUrgent = v),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () {
                      final parsedPay = double.tryParse(
                        minPayCtrl.text.replaceAll(',', '').trim(),
                      );
                      Navigator.pop(ctx);
                      setState(() {
                        _selectedCategory = tempCat;
                        _workMode = tempMode;
                        _urgentOnly = tempUrgent;
                        _minPay = (parsedPay != null && parsedPay > 0)
                            ? parsedPay
                            : null;
                      });
                      _loadFeed(reset: true);
                    },
                    child: const Text('Apply Filters'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ).whenComplete(() {
      Future<void>.delayed(
        const Duration(milliseconds: 350),
        minPayCtrl.dispose,
      );
    });
  }

  bool get _hasAdvancedFilters =>
      _urgentOnly ||
      _workMode != null ||
      _selectedCategory != 'All' ||
      (_minPay != null && _minPay! > 0);

  @override
  Widget build(BuildContext context) {
    // Calculate where jobs cross the 15 km threshold for the subtle distance divider
    int? beyond15Index;
    bool sawWithin15 = false;
    for (int i = 0; i < _shifts.length; i++) {
      final d = _shifts[i].distanceKm;
      if (d != null && d <= 15.0) {
        sawWithin15 = true;
      } else if (d != null && d > 15.0) {
        if (sawWithin15) {
          beyond15Index = i;
        }
        break;
      }
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            // Fixed Top Header: Brand + Map/List Toggle + Active Location Chip + Quick Filter Chips
            Container(
              color: AppColors.surface,
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const EarnziLogo(iconSize: 30, fontSize: 19),
                      const Spacer(),
                      // List / Map Toggle Button
                      InkWell(
                        onTap: () => setState(() => _showMap = !_showMap),
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: _showMap
                                ? AppColors.primary
                                : AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: _showMap
                                  ? AppColors.primary
                                  : AppColors.primaryBorder,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _showMap
                                    ? Icons.view_list_rounded
                                    : Icons.map_outlined,
                                size: 16,
                                color: _showMap
                                    ? Colors.white
                                    : AppColors.primaryDark,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                _showMap ? 'List View' : 'Map View',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: _showMap
                                      ? Colors.white
                                      : AppColors.primaryDark,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (widget.profile == null)
                        InkWell(
                          onTap: () => widget.onOpenAuth(signUp: false),
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.primary,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Text(
                              'Sign In',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        )
                      else
                        GestureDetector(
                          onTap: widget.onOpenProfile,
                          child: CircleAvatar(
                            radius: 17,
                            backgroundColor: AppColors.primarySoft,
                            backgroundImage: widget.profile!.avatarUrl != null
                                ? NetworkImage(widget.profile!.avatarUrl!)
                                : null,
                            child: widget.profile!.avatarUrl == null
                                ? Text(
                                    widget.profile!.fullName.isNotEmpty
                                        ? widget.profile!.fullName[0]
                                            .toUpperCase()
                                        : 'E',
                                    style: const TextStyle(
                                      color: AppColors.primaryDark,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  )
                                : null,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Active Location Chip + One-Tap "Use Current Location" reset
                  Row(
                    children: [
                      Flexible(
                        child: InkWell(
                          onTap: _openLocationPicker,
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: _activeLocation.isGps
                                  ? AppColors.emeraldSoft
                                  : AppColors.primarySoft,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: _activeLocation.isGps
                                    ? const Color(0xFFA7F3D0)
                                    : AppColors.primaryBorder,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _activeLocation.isGps
                                      ? Icons.my_location_rounded
                                      : Icons.location_on_rounded,
                                  size: 15,
                                  color: _activeLocation.isGps
                                      ? AppColors.emerald
                                      : AppColors.primary,
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    _activeLocation.chipText,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: _activeLocation.isGps
                                          ? const Color(0xFF047857)
                                          : AppColors.primaryDark,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 16,
                                  color: _activeLocation.isGps
                                      ? const Color(0xFF047857)
                                      : AppColors.primaryDark,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (_activeLocation.isManual) ...[
                        const SizedBox(width: 6),
                        InkWell(
                          onTap: _useCurrentLocation,
                          borderRadius: BorderRadius.circular(18),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.gps_fixed_rounded,
                                  size: 14,
                                  color: AppColors.primary,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  'Use GPS',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.primaryDark,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Search Bar + Advanced Filter Button
                  TextField(
                    controller: _searchCtrl,
                    onSubmitted: (_) => _loadFeed(reset: true),
                    onChanged: (v) {
                      if (v.isEmpty) _loadFeed(reset: true);
                    },
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Search shifts, roles, venues...',
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        color: AppColors.textSecondary,
                      ),
                      suffixIcon: IconButton(
                        tooltip: 'More Filters',
                        icon: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Icon(
                              Icons.tune_rounded,
                              color: _hasAdvancedFilters
                                  ? AppColors.primary
                                  : AppColors.textSecondary,
                            ),
                            if (_hasAdvancedFilters)
                              const Positioned(
                                right: -2,
                                top: -2,
                                child: CircleAvatar(
                                  radius: 4,
                                  backgroundColor: AppColors.primary,
                                ),
                              ),
                          ],
                        ),
                        onPressed: _openFilterSheet,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Category Filter Chips with Category Tints + Quick Perks
                  SizedBox(
                    height: 38,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final cat in _categories) ...[
                          _QuickFilterChip(
                            label: cat == 'Online' ? 'Remote' : cat,
                            icon: cat == 'All'
                                ? Icons.grid_view_rounded
                                : EzCategoryStyle.of(cat).icon,
                            selected: _selectedCategory == cat,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _selectedCategory = cat);
                              _loadFeed(reset: true);
                            },
                          ),
                          const SizedBox(width: 8),
                        ],
                        _QuickFilterChip(
                          label: 'Meals',
                          icon: Icons.restaurant_rounded,
                          selected: _mealsOnly,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() => _mealsOnly = !_mealsOnly);
                            _loadFeed(reset: true);
                          },
                        ),
                        const SizedBox(width: 8),
                        _QuickFilterChip(
                          label: 'Transport',
                          icon: Icons.directions_car_rounded,
                          selected: _transportOnly,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() => _transportOnly = !_transportOnly);
                            _loadFeed(reset: true);
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Compact Glanceable Worker Trust & Streak Summary Bar (signed-in workers)
            if (widget.profile != null && widget.profile!.isWorker)
              InkWell(
                onTap: widget.onOpenProfile,
                child: Container(
                  color: AppColors.surface,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      children: [
                        WorkerTierBadge.fromProfile(
                          widget.profile!,
                          compact: true,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.profile!.isNewWorker
                                ? '${widget.profile!.shiftsCompleted}/3 shifts to Silver'
                                : '${widget.profile!.reliabilityScore}% Reliability • ${widget.profile!.shiftsCompleted} shifts',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        if (widget.profile!.onTimeStreak > 0) ...[
                          const SizedBox(width: 6),
                          StreakBadge(
                            streak: widget.profile!.onTimeStreak,
                            compact: true,
                          ),
                        ],
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: AppColors.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // Non-blocking prompt when GPS is unavailable & Home Town isn't saved yet
            if (_activeLocation.needsHomeTownPrompt && !_dismissedHomeBanner)
              Container(
                color: AppColors.primarySoft,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  children: [
                    const Icon(
                      Icons.home_outlined,
                      size: 18,
                      color: AppColors.primaryDark,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Set your Home Town for accurate nearby shift distances.',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.primaryDark,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _openLocationPicker,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('Pick Town'),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close, size: 16),
                      onPressed: () =>
                          setState(() => _dismissedHomeBanner = true),
                    ),
                  ],
                ),
              ),

            const Divider(height: 1, color: AppColors.border),

            // Body: Default List View OR OpenStreetMap Map View
            Expanded(
              child: _showMap
                  ? ShiftMapView(
                      activeLocation: _activeLocation,
                      shifts: _shifts,
                      appliedShiftIds: _appliedShiftIds,
                      onMapPanned: (lat, lng) {
                        setState(() {
                          _manualOverride = ActiveLocation(
                            lat: lat,
                            lng: lng,
                            label: 'Map Area',
                            source: LocationSource.manualPin,
                          );
                          _activeLocation = _manualOverride!;
                        });
                        _loadFeed(reset: true);
                      },
                      onOpenShift: _openShiftDetails,
                      onApplyShift: _quickApply,
                    )
                  : _buildListView(beyond15Index),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleNextShiftAction(
    ApplicationModel app,
    ShiftPrimaryAction action,
  ) async {
    switch (action.type) {
      case ShiftPrimaryActionType.confirmAttendance:
        await _confirmAttendance(app);
        break;
      case ShiftPrimaryActionType.headingToWorkplace:
        await _markHeadingToWorkplace(app);
        break;
      case ShiftPrimaryActionType.checkIn:
      case ShiftPrimaryActionType.startWork:
        setState(() => _busyPhase2Ids.add(app.id));
        try {
          await EarnziService.instance.workerRequestCheckIn(app.id);
          HapticFeedback.mediumImpact();
          await _reloadPhase2Banners();
        } catch (e) {
          HapticFeedback.vibrate();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(e.toString().replaceFirst('Exception: ', '')),
                backgroundColor: Ez.danger,
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        } finally {
          if (mounted) setState(() => _busyPhase2Ids.remove(app.id));
        }
        break;
      case ShiftPrimaryActionType.checkOut:
      case ShiftPrimaryActionType.submitWork:
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              action.type == ShiftPrimaryActionType.submitWork
                  ? 'Submit completed work?'
                  : 'Check out of shift?',
            ),
            content: const Text(
              'Your employer will review and approve your shift hours next.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(action.label),
              ),
            ],
          ),
        );
        if (ok != true) return;
        setState(() => _busyPhase2Ids.add(app.id));
        try {
          await EarnziService.instance.workerRequestCheckOut(app.id);
          HapticFeedback.mediumImpact();
          await _reloadPhase2Banners();
        } catch (e) {
          HapticFeedback.vibrate();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(e.toString().replaceFirst('Exception: ', '')),
                backgroundColor: Ez.danger,
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        } finally {
          if (mounted) setState(() => _busyPhase2Ids.remove(app.id));
        }
        break;
      default:
        break;
    }
  }

  Widget? _buildNextShiftHeroCard() {
    final activeApps = _myApps
        .where((a) =>
            a.shift != null &&
            (a.isBooked || a.isCheckInPending || a.isCheckedIn || a.isCheckOutPending) &&
            !a.isCompleted &&
            !a.isAbsent &&
            !a.isCancelled)
        .toList();
    if (activeApps.isEmpty) return null;
    activeApps.sort((a, b) {
      final ad = a.shift?.startDateTime ?? DateTime(2099);
      final bd = b.shift?.startDateTime ?? DateTime(2099);
      return ad.compareTo(bd);
    });
    final next = activeApps.first;
    final shift = next.shift!;
    final state = resolveShiftAction(app: next, role: ShiftActorRole.worker);

    return Container(
      margin: const EdgeInsets.only(bottom: Ez.s12),
      padding: const EdgeInsets.all(Ez.s16),
      decoration: BoxDecoration(
        gradient: Ez.hero,
        borderRadius: BorderRadius.circular(Ez.rSheet),
        boxShadow: Ez.e3,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Ez.glassTile(alpha: 0.16),
                  borderRadius: BorderRadius.circular(Ez.rChip),
                ),
                child: const Text(
                  'Next Shift',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                Formatters.lkr(shift.payAmount + next.surgeBonusAmount),
                softWrap: false,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Ez.mintOnBlue,
                  fontFeatures: EzText.tabular,
                ),
              ),
            ],
          ),
          const SizedBox(height: Ez.s12),
          Text(
            shift.title,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${shift.venueName} • ${Formatters.shortDate(shift.shiftDate)} • ${Formatters.cleanTimeText(shift.startTime)}',
            style: TextStyle(
              fontSize: 12.5,
              color: Colors.white.withValues(alpha: 0.88),
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: Ez.s16),
          ShiftPathStepper.fromState(state, onGradient: true),
          const SizedBox(height: Ez.s12),
          Text(
            state.hint,
            style: TextStyle(
              fontSize: 12.5,
              color: Colors.white.withValues(alpha: 0.92),
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: Ez.s12),
          ShiftActionBar(
            primaryAction: state.primaryAction,
            busy: _busyPhase2Ids.contains(next.id),
            onGradient: true,
            onChat: () => showShiftChatSheet(
              context: context,
              shiftId: shift.id,
              applicationId: next.id,
              peerId: shift.employerId,
              peerName: shift.employerName,
              shiftTitle: shift.title,
            ),
            onPrimary: (act) => _handleNextShiftAction(next, act),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildPhase2HeaderWidgets() {
    if (widget.profile == null || !widget.profile!.isWorker) return const [];
    final nextHero = _buildNextShiftHeroCard();

    final widgets = <Widget>[
      if (nextHero != null) nextHero,
      StandbyOptInCard(
        enabled: _standbyOptInLocal,
        busy: _togglingStandby,
        onChanged: _toggleStandbyOptIn,
      ),
      const SizedBox(height: 12),
    ];

    for (final inv in _invites) {
      widgets.add(
        PrivateShiftInviteCard(
          invite: inv,
          busy: _busyPhase2Ids.contains(inv.id),
          onAccept: () => _respondInvite(inv, true),
          onDecline: () => _respondInvite(inv, false),
        ),
      );
    }

    for (final alert in _standbyAlerts) {
      widgets.add(
        UrgentStandbyAlertCard(
          alert: alert,
          busy: _busyPhase2Ids.contains(alert.id),
          onRespond: () => _respondStandby(alert),
          onTapDetails:
              alert.shift != null ? () => _openShiftDetails(alert.shift!) : null,
        ),
      );
    }

    if (_shifts.isNotEmpty &&
        (nextHero != null ||
            _invites.isNotEmpty ||
            _standbyAlerts.isNotEmpty)) {
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 10),
          child: Text(
            'Nearby Shifts (${_shifts.length})',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: Ez.ink,
            ),
          ),
        ),
      );
    }

    return widgets;
  }

  Widget _buildListView(int? beyond15Index) {
    if (_loading) {
      return const EzShiftSkeletonList(count: 3, showStepperDots: false);
    }
    if (_loadError != null && _shifts.isEmpty) {
      return EzErrorRetry(
        message: _loadError!,
        onRetry: () => _loadFeed(reset: true),
      );
    }

    final headerWidgets = _buildPhase2HeaderWidgets();

    if (_shifts.isEmpty && headerWidgets.length <= 2) {
      return RefreshIndicator(
        color: AppColors.primary,
        onRefresh: _refreshFeed,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
          children: [
            ...headerWidgets,
            const SizedBox(height: 44),
            const Icon(
              Icons.location_searching_rounded,
              size: 48,
              color: AppColors.textMuted,
            ),
            const SizedBox(height: 12),
            Text(
              _radiusKm != null
                  ? 'No open shifts within ${_radiusKm!.round()} km right now'
                  : 'No open shifts match your filters right now',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Try expanding your radius to All to see the nearest shifts across Sri Lanka.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 14),
            Center(
              child: ElevatedButton(
                onPressed: () {
                  setState(() {
                    _radiusKm = null;
                    _mealsOnly = false;
                    _transportOnly = false;
                    _urgentOnly = false;
                    _selectedCategory = 'All';
                    _workMode = null;
                    _minPay = null;
                    _searchCtrl.clear();
                  });
                  _loadFeed(reset: true);
                },
                child: const Text('Show Nearest Shifts (All)'),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: _refreshFeed,
      child: ListView.builder(
        controller: _scrollCtrl,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        itemCount:
            headerWidgets.length + _shifts.length + (_loadingMore ? 1 : 0),
        itemBuilder: (_, idx) {
          if (idx < headerWidgets.length) {
            return headerWidgets[idx];
          }
          final i = idx - headerWidgets.length;
          if (i >= _shifts.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Center(
                child: CircularProgressIndicator(color: AppColors.primary),
              ),
            );
          }

          final shift = _shifts[i];
          final applied = _appliedShiftIds.contains(shift.id);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (beyond15Index == i) const _DistanceSectionDivider(),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: ShiftCard(
                  shift: shift,
                  alreadyApplied: applied,
                  onApply: () => _quickApply(shift),
                  onTap: () => _openShiftDetails(shift),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _QuickFilterChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;

  const _QuickFilterChip({
    required this.label,
    this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 14,
                color: selected ? Colors.white : AppColors.textSecondary,
              ),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : AppColors.textPrimary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DistanceSectionDivider extends StatelessWidget {
  const _DistanceSectionDivider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 6, 0, 14),
      child: Row(
        children: [
          const Expanded(child: Divider(color: AppColors.border, thickness: 1)),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 10),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.amberSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.alt_route_rounded,
                  size: 13,
                  color: AppColors.urgentText,
                ),
                SizedBox(width: 5),
                Text(
                  'Jobs further from your area (15+ km)',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.urgentText,
                  ),
                ),
              ],
            ),
          ),
          const Expanded(child: Divider(color: AppColors.border, thickness: 1)),
        ],
      ),
    );
  }
}

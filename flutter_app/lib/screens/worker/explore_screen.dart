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
import '../../services/notification_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/earnzi_logo.dart';
import '../../widgets/ez_components.dart';
import '../../widgets/location_picker_sheet.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/phase2_worker_cards.dart';
import '../../widgets/quick_signup_sheet.dart';
import '../../widgets/shift_card.dart';
import '../../widgets/shift_chat_sheet.dart';
import '../../widgets/shift_map_view.dart';
import '../../widgets/shift_stepper.dart';
import 'shift_detail_screen.dart';

/// Worker Explore Screen (List + Full-Bleed Map) following the EarnZI Blueprint:
/// - Same segmented List | Map control & NotificationBellButton in both views
/// - Explicit radius chips (5 km, 10 km, 25 km, All) + category chips with icons & edge fade
/// - Perks ("Meals included", "Transport included") inside the Filter sheet
/// - Pinned Next Shift hero gradient card on top when a shift is booked
/// - Helpful empty state ("No shifts within X km yet", "Show all of Sri Lanka",
///   "Alert me about urgent shifts", and category tiles)
class ExploreScreen extends StatefulWidget {
  final UserProfile? profile;
  final VoidCallback onOpenProfile;
  final VoidCallback? onProfileChanged;
  final void Function({bool signUp}) onOpenAuth;
  final ValueChanged<UserProfile> onAuthenticated;
  final int unreadNotifications;
  final VoidCallback? onOpenNotifications;

  const ExploreScreen({
    super.key,
    required this.profile,
    required this.onOpenProfile,
    required this.onOpenAuth,
    required this.onAuthenticated,
    this.onProfileChanged,
    this.unreadNotifications = 0,
    this.onOpenNotifications,
  });

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> {
  static const _pageSize = 20;
  static const _categories = [
    'Events',
    'Cafe',
    'Retail',
    'Promotions',
    'Delivery',
    'Tutoring',
    'Online',
  ];
  static const List<double?> _radiusOptions = [5.0, 10.0, 25.0, null];

  bool _showMap = false;

  // Location state (3-tier priority)
  List<SriLankaTown> _towns = SriLankaTown.builtInFallbackTowns;
  ActiveLocation? _manualOverride;
  ActiveLocation _activeLocation = const ActiveLocation(
    lat: 6.9271,
    lng: 79.8612,
    label: 'Colombo',
    source: LocationSource.defaultFallback,
  );
  bool _dismissedHomeBanner = false;

  // Filters (default 10 km radius so radius chips match empty state & map peek)
  double? _radiusKm = 10.0;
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
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _feedSeq = 0;
  String? _loadError;

  RealtimeChannel? _shiftsChannel;
  RealtimeChannel? _invitesChannel;
  RealtimeChannel? _standbyChannel;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    _initLocationAndFeed();
    _subscribeRealtime();
  }

  @override
  void didUpdateWidget(covariant ExploreScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldP = oldWidget.profile;
    final newP = widget.profile;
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

  Future<void> _enableUrgentAlertsFromEmptyState() async {
    if (widget.profile == null) {
      widget.onOpenAuth(signUp: true);
      return;
    }
    final perm = await NotificationService.instance.requestNotificationPermission();
    try {
      await EarnziService.instance.setStandbyAlertsEnabled(true);
      widget.onProfileChanged?.call();
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            perm == 'denied'
                ? 'Urgent Standby Alerts saved, but notifications are blocked in system settings.'
                : 'Urgent Standby Alerts turned on. We’ll notify you about surge shifts nearby.',
          ),
          backgroundColor: perm == 'denied' ? Ez.warn : Ez.money,
          behavior: SnackBarBehavior.floating,
        ),
      );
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
    }
  }

  Future<void> _confirmAttendance(ApplicationModel app) async {
    setState(() => _busyPhase2Ids.add(app.id));
    try {
      await EarnziService.instance.workerConfirmAttendance(app.id);
      HapticFeedback.mediumImpact();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Attendance confirmed! Employer notified.'),
            backgroundColor: Ez.money,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      widget.onProfileChanged?.call();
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
  }

  Future<void> _markHeadingToWorkplace(ApplicationModel app) async {
    setState(() => _busyPhase2Ids.add(app.id));
    try {
      await EarnziService.instance.workerMarkHeadingToWorkplace(app.id);
      HapticFeedback.mediumImpact();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Status updated to En Route! Employer notified.'),
            backgroundColor: Ez.blue,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      widget.onProfileChanged?.call();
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
  }

  Future<void> _respondInvite(ShiftInviteModel invite, bool accept) async {
    setState(() => _busyPhase2Ids.add(invite.id));
    try {
      await EarnziService.instance.workerRespondShiftInvite(
        invite.id,
        accept: accept,
      );
      HapticFeedback.mediumImpact();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              accept
                  ? 'Private shift invite accepted! View it in My Shifts.'
                  : 'Private shift invite declined.',
            ),
            backgroundColor: accept ? Ez.money : Ez.blue,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      await _loadFeed(reset: true);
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
      if (mounted) setState(() => _busyPhase2Ids.remove(invite.id));
    }
  }

  Future<void> _respondStandby(StandbyAlertModel alert) async {
    setState(() => _busyPhase2Ids.add(alert.id));
    try {
      final res =
          await EarnziService.instance.workerRespondStandbyShift(alert.shiftId);
      final instant = res['instant_accepted'] == true;
      HapticFeedback.mediumImpact();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              instant
                  ? 'Urgent Standby Shift confirmed immediately! View it in My Shifts.'
                  : 'Response sent! Employer can approve you in 1 tap.',
            ),
            backgroundColor: instant ? Ez.money : Ez.blue,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      await _loadFeed(reset: true);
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
        if (newStatus != null &&
            newStatus != 'open' &&
            newStatus != 'filled') {
          _shifts.removeAt(idx);
        } else {
          _shifts[idx] = _shifts[idx].copyWith(
            slotsFilled: newFilled ?? _shifts[idx].slotsFilled,
            slotsTotal: newTotal ?? _shifts[idx].slotsTotal,
            status: newStatus ?? _shifts[idx].status,
          );
        }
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
      // Never overwrite a manual town/pin the user picked while GPS was resolving
      if (_manualOverride == null) {
        _activeLocation = resolved;
      }
    });
    await _loadFeed(reset: true);
  }

  Future<void> _refreshFeed() async {
    if (_manualOverride == null) {
      final resolved = await LocationService.instance.resolveFeedLocation(
        profile: widget.profile,
        manualOverride: null,
        towns: _towns,
        tryGps: true,
        requestPermission: false,
      );
      if (mounted && _manualOverride == null) {
        setState(() => _activeLocation = resolved);
      }
    }
    await _loadFeed(reset: true);
  }

  Future<void> _loadFeed({required bool reset}) async {
    final int seq;
    if (reset) {
      seq = ++_feedSeq;
      setState(() {
        _loading = true;
        _loadingMore = false;
        _hasMore = true;
        _loadError = null;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      seq = _feedSeq;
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
        if (!mounted || seq != _feedSeq) return;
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
          _loadError =
              'Could not load nearby shifts. Check your connection and retry.';
        }
      });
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
        } catch (_) {}
      }
      if (!mounted) return;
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
      HapticFeedback.mediumImpact();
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            autoBooked
                ? 'Instant Booked for "${shift.title}"! View it in My Shifts.'
                : 'Application sent for "${shift.title}"! Check My Shifts.',
          ),
          backgroundColor: autoBooked ? Ez.money : Ez.blue,
          behavior: SnackBarBehavior.floating,
        ),
      );
      widget.onProfileChanged?.call();
      _reloadPhase2Banners();
    } catch (e) {
      HapticFeedback.vibrate();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: Ez.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _chatAboutShift(ShiftModel shift) async {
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
    final existing = _myApps.where((a) => a.shiftId == shift.id).toList();
    if (existing.isEmpty) {
      _openShiftDetails(shift);
      return;
    }
    showShiftChatSheet(
      context: context,
      shiftId: shift.id,
      applicationId: existing.first.id,
      peerId: shift.employerId,
      peerName: shift.employerName,
      shiftTitle: shift.title,
    );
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

  void _widenRadius() {
    setState(() {
      if (_radiusKm == null) {
        _selectedCategory = 'All';
        _mealsOnly = false;
        _transportOnly = false;
        _urgentOnly = false;
        _workMode = null;
        _minPay = null;
        _searchCtrl.clear();
      } else if (_radiusKm! < 25.0) {
        _radiusKm = 25.0;
      } else {
        _radiusKm = null;
      }
    });
    _loadFeed(reset: true);
  }

  void _openFilterSheet() {
    final minPayCtrl = TextEditingController(
      text: _minPay != null && _minPay! > 0 ? _minPay!.round().toString() : '',
    );
    String tempCat = _selectedCategory;
    String? tempMode = _workMode;
    bool tempUrgent = _urgentOnly;
    bool tempMeals = _mealsOnly;
    bool tempTransport = _transportOnly;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Ez.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Ez.rHero)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            16,
            20,
            20 + MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Ez.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: Text('Filters', style: EzText.title)),
                    TextButton(
                      onPressed: () {
                        minPayCtrl.clear();
                        setModalState(() {
                          tempCat = 'All';
                          tempMode = null;
                          tempUrgent = false;
                          tempMeals = false;
                          tempTransport = false;
                        });
                      },
                      child: const Text('Reset'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Minimum Pay (LKR)',
                  style: EzText.meta.copyWith(
                    fontWeight: FontWeight.w700,
                    color: Ez.ink,
                  ),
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
                const SizedBox(height: 16),
                Text(
                  'Perks',
                  style: EzText.meta.copyWith(
                    fontWeight: FontWeight.w700,
                    color: Ez.ink,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilterChip(
                      avatar: const Icon(Icons.restaurant_rounded, size: 16),
                      label: const Text('Meals included'),
                      selected: tempMeals,
                      onSelected: (v) => setModalState(() => tempMeals = v),
                    ),
                    FilterChip(
                      avatar: const Icon(Icons.directions_car_rounded, size: 16),
                      label: const Text('Transport included'),
                      selected: tempTransport,
                      onSelected: (v) =>
                          setModalState(() => tempTransport = v),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  'Work Mode',
                  style: EzText.meta.copyWith(
                    fontWeight: FontWeight.w700,
                    color: Ez.ink,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('All'),
                      selected: tempMode == null,
                      onSelected: (_) => setModalState(() => tempMode = null),
                    ),
                    ChoiceChip(
                      label: const Text('On-site'),
                      selected: tempMode == 'physical',
                      onSelected: (_) =>
                          setModalState(() => tempMode = 'physical'),
                    ),
                    ChoiceChip(
                      label: const Text('Remote'),
                      selected: tempMode == 'online',
                      onSelected: (_) =>
                          setModalState(() => tempMode = 'online'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  activeTrackColor: Ez.blue,
                  thumbColor: const WidgetStatePropertyAll(Colors.white),
                  title: Text(
                    'Urgent Surge Shifts Only',
                    style: EzText.body.copyWith(fontWeight: FontWeight.w600),
                  ),
                  value: tempUrgent,
                  onChanged: (v) => setModalState(() => tempUrgent = v),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton(
                    onPressed: () {
                      final parsedPay = double.tryParse(
                        minPayCtrl.text.replaceAll(',', '').trim(),
                      );
                      Navigator.pop(ctx);
                      setState(() {
                        _selectedCategory = tempCat;
                        _workMode = tempMode;
                        _urgentOnly = tempUrgent;
                        _mealsOnly = tempMeals;
                        _transportOnly = tempTransport;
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
      _mealsOnly ||
      _transportOnly ||
      _workMode != null ||
      (_minPay != null && _minPay! > 0);

  /// Same segmented List / Map control used in both Explore List and Explore Map.
  Widget _buildListMapToggle() {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Ez.bg,
        borderRadius: BorderRadius.circular(Ez.rTile),
        border: Border.all(color: Ez.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SegmentBtn(
            label: 'List',
            selected: !_showMap,
            onTap: () {
              if (_showMap) {
                HapticFeedback.selectionClick();
                setState(() => _showMap = false);
              }
            },
          ),
          _SegmentBtn(
            label: 'Map',
            selected: _showMap,
            onTap: () {
              if (!_showMap) {
                HapticFeedback.selectionClick();
                setState(() => _showMap = true);
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildTrailingAction() {
    if (widget.profile == null) {
      return FilledButton(
        onPressed: () => widget.onOpenAuth(signUp: false),
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 38),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Ez.rPill),
          ),
        ),
        child: const Text('Sign In', style: TextStyle(fontSize: 13)),
      );
    }
    return NotificationBellButton(
      unreadCount: widget.unreadNotifications,
      onTap: widget.onOpenNotifications ?? widget.onOpenProfile,
    );
  }

  Widget _buildSearchBar({bool compact = false}) {
    return TextField(
      controller: _searchCtrl,
      onSubmitted: (_) => _loadFeed(reset: true),
      onChanged: (v) {
        if (v.isEmpty) _loadFeed(reset: true);
      },
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: compact ? Ez.bg : Ez.surface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        hintText: compact ? 'Search shifts, roles...' : 'Search shifts, roles, venues...',
        prefixIcon: const Icon(Icons.search_rounded, color: Ez.ink2, size: 20),
        suffixIcon: IconButton(
          tooltip: 'Filters',
          icon: Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(
                Icons.tune_rounded,
                color: _hasAdvancedFilters ? Ez.blue : Ez.ink2,
                size: 20,
              ),
              if (_hasAdvancedFilters)
                const Positioned(
                  right: -2,
                  top: -2,
                  child: CircleAvatar(radius: 4, backgroundColor: Ez.blue),
                ),
            ],
          ),
          onPressed: _openFilterSheet,
        ),
      ),
    );
  }

  Widget _buildFadingRow({required Widget child}) {
    return ShaderMask(
      shaderCallback: (rect) => const LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [Colors.white, Colors.white, Colors.transparent],
        stops: [0.0, 0.90, 1.0],
      ).createShader(rect),
      blendMode: BlendMode.dstIn,
      child: child,
    );
  }

  Widget _buildRadiusRow() {
    return SizedBox(
      height: 36,
      child: _buildFadingRow(
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(right: 24),
          children: [
            for (final km in _radiusOptions) ...[
              _RadiusChip(
                label: km == null ? 'All' : '${km.round()} km',
                selected: _radiusKm == km,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _radiusKm = km);
                  _loadFeed(reset: true);
                },
              ),
              const SizedBox(width: 8),
            ],
            InkWell(
              onTap: _openLocationPicker,
              borderRadius: BorderRadius.circular(Ez.rPill),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: Ez.surface,
                  borderRadius: BorderRadius.circular(Ez.rPill),
                  border: Border.all(color: Ez.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _activeLocation.isGps
                          ? Icons.my_location_rounded
                          : Icons.location_on_outlined,
                      size: 14,
                      color: Ez.blue,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _activeLocation.label,
                      style: EzText.chip.copyWith(color: Ez.ink),
                    ),
                    const SizedBox(width: 2),
                    const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 15,
                      color: Ez.ink2,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryRow({bool floatingOnMap = false}) {
    return SizedBox(
      height: 38,
      child: _buildFadingRow(
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.only(
            left: floatingOnMap ? 12 : 0,
            right: 28,
          ),
          children: [
            if (floatingOnMap) ...[
              _CategoryFilterPill(
                label: _radiusKm == null ? 'All' : '${_radiusKm!.round()} km',
                icon: Icons.radar_rounded,
                selected: true,
                floating: true,
                onTap: () {
                  HapticFeedback.selectionClick();
                  final idx = _radiusOptions.indexOf(_radiusKm);
                  final next = _radiusOptions[(idx + 1) % _radiusOptions.length];
                  setState(() => _radiusKm = next);
                  _loadFeed(reset: true);
                },
              ),
              const SizedBox(width: 8),
            ],
            for (final cat in _categories) ...[
              _CategoryFilterPill(
                label: cat == 'Online' ? 'Remote' : cat,
                icon: EzCategoryStyle.of(cat).icon,
                selected: _selectedCategory == cat,
                floating: floatingOnMap,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _selectedCategory = _selectedCategory == cat ? 'All' : cat;
                  });
                  _loadFeed(reset: true);
                },
              ),
              const SizedBox(width: 8),
            ],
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
          HapticFeedback.heavyImpact();
          widget.onProfileChanged?.call();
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
              'Your employer will review and confirm your hours next.',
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
          HapticFeedback.heavyImpact();
          widget.onProfileChanged?.call();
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
            (a.isBooked ||
                a.isCheckInPending ||
                a.isCheckedIn ||
                a.isCheckOutPending) &&
            !a.isCompleted &&
            !a.isAbsent &&
            !a.isCancelled &&
            !(a.shift?.hasEnded == true && a.checkInAt == null))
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
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: Ez.hero,
        borderRadius: BorderRadius.circular(Ez.rHero),
        boxShadow: Ez.e2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Ez.glass,
              borderRadius: BorderRadius.circular(Ez.rPill),
            ),
            child: Text(
              'NEXT SHIFT',
              style: EzText.chip.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '${shift.title} · ${shift.city}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: EzText.cardTitle.copyWith(color: Colors.white, fontSize: 18),
          ),
          const SizedBox(height: 4),
          Text(
            '${Formatters.shortDate(shift.shiftDate)} · ${Formatters.cleanTimeText(shift.startTime)} – ${Formatters.cleanTimeText(shift.endTime)}',
            style: EzText.meta.copyWith(color: Colors.white),
          ),
          const SizedBox(height: 8),
          Text(
            Formatters.payWithRule(
              shift.payAmount +
                  (next.isStandbyReplacement ? next.surgeBonusAmount : 0),
              shift.payRateType,
              hourlyRate: shift.hourlyRate,
            ),
            style: EzText.title.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontFeatures: EzText.tabular,
            ),
          ),
          const SizedBox(height: Ez.s16),
          ShiftPathStepper.fromState(state, onGradient: true),
          const SizedBox(height: Ez.s12),
          ShiftHintLine(hint: state.hint, onGradient: true),
          const SizedBox(height: Ez.s16),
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

  Widget _buildMapTopOverlay() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          decoration: BoxDecoration(
            color: Ez.surface,
            borderRadius: BorderRadius.circular(Ez.rCard),
            boxShadow: Ez.e1,
            border: Border.all(color: Ez.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const EarnziLogo(iconSize: 28, fontSize: 18),
                  const Spacer(),
                  _buildListMapToggle(),
                  const SizedBox(width: 4),
                  _buildTrailingAction(),
                ],
              ),
              const SizedBox(height: 8),
              _buildSearchBar(compact: true),
            ],
          ),
        ),
        _buildCategoryRow(floatingOnMap: true),
      ],
    );
  }

  Widget _buildEmptyState() {
    final isFilteredAll = _radiusKm == null;
    final headline = isFilteredAll
        ? 'No open shifts right now'
        : 'No shifts within ${_radiusKm!.round()} km yet';
    final subtitle = isFilteredAll
        ? 'Check back soon or turn on Urgent Standby Alerts for new shifts.'
        : 'Expand to all of Sri Lanka or pick a category below.';

    return EzEmptyState(
      icon: Icons.location_searching_rounded,
      headline: headline,
      subtitle: subtitle,
      actionLabel: isFilteredAll ? 'Reset filters' : 'Show all of Sri Lanka',
      onAction: () {
        HapticFeedback.selectionClick();
        setState(() {
          _radiusKm = null;
          _selectedCategory = 'All';
          _mealsOnly = false;
          _transportOnly = false;
          _urgentOnly = false;
          _workMode = null;
          _minPay = null;
          _searchCtrl.clear();
        });
        _loadFeed(reset: true);
      },
      secondaryLabel: 'Alert me about urgent shifts',
      onSecondary: _enableUrgentAlertsFromEmptyState,
      fallback: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Browse by category',
            style: EzText.meta.copyWith(
              fontWeight: FontWeight.w700,
              color: Ez.ink,
            ),
          ),
          const SizedBox(height: 10),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 2.7,
            children: [
              for (final cat in ['Events', 'Cafe', 'Retail', 'Promotions'])
                InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _radiusKm = null;
                      _selectedCategory = cat;
                    });
                    _loadFeed(reset: true);
                  },
                  borderRadius: BorderRadius.circular(Ez.rTile),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: Ez.surface,
                      borderRadius: BorderRadius.circular(Ez.rTile),
                      border: Border.all(color: Ez.border),
                    ),
                    child: Row(
                      children: [
                        EzCategoryTile(category: cat, size: 34),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            cat,
                            style: EzText.meta.copyWith(
                              fontWeight: FontWeight.w700,
                              color: Ez.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildListBody() {
    if (_loading) {
      return const EzShiftSkeletonList(count: 3, showStepperDots: false);
    }
    if (_loadError != null && _shifts.isEmpty) {
      return EzErrorRetry(
        message: _loadError!,
        onRetry: () => _loadFeed(reset: true),
      );
    }

    final nextHero =
        widget.profile != null && widget.profile!.isWorker
            ? _buildNextShiftHeroCard()
            : null;

    return RefreshIndicator(
      color: Ez.blue,
      onRefresh: _refreshFeed,
      child: ListView(
        controller: _scrollCtrl,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          if (nextHero != null) nextHero,

          for (final inv in _invites)
            PrivateShiftInviteCard(
              invite: inv,
              busy: _busyPhase2Ids.contains(inv.id),
              onAccept: () => _respondInvite(inv, true),
              onDecline: () => _respondInvite(inv, false),
            ),

          for (final alert in _standbyAlerts)
            UrgentStandbyAlertCard(
              alert: alert,
              busy: _busyPhase2Ids.contains(alert.id),
              onRespond: () => _respondStandby(alert),
              onTapDetails: alert.shift != null
                  ? () => _openShiftDetails(alert.shift!)
                  : null,
            ),

          if (_shifts.isEmpty)
            _buildEmptyState()
          else ...[
            if (nextHero != null || _invites.isNotEmpty || _standbyAlerts.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 10),
                child: Text(
                  _radiusKm != null
                      ? '${_shifts.length} shift${_shifts.length == 1 ? '' : 's'} within ${_radiusKm!.round()} km'
                      : '${_shifts.length} open shift${_shifts.length == 1 ? '' : 's'}',
                  style: EzText.meta.copyWith(
                    fontWeight: FontWeight.w700,
                    color: Ez.ink2,
                  ),
                ),
              ),
            for (int i = 0; i < _shifts.length; i++) ...[
              ShiftCard(
                shift: _shifts[i],
                alreadyApplied: _appliedShiftIds.contains(_shifts[i].id),
                onTap: () => _openShiftDetails(_shifts[i]),
                onApply: () => _quickApply(_shifts[i]),
              ),
              if (i < _shifts.length - 1) const SizedBox(height: Ez.s12),
            ],
            if (_loadingMore)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Center(
                  child: CircularProgressIndicator(color: Ez.blue),
                ),
              ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_showMap) {
      return Scaffold(
        backgroundColor: Ez.bg,
        body: ShiftMapView(
          activeLocation: _activeLocation,
          shifts: _shifts,
          appliedShiftIds: _appliedShiftIds,
          radiusKm: _radiusKm,
          topOverlay: _buildMapTopOverlay(),
          onWidenRadius: _widenRadius,
          onLocateMe: _useCurrentLocation,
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
          onChatShift: _chatAboutShift,
        ),
      );
    }

    return Scaffold(
      backgroundColor: Ez.bg,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              color: Ez.surface,
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const EarnziLogo(iconSize: 30, fontSize: 19),
                      const Spacer(),
                      _buildListMapToggle(),
                      const SizedBox(width: 4),
                      _buildTrailingAction(),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: _buildSearchBar(),
                  ),
                  const SizedBox(height: 10),
                  _buildRadiusRow(),
                  const SizedBox(height: 8),
                  _buildCategoryRow(),
                ],
              ),
            ),

            if (_activeLocation.needsHomeTownPrompt && !_dismissedHomeBanner)
              Container(
                color: Ez.blueTint,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  children: [
                    const Icon(Icons.home_outlined, size: 18, color: Ez.blue),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Set your Home Town for accurate nearby shift distances.',
                        style: EzText.chip.copyWith(color: Ez.ink),
                      ),
                    ),
                    TextButton(
                      onPressed: _openLocationPicker,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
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

            const Divider(height: 1, color: Ez.border),
            Expanded(child: _buildListBody()),
          ],
        ),
      ),
    );
  }
}

class _SegmentBtn extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SegmentBtn({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: AnimatedContainer(
        duration: ezMotion(context, 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? Ez.blue : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          label,
          style: EzText.chip.copyWith(
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : Ez.ink2,
          ),
        ),
      ),
    );
  }
}

class _RadiusChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _RadiusChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Ez.rPill),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? Ez.blue : Ez.surface,
          borderRadius: BorderRadius.circular(Ez.rPill),
          border: Border.all(color: selected ? Ez.blue : Ez.border),
        ),
        child: Text(
          label,
          style: EzText.chip.copyWith(
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : Ez.ink,
          ),
        ),
      ),
    );
  }
}

class _CategoryFilterPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final bool floating;
  final VoidCallback onTap;

  const _CategoryFilterPill({
    required this.label,
    required this.icon,
    required this.selected,
    this.floating = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Ez.rPill),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? (floating ? Ez.blue : Ez.blueTint)
              : Ez.surface,
          borderRadius: BorderRadius.circular(Ez.rPill),
          border: Border.all(
            color: selected ? Ez.blue : Ez.border,
          ),
          boxShadow: floating ? Ez.e1 : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: selected
                  ? (floating ? Colors.white : Ez.blue)
                  : Ez.ink2,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: EzText.chip.copyWith(
                fontWeight: FontWeight.w600,
                color: selected
                    ? (floating ? Colors.white : Ez.blue)
                    : Ez.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

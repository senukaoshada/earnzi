class ShiftModel {
  final String id;
  final String employerId;
  final String employerName;
  final String? employerWhatsapp;
  final bool employerVerified;
  final String title;
  final String category;
  final String workMode; // 'physical' or 'online'
  final String bookingMode; // 'manual' or 'instant'
  final String visibilityMode; // 'public', 'favorites_first', 'private_favorites'
  final DateTime? publicReleaseAt;
  final bool autoReleaseUnconfirmed;
  final bool standbyActive;
  final double standbySurgeBonus;
  final String venueName;
  final String city;
  final String address;
  final String? mapUrl;
  final double? lat;
  final double? lng;
  final double? distanceKm;

  final DateTime shiftDate;
  final String startTime;
  final String endTime;
  final double durationHours;

  final String payRateType; // 'fixed' or 'hourly'
  final double payAmount;
  final double hourlyRate;

  final int slotsTotal;
  final int slotsFilled;
  final int appliedCount;
  final int pendingApplicantCount;

  final bool mealsIncluded;
  final bool transportAllowance;
  final bool instantPayout;
  final bool isUrgent;

  final String description;
  final String requirements;
  final String status; // pending_approval, open, filled, completed, cancelled, hidden

  const ShiftModel({
    required this.id,
    required this.employerId,
    this.employerName = 'Verified Partner',
    this.employerWhatsapp,
    this.employerVerified = false,
    required this.title,
    required this.category,
    this.workMode = 'physical',
    this.bookingMode = 'manual',
    this.visibilityMode = 'public',
    this.publicReleaseAt,
    this.autoReleaseUnconfirmed = false,
    this.standbyActive = false,
    this.standbySurgeBonus = 0,
    required this.venueName,
    required this.city,
    this.address = '',
    this.mapUrl,
    this.lat,
    this.lng,
    this.distanceKm,
    required this.shiftDate,
    required this.startTime,
    required this.endTime,
    this.durationHours = 5.0,
    this.payRateType = 'fixed',
    required this.payAmount,
    required this.hourlyRate,
    this.slotsTotal = 1,
    this.slotsFilled = 0,
    this.appliedCount = 0,
    this.pendingApplicantCount = 0,
    this.mealsIncluded = false,
    this.transportAllowance = false,
    this.instantPayout = false,
    this.isUrgent = false,
    this.description = '',
    this.requirements = '',
    this.status = 'open',
  });

  double get fillProgress =>
      slotsTotal <= 0 ? 0 : (slotsFilled / slotsTotal).clamp(0.0, 1.0);

  int get slotsRemaining => (slotsTotal - slotsFilled).clamp(0, slotsTotal);
  bool get isFull => status == 'filled' || slotsRemaining <= 0;
  bool get isLowSlots => !isFull && slotsRemaining <= 2;
  bool get hasCoordinates => lat != null && lng != null;
  bool get isInstantBook => bookingMode.toLowerCase() == 'instant';
  bool get isFavoritesFirst => visibilityMode == 'favorites_first';
  bool get isPrivateFavorites => visibilityMode == 'private_favorites';
  bool get isPublicVisibility =>
      visibilityMode == 'public' ||
      (isFavoritesFirst &&
          publicReleaseAt != null &&
          DateTime.now().isAfter(publicReleaseAt!));
  bool get isInFavoritesWindow =>
      isFavoritesFirst &&
      publicReleaseAt != null &&
      DateTime.now().isBefore(publicReleaseAt!);

  String get favoritesWindowRemainingLabel {
    if (!isInFavoritesWindow || publicReleaseAt == null) return '';
    final diff = publicReleaseAt!.difference(DateTime.now());
    if (diff.inMinutes <= 0) return 'Opening to public';
    if (diff.inHours >= 1) {
      final mins = diff.inMinutes % 60;
      return mins > 0
          ? 'Public in ${diff.inHours}h ${mins}m'
          : 'Public in ${diff.inHours}h';
    }
    return 'Public in ${diff.inMinutes}m';
  }

  /// Best-effort local DateTime for shift start (used for T-3h/T-2h/T-1h & 12h rules).
  DateTime? get startDateTime {
    final cleaned = startTime.trim().toUpperCase();
    final match = RegExp(r'^(\d{1,2}):(\d{2})(?:\s*(AM|PM))?$').firstMatch(cleaned);
    if (match == null) return null;
    int hour = int.tryParse(match.group(1)!) ?? 0;
    final minute = int.tryParse(match.group(2)!) ?? 0;
    final period = match.group(3);
    if (period == 'PM' && hour < 12) hour += 12;
    if (period == 'AM' && hour == 12) hour = 0;
    return DateTime(
      shiftDate.year,
      shiftDate.month,
      shiftDate.day,
      hour,
      minute,
    );
  }

  /// Wall-clock time (on the shift date) for a text like '05:00 PM'.
  DateTime? _clockOnShiftDate(String raw) {
    final cleaned = raw.trim().toUpperCase();
    final match = RegExp(r'^(\d{1,2}):(\d{2})(?:\s*(AM|PM))?$').firstMatch(cleaned);
    if (match == null) return null;
    int hour = int.tryParse(match.group(1)!) ?? 0;
    final minute = int.tryParse(match.group(2)!) ?? 0;
    final period = match.group(3);
    if (period == 'PM' && hour < 12) hour += 12;
    if (period == 'AM' && hour == 12) hour = 0;
    return DateTime(shiftDate.year, shiftDate.month, shiftDate.day, hour, minute);
  }

  /// Best-effort local shift end (handles overnight shifts). Display hint only:
  /// the backend (`expire_ended_shifts` + guards) is the source of truth.
  DateTime? get endDateTime {
    final end = _clockOnShiftDate(endTime);
    if (end == null) return null;
    final start = startDateTime;
    if (start != null && !end.isAfter(start)) {
      return end.add(const Duration(days: 1));
    }
    return end;
  }

  bool get hasEnded {
    final end = endDateTime;
    return end != null && DateTime.now().isAfter(end);
  }

  /// Past = retired by the server, or already over by the clock.
  bool get isPastShift =>
      status == 'completed' ||
      status == 'cancelled' ||
      status == 'hidden' ||
      hasEnded;

  int? get minutesUntilStart {
    final start = startDateTime;
    if (start == null) return null;
    return start.difference(DateTime.now()).inMinutes;
  }

  bool get isWithin3HoursOfStart {
    final mins = minutesUntilStart;
    return mins != null && mins <= 180 && mins > 0;
  }

  bool get isWithin2HoursOfStart {
    final mins = minutesUntilStart;
    return mins != null && mins <= 120 && mins > 0;
  }

  bool get isWithin1HourOfStart {
    final mins = minutesUntilStart;
    return mins != null && mins <= 60 && mins > -30;
  }

  String get timeUntilStartLabel {
    final mins = minutesUntilStart;
    if (mins == null) return startTime;
    if (mins <= 0) return 'Starting now';
    if (mins < 60) return 'Starts in $mins min';
    final h = mins ~/ 60;
    final m = mins % 60;
    if (m == 0) return 'Starts in ${h}h';
    return 'Starts in ${h}h ${m}m';
  }

  /// True if cancelling an accepted booking right now would be within 12 hours of shift start.
  bool get isWithin12HoursOfStart {
    final start = startDateTime;
    if (start == null) return false;
    return start.difference(DateTime.now()).inMinutes < 12 * 60;
  }

  String get payTypeLabel {
    if (payRateType == 'hourly') return '/hr';
    if (payRateType == 'daily') return '/day';
    return '/shift';
  }

  ShiftModel copyWith({
    int? slotsFilled,
    int? slotsTotal,
    int? appliedCount,
    int? pendingApplicantCount,
    String? status,
    double? distanceKm,
    String? visibilityMode,
    DateTime? publicReleaseAt,
    bool clearPublicReleaseAt = false,
    bool? autoReleaseUnconfirmed,
    bool? standbyActive,
    double? standbySurgeBonus,
    bool? isUrgent,
  }) {
    return ShiftModel(
      id: id,
      employerId: employerId,
      employerName: employerName,
      employerWhatsapp: employerWhatsapp,
      employerVerified: employerVerified,
      title: title,
      category: category,
      workMode: workMode,
      bookingMode: bookingMode,
      visibilityMode: visibilityMode ?? this.visibilityMode,
      publicReleaseAt: clearPublicReleaseAt
          ? null
          : (publicReleaseAt ?? this.publicReleaseAt),
      autoReleaseUnconfirmed:
          autoReleaseUnconfirmed ?? this.autoReleaseUnconfirmed,
      standbyActive: standbyActive ?? this.standbyActive,
      standbySurgeBonus: standbySurgeBonus ?? this.standbySurgeBonus,
      venueName: venueName,
      city: city,
      address: address,
      mapUrl: mapUrl,
      lat: lat,
      lng: lng,
      distanceKm: distanceKm ?? this.distanceKm,
      shiftDate: shiftDate,
      startTime: startTime,
      endTime: endTime,
      durationHours: durationHours,
      payRateType: payRateType,
      payAmount: payAmount,
      hourlyRate: hourlyRate,
      slotsTotal: slotsTotal ?? this.slotsTotal,
      slotsFilled: slotsFilled ?? this.slotsFilled,
      appliedCount: appliedCount ?? this.appliedCount,
      pendingApplicantCount:
          pendingApplicantCount ?? this.pendingApplicantCount,
      mealsIncluded: mealsIncluded,
      transportAllowance: transportAllowance,
      instantPayout: instantPayout,
      isUrgent: isUrgent ?? this.isUrgent,
      description: description,
      requirements: requirements,
      status: status ?? this.status,
    );
  }

  factory ShiftModel.fromMap(Map<String, dynamic> map) {
    final emp = map['employer'] is Map<String, dynamic>
        ? map['employer'] as Map<String, dynamic>
        : null;

    int appliedCount = (map['applied_count'] as num?)?.toInt() ?? 0;
    int pendingCount = (map['pending_applicant_count'] as num?)?.toInt() ?? 0;
    if (map['applications'] is List) {
      final apps = map['applications'] as List;
      int totalActive = 0;
      int pending = 0;
      for (final item in apps) {
        final st = (item is Map ? item['status'] : null)?.toString() ?? '';
        if (st == 'pending') {
          pending++;
          totalActive++;
        } else if (st == 'accepted' || st == 'completed') {
          totalActive++;
        }
      }
      appliedCount = totalActive;
      pendingCount = pending;
    }

    return ShiftModel(
      id: (map['id'] ?? '').toString(),
      employerId: (map['employer_id'] ?? '').toString(),
      employerName: (emp?['business_name'] ??
              emp?['full_name'] ??
              map['employer_name'] ??
              'EarnZI Partner')
          .toString(),
      employerWhatsapp: (emp?['whatsapp'] ?? emp?['phone'] ?? map['employer_whatsapp'])?.toString(),
      employerVerified: emp?['is_verified'] == true || map['employer_verified'] == true,
      title: (map['title'] ?? '').toString(),
      category: (map['category'] ?? 'Events').toString(),
      workMode: (map['work_mode'] ?? 'physical').toString(),
      bookingMode: (map['booking_mode'] ?? 'manual').toString(),
      visibilityMode: (map['visibility_mode'] ?? 'public').toString(),
      publicReleaseAt: map['public_release_at'] != null
          ? DateTime.tryParse(map['public_release_at'].toString())?.toLocal()
          : null,
      autoReleaseUnconfirmed: map['auto_release_unconfirmed'] == true,
      standbyActive: map['standby_active'] == true,
      standbySurgeBonus:
          (map['standby_surge_bonus'] as num?)?.toDouble() ?? 0,
      venueName: (map['venue_name'] ?? '').toString(),
      city: (map['city'] ?? 'Colombo').toString(),
      address: (map['address'] ?? '').toString(),
      mapUrl: map['map_url']?.toString(),
      lat: (map['lat'] as num?)?.toDouble(),
      lng: (map['lng'] as num?)?.toDouble(),
      distanceKm: (map['distance_km'] as num?)?.toDouble(),
      shiftDate: DateTime.tryParse((map['shift_date'] ?? '').toString()) ??
          DateTime.now(),
      startTime: (map['start_time'] ?? '09:00 AM').toString(),
      endTime: (map['end_time'] ?? '05:00 PM').toString(),
      durationHours: (map['duration_hours'] as num?)?.toDouble() ?? 5.0,
      payRateType: (map['pay_rate_type'] ?? 'fixed').toString(),
      payAmount: (map['pay_amount'] as num?)?.toDouble() ?? 0,
      hourlyRate: (map['hourly_rate'] as num?)?.toDouble() ?? 0,
      slotsTotal: (map['slots_total'] as num?)?.toInt() ?? 1,
      slotsFilled: (map['slots_filled'] as num?)?.toInt() ?? 0,
      appliedCount: appliedCount,
      pendingApplicantCount: pendingCount,
      mealsIncluded: map['meals_included'] == true,
      transportAllowance: map['transport_allowance'] == true,
      instantPayout: map['instant_payout'] == true,
      isUrgent: map['is_urgent'] == true,
      description: (map['description'] ?? '').toString(),
      requirements: (map['requirements'] ?? '').toString(),
      status: (map['status'] ?? 'open').toString(),
    );
  }
}

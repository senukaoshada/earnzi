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

  /// Best-effort local DateTime for shift start (used for 12-hour cancellation warning).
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
      isUrgent: isUrgent,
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

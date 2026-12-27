class UserProfile {
  final String id;
  final String fullName;
  final String email;
  final String phone;
  final String whatsapp;
  final String city;
  final int? homeTownId;
  final double? homeLat;
  final double? homeLng;
  final String role; // 'worker', 'employer', 'admin'
  final String bio;
  final String experienceSummary;
  final List<String> skills;
  final List<String> languages;
  final bool hasBike;
  final bool hasLicense;
  final List<String> availability;
  final bool onboardingCompleted;
  final String? avatarUrl;

  final bool isUniStudent;
  final String? universityName;

  final String? employerType; // 'business' or 'individual'
  final String? businessName;

  final String verificationStatus; // unverified, pending, approved, rejected
  final bool isVerified;
  final String? verificationNote;
  final String? nicFrontKey;
  final String? nicBackKey;
  final String? studentIdKey;
  final String? brDocKey;

  final int reliabilityScore;
  final String workerTier; // 'bronze', 'silver', 'gold', 'pro'
  final int onTimeStreak;
  final int bestStreak;
  final int tierShiftsCompleted;
  final int uniqueEmployersCompleted;
  final double? workerDistanceKm;
  final double ratingAvg;
  final int reviewCount;
  final int shiftsCompleted;
  final double totalEarned;
  final DateTime createdAt;

  // Optional Bank Details for direct Bank Transfer payouts
  final String? bankName;
  final String? bankBranch;
  final String? bankAccountNumber;
  final String? bankAccountHolder;

  // Phase 2: Standby Alerts Opt-In & Employer Favorite Crew metadata
  final bool standbyAlertsEnabled;
  final bool isFavorite;
  final int shiftsWithEmployer;
  final String? lastApplicationId;
  final String? lastShiftId;
  final String? lastShiftTitle;

  const UserProfile({
    required this.id,
    required this.fullName,
    required this.email,
    this.phone = '',
    this.whatsapp = '',
    this.city = 'Colombo',
    this.homeTownId,
    this.homeLat,
    this.homeLng,
    this.role = 'worker',
    this.bio = '',
    this.experienceSummary = '',
    this.skills = const [],
    this.languages = const [],
    this.hasBike = false,
    this.hasLicense = false,
    this.availability = const [],
    this.onboardingCompleted = false,
    this.avatarUrl,
    this.isUniStudent = false,
    this.universityName,
    this.employerType,
    this.businessName,
    this.verificationStatus = 'unverified',
    this.isVerified = false,
    this.verificationNote,
    this.nicFrontKey,
    this.nicBackKey,
    this.studentIdKey,
    this.brDocKey,
    this.reliabilityScore = 100,
    this.workerTier = 'bronze',
    this.onTimeStreak = 0,
    this.bestStreak = 0,
    this.tierShiftsCompleted = 0,
    this.uniqueEmployersCompleted = 0,
    this.workerDistanceKm,
    this.ratingAvg = 5.0,
    this.reviewCount = 0,
    this.shiftsCompleted = 0,
    this.totalEarned = 0,
    required this.createdAt,
    this.bankName,
    this.bankBranch,
    this.bankAccountNumber,
    this.bankAccountHolder,
    this.standbyAlertsEnabled = false,
    this.isFavorite = false,
    this.shiftsWithEmployer = 0,
    this.lastApplicationId,
    this.lastShiftId,
    this.lastShiftTitle,
  });

  bool get isEmployer => role == 'employer';
  bool get isAdmin => role == 'admin';
  bool get isWorker => !isEmployer && !isAdmin;
  bool get hasSavedHomeCoords => homeLat != null && homeLng != null;
  bool get hasAvatar => avatarUrl != null && avatarUrl!.trim().isNotEmpty;
  bool get hasNicSubmitted => isVerified || verificationStatus == 'pending';
  bool get kycVerified => isVerified; // Clean hook for future KYC Verified badge
  bool get hasBankDetails =>
      (bankName != null && bankName!.trim().isNotEmpty) &&
      (bankAccountNumber != null && bankAccountNumber!.trim().isNotEmpty);

  // Feature 1.5 & 2.2 Trust & Tier Helpers
  String get normalizedTier {
    final t = workerTier.toLowerCase().trim();
    if (t == 'pro' || t == 'gold' || t == 'silver' || t == 'bronze') return t;
    return 'bronze';
  }

  /// Workers show a "New" badge until they complete 3 shifts.
  bool get isNewWorker => shiftsCompleted < 3;

  /// Instant Book is strictly unlocked for Gold and Pro workers ONLY.
  bool get canInstantBook =>
      normalizedTier == 'gold' || normalizedTier == 'pro';

  /// Silver ("Reliable"), Gold, and Pro workers.
  bool get isReliableTier =>
      normalizedTier == 'silver' ||
      normalizedTier == 'gold' ||
      normalizedTier == 'pro';

  int get effectiveTierShifts =>
      tierShiftsCompleted > 0 ? tierShiftsCompleted : shiftsCompleted;

  String get displayTierLabel {
    switch (normalizedTier) {
      case 'pro':
        return 'Pro';
      case 'gold':
        return 'Gold';
      case 'silver':
        return 'Silver';
      default:
        return isNewWorker ? 'New' : 'Bronze';
    }
  }

  /// Priority rank for Employer Applicant sorting:
  /// 1 = Pro, 2 = Gold, 3 = All others (Silver, Bronze, New -> FCFS).
  int get applicantSortRank {
    if (normalizedTier == 'pro') return 1;
    if (normalizedTier == 'gold') return 2;
    return 3;
  }

  String get maskedAccountNumber {
    final acc = bankAccountNumber?.trim() ?? '';
    if (acc.isEmpty) return '';
    if (acc.length <= 4) return acc;
    return '•••• ${acc.substring(acc.length - 4)}';
  }

  String get formattedBankDetailsForCopy {
    final lines = <String>[];
    if (bankAccountHolder != null && bankAccountHolder!.trim().isNotEmpty) {
      lines.add('Account Holder: ${bankAccountHolder!.trim()}');
    } else if (fullName.trim().isNotEmpty) {
      lines.add('Account Holder: ${fullName.trim()}');
    }
    if (bankName != null && bankName!.trim().isNotEmpty) {
      lines.add('Bank: ${bankName!.trim()}');
    }
    if (bankBranch != null && bankBranch!.trim().isNotEmpty) {
      lines.add('Branch: ${bankBranch!.trim()}');
    }
    if (bankAccountNumber != null && bankAccountNumber!.trim().isNotEmpty) {
      lines.add('Account No: ${bankAccountNumber!.trim()}');
    }
    return lines.join('\n');
  }

  /// Base completed onboarding = 70%, Profile Photo = +15%, NIC Verified/Pending = +15%.
  int get completionPercent {
    int score = onboardingCompleted ? 70 : 30;
    if (hasAvatar) score += 15;
    if (hasNicSubmitted) score += 15;
    return score.clamp(0, 100);
  }

  /// Compact list of quick badges for Profile & Employer Applicant cards.
  List<String> get quickBadges {
    final badges = <String>[];
    if (hasBike) badges.add('Has Bike');
    if (hasLicense) badges.add('Has License');
    badges.addAll(languages);
    badges.addAll(availability);
    return badges;
  }

  static List<String> _parseStringList(dynamic raw) {
    if (raw is List) {
      return raw
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return const [];
  }

  factory UserProfile.fromMap(Map<String, dynamic> map) {
    final role = (map['role'] ?? 'worker').toString();
    final fullName = (map['full_name'] ?? '').toString();
    final phone = (map['phone'] ?? '').toString();
    final whatsapp =
        (map['whatsapp'] ?? map['contact_whatsapp'] ?? map['phone'] ?? '')
            .toString();

    final bool onboarded = map['onboarding_completed'] is bool
        ? map['onboarding_completed'] as bool
        : (role != 'worker' ||
            (fullName.trim().isNotEmpty && phone.trim().isNotEmpty));

    return UserProfile(
      id: (map['id'] ?? map['worker_id'] ?? '').toString(),
      fullName: fullName.isEmpty ? 'EarnZI User' : fullName,
      email: (map['email'] ?? '').toString(),
      phone: phone,
      whatsapp: whatsapp,
      city: (map['city'] ?? 'Colombo').toString(),
      homeTownId: (map['home_town_id'] as num?)?.toInt(),
      homeLat: (map['home_lat'] as num?)?.toDouble(),
      homeLng: (map['home_lng'] as num?)?.toDouble(),
      role: role,
      bio: (map['bio'] ?? '').toString(),
      experienceSummary: (map['experience_summary'] ?? '').toString(),
      skills: _parseStringList(map['skills']),
      languages: _parseStringList(map['languages']),
      hasBike: map['has_bike'] == true,
      hasLicense: map['has_license'] == true,
      availability: _parseStringList(map['availability']),
      onboardingCompleted: onboarded,
      avatarUrl: map['avatar_url']?.toString(),
      isUniStudent: map['is_uni_student'] == true,
      universityName: map['university_name']?.toString(),
      employerType: map['employer_type']?.toString(),
      businessName: map['business_name']?.toString(),
      verificationStatus:
          (map['verification_status'] ?? 'unverified').toString(),
      isVerified: map['is_verified'] == true,
      verificationNote: map['verification_note']?.toString(),
      nicFrontKey: map['nic_front_key']?.toString(),
      nicBackKey: map['nic_back_key']?.toString(),
      studentIdKey: map['student_id_key']?.toString(),
      brDocKey: map['br_doc_key']?.toString(),
      reliabilityScore: (map['reliability_score'] as num?)?.toInt() ?? 100,
      workerTier: (map['worker_tier'] ?? 'bronze').toString(),
      onTimeStreak: (map['on_time_streak'] as num?)?.toInt() ?? 0,
      bestStreak: (map['best_streak'] as num?)?.toInt() ?? 0,
      tierShiftsCompleted:
          (map['tier_shifts_completed'] as num?)?.toInt() ??
              (map['shifts_completed'] as num?)?.toInt() ??
              0,
      uniqueEmployersCompleted:
          (map['unique_employers_completed'] as num?)?.toInt() ?? 0,
      workerDistanceKm: (map['worker_distance_km'] as num?)?.toDouble(),
      ratingAvg: (map['rating_avg'] as num?)?.toDouble() ?? 5.0,
      reviewCount: (map['review_count'] as num?)?.toInt() ?? 0,
      shiftsCompleted: (map['shifts_completed'] as num?)?.toInt() ?? 0,
      totalEarned: (map['total_earned'] as num?)?.toDouble() ?? 0,
      createdAt:
          DateTime.tryParse((map['created_at'] ?? '').toString())?.toLocal() ??
              DateTime.now(),
      bankName: map['bank_name']?.toString(),
      bankBranch: map['bank_branch']?.toString(),
      bankAccountNumber: map['bank_account_number']?.toString(),
      bankAccountHolder: map['bank_account_holder']?.toString(),
      standbyAlertsEnabled: map['standby_alerts_enabled'] == true,
      isFavorite: map['is_favorite'] == true,
      shiftsWithEmployer: (map['shifts_with_employer'] as num?)?.toInt() ?? 0,
      lastApplicationId: map['last_application_id']?.toString(),
      lastShiftId: map['last_shift_id']?.toString(),
      lastShiftTitle: map['last_shift_title']?.toString(),
    );
  }

  UserProfile copyWith({
    String? fullName,
    String? phone,
    String? whatsapp,
    String? city,
    int? homeTownId,
    double? homeLat,
    double? homeLng,
    String? role,
    String? bio,
    String? experienceSummary,
    List<String>? skills,
    List<String>? languages,
    bool? hasBike,
    bool? hasLicense,
    List<String>? availability,
    bool? onboardingCompleted,
    String? avatarUrl,
    bool? isUniStudent,
    String? universityName,
    String? employerType,
    String? businessName,
    String? verificationStatus,
    bool? isVerified,
    String? nicFrontKey,
    String? nicBackKey,
    String? studentIdKey,
    String? brDocKey,
    int? reliabilityScore,
    String? workerTier,
    int? onTimeStreak,
    int? bestStreak,
    int? tierShiftsCompleted,
    int? uniqueEmployersCompleted,
    double? workerDistanceKm,
    String? bankName,
    String? bankBranch,
    String? bankAccountNumber,
    String? bankAccountHolder,
    bool clearBankDetails = false,
    bool? standbyAlertsEnabled,
    bool? isFavorite,
    int? shiftsWithEmployer,
    String? lastApplicationId,
    String? lastShiftId,
    String? lastShiftTitle,
  }) {
    return UserProfile(
      id: id,
      fullName: fullName ?? this.fullName,
      email: email,
      phone: phone ?? this.phone,
      whatsapp: whatsapp ?? this.whatsapp,
      city: city ?? this.city,
      homeTownId: homeTownId ?? this.homeTownId,
      homeLat: homeLat ?? this.homeLat,
      homeLng: homeLng ?? this.homeLng,
      role: role ?? this.role,
      bio: bio ?? this.bio,
      experienceSummary: experienceSummary ?? this.experienceSummary,
      skills: skills ?? this.skills,
      languages: languages ?? this.languages,
      hasBike: hasBike ?? this.hasBike,
      hasLicense: hasLicense ?? this.hasLicense,
      availability: availability ?? this.availability,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      isUniStudent: isUniStudent ?? this.isUniStudent,
      universityName: universityName ?? this.universityName,
      employerType: employerType ?? this.employerType,
      businessName: businessName ?? this.businessName,
      verificationStatus: verificationStatus ?? this.verificationStatus,
      isVerified: isVerified ?? this.isVerified,
      verificationNote: verificationNote,
      nicFrontKey: nicFrontKey ?? this.nicFrontKey,
      nicBackKey: nicBackKey ?? this.nicBackKey,
      studentIdKey: studentIdKey ?? this.studentIdKey,
      brDocKey: brDocKey ?? this.brDocKey,
      reliabilityScore: reliabilityScore ?? this.reliabilityScore,
      workerTier: workerTier ?? this.workerTier,
      onTimeStreak: onTimeStreak ?? this.onTimeStreak,
      bestStreak: bestStreak ?? this.bestStreak,
      tierShiftsCompleted: tierShiftsCompleted ?? this.tierShiftsCompleted,
      uniqueEmployersCompleted:
          uniqueEmployersCompleted ?? this.uniqueEmployersCompleted,
      workerDistanceKm: workerDistanceKm ?? this.workerDistanceKm,
      ratingAvg: ratingAvg,
      reviewCount: reviewCount,
      shiftsCompleted: shiftsCompleted,
      totalEarned: totalEarned,
      createdAt: createdAt,
      bankName: clearBankDetails ? null : (bankName ?? this.bankName),
      bankBranch: clearBankDetails ? null : (bankBranch ?? this.bankBranch),
      bankAccountNumber: clearBankDetails
          ? null
          : (bankAccountNumber ?? this.bankAccountNumber),
      bankAccountHolder: clearBankDetails
          ? null
          : (bankAccountHolder ?? this.bankAccountHolder),
      standbyAlertsEnabled:
          standbyAlertsEnabled ?? this.standbyAlertsEnabled,
      isFavorite: isFavorite ?? this.isFavorite,
      shiftsWithEmployer: shiftsWithEmployer ?? this.shiftsWithEmployer,
      lastApplicationId: lastApplicationId ?? this.lastApplicationId,
      lastShiftId: lastShiftId ?? this.lastShiftId,
      lastShiftTitle: lastShiftTitle ?? this.lastShiftTitle,
    );
  }
}

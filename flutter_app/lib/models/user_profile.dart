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
  final double ratingAvg;
  final int reviewCount;
  final int shiftsCompleted;
  final double totalEarned;
  final DateTime createdAt;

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
    this.ratingAvg = 5.0,
    this.reviewCount = 0,
    this.shiftsCompleted = 0,
    this.totalEarned = 0,
    required this.createdAt,
  });

  bool get isEmployer => role == 'employer';
  bool get isAdmin => role == 'admin';
  bool get hasSavedHomeCoords => homeLat != null && homeLng != null;

  factory UserProfile.fromMap(Map<String, dynamic> map) {
    final rawSkills = map['skills'];
    final List<String> parsedSkills = rawSkills is List
        ? rawSkills.map((e) => e.toString()).toList()
        : const [];

    return UserProfile(
      id: (map['id'] ?? '').toString(),
      fullName: (map['full_name'] ?? 'EarnZI User').toString(),
      email: (map['email'] ?? '').toString(),
      phone: (map['phone'] ?? '').toString(),
      whatsapp: (map['whatsapp'] ?? map['phone'] ?? '').toString(),
      city: (map['city'] ?? 'Colombo').toString(),
      homeTownId: (map['home_town_id'] as num?)?.toInt(),
      homeLat: (map['home_lat'] as num?)?.toDouble(),
      homeLng: (map['home_lng'] as num?)?.toDouble(),
      role: (map['role'] ?? 'worker').toString(),
      bio: (map['bio'] ?? '').toString(),
      experienceSummary: (map['experience_summary'] ?? '').toString(),
      skills: parsedSkills,
      avatarUrl: map['avatar_url']?.toString(),
      isUniStudent: map['is_uni_student'] == true,
      universityName: map['university_name']?.toString(),
      employerType: map['employer_type']?.toString(),
      businessName: map['business_name']?.toString(),
      verificationStatus: (map['verification_status'] ?? 'unverified').toString(),
      isVerified: map['is_verified'] == true,
      verificationNote: map['verification_note']?.toString(),
      nicFrontKey: map['nic_front_key']?.toString(),
      nicBackKey: map['nic_back_key']?.toString(),
      studentIdKey: map['student_id_key']?.toString(),
      brDocKey: map['br_doc_key']?.toString(),
      reliabilityScore: (map['reliability_score'] as num?)?.toInt() ?? 100,
      ratingAvg: (map['rating_avg'] as num?)?.toDouble() ?? 5.0,
      reviewCount: (map['review_count'] as num?)?.toInt() ?? 0,
      shiftsCompleted: (map['shifts_completed'] as num?)?.toInt() ?? 0,
      totalEarned: (map['total_earned'] as num?)?.toDouble() ?? 0,
      createdAt: DateTime.tryParse((map['created_at'] ?? '').toString()) ??
          DateTime.now(),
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
      skills: skills,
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
      reliabilityScore: reliabilityScore,
      ratingAvg: ratingAvg,
      reviewCount: reviewCount,
      shiftsCompleted: shiftsCompleted,
      totalEarned: totalEarned,
      createdAt: createdAt,
    );
  }
}

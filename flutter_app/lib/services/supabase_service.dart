import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/app_config.dart';
import '../models/application_model.dart';
import '../models/earning_model.dart';
import '../models/earning_trust_info.dart';
import '../models/notification_model.dart';
import '../models/reliability_event_model.dart';
import '../models/shift_invite_model.dart';
import '../models/shift_message_model.dart';
import '../models/shift_model.dart';
import '../models/standby_alert_model.dart';
import '../models/town_model.dart';
import '../models/user_profile.dart';
import 'active_chat_tracker.dart';
import 'location_service.dart';
import 'notification_service.dart';
import 'pending_shift_service.dart';

/// Unified data service: uses live Supabase when configured,
/// and provides a full interactive Demo Mode if Supabase keys aren't set yet.
class EarnziService {
  EarnziService._();
  static final EarnziService instance = EarnziService._();

  bool get isLive => AppConfig.isSupabaseConfigured;

  SupabaseClient get _db => Supabase.instance.client;

  // Demo mode local state
  UserProfile? _demoUser;
  List<SriLankaTown>? _cachedTowns;
  final List<ShiftModel> _demoShifts = _seedDemoShifts();
  final List<ApplicationModel> _demoApplications = _seedDemoApplications();
  final List<EarningModel> _demoEarnings = _seedDemoEarnings();
  final List<AppNotification> _demoNotifications = [];
  final List<ShiftMessage> _demoMessages = [];
  final List<ShiftInviteModel> _demoInvites = [];
  final List<StandbyAlertModel> _demoStandbyAlerts = [];
  final Set<String> _demoSavedIds = {};
  final Set<String> _demoFavoriteWorkerIds = {'worker-demo-1', 'worker-demo-2'};
  int _channelSeq = 0;

  String _nextChannelName(String prefix) =>
      '$prefix-${DateTime.now().millisecondsSinceEpoch}-${++_channelSeq}';

  // --------------------------------------------------------------------------
  // AUTH & PROFILE
  // --------------------------------------------------------------------------
  bool get isLoggedIn {
    if (!isLive) return _demoUser != null;
    return _db.auth.currentUser != null;
  }

  String? get currentUserId {
    if (!isLive) return _demoUser?.id;
    return _db.auth.currentUser?.id;
  }

  String? get accessToken {
    if (!isLive) return null;
    return _db.auth.currentSession?.accessToken;
  }

  Future<UserProfile?> getCurrentProfile() async {
    if (!isLive) return _demoUser;
    final user = _db.auth.currentUser;
    if (user == null) return null;
    final data =
        await _db.from('profiles').select().eq('id', user.id).maybeSingle();
    if (data == null) return null;
    return UserProfile.fromMap(data);
  }

  Future<UserProfile> signIn({
    required String email,
    required String password,
    String demoRole = 'worker',
  }) async {
    if (!isLive) {
      _demoUser = _makeDemoUser(email: email, role: demoRole);
      return _demoUser!;
    }
    await _db.auth.signInWithPassword(email: email.trim(), password: password);
    final profile = await getCurrentProfile();
    if (profile == null) {
      throw Exception('Profile not found. Please contact EarnZI support.');
    }
    return profile;
  }

  Future<UserProfile> signUpWorkerQuick({
    required String email,
    required String password,
  }) async {
    if (!isLive) {
      _demoUser = _makeDemoUser(
        email: email,
        role: 'worker',
        fullName: '',
        phone: '',
        city: 'Colombo',
        isUniStudent: false,
        universityName: null,
        onboardingCompleted: false,
        skills: const [],
      );
      return _demoUser!;
    }

    final res = await _db.auth.signUp(
      email: email.trim(),
      password: password,
      data: const {'role': 'worker'},
    );

    if (res.session == null) {
      throw Exception(
        'Account created! Please check your email inbox to confirm your account, then sign in.',
      );
    }

    UserProfile? profile = await getCurrentProfile();
    if (profile == null) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      profile = await getCurrentProfile();
    }
    if (profile != null) return profile;
    throw Exception(
      'Your account was created, but we could not load your profile yet. Please sign in again.',
    );
  }

  Future<UserProfile?> signInWithGoogle() async {
    if (!isLive) {
      _demoUser = _makeDemoUser(
        email: 'student.worker@gmail.com',
        role: 'worker',
        fullName: 'Kasun Perera',
        phone: '',
        city: 'Colombo',
        isUniStudent: false,
        universityName: null,
        onboardingCompleted: false,
        skills: const [],
      );
      return _demoUser;
    }

    final webRedirect = kIsWeb
        ? '${Uri.base.origin}${Uri.base.path}'
        : AppConfig.oauthMobileRedirectUrl;

    await _db.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: webRedirect,
      authScreenLaunchMode: kIsWeb
          ? LaunchMode.platformDefault
          : LaunchMode.externalApplication,
    );
    return null;
  }

  Future<void> completeWorkerOnboarding({
    required String fullName,
    required String phone,
    required SriLankaTown homeTown,
    required List<String> skills,
    List<String> languages = const [],
    bool hasBike = false,
    bool hasLicense = false,
    List<String> availability = const [],
    String? avatarUrl,
    bool isUniStudent = false,
  }) async {
    final fields = <String, dynamic>{
      'full_name': fullName.trim(),
      'phone': phone.trim(),
      'whatsapp': phone.trim(),
      'city': homeTown.nameEn,
      'home_town_id': homeTown.id > 0 ? homeTown.id : null,
      'home_lat': homeTown.lat,
      'home_lng': homeTown.lng,
      'skills': skills.take(8).toList(),
      'languages': languages,
      'has_bike': hasBike,
      'has_license': hasLicense,
      'availability': availability,
      'is_uni_student': isUniStudent,
      'onboarding_completed': true,
      if (avatarUrl != null && avatarUrl.trim().isNotEmpty)
        'avatar_url': avatarUrl.trim(),
    };
    await updateProfile(fields);
  }

  Future<UserProfile> signUp({
    required String fullName,
    required String email,
    required String password,
    required String phone,
    required String city,
    required String role, // 'worker' or 'employer'
    bool isUniStudent = false,
    String? universityName,
    String? businessName,
    String? employerType,
  }) async {
    if (!isLive) {
      _demoUser = _makeDemoUser(
        email: email,
        role: role,
        fullName: fullName,
        phone: phone,
        city: city,
        isUniStudent: isUniStudent,
        universityName: universityName,
        businessName: businessName,
      );
      return _demoUser!;
    }

    final res = await _db.auth.signUp(
      email: email.trim(),
      password: password,
      data: {
        'full_name': fullName.trim(),
        'role': role,
        'phone': phone.trim(),
        'whatsapp': phone.trim(),
        'city': city.trim(),
        'is_uni_student': isUniStudent,
        'university_name': universityName?.trim(),
      },
    );

    if (res.session == null) {
      throw Exception(
        'Account created! Please check your email inbox to confirm your account, then sign in.',
      );
    }

    final userId = res.user?.id;
    if (userId != null) {
      await _db.from('profiles').update({
        'full_name': fullName.trim(),
        'phone': phone.trim(),
        'whatsapp': phone.trim(),
        'city': city.trim(),
        'role': role,
        'onboarding_completed': role == 'employer',
        'is_uni_student': isUniStudent,
        'university_name': universityName?.trim(),
        if (employerType != null) 'employer_type': employerType,
        if (businessName != null) 'business_name': businessName.trim(),
      }).eq('id', userId);
    }

    UserProfile? profile = await getCurrentProfile();
    if (profile == null) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      profile = await getCurrentProfile();
    }
    if (profile != null) return profile;
    throw Exception(
      'Account created, but we could not load your profile. Please sign in to continue.',
    );
  }

  Future<void> clearFcmToken() async {
    if (!isLive) return;
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    try {
      await _db.from('profiles').update({'fcm_token': null}).eq('id', uid);
    } catch (_) {}
  }

  Future<void> signOut() async {
    ActiveChatTracker.clear();
    await PendingShiftService.instance.clear();
    _signedVoiceUrlCache.clear();
    _demoSavedIds.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('earnzi_pending_oauth_role');
    } catch (_) {}

    if (!isLive) {
      _demoUser = null;
      return;
    }

    // Clear FCM token in DB while auth.uid() is still valid, then rotate local token & drop channels
    await clearFcmToken();
    await NotificationService.instance.resetOnSignOut();
    try {
      await _db.removeAllChannels();
    } catch (_) {}
    await _db.auth.signOut();
  }

  Future<void> sendPasswordResetEmail(String email) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      throw Exception('Please enter a valid email address.');
    }
    if (!isLive) return;
    await _db.auth.resetPasswordForEmail(
      cleanEmail,
      redirectTo: AppConfig.passwordResetRedirectUrl,
    );
  }

  Future<void> updatePassword(String newPassword) async {
    if (newPassword.length < 6) {
      throw Exception('Password must be at least 6 characters.');
    }
    if (!isLive) return;
    await _db.auth.updateUser(UserAttributes(password: newPassword));
  }

  void switchDemoRole(String role) {
    if (!isLive && _demoUser != null) {
      _demoUser = _demoUser!.copyWith(role: role);
    }
  }

  Future<void> updateProfile(Map<String, dynamic> fields) async {
    if (!isLive) {
      if (_demoUser != null) {
        _demoUser = _demoUser!.copyWith(
          fullName: fields['full_name']?.toString(),
          phone: fields['phone']?.toString(),
          whatsapp: fields['whatsapp']?.toString(),
          city: fields['city']?.toString(),
          homeTownId: fields['home_town_id'] as int?,
          homeLat: (fields['home_lat'] as num?)?.toDouble(),
          homeLng: (fields['home_lng'] as num?)?.toDouble(),
          bio: fields['bio']?.toString(),
          experienceSummary: fields['experience_summary']?.toString(),
          skills: fields['skills'] is List
              ? (fields['skills'] as List).map((e) => e.toString()).toList()
              : null,
          languages: fields['languages'] is List
              ? (fields['languages'] as List).map((e) => e.toString()).toList()
              : null,
          hasBike: fields['has_bike'] as bool?,
          hasLicense: fields['has_license'] as bool?,
          availability: fields['availability'] is List
              ? (fields['availability'] as List)
                  .map((e) => e.toString())
                  .toList()
              : null,
          onboardingCompleted: fields['onboarding_completed'] as bool?,
          avatarUrl: fields['avatar_url']?.toString(),
          isUniStudent: fields['is_uni_student'] as bool?,
          universityName: fields['university_name']?.toString(),
          verificationStatus: fields['verification_status']?.toString(),
          nicFrontKey: fields['nic_front_key']?.toString(),
          nicBackKey: fields['nic_back_key']?.toString(),
          studentIdKey: fields['student_id_key']?.toString(),
          brDocKey: fields['br_doc_key']?.toString(),
          employerType: fields['employer_type']?.toString(),
          businessName: fields['business_name']?.toString(),
          bankName: fields.containsKey('bank_name')
              ? fields['bank_name']?.toString()
              : null,
          bankBranch: fields.containsKey('bank_branch')
              ? fields['bank_branch']?.toString()
              : null,
          bankAccountNumber: fields.containsKey('bank_account_number')
              ? fields['bank_account_number']?.toString()
              : null,
          bankAccountHolder: fields.containsKey('bank_account_holder')
              ? fields['bank_account_holder']?.toString()
              : null,
          clearBankDetails: fields.containsKey('bank_name') &&
              fields['bank_name'] == null &&
              fields['bank_account_number'] == null,
          standbyAlertsEnabled: fields['standby_alerts_enabled'] as bool?,
        );
      }
      return;
    }
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    final payload = <String, dynamic>{
      ...fields,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
    await _db.from('profiles').update(payload).eq('id', uid);
  }

  Future<void> saveBankDetails({
    required String bankName,
    required String bankBranch,
    required String bankAccountNumber,
    required String bankAccountHolder,
  }) async {
    await updateProfile({
      'bank_name': bankName.trim(),
      'bank_branch': bankBranch.trim(),
      'bank_account_number': bankAccountNumber.trim(),
      'bank_account_holder': bankAccountHolder.trim(),
    });
  }

  Future<void> clearBankDetails() async {
    await updateProfile({
      'bank_name': null,
      'bank_branch': null,
      'bank_account_number': null,
      'bank_account_holder': null,
    });
  }

  Future<void> submitVerification({
    required String nicNumber,
    required String nicFrontKey,
    required String nicBackKey,
    String? studentIdKey,
    String? brDocKey,
    String? employerType,
    String? businessName,
    String? universityName,
    bool isUniStudent = false,
  }) async {
    final normalizedNic = nicNumber.trim().toUpperCase().replaceAll(' ', '');
    final nicHash = sha256.convert(utf8.encode(normalizedNic)).toString();

    await updateProfile({
      'nic_number_hash': nicHash,
      'nic_front_key': nicFrontKey,
      'nic_back_key': nicBackKey,
      if (studentIdKey != null) 'student_id_key': studentIdKey,
      if (brDocKey != null) 'br_doc_key': brDocKey,
      if (employerType != null) 'employer_type': employerType,
      if (businessName != null && businessName.isNotEmpty)
        'business_name': businessName.trim(),
      'is_uni_student': isUniStudent,
      if (universityName != null && universityName.isNotEmpty)
        'university_name': universityName.trim(),
      'verification_status': 'pending',
    });
  }

  Future<void> saveFcmToken(String token) async {
    if (!isLive) return;
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    await _db.from('profiles').update({'fcm_token': token}).eq('id', uid);
  }

  // --------------------------------------------------------------------------
  // SRI LANKA TOWNS & SAVED HOME TOWN (Zero Paid API Cost)
  // --------------------------------------------------------------------------
  Future<List<SriLankaTown>> fetchSriLankaTowns() async {
    if (_cachedTowns != null && _cachedTowns!.isNotEmpty) {
      return _cachedTowns!;
    }
    if (!isLive) {
      _cachedTowns = SriLankaTown.builtInFallbackTowns;
      return _cachedTowns!;
    }
    try {
      final rows = await _db
          .from('sri_lanka_towns')
          .select('id, name_en, name_si, district, province, lat, lng')
          .order('name_en', ascending: true);
      final parsed = (rows as List)
          .map((e) => SriLankaTown.fromMap(e as Map<String, dynamic>))
          .toList();
      _cachedTowns =
          parsed.isNotEmpty ? parsed : SriLankaTown.builtInFallbackTowns;
      return _cachedTowns!;
    } catch (_) {
      _cachedTowns = SriLankaTown.builtInFallbackTowns;
      return _cachedTowns!;
    }
  }

  Future<void> saveHomeTown(SriLankaTown town) async {
    await updateProfile({
      'city': town.nameEn,
      'home_town_id': town.id > 0 ? town.id : null,
      'home_lat': town.lat,
      'home_lng': town.lng,
    });
  }

  // --------------------------------------------------------------------------
  // HYBRID NEAREST-FIRST SHIFT DISCOVERY (PostGIS RPC + Pagination + Realtime)
  // --------------------------------------------------------------------------
  Future<List<ShiftModel>> discoverShifts({
    required double lat,
    required double lng,
    double? radiusKm,
    String category = 'All',
    String search = '',
    double? minPay,
    bool mealsOnly = false,
    bool transportOnly = false,
    bool urgentOnly = false,
    String? workMode,
    int limit = 20,
    int offset = 0,
  }) async {
    if (!isLive) {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final list = <ShiftModel>[];
      for (final s in _demoShifts) {
        final d = DateTime(s.shiftDate.year, s.shiftDate.month, s.shiftDate.day);
        if (s.status != 'open' || d.isBefore(today) || s.slotsFilled >= s.slotsTotal) {
          continue;
        }
        if (category != 'All' && s.category != category) continue;
        if (workMode != null && workMode.isNotEmpty && s.workMode != workMode) {
          continue;
        }
        if (mealsOnly && !s.mealsIncluded) continue;
        if (transportOnly && !s.transportAllowance) continue;
        if (urgentOnly && !s.isUrgent) continue;
        if (minPay != null && minPay > 0 && s.payAmount < minPay) continue;
        if (search.trim().isNotEmpty) {
          final q = search.trim().toLowerCase();
          final matched = s.title.toLowerCase().contains(q) ||
              s.venueName.toLowerCase().contains(q) ||
              s.city.toLowerCase().contains(q) ||
              s.category.toLowerCase().contains(q) ||
              s.address.toLowerCase().contains(q);
          if (!matched) continue;
        }
        final dist = s.hasCoordinates
            ? LocationService.distanceKm(lat, lng, s.lat!, s.lng!)
            : null;
        if (radiusKm != null && radiusKm > 0) {
          if (dist == null || dist > radiusKm) continue;
        }
        list.add(s.copyWith(distanceKm: dist));
      }
      list.sort((a, b) {
        if (a.distanceKm == null && b.distanceKm == null) return 0;
        if (a.distanceKm == null) return 1;
        if (b.distanceKm == null) return -1;
        return a.distanceKm!.compareTo(b.distanceKm!);
      });
      if (offset >= list.length) return [];
      final end = (offset + limit).clamp(0, list.length);
      return list.sublist(offset, end);
    }

    final rows = await _db.rpc(
      'discover_shifts',
      params: {
        'p_lat': lat,
        'p_lng': lng,
        'p_radius_km': radiusKm,
        'p_category': category,
        'p_search': search.trim(),
        'p_min_pay': minPay,
        'p_meals_only': mealsOnly,
        'p_transport_only': transportOnly,
        'p_urgent_only': urgentOnly,
        'p_work_mode': workMode,
        'p_limit': limit,
        'p_offset': offset,
      },
    );

    return (rows as List)
        .map((e) => ShiftModel.fromMap(e as Map<String, dynamic>))
        .toList();
  }

  /// Subscribes to live `public.shifts` updates (slots_filled & FULL status).
  RealtimeChannel? subscribeToShiftsRealtime(
    void Function(Map<String, dynamic> updatedRow) onShiftChanged,
  ) {
    if (!isLive) return null;
    final channel = _db
        .channel(_nextChannelName('earnzi-shifts-live'))
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'shifts',
          callback: (payload) {
            if (payload.newRecord.isNotEmpty) {
              onShiftChanged(Map<String, dynamic>.from(payload.newRecord));
            }
          },
        )
        .subscribe();
    return channel;
  }

  Future<void> unsubscribeChannel(RealtimeChannel? channel) async {
    if (!isLive || channel == null) return;
    try {
      await _db.removeChannel(channel);
    } catch (_) {}
  }

  // --------------------------------------------------------------------------
  // SHIFTS
  // --------------------------------------------------------------------------
  Future<List<ShiftModel>> fetchExploreShifts({
    String category = 'All',
    String search = '',
    String? city,
    bool urgentOnly = false,
    String? workMode,
  }) async {
    if (!isLive) {
      return _demoShifts.where((s) {
        if (s.status != 'open' && s.status != 'filled') return false;
        if (category != 'All' && s.category != category) return false;
        if (urgentOnly && !s.isUrgent) return false;
        if (workMode != null && s.workMode != workMode) return false;
        if (city != null &&
            city.isNotEmpty &&
            city != 'All Sri Lanka' &&
            !s.city.toLowerCase().contains(city.toLowerCase())) {
          return false;
        }
        if (search.trim().isNotEmpty) {
          final q = search.trim().toLowerCase();
          return s.title.toLowerCase().contains(q) ||
              s.venueName.toLowerCase().contains(q) ||
              s.city.toLowerCase().contains(q) ||
              s.category.toLowerCase().contains(q);
        }
        return true;
      }).toList();
    }

    var query = _db
        .from('shifts')
        .select('*, employer:profiles!shifts_employer_id_fkey(full_name, business_name, whatsapp, phone, is_verified)')
        .inFilter('status', ['open', 'filled']);

    if (category != 'All') {
      query = query.eq('category', category);
    }
    if (urgentOnly) {
      query = query.eq('is_urgent', true);
    }
    if (workMode != null) {
      query = query.eq('work_mode', workMode);
    }
    if (city != null && city.isNotEmpty && city != 'All Sri Lanka') {
      query = query.ilike('city', '%$city%');
    }

    final rows = await query
        .order('is_urgent', ascending: false)
        .order('shift_date', ascending: true)
        .limit(50);

    final list = (rows as List)
        .map((e) => ShiftModel.fromMap(e as Map<String, dynamic>))
        .toList();

    if (search.trim().isNotEmpty) {
      final q = search.trim().toLowerCase();
      return list
          .where((s) =>
              s.title.toLowerCase().contains(q) ||
              s.venueName.toLowerCase().contains(q) ||
              s.city.toLowerCase().contains(q) ||
              s.category.toLowerCase().contains(q))
          .toList();
    }
    return list;
  }

  Future<List<ShiftModel>> fetchEmployerShifts() async {
    if (!isLive) {
      return _demoShifts.map((s) {
        final shiftApps =
            _demoApplications.where((a) => a.shiftId == s.id).toList();
        final pending = shiftApps.where((a) => a.status == 'pending').length;
        final applied = shiftApps
            .where((a) =>
                a.status == 'pending' ||
                a.status == 'accepted' ||
                a.status == 'completed')
            .length;
        return s.copyWith(
          appliedCount: applied,
          pendingApplicantCount: pending,
        );
      }).toList();
    }
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return [];
    final rows = await _db
        .from('shifts')
        .select(
            '*, employer:profiles!shifts_employer_id_fkey(full_name, business_name, whatsapp, phone, is_verified), applications(status)')
        .eq('employer_id', uid)
        .order('created_at', ascending: false);

    return (rows as List)
        .map((e) => ShiftModel.fromMap(e as Map<String, dynamic>))
        .toList();
  }

  Future<ShiftModel> createShift({
    required String title,
    required String category,
    required String workMode,
    String bookingMode = 'manual',
    String visibilityMode = 'public',
    DateTime? publicReleaseAt,
    bool autoReleaseUnconfirmed = false,
    required String venueName,
    required String city,
    required String address,
    double? lat,
    double? lng,
    required DateTime shiftDate,
    required String startTime,
    required String endTime,
    required double durationHours,
    required String payRateType,
    required double payAmount,
    required double hourlyRate,
    required int slotsTotal,
    required bool mealsIncluded,
    required bool transportAllowance,
    required bool instantPayout,
    required bool isUrgent,
    required String description,
    required String requirements,
  }) async {
    if (!isLive) {
      final created = ShiftModel(
        id: 'shift-${DateTime.now().millisecondsSinceEpoch}',
        employerId: _demoUser?.id ?? 'emp-demo',
        employerName: _demoUser?.businessName ?? _demoUser?.fullName ?? 'My Business',
        employerWhatsapp: _demoUser?.whatsapp ?? '94771234567',
        employerVerified: _demoUser?.isVerified ?? true,
        title: title,
        category: category,
        workMode: workMode,
        bookingMode: bookingMode,
        visibilityMode: visibilityMode,
        publicReleaseAt: publicReleaseAt,
        autoReleaseUnconfirmed: autoReleaseUnconfirmed,
        venueName: venueName,
        city: city,
        address: address,
        lat: lat,
        lng: lng,
        shiftDate: shiftDate,
        startTime: startTime,
        endTime: endTime,
        durationHours: durationHours,
        payRateType: payRateType,
        payAmount: payAmount,
        hourlyRate: hourlyRate,
        slotsTotal: slotsTotal,
        slotsFilled: 0,
        mealsIncluded: mealsIncluded,
        transportAllowance: transportAllowance,
        instantPayout: instantPayout,
        isUrgent: isUrgent,
        description: description,
        requirements: requirements,
        status: 'open',
      );
      _demoShifts.insert(0, created);
      return created;
    }

    final uid = _db.auth.currentUser?.id;
    if (uid == null) throw Exception('Please sign in to post a shift.');
    final row = await _db.from('shifts').insert({
      'employer_id': uid,
      'title': title.trim(),
      'category': category,
      'work_mode': workMode,
      'booking_mode': bookingMode,
      'visibility_mode': visibilityMode,
      if (publicReleaseAt != null)
        'public_release_at': publicReleaseAt.toUtc().toIso8601String(),
      'auto_release_unconfirmed': autoReleaseUnconfirmed,
      'venue_name': venueName.trim(),
      'city': city.trim(),
      'address': address.trim(),
      if (lat != null) 'lat': lat,
      if (lng != null) 'lng': lng,
      'shift_date': shiftDate.toIso8601String().split('T').first,
      'start_time': startTime,
      'end_time': endTime,
      'duration_hours': durationHours,
      'pay_rate_type': payRateType,
      'pay_amount': payAmount,
      'hourly_rate': hourlyRate,
      'slots_total': slotsTotal,
      'meals_included': mealsIncluded,
      'transport_allowance': transportAllowance,
      'instant_payout': instantPayout,
      'is_urgent': isUrgent,
      'description': description.trim(),
      'requirements': requirements.trim(),
    }).select().single();

    final created = ShiftModel.fromMap(row);
    // Automatically notify Favorite Crew when shift is posted as Favorites First or Private Only
    if (visibilityMode != 'public' && created.status == 'open') {
      try {
        await employerInviteFavoriteWorkers(created.id);
      } catch (_) {}
    }
    return created;
  }

  // --------------------------------------------------------------------------
  // APPLICATIONS (ATOMIC OVERBOOKING-SAFE BOOKING) & FAVORITE CREW
  // --------------------------------------------------------------------------
  Future<Map<String, dynamic>> bookShiftSlot(
    String shiftId, {
    String note = '',
  }) async {
    if (!isLive) {
      final exists = _demoApplications.any((a) =>
          a.shiftId == shiftId &&
          a.workerId == (_demoUser?.id ?? 'worker-demo-self'));
      if (exists) {
        throw Exception('You have already applied for this shift.');
      }
      final idx = _demoShifts.indexWhere((s) => s.id == shiftId);
      if (idx == -1) throw Exception('Shift not found.');
      final shift = _demoShifts[idx];
      if (shift.isFull) {
        throw Exception('Sorry, this shift is already FULL.');
      }
      final autoBooked =
          shift.isInstantBook && (_demoUser?.canInstantBook == true);
      final appId = 'app-${DateTime.now().millisecondsSinceEpoch}';
      _demoApplications.insert(
        0,
        ApplicationModel(
          id: appId,
          shiftId: shiftId,
          workerId: _demoUser?.id ?? 'worker-demo-self',
          status: autoBooked ? 'accepted' : 'pending',
          attendanceStatus: 'not_started',
          autoBooked: autoBooked,
          note: note,
          appliedAt: DateTime.now(),
          shift: shift,
          worker: _demoUser,
        ),
      );
      if (autoBooked) {
        _syncDemoShiftSlots(shiftId);
      }
      final updated = _demoShifts[idx];
      final tierShifts = _demoUser?.effectiveTierShifts ?? 0;
      return {
        'application_id': appId,
        'shift_id': shiftId,
        'application_status': autoBooked ? 'accepted' : 'pending',
        'auto_booked': autoBooked,
        'booking_mode': shift.bookingMode,
        'worker_tier': _demoUser?.normalizedTier ?? 'bronze',
        'instant_book_nudge': shift.isInstantBook && !autoBooked,
        'shifts_needed_for_gold': (10 - tierShifts).clamp(0, 10),
        'slots_total': updated.slotsTotal,
        'slots_filled': updated.slotsFilled,
        'slots_remaining': updated.slotsRemaining,
        'status': updated.status,
      };
    }

    final res = await _db.rpc(
      'book_shift_slot',
      params: {
        'p_shift_id': shiftId,
        'p_note': note.trim(),
      },
    );
    if (res is Map<String, dynamic>) return res;
    return {'shift_id': shiftId};
  }

  Future<void> applyToShift(String shiftId, {String note = ''}) async {
    await bookShiftSlot(shiftId, note: note);
  }

  Future<ShiftModel?> fetchShiftById(String shiftId) async {
    if (!isLive) {
      for (final s in _demoShifts) {
        if (s.id == shiftId) return s;
      }
      return null;
    }
    try {
      final data = await _db.rpc(
        'get_shift_public',
        params: {'p_shift_id': shiftId},
      );
      if (data is Map<String, dynamic>) {
        return ShiftModel.fromMap(data);
      }
    } catch (_) {
      try {
        final row = await _db
            .from('shifts')
            .select()
            .eq('id', shiftId)
            .maybeSingle();
        if (row != null) return ShiftModel.fromMap(row);
      } catch (_) {}
    }
    return null;
  }

  Future<List<ApplicationModel>> fetchMyApplications() async {
    if (!isLive) {
      return _demoApplications
          .where((a) => a.workerId == (_demoUser?.id ?? 'worker-demo-self'))
          .toList();
    }
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return [];
    try {
      final rows = await _db.rpc('get_my_applications_with_shift');
      if (rows is List) {
        return rows
            .map((e) => ApplicationModel.fromMap(e as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {
      final rows = await _db
          .from('applications')
          .select('*, shift:shifts(*)')
          .eq('worker_id', uid)
          .order('applied_at', ascending: false);
      return (rows as List)
          .map((e) => ApplicationModel.fromMap(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<List<ApplicationModel>> fetchShiftApplicants(String shiftId) async {
    if (!isLive) {
      return _demoApplications.where((a) => a.shiftId == shiftId).map((a) {
        final match = _demoEarnings
            .where((e) => e.applicationId == a.id)
            .toList();
        return match.isNotEmpty ? a.copyWith(earning: match.first) : a;
      }).toList();
    }
    final rows = await _db.rpc(
      'get_shift_applicants_public',
      params: {'p_shift_id': shiftId},
    );

    return (rows as List).map((raw) {
      final map = Map<String, dynamic>.from(raw as Map);
      final worker = UserProfile.fromMap({
        'id': map['worker_id'],
        'full_name': map['full_name'],
        'avatar_url': map['avatar_url'],
        'city': map['city'],
        'skills': map['skills'],
        'languages': map['languages'],
        'has_bike': map['has_bike'],
        'has_license': map['has_license'],
        'availability': map['availability'],
        'is_uni_student': map['is_uni_student'],
        'university_name': map['university_name'],
        'is_verified': map['is_verified'],
        'is_favorite': map['is_favorite'],
        'reliability_score': map['reliability_score'],
        'worker_tier': map['worker_tier'],
        'on_time_streak': map['on_time_streak'],
        'best_streak': map['best_streak'],
        'tier_shifts_completed': map['tier_shifts_completed'],
        'unique_employers_completed': map['unique_employers_completed'],
        'worker_distance_km': map['worker_distance_km'],
        'rating_avg': map['rating_avg'],
        'review_count': map['review_count'],
        'shifts_completed': map['shifts_completed'],
        'contact_whatsapp': map['contact_whatsapp'],
        'bank_name': map['bank_name'],
        'bank_branch': map['bank_branch'],
        'bank_account_number': map['bank_account_number'],
        'bank_account_holder': map['bank_account_holder'],
        'onboarding_completed': true,
      });
      EarningModel? earning;
      if (map['earning_id'] != null) {
        earning = EarningModel.fromMap({
          'id': map['earning_id'],
          'application_id': map['application_id'] ?? map['id'],
          'shift_id': map['shift_id'] ?? shiftId,
          'worker_id': map['worker_id'],
          'employer_id': currentUserId ?? '',
          'pay_rate_type': map['earning_pay_rate_type'] ?? map['pay_rate_type'] ?? 'fixed',
          'worked_minutes': map['worked_minutes'] ?? 0,
          'surge_bonus_amount': map['earning_surge_bonus'] ?? 0,
          'calculated_amount': map['calculated_amount'] ?? 0,
          'payment_status': map['payment_status'] ?? 'pending',
          'payment_method': map['payment_method'],
          'payment_note': map['payment_note'] ?? '',
          'paid_at': map['paid_at'],
          'payment_confirmed_at': map['payment_confirmed_at'],
          'cash_receipt_dismissed_at': map['cash_receipt_dismissed_at'],
          'needs_review': map['needs_review'] == true,
          'review_reason': map['review_reason'],
          'issue_reason': map['issue_reason'],
          'issue_note': map['issue_note'],
          'issue_reported_at': map['issue_reported_at'],
          'issue_resolved_at': map['issue_resolved_at'],
          'issue_resolution_note': map['issue_resolution_note'],
        });
      }
      return ApplicationModel.fromMap({
        ...map,
        'id': map['application_id'] ?? map['id'],
        'shift_id': map['shift_id'] ?? shiftId,
      }).copyWith(worker: worker, earning: earning);
    }).toList();
  }

  Future<void> updateApplicationStatus(String appId, String status) async {
    if (status == 'accepted') {
      await employerAcceptApplicant(appId);
      return;
    }
    if (!isLive) {
      final idx = _demoApplications.indexWhere((a) => a.id == appId);
      if (idx != -1) {
        _demoApplications[idx] = _demoApplications[idx].copyWith(status: status);
      }
      return;
    }
    await _db.from('applications').update({
      'status': status,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', appId);
  }

  // --------------------------------------------------------------------------
  // FEATURE 1.3: CHECK-IN / CHECK-OUT, BULK ATTENDANCE & BACKUP REPLACEMENT
  // --------------------------------------------------------------------------
  void _syncDemoShiftSlots(String shiftId) {
    final idx = _demoShifts.indexWhere((s) => s.id == shiftId);
    if (idx == -1) return;
    final shift = _demoShifts[idx];
    final filled = _demoApplications
        .where((a) =>
            a.shiftId == shiftId &&
            (a.status == 'accepted' || a.status == 'completed'))
        .length;
    final clamped = filled.clamp(0, shift.slotsTotal);
    final nextStatus = clamped >= shift.slotsTotal ? 'filled' : 'open';
    _demoShifts[idx] = shift.copyWith(slotsFilled: clamped, status: nextStatus);
  }

  Future<Map<String, dynamic>> employerAcceptApplicant(
    String appId, {
    bool isBackup = false,
  }) async {
    if (!isLive) {
      final idx = _demoApplications.indexWhere((a) => a.id == appId);
      if (idx == -1) throw Exception('Application not found.');
      final app = _demoApplications[idx];
      _demoApplications[idx] = app.copyWith(
        status: 'accepted',
        attendanceStatus: 'not_started',
      );
      _syncDemoShiftSlots(app.shiftId);
      final s = _demoShifts.firstWhere(
        (sh) => sh.id == app.shiftId,
        orElse: () => _demoShifts.first,
      );
      return {
        'application_id': appId,
        'shift_id': app.shiftId,
        'slots_total': s.slotsTotal,
        'slots_filled': s.slotsFilled,
        'slots_remaining': s.slotsRemaining,
        'shift_status': s.status,
      };
    }

    final res = await _db.rpc(
      'employer_accept_applicant',
      params: {
        'p_application_id': appId,
        'p_is_backup': isBackup,
      },
    );
    if (res is Map<String, dynamic>) return res;
    return {'application_id': appId};
  }

  Future<void> workerRequestCheckIn(String appId) async {
    if (!isLive) {
      final idx = _demoApplications.indexWhere((a) => a.id == appId);
      if (idx == -1) throw Exception('Booking not found.');
      _demoApplications[idx] = _demoApplications[idx].copyWith(
        attendanceStatus: 'check_in_pending',
        checkInAt: DateTime.now(),
        checkInSource: 'worker',
      );
      return;
    }
    await _db.rpc(
      'worker_request_check_in',
      params: {'p_application_id': appId},
    );
  }

  Future<void> workerRequestCheckOut(String appId) async {
    if (!isLive) {
      final idx = _demoApplications.indexWhere((a) => a.id == appId);
      if (idx == -1) throw Exception('Booking not found.');
      final app = _demoApplications[idx];
      final now = DateTime.now();
      if (app.checkInAt == null || !now.isAfter(app.checkInAt!)) {
        throw Exception('Check-out time must be after your check-in time.');
      }
      _demoApplications[idx] = app.copyWith(
        attendanceStatus: 'check_out_pending',
        checkOutAt: now,
        checkOutSource: 'worker',
      );
      return;
    }
    await _db.rpc(
      'worker_request_check_out',
      params: {'p_application_id': appId},
    );
  }

  Future<int> employerConfirmCheckIn(List<String> appIds) async {
    if (appIds.isEmpty) return 0;
    if (!isLive) {
      int count = 0;
      for (final id in appIds) {
        final idx = _demoApplications.indexWhere((a) => a.id == id);
        if (idx != -1 && _demoApplications[idx].isCheckInPending) {
          _demoApplications[idx] = _demoApplications[idx].copyWith(
            attendanceStatus: 'checked_in',
            checkInConfirmedAt: DateTime.now(),
          );
          count++;
        }
      }
      return count;
    }
    final res = await _db.rpc(
      'employer_confirm_check_in',
      params: {'p_application_ids': appIds},
    );
    if (res is Map) {
      return (res['confirmed_count'] as num?)?.toInt() ?? appIds.length;
    }
    return appIds.length;
  }

  Future<void> employerRejectCheckIn(String appId) async {
    if (!isLive) {
      final idx = _demoApplications.indexWhere((a) => a.id == appId);
      if (idx != -1) {
        _demoApplications[idx] = _demoApplications[idx].copyWith(
          attendanceStatus: 'not_started',
          clearCheckInAt: true,
          clearCheckInSource: true,
        );
      }
      return;
    }
    await _db.rpc(
      'employer_reject_check_in',
      params: {'p_application_id': appId},
    );
  }

  void _recordDemoEarning({
    required ApplicationModel app,
    required int workedMinutes,
    required bool payNow,
    String? paymentMethod,
    String paymentNote = '',
  }) {
    final alreadyExists = _demoEarnings.any((e) => e.applicationId == app.id);
    if (alreadyExists) return;
    final shift = app.shift ??
        _demoShifts.firstWhere(
          (s) => s.id == app.shiftId,
          orElse: () => _demoShifts.first,
        );
    final surge = app.isStandbyReplacement ? app.surgeBonusAmount : 0.0;
    final amount = EarningModel.calculateAmount(
      shift: shift,
      workedMinutes: workedMinutes,
      surgeBonus: surge,
    );
    final now = DateTime.now();
    _demoEarnings.insert(
      0,
      EarningModel(
        id: 'earn-${now.millisecondsSinceEpoch}-${app.id}',
        applicationId: app.id,
        shiftId: app.shiftId,
        workerId: app.workerId,
        employerId: shift.employerId,
        payRateType: shift.payRateType,
        workedMinutes: workedMinutes,
        surgeBonusAmount: surge,
        calculatedAmount: amount,
        paymentStatus: payNow ? 'paid' : 'pending',
        paymentMethod: payNow ? paymentMethod : null,
        paymentNote: paymentNote.trim(),
        paidAt: payNow ? now : null,
        createdAt: now,
        shiftTitle: shift.title,
        shiftVenue: shift.venueName,
        shiftDate: shift.shiftDate,
        shiftCategory: shift.category,
        employerName: shift.employerName,
        checkInAt: app.checkInAt,
        checkOutAt: app.checkOutAt ?? now,
      ),
    );
  }

  Future<int> employerConfirmCheckOut(
    List<String> appIds, {
    bool payNow = false,
    String? paymentMethod,
    String paymentNote = '',
    Map<String, int>? ratings,
  }) async {
    if (appIds.isEmpty) return 0;
    if (!isLive) {
      int count = 0;
      for (final id in appIds) {
        final idx = _demoApplications.indexWhere((a) => a.id == id);
        if (idx != -1 && _demoApplications[idx].isCheckOutPending) {
          final app = _demoApplications[idx];
          final mins = (app.checkInAt != null && app.checkOutAt != null)
              ? app.checkOutAt!.difference(app.checkInAt!).inMinutes.clamp(1, 99999)
              : 60;
          final updated = app.copyWith(
            status: 'completed',
            attendanceStatus: 'completed',
            workedMinutes: mins,
            checkOutConfirmedAt: DateTime.now(),
          );
          _demoApplications[idx] = updated;
          _recordDemoEarning(
            app: updated,
            workedMinutes: mins,
            payNow: payNow,
            paymentMethod: paymentMethod,
            paymentNote: paymentNote,
          );
          count++;
        }
      }
      return count;
    }
    final cleanRatings = (ratings != null && ratings.isNotEmpty)
        ? ratings.map((k, v) => MapEntry(k, v.clamp(1, 5)))
        : null;
    final res = await _db.rpc(
      'employer_confirm_check_out',
      params: {
        'p_application_ids': appIds,
        'p_pay_now': payNow,
        'p_payment_method': payNow ? paymentMethod : null,
        'p_payment_note': paymentNote.trim(),
        'p_ratings': cleanRatings,
      },
    );
    if (res is Map) {
      return (res['confirmed_count'] as num?)?.toInt() ?? appIds.length;
    }
    return appIds.length;
  }

  Future<void> employerRejectCheckOut(String appId) async {
    if (!isLive) {
      final idx = _demoApplications.indexWhere((a) => a.id == appId);
      if (idx != -1) {
        _demoApplications[idx] = _demoApplications[idx].copyWith(
          attendanceStatus: 'checked_in',
          clearCheckOutAt: true,
          clearCheckOutSource: true,
        );
      }
      return;
    }
    await _db.rpc(
      'employer_reject_check_out',
      params: {'p_application_id': appId},
    );
  }

  Future<int> employerManualCheckIn(
    List<String> appIds, {
    DateTime? checkInAt,
  }) async {
    if (appIds.isEmpty) return 0;
    final targetTime = checkInAt ?? DateTime.now();
    if (!isLive) {
      int count = 0;
      for (final id in appIds) {
        final idx = _demoApplications.indexWhere((a) => a.id == id);
        if (idx != -1) {
          _demoApplications[idx] = _demoApplications[idx].copyWith(
            attendanceStatus: 'checked_in',
            checkInAt: targetTime,
            checkInSource: 'employer_manual',
            checkInConfirmedAt: DateTime.now(),
          );
          count++;
        }
      }
      return count;
    }
    final res = await _db.rpc(
      'employer_manual_check_in',
      params: {
        'p_application_ids': appIds,
        'p_check_in_at': checkInAt?.toUtc().toIso8601String(),
      },
    );
    if (res is Map) {
      return (res['updated_count'] as num?)?.toInt() ?? appIds.length;
    }
    return appIds.length;
  }

  Future<int> employerManualCheckOut(
    List<String> appIds, {
    DateTime? checkOutAt,
    bool payNow = false,
    String? paymentMethod,
    String paymentNote = '',
    Map<String, int>? ratings,
  }) async {
    if (appIds.isEmpty) return 0;
    final targetTime = checkOutAt ?? DateTime.now();
    if (!isLive) {
      // Validate all first
      for (final id in appIds) {
        final idx = _demoApplications.indexWhere((a) => a.id == id);
        if (idx == -1) continue;
        final app = _demoApplications[idx];
        if (app.checkInAt == null || !targetTime.isAfter(app.checkInAt!)) {
          throw Exception(
            'Check-out time must be strictly after ${app.worker?.fullName ?? 'Worker'}\'s check-in time.',
          );
        }
      }
      int count = 0;
      for (final id in appIds) {
        final idx = _demoApplications.indexWhere((a) => a.id == id);
        if (idx == -1) continue;
        final app = _demoApplications[idx];
        final mins =
            targetTime.difference(app.checkInAt!).inMinutes.clamp(1, 99999);
        final updated = app.copyWith(
          status: 'completed',
          attendanceStatus: 'completed',
          checkOutAt: targetTime,
          checkOutSource: 'employer_manual',
          workedMinutes: mins,
          checkOutConfirmedAt: DateTime.now(),
        );
        _demoApplications[idx] = updated;
        _recordDemoEarning(
          app: updated,
          workedMinutes: mins,
          payNow: payNow,
          paymentMethod: paymentMethod,
          paymentNote: paymentNote,
        );
        count++;
      }
      return count;
    }
    final cleanRatings = (ratings != null && ratings.isNotEmpty)
        ? ratings.map((k, v) => MapEntry(k, v.clamp(1, 5)))
        : null;
    final res = await _db.rpc(
      'employer_manual_check_out',
      params: {
        'p_application_ids': appIds,
        'p_check_out_at': checkOutAt?.toUtc().toIso8601String(),
        'p_pay_now': payNow,
        'p_payment_method': payNow ? paymentMethod : null,
        'p_payment_note': paymentNote.trim(),
        'p_ratings': cleanRatings,
      },
    );
    if (res is Map) {
      return (res['updated_count'] as num?)?.toInt() ?? appIds.length;
    }
    return appIds.length;
  }

  // --------------------------------------------------------------------------
  // FEATURE 1.4: EARNINGS WALLET, DIRECT PAYOUTS & SINGLE-USE ISSUE REPORTING
  // --------------------------------------------------------------------------
  Future<List<EarningModel>> fetchMyEarnings() async {
    if (!isLive) {
      final uid = _demoUser?.id ?? 'worker-demo-self';
      return _demoEarnings.where((e) => e.workerId == uid).toList();
    }
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return [];
    final rows = await _db.rpc('get_my_earnings');
    if (rows is List) {
      return rows
          .map((e) => EarningModel.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> employerMarkEarningsPaid({
    required List<String> earningIds,
    required String paymentMethod,
    String paymentNote = '',
  }) async {
    if (earningIds.isEmpty) {
      throw Exception('Select at least one payout to mark as paid.');
    }
    if (!isLive) {
      int paidCount = 0;
      double totalAmount = 0;
      final now = DateTime.now();
      for (int i = 0; i < _demoEarnings.length; i++) {
        final e = _demoEarnings[i];
        if (!earningIds.contains(e.id)) continue;
        if (e.isPending || e.isIssueReported) {
          final wasIssue = e.isIssueReported;
          _demoEarnings[i] = e.copyWith(
            paymentStatus: 'paid',
            paymentMethod: paymentMethod,
            paymentNote: paymentNote.trim().isNotEmpty
                ? paymentNote.trim()
                : e.paymentNote,
            paidAt: now,
            cashReceiptDismissedAt: wasIssue
                ? (e.cashReceiptDismissedAt ?? now)
                : null,
            issueResolvedAt: wasIssue ? now : e.issueResolvedAt,
            issueResolutionNote:
                wasIssue ? paymentNote.trim() : e.issueResolutionNote,
          );
          paidCount++;
          totalAmount += e.calculatedAmount;
        }
      }
      return {
        'paid_count': paidCount,
        'payment_method': paymentMethod,
        'total_amount': totalAmount,
      };
    }

    final res = await _db.rpc(
      'employer_mark_earnings_paid',
      params: {
        'p_earning_ids': earningIds,
        'p_payment_method': paymentMethod,
        'p_payment_note': paymentNote.trim(),
      },
    );
    if (res is Map<String, dynamic>) return res;
    return {'paid_count': earningIds.length};
  }

  /// Design Upgrade P0: confirmation state + time-edit trail, keyed by application id.
  /// Returns an empty map offline/demo or if the migration is not applied yet.
  Future<Map<String, EarningTrustInfo>> fetchEarningTrustInfo(
    List<String> applicationIds,
  ) async {
    final ids = applicationIds.where((id) => id.trim().isNotEmpty).toList();
    if (!isLive || ids.isEmpty) return {};
    try {
      final raw = await _db.rpc(
        'get_earning_trust_info',
        params: {'p_application_ids': ids},
      );
      final out = <String, EarningTrustInfo>{};
      if (raw is Map) {
        raw.forEach((key, value) {
          if (value is Map) {
            out[key.toString()] =
                EarningTrustInfo.fromMap(Map<String, dynamic>.from(value));
          }
        });
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<void> workerConfirmShiftTimes(String applicationId) async {
    if (!isLive) return;
    await _db.rpc(
      'worker_confirm_shift_times',
      params: {'p_application_id': applicationId},
    );
  }

  Future<void> workerDisputeShiftTimes(
    String applicationId,
    String note,
  ) async {
    if (!isLive) return;
    await _db.rpc(
      'worker_dispute_shift_times',
      params: {'p_application_id': applicationId, 'p_note': note},
    );
  }

  Future<void> workerDisputeAbsence(
    String applicationId,
    String note,
  ) async {
    if (!isLive) return;
    await _db.rpc(
      'worker_dispute_absence',
      params: {'p_application_id': applicationId, 'p_note': note},
    );
  }

  Future<void> workerConfirmPaymentReceived(String applicationId) async {
    if (!isLive) return;
    await _db.rpc(
      'worker_confirm_payment_received',
      params: {'p_application_id': applicationId},
    );
  }

  Future<void> workerDismissCashReceipt(String earningId) async {
    if (!isLive) {
      final idx = _demoEarnings.indexWhere((e) => e.id == earningId);
      if (idx != -1) {
        _demoEarnings[idx] = _demoEarnings[idx].copyWith(
          cashReceiptDismissedAt: DateTime.now(),
        );
      }
      return;
    }
    await _db.rpc(
      'worker_dismiss_cash_receipt',
      params: {'p_earning_id': earningId},
    );
  }

  Future<void> workerReportPaymentIssue({
    required String earningId,
    required String reason,
    required String note,
  }) async {
    if (!isLive) {
      final idx = _demoEarnings.indexWhere((e) => e.id == earningId);
      if (idx == -1) throw Exception('Earning record not found.');
      final e = _demoEarnings[idx];
      if (e.hasReportedIssue) {
        throw Exception('An issue has already been reported for this shift booking.');
      }
      final now = DateTime.now();
      _demoEarnings[idx] = e.copyWith(
        paymentStatus: 'issue_reported',
        issueReason: reason.trim(),
        issueNote: note.trim(),
        issueReportedAt: now,
        cashReceiptDismissedAt: e.isCash ? now : e.cashReceiptDismissedAt,
      );
      return;
    }
    await _db.rpc(
      'worker_report_payment_issue',
      params: {
        'p_earning_id': earningId,
        'p_reason': reason.trim(),
        'p_note': note.trim(),
      },
    );
  }

  RealtimeChannel? subscribeToEarningsRealtime({
    String? workerId,
    String? shiftId,
    required void Function() onChanged,
  }) {
    if (!isLive) return null;
    PostgresChangeFilter? filter;
    if (workerId != null && workerId.isNotEmpty) {
      filter = PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'worker_id',
        value: workerId,
      );
    } else if (shiftId != null && shiftId.isNotEmpty) {
      filter = PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'shift_id',
        value: shiftId,
      );
    }

    final channel = _db
        .channel(_nextChannelName('earnzi-earnings-live'))
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'shift_earnings',
          filter: filter,
          callback: (_) => onChanged(),
        )
        .subscribe();
    return channel;
  }

  Future<Map<String, dynamic>> employerMarkAbsent(String appId) async {
    if (!isLive) {
      final idx = _demoApplications.indexWhere((a) => a.id == appId);
      if (idx == -1) throw Exception('Booking not found.');
      final app = _demoApplications[idx];
      _demoApplications[idx] = app.copyWith(
        status: 'absent',
        attendanceStatus: 'absent',
        absentMarkedAt: DateTime.now(),
        clearCheckInAt: true,
        clearCheckInSource: true,
      );
      _syncDemoShiftSlots(app.shiftId);
      final s = _demoShifts.firstWhere(
        (sh) => sh.id == app.shiftId,
        orElse: () => _demoShifts.first,
      );
      final backups = _demoApplications
          .where((a) => a.shiftId == app.shiftId && a.status == 'pending')
          .length;
      return {
        'application_id': appId,
        'shift_id': app.shiftId,
        'slots_total': s.slotsTotal,
        'slots_filled': s.slotsFilled,
        'slots_remaining': s.slotsRemaining,
        'shift_status': s.status,
        'backup_applicants_count': backups,
      };
    }

    final res = await _db.rpc(
      'employer_mark_absent',
      params: {'p_application_id': appId},
    );
    if (res is Map<String, dynamic>) return res;
    return {'application_id': appId};
  }

  // --------------------------------------------------------------------------
  // FEATURE 2.2 & 1.5: REMOVE/REPLACE, WORKER CANCEL (12h RULE), SHIFT CANCEL,
  // & TRANSPARENT RELIABILITY SCORE HISTORY
  // --------------------------------------------------------------------------
  Future<Map<String, dynamic>> employerRemoveBookedWorker(
    String appId, {
    String reason = '',
  }) async {
    if (!isLive) {
      final idx = _demoApplications.indexWhere((a) => a.id == appId);
      if (idx == -1) throw Exception('Booking not found.');
      final app = _demoApplications[idx];
      _demoApplications[idx] = app.copyWith(
        status: 'cancelled',
        cancelledBy: 'employer',
        cancelledAt: DateTime.now(),
        isLateCancel: false,
      );
      _syncDemoShiftSlots(app.shiftId);
      final s = _demoShifts.firstWhere(
        (sh) => sh.id == app.shiftId,
        orElse: () => _demoShifts.first,
      );
      return {
        'application_id': appId,
        'shift_id': app.shiftId,
        'slots_total': s.slotsTotal,
        'slots_filled': s.slotsFilled,
        'slots_remaining': s.slotsRemaining,
        'shift_status': s.status,
      };
    }

    final res = await _db.rpc(
      'employer_remove_booked_worker',
      params: {
        'p_application_id': appId,
        'p_reason': reason.trim(),
      },
    );
    if (res is Map<String, dynamic>) return res;
    return {'application_id': appId};
  }

  Future<Map<String, dynamic>> workerCancelBooking(String appId) async {
    if (!isLive) {
      final idx = _demoApplications.indexWhere((a) => a.id == appId);
      if (idx == -1) throw Exception('Booking not found.');
      final app = _demoApplications[idx];
      if (app.isPending) {
        _demoApplications[idx] = app.copyWith(
          status: 'withdrawn',
          cancelledBy: 'worker',
          cancelledAt: DateTime.now(),
          isLateCancel: false,
        );
        return {
          'application_id': appId,
          'application_status': 'withdrawn',
          'is_late_cancel': false,
        };
      }
      final isLate = app.shift?.isWithin12HoursOfStart == true;
      _demoApplications[idx] = app.copyWith(
        status: 'cancelled',
        cancelledBy: 'worker',
        cancelledAt: DateTime.now(),
        isLateCancel: isLate,
      );
      _syncDemoShiftSlots(app.shiftId);
      return {
        'application_id': appId,
        'application_status': 'cancelled',
        'is_late_cancel': isLate,
      };
    }

    final res = await _db.rpc(
      'worker_cancel_booking',
      params: {'p_application_id': appId},
    );
    if (res is Map<String, dynamic>) return res;
    return {'application_id': appId};
  }

  Future<Map<String, dynamic>> employerCancelShift(
    String shiftId, {
    String? reason,
  }) async {
    if (!isLive) {
      final idx = _demoShifts.indexWhere((s) => s.id == shiftId);
      if (idx != -1) {
        _demoShifts[idx] = _demoShifts[idx].copyWith(status: 'cancelled');
      }
      return {'shift_id': shiftId, 'status': 'cancelled'};
    }

    final cleanReason = reason?.trim();
    try {
      final res = await _db.rpc(
        'employer_cancel_shift',
        params: {
          'p_shift_id': shiftId,
          if (cleanReason != null && cleanReason.isNotEmpty)
            'p_reason': cleanReason,
        },
      );
      if (res is Map<String, dynamic>) return res;
      return {'shift_id': shiftId, 'status': 'cancelled'};
    } catch (_) {
      // Backwards-compatible fallback if migration 20261231 is not yet applied
      if (cleanReason != null && cleanReason.isNotEmpty) {
        final res = await _db.rpc(
          'employer_cancel_shift',
          params: {'p_shift_id': shiftId},
        );
        if (res is Map<String, dynamic>) return res;
        return {'shift_id': shiftId, 'status': 'cancelled'};
      }
      rethrow;
    }
  }

  Future<List<ReliabilityEventModel>> fetchMyReliabilityHistory({
    int limit = 25,
  }) async {
    if (!isLive) {
      final now = DateTime.now();
      return [
        ReliabilityEventModel(
          id: 'rel-demo-1',
          workerId: _demoUser?.id ?? 'worker-demo-self',
          eventType: 'completed_on_time',
          isScored: true,
          isPositive: true,
          scoreBefore: 96,
          scoreAfter: 98,
          streakBefore: 4,
          streakAfter: 5,
          tierBefore: 'gold',
          tierAfter: 'gold',
          summary: 'Completed "Event Crew - BMICH" On Time • Rated 5★',
          shiftTitle: 'Event Crew - BMICH',
          createdAt: now.subtract(const Duration(days: 2)),
        ),
        ReliabilityEventModel(
          id: 'rel-demo-2',
          workerId: _demoUser?.id ?? 'worker-demo-self',
          eventType: 'completed_on_time',
          isScored: true,
          isPositive: true,
          scoreBefore: 95,
          scoreAfter: 96,
          streakBefore: 3,
          streakAfter: 4,
          tierBefore: 'gold',
          tierAfter: 'gold',
          summary: 'Completed "Retail Cashier - Crescat" On Time',
          shiftTitle: 'Retail Cashier - Crescat',
          createdAt: now.subtract(const Duration(days: 6)),
        ),
      ];
    }
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return [];
    try {
      final rows = await _db.rpc(
        'get_my_reliability_history',
        params: {'p_limit': limit},
      );
      if (rows is List) {
        return rows
            .map((e) =>
                ReliabilityEventModel.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  // --------------------------------------------------------------------------
  // REALTIME SUBSCRIPTIONS (APPLICATIONS, NOTIFICATIONS, IN-APP CHAT)
  // --------------------------------------------------------------------------
  RealtimeChannel? subscribeToApplicationsRealtime({
    String? shiftId,
    String? workerId,
    required void Function() onChanged,
  }) {
    if (!isLive) return null;
    PostgresChangeFilter? filter;
    if (shiftId != null && shiftId.isNotEmpty) {
      filter = PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'shift_id',
        value: shiftId,
      );
    } else if (workerId != null && workerId.isNotEmpty) {
      filter = PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'worker_id',
        value: workerId,
      );
    }

    final channel = _db
        .channel(_nextChannelName('earnzi-apps-live'))
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'applications',
          filter: filter,
          callback: (_) => onChanged(),
        )
        .subscribe();
    return channel;
  }

  RealtimeChannel? subscribeToNotificationsRealtime(
    String userId,
    void Function(AppNotification notification) onNotification,
  ) {
    if (!isLive || userId.isEmpty) return null;
    final channel = _db
        .channel(_nextChannelName('earnzi-notif-live'))
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (payload) {
            if (payload.newRecord.isNotEmpty) {
              onNotification(
                AppNotification.fromMap(
                  Map<String, dynamic>.from(payload.newRecord),
                ),
              );
            }
          },
        )
        .subscribe();
    return channel;
  }

  Future<List<AppNotification>> fetchNotifications({int limit = 30}) async {
    if (!isLive) return List<AppNotification>.from(_demoNotifications);
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return [];
    try {
      final rows = await _db
          .from('notifications')
          .select()
          .eq('user_id', uid)
          .order('created_at', ascending: false)
          .limit(limit);
      return (rows as List)
          .map((e) => AppNotification.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> markNotificationRead(String notificationId) async {
    if (!isLive) {
      final idx = _demoNotifications.indexWhere((n) => n.id == notificationId);
      if (idx != -1) {
        _demoNotifications[idx] = _demoNotifications[idx].copyWith(isRead: true);
      }
      return;
    }
    try {
      await _db
          .from('notifications')
          .update({'is_read': true})
          .eq('id', notificationId);
    } catch (_) {}
  }

  Future<void> markAllNotificationsRead() async {
    if (!isLive) {
      for (int i = 0; i < _demoNotifications.length; i++) {
        _demoNotifications[i] = _demoNotifications[i].copyWith(isRead: true);
      }
      return;
    }
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    try {
      await _db
          .from('notifications')
          .update({'is_read': true})
          .eq('user_id', uid)
          .eq('is_read', false);
    } catch (_) {}
  }

  // --------------------------------------------------------------------------
  // 100% IN-APP SHIFT CHAT (Text + Private Voice Notes)
  // --------------------------------------------------------------------------
  static const String voiceNotesBucket = 'chat-voice-notes';
  final Map<String, ({String url, DateTime expiresAt})> _signedVoiceUrlCache =
      {};

  /// Resolves the shift chat context (`shiftId`, `applicationId`, `peerId`,
  /// `peerName`, `shiftTitle`) for a given `applicationId` so tapping a native
  /// chat push notification opens the exact chat thread cleanly.
  Future<
      ({
        String shiftId,
        String applicationId,
        String peerId,
        String peerName,
        String shiftTitle,
      })?> fetchChatContextByApplicationId(String applicationId) async {
    if (applicationId.isEmpty) return null;
    if (!isLive) {
      final app = _demoApplications
          .where((a) => a.id == applicationId)
          .firstOrNull;
      if (app == null) return null;
      return (
        shiftId: app.shiftId,
        applicationId: app.id,
        peerId: app.shift?.employerId ?? app.workerId,
        peerName:
            app.shift?.employerName ?? app.worker?.fullName ?? 'EarnZI User',
        shiftTitle: app.shift?.title ?? 'Shift Chat',
      );
    }

    final uid = _db.auth.currentUser?.id;
    if (uid == null) return null;

    // Fast path: single-round-trip RPC (migration 20261231)
    try {
      final ctxRow = await _db.rpc(
        'get_chat_context',
        params: {'p_application_id': applicationId},
      );
      if (ctxRow is Map && ctxRow['shift_id'] != null) {
        final m = Map<String, dynamic>.from(ctxRow);
        return (
          shiftId: (m['shift_id'] ?? '').toString(),
          applicationId: (m['application_id'] ?? applicationId).toString(),
          peerId: (m['peer_id'] ?? '').toString(),
          peerName: (m['peer_name'] ?? 'EarnZI User').toString(),
          shiftTitle: (m['shift_title'] ?? 'Shift Chat').toString(),
        );
      }
    } catch (_) {}

    try {
      // Fallback 1: check worker's own applications
      final myApps = await fetchMyApplications();
      for (final a in myApps) {
        if (a.id == applicationId) {
          final shift = a.shift;
          return (
            shiftId: a.shiftId,
            applicationId: a.id,
            peerId: shift?.employerId ?? '',
            peerName: shift?.employerName ?? 'Employer',
            shiftTitle: shift?.title ?? 'Shift Chat',
          );
        }
      }

      // Fallback 2: check employer's shifts & applicants
      final myShifts = await fetchEmployerShifts();
      for (final s in myShifts) {
        final applicants = await fetchShiftApplicants(s.id);
        for (final a in applicants) {
          if (a.id == applicationId) {
            return (
              shiftId: s.id,
              applicationId: a.id,
              peerId: a.workerId,
              peerName: a.worker?.fullName ?? 'Worker',
              shiftTitle: s.title,
            );
          }
        }
      }
    } catch (_) {}
    return null;
  }

  Future<List<ShiftMessage>> fetchShiftMessages(String applicationId) async {
    if (!isLive) {
      return _demoMessages
          .where((m) => m.applicationId == applicationId)
          .toList();
    }
    final rows = await _db
        .from('shift_messages')
        .select()
        .eq('application_id', applicationId)
        .order('created_at', ascending: true);
    return (rows as List)
        .map((e) => ShiftMessage.fromMap(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<ShiftMessage> sendShiftMessage({
    required String shiftId,
    required String applicationId,
    required String recipientId,
    required String body,
  }) async {
    final trimmed = body.trim();
    if (trimmed.isEmpty) {
      throw Exception('Message cannot be empty.');
    }
    if (!isLive) {
      final msg = ShiftMessage(
        id: 'msg-${DateTime.now().millisecondsSinceEpoch}',
        shiftId: shiftId,
        applicationId: applicationId,
        senderId: _demoUser?.id ?? 'demo-self',
        recipientId: recipientId,
        body: trimmed,
        createdAt: DateTime.now(),
      );
      _demoMessages.add(msg);
      return msg;
    }
    final uid = _db.auth.currentUser?.id;
    if (uid == null) throw Exception('Authentication required.');
    final row = await _db
        .from('shift_messages')
        .insert({
          'shift_id': shiftId,
          'application_id': applicationId,
          'sender_id': uid,
          'recipient_id': recipientId,
          'body': trimmed,
          'message_type': 'text',
        })
        .select()
        .single();
    return ShiftMessage.fromMap(Map<String, dynamic>.from(row));
  }

  Future<ShiftMessage> sendVoiceShiftMessage({
    required String shiftId,
    required String applicationId,
    required String recipientId,
    required Uint8List audioBytes,
    required String mimeType,
    required String fileExtension,
    required int durationSec,
  }) async {
    if (audioBytes.isEmpty) {
      throw Exception('Voice note recording was empty.');
    }
    final clampedDuration = durationSec.clamp(1, 60);
    final safeExt =
        fileExtension.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toLowerCase();
    final ext = safeExt.isEmpty ? 'm4a' : safeExt;

    if (!isLive) {
      final msg = ShiftMessage(
        id: 'voice-${DateTime.now().millisecondsSinceEpoch}',
        shiftId: shiftId,
        applicationId: applicationId,
        senderId: _demoUser?.id ?? 'demo-self',
        recipientId: recipientId,
        body: 'Sent a voice note',
        messageType: 'voice',
        audioPath: '$applicationId/demo.$ext',
        audioMime: mimeType,
        audioDurationSec: clampedDuration,
        createdAt: DateTime.now(),
      );
      _demoMessages.add(msg);
      return msg;
    }

    final uid = _db.auth.currentUser?.id;
    if (uid == null) throw Exception('Authentication required.');

    final shortUid = uid.replaceAll('-', '').substring(0, 8);
    final audioPath =
        '$applicationId/${DateTime.now().millisecondsSinceEpoch}_$shortUid.$ext';

    await _db.storage.from(voiceNotesBucket).uploadBinary(
          audioPath,
          audioBytes,
          fileOptions: FileOptions(
            contentType: mimeType,
            upsert: false,
          ),
        );

    final row = await _db
        .from('shift_messages')
        .insert({
          'shift_id': shiftId,
          'application_id': applicationId,
          'sender_id': uid,
          'recipient_id': recipientId,
          'body': 'Sent a voice note',
          'message_type': 'voice',
          'audio_path': audioPath,
          'audio_mime': mimeType,
          'audio_duration_sec': clampedDuration,
        })
        .select()
        .single();
    return ShiftMessage.fromMap(Map<String, dynamic>.from(row));
  }

  void evictVoiceNoteSignedUrl(String audioPath) {
    _signedVoiceUrlCache.remove(audioPath);
  }

  Future<String> getVoiceNoteSignedUrl(
    String audioPath, {
    bool forceRefresh = false,
  }) async {
    if (!isLive) {
      throw Exception('Voice playback requires live Supabase connection.');
    }
    final now = DateTime.now();
    if (!forceRefresh) {
      final cached = _signedVoiceUrlCache[audioPath];
      if (cached != null &&
          cached.expiresAt.isAfter(now.add(const Duration(minutes: 5)))) {
        return cached.url;
      }
    }

    const ttlSeconds = 3600; // 1-hour private signed URL (enforced by Storage RLS)
    final url = await _db.storage
        .from(voiceNotesBucket)
        .createSignedUrl(audioPath, ttlSeconds);

    _signedVoiceUrlCache[audioPath] = (
      url: url,
      expiresAt: now.add(const Duration(seconds: ttlSeconds)),
    );
    return url;
  }

  RealtimeChannel? subscribeToShiftMessagesRealtime(
    String applicationId,
    void Function(ShiftMessage msg) onMessage, {
    void Function(ShiftMessage msg)? onMessageUpdated,
  }) {
    if (!isLive || applicationId.isEmpty) return null;
    final channel = _db
        .channel(_nextChannelName('earnzi-chat-$applicationId'))
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'shift_messages',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'application_id',
            value: applicationId,
          ),
          callback: (payload) {
            if (payload.newRecord.isNotEmpty) {
              onMessage(
                ShiftMessage.fromMap(
                  Map<String, dynamic>.from(payload.newRecord),
                ),
              );
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'shift_messages',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'application_id',
            value: applicationId,
          ),
          callback: (payload) {
            if (onMessageUpdated != null && payload.newRecord.isNotEmpty) {
              onMessageUpdated(
                ShiftMessage.fromMap(
                  Map<String, dynamic>.from(payload.newRecord),
                ),
              );
            }
          },
        )
        .subscribe();
    return channel;
  }

  Future<List<UserProfile>> fetchFavoriteCrew() async {
    if (!isLive) {
      return _seedDemoWorkers()
          .where((w) => _demoFavoriteWorkerIds.contains(w.id))
          .toList();
    }
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return [];
    final rows = await _db.rpc('get_favorite_crew_public');
    return (rows as List).map((e) {
      final m = Map<String, dynamic>.from(e as Map);
      m['is_favorite'] = true;
      return UserProfile.fromMap(m);
    }).toList();
  }

  Future<bool> toggleFavoriteWorker(String workerId) async {
    if (!isLive) {
      if (_demoFavoriteWorkerIds.contains(workerId)) {
        _demoFavoriteWorkerIds.remove(workerId);
        return false;
      } else {
        _demoFavoriteWorkerIds.add(workerId);
        return true;
      }
    }
    final res = await _db.rpc(
      'toggle_favorite_worker',
      params: {'p_worker_id': workerId},
    );
    if (res is Map) {
      return res['is_favorite'] == true;
    }
    return true;
  }

  // --------------------------------------------------------------------------
  // PHASE 2: FAVORITE CREW INVITES, NO-SHOW CONFIRMATION & STANDBY POOL
  // --------------------------------------------------------------------------
  Future<void> setStandbyAlertsEnabled(bool enabled) async {
    await updateProfile({'standby_alerts_enabled': enabled});
  }

  Future<int> employerInviteFavoriteWorkers(
    String shiftId, {
    List<String>? workerIds,
  }) async {
    if (!isLive) {
      return workerIds?.length ?? _demoFavoriteWorkerIds.length;
    }
    final res = await _db.rpc(
      'employer_invite_favorite_workers',
      params: {
        'p_shift_id': shiftId,
        'p_worker_ids': workerIds,
      },
    );
    if (res is Map) {
      return (res['invited_count'] as num?)?.toInt() ?? 0;
    }
    return 0;
  }

  Future<void> employerPublishShiftPublic(String shiftId) async {
    if (!isLive) {
      final idx = _demoShifts.indexWhere((s) => s.id == shiftId);
      if (idx != -1) {
        _demoShifts[idx] = _demoShifts[idx].copyWith(
          visibilityMode: 'public',
          clearPublicReleaseAt: true,
        );
      }
      return;
    }
    await _db.rpc(
      'employer_publish_shift_public',
      params: {'p_shift_id': shiftId},
    );
  }

  Future<void> employerToggleAutoRelease(String shiftId, bool enabled) async {
    if (!isLive) {
      final idx = _demoShifts.indexWhere((s) => s.id == shiftId);
      if (idx != -1) {
        _demoShifts[idx] =
            _demoShifts[idx].copyWith(autoReleaseUnconfirmed: enabled);
      }
      return;
    }
    await _db.rpc(
      'employer_toggle_auto_release',
      params: {'p_shift_id': shiftId, 'p_enabled': enabled},
    );
  }

  Future<List<ShiftInviteModel>> fetchMyShiftInvites() async {
    if (!isLive) {
      return _demoInvites.where((i) => i.isPending).toList();
    }
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return [];
    try {
      final rows = await _db.rpc('get_my_shift_invites');
      if (rows is List) {
        return rows
            .map((e) =>
                ShiftInviteModel.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<Map<String, dynamic>> workerRespondShiftInvite(
    String inviteId, {
    required bool accept,
  }) async {
    if (!isLive) {
      _demoInvites.removeWhere((i) => i.id == inviteId);
      return {'invite_id': inviteId, 'status': accept ? 'accepted' : 'declined'};
    }
    final res = await _db.rpc(
      'worker_respond_shift_invite',
      params: {'p_invite_id': inviteId, 'p_accept': accept},
    );
    if (res is Map<String, dynamic>) return res;
    return {'invite_id': inviteId, 'status': accept ? 'accepted' : 'declined'};
  }

  Future<void> workerConfirmAttendance(String applicationId) async {
    if (!isLive) {
      final idx = _demoApplications.indexWhere((a) => a.id == applicationId);
      if (idx != -1) {
        _demoApplications[idx] = _demoApplications[idx].copyWith(
          confirmationStatus: 'confirmed',
          confirmedAt: DateTime.now(),
        );
      }
      return;
    }
    await _db.rpc(
      'worker_confirm_attendance',
      params: {'p_application_id': applicationId},
    );
  }

  Future<void> workerMarkHeadingToWorkplace(String applicationId) async {
    if (!isLive) {
      final idx = _demoApplications.indexWhere((a) => a.id == applicationId);
      if (idx != -1) {
        _demoApplications[idx] = _demoApplications[idx].copyWith(
          confirmationStatus: 'on_my_way',
          onMyWayAt: DateTime.now(),
        );
      }
      return;
    }
    await _db.rpc(
      'worker_mark_on_my_way',
      params: {'p_application_id': applicationId},
    );
  }

  Future<Map<String, dynamic>> employerReleaseUnconfirmedWorker(
    String applicationId, {
    bool triggerStandby = false,
    double surgeBonus = 0,
    double radiusKm = 10.0,
  }) async {
    if (!isLive) {
      final idx = _demoApplications.indexWhere((a) => a.id == applicationId);
      if (idx != -1) {
        final app = _demoApplications[idx];
        _demoApplications[idx] = app.copyWith(
          status: 'cancelled',
          confirmationStatus: 'released_unconfirmed',
          cancelledBy: 'employer',
          cancelledAt: DateTime.now(),
        );
        _syncDemoShiftSlots(app.shiftId);
      }
      return {'application_id': applicationId};
    }
    final res = await _db.rpc(
      'employer_release_unconfirmed_worker',
      params: {
        'p_application_id': applicationId,
        'p_trigger_standby': triggerStandby,
        'p_surge_bonus': surgeBonus,
        'p_radius_km': radiusKm,
      },
    );
    if (res is Map<String, dynamic>) return res;
    return {'application_id': applicationId};
  }

  Future<Map<String, dynamic>> employerTriggerStandby(
    String shiftId, {
    double surgeBonus = 0,
    double radiusKm = 10.0,
  }) async {
    if (!isLive) {
      final idx = _demoShifts.indexWhere((s) => s.id == shiftId);
      if (idx != -1) {
        _demoShifts[idx] = _demoShifts[idx].copyWith(
          standbyActive: true,
          standbySurgeBonus: surgeBonus,
          isUrgent: true,
        );
      }
      return {
        'shift_id': shiftId,
        'standby_active': true,
        'surge_bonus_amount': surgeBonus,
        'total_notified': 6,
      };
    }
    final res = await _db.rpc(
      'employer_trigger_standby',
      params: {
        'p_shift_id': shiftId,
        'p_surge_bonus': surgeBonus,
        'p_radius_km': radiusKm,
      },
    );
    if (res is Map<String, dynamic>) return res;
    return {'shift_id': shiftId, 'standby_active': true};
  }

  Future<List<StandbyAlertModel>> fetchMyStandbyAlerts() async {
    if (!isLive) {
      return List<StandbyAlertModel>.from(_demoStandbyAlerts);
    }
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return [];
    try {
      final rows = await _db.rpc('get_my_standby_alerts');
      if (rows is List) {
        return rows
            .map((e) =>
                StandbyAlertModel.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<Map<String, dynamic>> workerRespondStandbyShift(String shiftId) async {
    if (!isLive) {
      final canInstant = _demoUser?.canInstantBook == true;
      _demoStandbyAlerts.removeWhere((a) => a.shiftId == shiftId);
      return {
        'shift_id': shiftId,
        'instant_accepted': canInstant,
        'application_status': canInstant ? 'accepted' : 'pending',
      };
    }
    final res = await _db.rpc(
      'worker_respond_standby_shift',
      params: {'p_shift_id': shiftId},
    );
    if (res is Map<String, dynamic>) return res;
    return {'shift_id': shiftId};
  }

  RealtimeChannel? subscribeToShiftInvitesRealtime(
    String workerId,
    void Function() onChanged,
  ) {
    if (!isLive || workerId.isEmpty) return null;
    return _db
        .channel(_nextChannelName('earnzi-invites-$workerId'))
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'shift_invites',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'worker_id',
            value: workerId,
          ),
          callback: (_) => onChanged(),
        )
        .subscribe();
  }

  RealtimeChannel? subscribeToStandbyAlertsRealtime(
    String workerId,
    void Function() onChanged,
  ) {
    if (!isLive || workerId.isEmpty) return null;
    return _db
        .channel(_nextChannelName('earnzi-standby-$workerId'))
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'standby_alerts',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'worker_id',
            value: workerId,
          ),
          callback: (_) => onChanged(),
        )
        .subscribe();
  }

  Future<void> hydrateSavedShiftIds() async {
    if (!isLive) return;
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final rows = await _db
          .from('saved_shifts')
          .select('shift_id')
          .eq('user_id', uid);
      _demoSavedIds
        ..clear()
        ..addAll(
          (rows as List)
              .map((r) => (r is Map ? r['shift_id']?.toString() : null) ?? '')
              .where((id) => id.isNotEmpty),
        );
    } catch (_) {}
  }

  bool isShiftSaved(String shiftId) => _demoSavedIds.contains(shiftId);

  Future<void> toggleSaveShift(String shiftId) async {
    if (!isLive) {
      if (_demoSavedIds.contains(shiftId)) {
        _demoSavedIds.remove(shiftId);
      } else {
        _demoSavedIds.add(shiftId);
      }
      return;
    }
    final uid = _db.auth.currentUser?.id;
    if (uid == null) throw Exception('Please sign in to save shifts.');
    final existing = await _db
        .from('saved_shifts')
        .select('id')
        .eq('user_id', uid)
        .eq('shift_id', shiftId)
        .maybeSingle();
    if (existing != null) {
      await _db.from('saved_shifts').delete().eq('id', existing['id']);
      _demoSavedIds.remove(shiftId);
    } else {
      await _db
          .from('saved_shifts')
          .insert({'user_id': uid, 'shift_id': shiftId});
      _demoSavedIds.add(shiftId);
    }
  }

  // --------------------------------------------------------------------------
  // REVIEWS, REPORTS & APP VERSION CHECK
  // --------------------------------------------------------------------------
  Future<Set<String>> fetchMyReviewedShiftIds() async {
    if (!isLive) return const {};
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return const {};
    try {
      final rows = await _db
          .from('reviews')
          .select('shift_id')
          .eq('reviewer_id', uid);
      return (rows as List)
          .map((r) => (r is Map ? r['shift_id']?.toString() : null) ?? '')
          .where((id) => id.isNotEmpty)
          .toSet();
    } catch (_) {
      return const {};
    }
  }

  Future<void> submitReview({
    required String shiftId,
    required String revieweeId,
    required int rating,
    required String comment,
    bool showedUp = true,
  }) async {
    if (!isLive) return;
    final uid = _db.auth.currentUser?.id;
    if (uid == null) throw Exception('Please sign in to submit a review.');
    await _db.from('reviews').insert({
      'shift_id': shiftId,
      'reviewer_id': uid,
      'reviewee_id': revieweeId,
      'rating': rating,
      'comment': comment.trim(),
      'showed_up': showedUp,
    });
  }

  Future<void> reportShift(String shiftId, String reason) async {
    if (!isLive) return;
    final uid = _db.auth.currentUser?.id;
    if (uid == null) throw Exception('Please sign in to report a shift.');
    await _db.from('reports').insert({
      'shift_id': shiftId,
      'reporter_id': uid,
      'reason': reason.trim(),
    });
  }

  Future<Map<String, String>> fetchAppConfig() async {
    if (!isLive) {
      return {
        'latest_android_version': AppConfig.appVersion,
        'apk_download_url': '',
        'force_update': 'false',
      };
    }
    final rows = await _db.from('app_config').select();
    final map = <String, String>{};
    for (final r in rows as List) {
      map[r['key'].toString()] = r['value'].toString();
    }
    return map;
  }

  // --------------------------------------------------------------------------
  // REALISTIC SRI LANKAN DEMO DATA (Matches EarnZI Mockups)
  // --------------------------------------------------------------------------
  static UserProfile _makeDemoUser({
    required String email,
    required String role,
    String fullName = 'Kasun Perera',
    String phone = '0771234567',
    String city = 'Colombo',
    bool isUniStudent = true,
    String? universityName = 'University of Sri Jayewardenepura',
    String? businessName = 'Coffee Bean & Tea Leaf',
    bool onboardingCompleted = true,
    List<String> skills = const ['Event Crew', 'Cashier', 'Ushering'],
  }) {
    return UserProfile(
      id: 'worker-demo-self',
      fullName: fullName,
      email: email,
      phone: phone,
      whatsapp: phone,
      city: city,
      role: role,
      experienceSummary: '2+ yrs Barista & Events',
      skills: skills,
      languages: const ['Sinhala', 'English'],
      hasBike: true,
      hasLicense: true,
      availability: const ['Weekends', 'After Lectures'],
      onboardingCompleted: onboardingCompleted,
      isUniStudent: isUniStudent,
      universityName: universityName,
      employerType: 'business',
      businessName: businessName,
      verificationStatus: 'unverified',
      isVerified: false,
      reliabilityScore: 98,
      workerTier: 'gold',
      onTimeStreak: 5,
      bestStreak: 7,
      tierShiftsCompleted: 18,
      uniqueEmployersCompleted: 2,
      ratingAvg: 4.9,
      reviewCount: 24,
      shiftsCompleted: 18,
      totalEarned: 42500,
      createdAt: DateTime(2025, 10, 1),
    );
  }

  static List<UserProfile> _seedDemoWorkers() {
    return [
      UserProfile(
        id: 'worker-demo-1',
        fullName: 'Kasun Perera',
        email: '',
        phone: '94771234567',
        whatsapp: '94771234567',
        city: 'Nugegoda',
        skills: const ['Event Crew', 'Catering / Waiter', 'Ushering'],
        languages: const ['Sinhala', 'English'],
        hasBike: true,
        hasLicense: true,
        availability: const ['Weekends', 'After Lectures'],
        onboardingCompleted: true,
        isUniStudent: true,
        universityName: 'University of Sri Jayewardenepura',
        isVerified: true,
        verificationStatus: 'approved',
        reliabilityScore: 96,
        workerTier: 'pro',
        onTimeStreak: 8,
        tierShiftsCompleted: 26,
        uniqueEmployersCompleted: 3,
        workerDistanceKm: 2.4,
        ratingAvg: 4.9,
        reviewCount: 24,
        shiftsCompleted: 26,
        totalEarned: 42500,
        createdAt: DateTime(2025, 10, 1),
      ),
      UserProfile(
        id: 'worker-demo-2',
        fullName: 'Dilini Fernando',
        email: '',
        phone: '94712345678',
        whatsapp: '94712345678',
        city: 'Colombo',
        skills: const ['Brand Promoter', 'Cashier', 'Data Entry'],
        languages: const ['Sinhala', 'English', 'Tamil'],
        availability: const ['Flexible', 'Weekends'],
        onboardingCompleted: true,
        isUniStudent: true,
        universityName: 'University of Colombo',
        isVerified: true,
        verificationStatus: 'approved',
        reliabilityScore: 94,
        workerTier: 'gold',
        onTimeStreak: 5,
        tierShiftsCompleted: 14,
        uniqueEmployersCompleted: 2,
        workerDistanceKm: 4.1,
        ratingAvg: 4.8,
        reviewCount: 16,
        shiftsCompleted: 14,
        totalEarned: 34800,
        createdAt: DateTime(2025, 11, 1),
      ),
      UserProfile(
        id: 'worker-demo-3',
        fullName: 'Amila Silva',
        email: '',
        phone: '94763456789',
        whatsapp: '94763456789',
        city: 'Maharagama',
        skills: const ['Bike Rider', 'Delivery Helper', 'Packing & Sorting'],
        languages: const ['Sinhala'],
        hasBike: true,
        hasLicense: true,
        availability: const ['Flexible'],
        onboardingCompleted: true,
        isUniStudent: false,
        isVerified: true,
        verificationStatus: 'approved',
        reliabilityScore: 92,
        workerTier: 'silver',
        onTimeStreak: 3,
        tierShiftsCompleted: 6,
        uniqueEmployersCompleted: 2,
        workerDistanceKm: 6.3,
        ratingAvg: 4.7,
        reviewCount: 6,
        shiftsCompleted: 6,
        totalEarned: 22900,
        createdAt: DateTime(2025, 12, 1),
      ),
    ];
  }

  static List<ShiftModel> _seedDemoShifts() {
    final now = DateTime.now();
    return [
      ShiftModel(
        id: 'shift-demo-1',
        employerId: 'emp-1',
        employerName: 'BMICH Events Partner',
        employerWhatsapp: '94771112222',
        employerVerified: true,
        title: 'Event Crew - BMICH',
        category: 'Events',
        workMode: 'physical',
        bookingMode: 'instant',
        venueName: 'BMICH (Sirimavo Bandaranaike Hall), Colombo 07',
        city: 'Colombo',
        address: 'Bauddhaloka Mawatha, Colombo 07',
        lat: 6.9016,
        lng: 79.8732,
        shiftDate: now,
        startTime: '5:00 PM',
        endTime: '10:00 PM',
        durationHours: 5.0,
        payRateType: 'fixed',
        payAmount: 2500,
        hourlyRate: 500,
        slotsTotal: 5,
        slotsFilled: 3,
        mealsIncluded: true,
        transportAllowance: true,
        instantPayout: true,
        isUrgent: true,
        description:
            'Assisting with venue setup, attendee registration, and ushering for an international conference.',
        requirements:
            'Smart casual attire, punctual, fluent in English/Sinhala. University students encouraged!',
        status: 'open',
      ),
      ShiftModel(
        id: 'shift-demo-2',
        employerId: 'emp-2',
        employerName: 'Crescat Retail Group',
        employerWhatsapp: '94772223333',
        employerVerified: true,
        title: 'Retail Cashier - Crescat',
        category: 'Retail',
        workMode: 'physical',
        venueName: 'Crescat Boulevard, Kollupitiya',
        city: 'Colombo',
        address: 'Galle Road, Colombo 03',
        lat: 6.9175,
        lng: 79.8482,
        shiftDate: now.add(const Duration(days: 1)),
        startTime: '10:00 AM',
        endTime: '5:00 PM',
        durationHours: 7.0,
        payRateType: 'fixed',
        payAmount: 3000,
        hourlyRate: 430,
        slotsTotal: 3,
        slotsFilled: 1,
        mealsIncluded: true,
        transportAllowance: false,
        instantPayout: false,
        isUrgent: false,
        description:
            'Operating POS billing counter and welcoming shoppers during our weekend sale event.',
        requirements:
            'Basic computer literacy, friendly attitude, neat dress code.',
        status: 'open',
      ),
      ShiftModel(
        id: 'shift-demo-3',
        employerId: 'emp-3',
        employerName: 'Coffee Bean & Tea Leaf',
        employerWhatsapp: '94773334444',
        employerVerified: true,
        title: 'Cafe Barista - Nugegoda',
        category: 'Cafe',
        workMode: 'physical',
        venueName: 'Coffee Bean & Tea Leaf, Nugegoda',
        city: 'Nugegoda',
        address: 'High Level Road, Nugegoda',
        lat: 6.8669,
        lng: 79.8938,
        shiftDate: now,
        startTime: '8:00 AM',
        endTime: '4:00 PM',
        durationHours: 8.0,
        payRateType: 'fixed',
        payAmount: 3200,
        hourlyRate: 400,
        slotsTotal: 5,
        slotsFilled: 3,
        mealsIncluded: true,
        transportAllowance: true,
        instantPayout: true,
        isUrgent: false,
        description:
            'Preparing hot/iced beverages, taking counter orders, and keeping cafe station spotless.',
        requirements:
            'Prior cafe or customer service experience preferred. Energetic & punctual.',
        status: 'open',
      ),
      ShiftModel(
        id: 'shift-demo-4',
        employerId: 'emp-4',
        employerName: 'Kandy Brand Activations',
        employerWhatsapp: '94774445555',
        employerVerified: true,
        title: 'Weekend Brand Promoter',
        category: 'Promotions',
        workMode: 'physical',
        venueName: 'Kandy City Centre (KCC)',
        city: 'Kandy',
        address: 'Dalada Veediya, Kandy',
        lat: 7.2918,
        lng: 80.6373,
        shiftDate: now.add(const Duration(days: 2)),
        startTime: '11:00 AM',
        endTime: '6:00 PM',
        durationHours: 7.0,
        payRateType: 'fixed',
        payAmount: 3500,
        hourlyRate: 500,
        slotsTotal: 4,
        slotsFilled: 2,
        mealsIncluded: true,
        transportAllowance: false,
        instantPayout: true,
        isUrgent: true,
        description:
            'Product sampling and customer engagement at our weekend pop-up booth.',
        requirements:
            'Confident communication in English/Sinhala. University undergraduates welcome.',
        status: 'open',
      ),
      ShiftModel(
        id: 'shift-demo-5',
        employerId: 'emp-5',
        employerName: 'Lanka Digital Studio',
        employerWhatsapp: '94775556666',
        employerVerified: true,
        title: 'Canva Social Media Flyers (Remote)',
        category: 'Online',
        workMode: 'online',
        venueName: 'Remote • Work from Home',
        city: 'Colombo',
        address: 'Online Submission',
        shiftDate: now.add(const Duration(days: 2)),
        startTime: 'Flexible',
        endTime: 'Flexible',
        durationHours: 4.0,
        payRateType: 'fixed',
        payAmount: 2000,
        hourlyRate: 500,
        slotsTotal: 2,
        slotsFilled: 0,
        mealsIncluded: false,
        transportAllowance: false,
        instantPayout: true,
        isUrgent: false,
        description:
            'Design 5 clean Instagram & WhatsApp promotional graphics for a fashion store.',
        requirements: 'Canva or Figma experience. Deliver within 24 hours.',
        status: 'open',
      ),
    ];
  }

  static List<ApplicationModel> _seedDemoApplications() {
    final shifts = _seedDemoShifts();
    final workers = _seedDemoWorkers();
    return [
      ApplicationModel(
        id: 'app-demo-1',
        shiftId: shifts[2].id,
        workerId: workers[0].id,
        status: 'pending',
        appliedAt: DateTime.now().subtract(const Duration(hours: 2)),
        shift: shifts[2],
        worker: workers[0],
      ),
      ApplicationModel(
        id: 'app-demo-2',
        shiftId: shifts[2].id,
        workerId: workers[1].id,
        status: 'pending',
        appliedAt: DateTime.now().subtract(const Duration(hours: 3)),
        shift: shifts[2],
        worker: workers[1],
      ),
      ApplicationModel(
        id: 'app-demo-3',
        shiftId: shifts[2].id,
        workerId: workers[2].id,
        status: 'accepted',
        appliedAt: DateTime.now().subtract(const Duration(hours: 5)),
        shift: shifts[2],
        worker: workers[2],
      ),
      // Completed demo history for worker self
      ApplicationModel(
        id: 'app-demo-hist-1',
        shiftId: shifts[0].id,
        workerId: 'worker-demo-self',
        status: 'completed',
        appliedAt: DateTime.now().subtract(const Duration(days: 4)),
        shift: shifts[0],
      ),
      ApplicationModel(
        id: 'app-demo-hist-2',
        shiftId: shifts[1].id,
        workerId: 'worker-demo-self',
        status: 'completed',
        appliedAt: DateTime.now().subtract(const Duration(days: 10)),
        shift: shifts[1],
      ),
    ];
  }

  static List<EarningModel> _seedDemoEarnings() {
    final shifts = _seedDemoShifts();
    final now = DateTime.now();
    return [
      EarningModel(
        id: 'earn-demo-1',
        applicationId: 'app-demo-hist-1',
        shiftId: shifts[0].id,
        workerId: 'worker-demo-self',
        employerId: shifts[0].employerId,
        payRateType: shifts[0].payRateType,
        workedMinutes: 300,
        calculatedAmount: shifts[0].payAmount,
        paymentStatus: 'paid',
        paymentMethod: 'bank_transfer',
        paymentNote: 'Ref #BOC-88412',
        paidAt: now.subtract(const Duration(hours: 6)),
        createdAt: now.subtract(const Duration(hours: 6)),
        shiftTitle: shifts[0].title,
        shiftVenue: shifts[0].venueName,
        shiftDate: shifts[0].shiftDate,
        shiftCategory: shifts[0].category,
        employerName: shifts[0].employerName,
      ),
      EarningModel(
        id: 'earn-demo-2',
        applicationId: 'app-demo-hist-2',
        shiftId: shifts[1].id,
        workerId: 'worker-demo-self',
        employerId: shifts[1].employerId,
        payRateType: shifts[1].payRateType,
        workedMinutes: 420,
        calculatedAmount: shifts[1].payAmount,
        paymentStatus: 'pending',
        createdAt: now.subtract(const Duration(days: 1)),
        shiftTitle: shifts[1].title,
        shiftVenue: shifts[1].venueName,
        shiftDate: shifts[1].shiftDate,
        shiftCategory: shifts[1].category,
        employerName: shifts[1].employerName,
      ),
    ];
  }
}

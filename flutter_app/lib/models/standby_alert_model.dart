import 'shift_model.dart';

/// Represents an Urgent Standby Replacement alert sent to nearby opted-in workers.
class StandbyAlertModel {
  final String id;
  final String shiftId;
  final String workerId;
  final double? distanceKm;
  final double surgeBonusAmount;
  final String status; // 'notified', 'responded', 'accepted', 'expired', 'declined'
  final bool canInstantAccept; // Gold & Pro or Employer's Favorite Crew ONLY
  final bool isEmployerFavorite;
  final DateTime createdAt;
  final DateTime? respondedAt;
  final ShiftModel? shift;

  const StandbyAlertModel({
    required this.id,
    required this.shiftId,
    required this.workerId,
    this.distanceKm,
    this.surgeBonusAmount = 0,
    this.status = 'notified',
    this.canInstantAccept = false,
    this.isEmployerFavorite = false,
    required this.createdAt,
    this.respondedAt,
    this.shift,
  });

  bool get isNotified => status == 'notified';
  bool get isResponded => status == 'responded';
  bool get hasSurgeBonus => surgeBonusAmount > 0;

  double get estimatedTotalPay => (shift?.payAmount ?? 0) + surgeBonusAmount;

  StandbyAlertModel copyWith({
    String? status,
    DateTime? respondedAt,
  }) {
    return StandbyAlertModel(
      id: id,
      shiftId: shiftId,
      workerId: workerId,
      distanceKm: distanceKm,
      surgeBonusAmount: surgeBonusAmount,
      status: status ?? this.status,
      canInstantAccept: canInstantAccept,
      isEmployerFavorite: isEmployerFavorite,
      createdAt: createdAt,
      respondedAt: respondedAt ?? this.respondedAt,
      shift: shift,
    );
  }

  factory StandbyAlertModel.fromMap(Map<String, dynamic> map) {
    return StandbyAlertModel(
      id: (map['id'] ?? '').toString(),
      shiftId: (map['shift_id'] ?? '').toString(),
      workerId: (map['worker_id'] ?? '').toString(),
      distanceKm: (map['distance_km'] as num?)?.toDouble(),
      surgeBonusAmount: (map['surge_bonus_amount'] as num?)?.toDouble() ?? 0,
      status: (map['status'] ?? 'notified').toString(),
      canInstantAccept: map['can_instant_accept'] == true,
      isEmployerFavorite: map['is_employer_favorite'] == true,
      createdAt: DateTime.tryParse((map['created_at'] ?? '').toString())
              ?.toLocal() ??
          DateTime.now(),
      respondedAt: map['responded_at'] != null
          ? DateTime.tryParse(map['responded_at'].toString())?.toLocal()
          : null,
      shift: map['shift'] is Map<String, dynamic>
          ? ShiftModel.fromMap(map['shift'] as Map<String, dynamic>)
          : null,
    );
  }
}

import 'shift_model.dart';

/// Represents a direct or priority Favorite Crew shift invitation sent by an Employer.
class ShiftInviteModel {
  final String id;
  final String shiftId;
  final String employerId;
  final String workerId;
  final String status; // 'pending', 'accepted', 'declined', 'expired'
  final DateTime createdAt;
  final DateTime? respondedAt;
  final ShiftModel? shift;

  const ShiftInviteModel({
    required this.id,
    required this.shiftId,
    required this.employerId,
    required this.workerId,
    this.status = 'pending',
    required this.createdAt,
    this.respondedAt,
    this.shift,
  });

  bool get isPending => status == 'pending';

  factory ShiftInviteModel.fromMap(Map<String, dynamic> map) {
    return ShiftInviteModel(
      id: (map['id'] ?? '').toString(),
      shiftId: (map['shift_id'] ?? '').toString(),
      employerId: (map['employer_id'] ?? '').toString(),
      workerId: (map['worker_id'] ?? '').toString(),
      status: (map['status'] ?? 'pending').toString(),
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

import 'shift_model.dart';
import 'user_profile.dart';

class ApplicationModel {
  final String id;
  final String shiftId;
  final String workerId;
  final String status; // pending, accepted, rejected, completed, no_show, withdrawn
  final String note;
  final DateTime appliedAt;
  final ShiftModel? shift;
  final UserProfile? worker;

  const ApplicationModel({
    required this.id,
    required this.shiftId,
    required this.workerId,
    required this.status,
    this.note = '',
    required this.appliedAt,
    this.shift,
    this.worker,
  });

  factory ApplicationModel.fromMap(Map<String, dynamic> map) {
    return ApplicationModel(
      id: (map['id'] ?? '').toString(),
      shiftId: (map['shift_id'] ?? '').toString(),
      workerId: (map['worker_id'] ?? '').toString(),
      status: (map['status'] ?? 'pending').toString(),
      note: (map['note'] ?? '').toString(),
      appliedAt: DateTime.tryParse((map['applied_at'] ?? '').toString()) ??
          DateTime.now(),
      shift: map['shift'] is Map<String, dynamic>
          ? ShiftModel.fromMap(map['shift'] as Map<String, dynamic>)
          : null,
      worker: map['worker'] is Map<String, dynamic>
          ? UserProfile.fromMap(map['worker'] as Map<String, dynamic>)
          : null,
    );
  }
}

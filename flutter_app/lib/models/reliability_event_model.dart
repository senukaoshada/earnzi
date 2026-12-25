class ReliabilityEventModel {
  final String id;
  final String workerId;
  final String? applicationId;
  final String? shiftId;
  final String eventType;
  final bool isScored;
  final bool isPositive;
  final int? scoreBefore;
  final int? scoreAfter;
  final int? streakBefore;
  final int? streakAfter;
  final String? tierBefore;
  final String? tierAfter;
  final String summary;
  final String? shiftTitle;
  final String? shiftVenue;
  final DateTime createdAt;

  const ReliabilityEventModel({
    required this.id,
    required this.workerId,
    this.applicationId,
    this.shiftId,
    required this.eventType,
    this.isScored = true,
    this.isPositive = true,
    this.scoreBefore,
    this.scoreAfter,
    this.streakBefore,
    this.streakAfter,
    this.tierBefore,
    this.tierAfter,
    required this.summary,
    this.shiftTitle,
    this.shiftVenue,
    required this.createdAt,
  });

  int get scoreDelta =>
      (scoreBefore != null && scoreAfter != null) ? (scoreAfter! - scoreBefore!) : 0;

  bool get didUpgradeTier {
    if (tierBefore == null || tierAfter == null) return false;
    return _rank(tierAfter!) > _rank(tierBefore!);
  }

  static int _rank(String t) {
    switch (t.toLowerCase()) {
      case 'pro':
        return 3;
      case 'gold':
        return 2;
      case 'silver':
        return 1;
      default:
        return 0;
    }
  }

  factory ReliabilityEventModel.fromMap(Map<String, dynamic> map) {
    return ReliabilityEventModel(
      id: (map['id'] ?? '').toString(),
      workerId: (map['worker_id'] ?? '').toString(),
      applicationId: map['application_id']?.toString(),
      shiftId: map['shift_id']?.toString(),
      eventType: (map['event_type'] ?? 'completed_on_time').toString(),
      isScored: map['is_scored'] != false,
      isPositive: map['is_positive'] != false,
      scoreBefore: (map['score_before'] as num?)?.toInt(),
      scoreAfter: (map['score_after'] as num?)?.toInt(),
      streakBefore: (map['streak_before'] as num?)?.toInt(),
      streakAfter: (map['streak_after'] as num?)?.toInt(),
      tierBefore: map['tier_before']?.toString(),
      tierAfter: map['tier_after']?.toString(),
      summary: (map['summary'] ?? '').toString(),
      shiftTitle: map['shift_title']?.toString(),
      shiftVenue: map['shift_venue']?.toString(),
      createdAt: DateTime.tryParse((map['created_at'] ?? '').toString())
              ?.toLocal() ??
          DateTime.now(),
    );
  }
}

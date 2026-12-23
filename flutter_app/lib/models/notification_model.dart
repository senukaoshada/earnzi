class AppNotification {
  final String id;
  final String userId;
  final String? shiftId;
  final String? applicationId;
  final String type;
  final String title;
  final String body;
  final bool isRead;
  final DateTime createdAt;

  const AppNotification({
    required this.id,
    required this.userId,
    this.shiftId,
    this.applicationId,
    this.type = 'general',
    required this.title,
    required this.body,
    this.isRead = false,
    required this.createdAt,
  });

  AppNotification copyWith({bool? isRead}) {
    return AppNotification(
      id: id,
      userId: userId,
      shiftId: shiftId,
      applicationId: applicationId,
      type: type,
      title: title,
      body: body,
      isRead: isRead ?? this.isRead,
      createdAt: createdAt,
    );
  }

  factory AppNotification.fromMap(Map<String, dynamic> map) {
    return AppNotification(
      id: (map['id'] ?? '').toString(),
      userId: (map['user_id'] ?? '').toString(),
      shiftId: map['shift_id']?.toString(),
      applicationId: map['application_id']?.toString(),
      type: (map['type'] ?? 'general').toString(),
      title: (map['title'] ?? 'EarnZI Update').toString(),
      body: (map['body'] ?? '').toString(),
      isRead: map['is_read'] == true,
      createdAt: DateTime.tryParse((map['created_at'] ?? '').toString())
              ?.toLocal() ??
          DateTime.now(),
    );
  }
}

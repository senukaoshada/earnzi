class ShiftMessage {
  final String id;
  final String shiftId;
  final String applicationId;
  final String senderId;
  final String recipientId;
  final String body;
  final DateTime createdAt;

  const ShiftMessage({
    required this.id,
    required this.shiftId,
    required this.applicationId,
    required this.senderId,
    required this.recipientId,
    required this.body,
    required this.createdAt,
  });

  factory ShiftMessage.fromMap(Map<String, dynamic> map) {
    return ShiftMessage(
      id: (map['id'] ?? '').toString(),
      shiftId: (map['shift_id'] ?? '').toString(),
      applicationId: (map['application_id'] ?? '').toString(),
      senderId: (map['sender_id'] ?? '').toString(),
      recipientId: (map['recipient_id'] ?? '').toString(),
      body: (map['body'] ?? '').toString(),
      createdAt: DateTime.tryParse((map['created_at'] ?? '').toString())
              ?.toLocal() ??
          DateTime.now(),
    );
  }
}

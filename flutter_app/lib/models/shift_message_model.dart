class ShiftMessage {
  final String id;
  final String shiftId;
  final String applicationId;
  final String senderId;
  final String recipientId;
  final String body;
  final String messageType; // 'text' | 'voice'
  final String? audioPath;
  final String? audioMime;
  final int? audioDurationSec;
  final DateTime? audioDeletedAt;
  final DateTime createdAt;

  const ShiftMessage({
    required this.id,
    required this.shiftId,
    required this.applicationId,
    required this.senderId,
    required this.recipientId,
    required this.body,
    this.messageType = 'text',
    this.audioPath,
    this.audioMime,
    this.audioDurationSec,
    this.audioDeletedAt,
    required this.createdAt,
  });

  bool get isVoice => messageType == 'voice';

  bool get isVoiceDeleted =>
      isVoice &&
      (audioDeletedAt != null || (audioPath == null || audioPath!.isEmpty));

  bool get hasPlayableAudio =>
      isVoice &&
      audioDeletedAt == null &&
      audioPath != null &&
      audioPath!.isNotEmpty;

  static String formatDurationSeconds(int seconds) {
    final safe = seconds < 0 ? 0 : seconds;
    final mins = safe ~/ 60;
    final secs = safe % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  String get formattedDuration =>
      formatDurationSeconds(audioDurationSec ?? 0);

  factory ShiftMessage.fromMap(Map<String, dynamic> map) {
    final rawType = (map['message_type'] ?? 'text').toString().trim();
    final rawPath = map['audio_path']?.toString().trim();
    final rawMime = map['audio_mime']?.toString().trim();
    final rawDur = map['audio_duration_sec'];
    int? parsedDuration;
    if (rawDur is int) {
      parsedDuration = rawDur;
    } else if (rawDur is num) {
      parsedDuration = rawDur.round();
    } else if (rawDur != null) {
      parsedDuration = int.tryParse(rawDur.toString());
    }

    return ShiftMessage(
      id: (map['id'] ?? '').toString(),
      shiftId: (map['shift_id'] ?? '').toString(),
      applicationId: (map['application_id'] ?? '').toString(),
      senderId: (map['sender_id'] ?? '').toString(),
      recipientId: (map['recipient_id'] ?? '').toString(),
      body: (map['body'] ?? '').toString(),
      messageType: rawType == 'voice' ? 'voice' : 'text',
      audioPath: (rawPath != null && rawPath.isNotEmpty) ? rawPath : null,
      audioMime: (rawMime != null && rawMime.isNotEmpty) ? rawMime : null,
      audioDurationSec: parsedDuration,
      audioDeletedAt: map['audio_deleted_at'] != null
          ? DateTime.tryParse(map['audio_deleted_at'].toString())?.toLocal()
          : null,
      createdAt: DateTime.tryParse((map['created_at'] ?? '').toString())
              ?.toLocal() ??
          DateTime.now(),
    );
  }
}

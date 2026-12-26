import 'package:earnzi/models/shift_message_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ShiftMessage voice notes', () {
    test('defaults to text message for legacy rows', () {
      final msg = ShiftMessage.fromMap({
        'id': 'm1',
        'shift_id': 's1',
        'application_id': 'a1',
        'sender_id': 'u1',
        'recipient_id': 'u2',
        'body': 'Arriving in 10 mins',
        'created_at': '2026-12-26T10:00:00Z',
      });

      expect(msg.isVoice, isFalse);
      expect(msg.isVoiceDeleted, isFalse);
      expect(msg.hasPlayableAudio, isFalse);
      expect(msg.body, 'Arriving in 10 mins');
    });

    test('parses playable voice message accurately', () {
      final msg = ShiftMessage.fromMap({
        'id': 'm2',
        'shift_id': 's1',
        'application_id': 'a1',
        'sender_id': 'u1',
        'recipient_id': 'u2',
        'body': 'Sent a voice note',
        'message_type': 'voice',
        'audio_path': 'a1/1700000000_abcd1234.m4a',
        'audio_mime': 'audio/mp4',
        'audio_duration_sec': 18,
        'audio_deleted_at': null,
        'created_at': '2026-12-26T10:05:00Z',
      });

      expect(msg.isVoice, isTrue);
      expect(msg.isVoiceDeleted, isFalse);
      expect(msg.hasPlayableAudio, isTrue);
      expect(msg.formattedDuration, '0:18');
      expect(msg.audioPath, 'a1/1700000000_abcd1234.m4a');
    });

    test('identifies cleaned-up voice message as deleted state', () {
      final msg = ShiftMessage.fromMap({
        'id': 'm3',
        'shift_id': 's1',
        'application_id': 'a1',
        'sender_id': 'u1',
        'recipient_id': 'u2',
        'body': 'Sent a voice note',
        'message_type': 'voice',
        'audio_path': null,
        'audio_mime': 'audio/mp4',
        'audio_duration_sec': 60,
        'audio_deleted_at': '2026-12-28T12:00:00Z',
        'created_at': '2026-12-26T10:05:00Z',
      });

      expect(msg.isVoice, isTrue);
      expect(msg.isVoiceDeleted, isTrue);
      expect(msg.hasPlayableAudio, isFalse);
      expect(msg.formattedDuration, '1:00');
    });

    test('formats duration seconds cleanly', () {
      expect(ShiftMessage.formatDurationSeconds(0), '0:00');
      expect(ShiftMessage.formatDurationSeconds(7), '0:07');
      expect(ShiftMessage.formatDurationSeconds(60), '1:00');
      expect(ShiftMessage.formatDurationSeconds(-3), '0:00');
    });
  });
}

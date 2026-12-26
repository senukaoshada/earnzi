import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'voice_file_helper.dart';

class VoicePermissionException implements Exception {
  final String message;
  const VoicePermissionException(this.message);

  @override
  String toString() => message;
}

class VoiceRecordingException implements Exception {
  final String message;
  const VoiceRecordingException(this.message);

  @override
  String toString() => message;
}

class RecordedVoiceNote {
  final Uint8List bytes;
  final String mimeType;
  final String extension;
  final int durationSec;

  const RecordedVoiceNote({
    required this.bytes,
    required this.mimeType,
    required this.extension,
    required this.durationSec,
  });
}

/// Low-bandwidth cross-platform voice note recorder (Android APK + Web).
/// Uses mono 16 kHz / 24 kbps (~180 KB per 60s) for fast uploads on 3G/4G.
class VoiceRecorderService {
  static const int maxDurationSeconds = 60;
  static const int maxBytes = 512 * 1024; // 512 KB (matches private bucket cap)

  final AudioRecorder _recorder = AudioRecorder();
  Stopwatch? _stopwatch;
  Timer? _maxCapTimer;
  String? _activeTempPath;
  String _activeMime = 'audio/mp4';
  String _activeExt = 'm4a';

  Future<bool> hasPermission() async {
    try {
      return await _recorder.hasPermission();
    } catch (_) {
      return false;
    }
  }

  Stream<double> get amplitudeStream => _recorder
      .onAmplitudeChanged(const Duration(milliseconds: 120))
      .map((amp) {
        // Normalize dBFS (-50 dB silence .. 0 dB loud) to 0.0..1.0
        final normalized = (amp.current + 50.0) / 50.0;
        return normalized.clamp(0.08, 1.0);
      });

  Future<void> startRecording({VoidCallback? onMaxDurationReached}) async {
    // Clean up any prior unfinished recording session before starting a new one
    if (_stopwatch != null || _activeTempPath != null) {
      await cancelRecording();
    }

    final allowed = await hasPermission();
    if (!allowed) {
      throw const VoicePermissionException(
        'Microphone permission is off. Enable microphone access in your device or browser settings to send voice notes.',
      );
    }

    AudioEncoder encoder = AudioEncoder.aacLc;
    String ext = 'm4a';
    String mime = 'audio/mp4';

    if (kIsWeb) {
      // Prefer AAC-LC in MP4 when supported (plays natively on both Chrome & iOS Safari),
      // falling back to Opus in WebM where AAC-LC encoding isn't exposed.
      final aacSupported = await _recorder
          .isEncoderSupported(AudioEncoder.aacLc)
          .catchError((_) => false);
      if (aacSupported) {
        encoder = AudioEncoder.aacLc;
        ext = 'm4a';
        mime = 'audio/mp4';
      } else {
        final opusSupported = await _recorder
            .isEncoderSupported(AudioEncoder.opus)
            .catchError((_) => false);
        if (opusSupported) {
          encoder = AudioEncoder.opus;
          ext = 'webm';
          mime = 'audio/webm';
        }
      }
    }

    final targetPath = await createTempVoicePath(ext);
    _activeTempPath = targetPath.isEmpty ? null : targetPath;
    _activeMime = mime;
    _activeExt = ext;

    try {
      await _recorder.start(
        RecordConfig(
          encoder: encoder,
          bitRate: 24000,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: targetPath,
      );
      _stopwatch = Stopwatch()..start();
      _maxCapTimer?.cancel();
      if (onMaxDurationReached != null) {
        _maxCapTimer = Timer(
          const Duration(seconds: maxDurationSeconds),
          onMaxDurationReached,
        );
      }
    } catch (e) {
      await deleteTempVoiceFile(_activeTempPath);
      _activeTempPath = null;
      _stopwatch = null;
      _maxCapTimer?.cancel();
      _maxCapTimer = null;
      throw const VoiceRecordingException(
        'Could not start microphone recording on this device or browser.',
      );
    }
  }

  /// Stops recording and returns the encoded audio bytes, or `null` if the
  /// recording was too short (< 0.7s) to be a real voice note.
  Future<RecordedVoiceNote?> stopAndCollect() async {
    _maxCapTimer?.cancel();
    _maxCapTimer = null;
    final sw = _stopwatch;
    sw?.stop();
    _stopwatch = null;
    final tempPath = _activeTempPath;
    _activeTempPath = null;

    String? recordedPath;
    try {
      recordedPath = await _recorder.stop();
    } catch (_) {
      await deleteTempVoiceFile(tempPath);
      rethrow;
    }

    final elapsedMs = sw?.elapsedMilliseconds ?? 0;

    if (recordedPath == null || recordedPath.isEmpty || elapsedMs < 700) {
      await deleteTempVoiceFile(recordedPath ?? tempPath);
      return null;
    }

    try {
      final bytes = await readRecordedAudioBytes(recordedPath);
      if (bytes.isEmpty) return null;
      if (bytes.length > maxBytes) {
        throw const VoiceRecordingException(
          'Voice note file is too large. Please keep voice notes under 60 seconds.',
        );
      }
      final durationSec = (elapsedMs / 1000).round().clamp(1, maxDurationSeconds);
      return RecordedVoiceNote(
        bytes: bytes,
        mimeType: _activeMime,
        extension: _activeExt,
        durationSec: durationSec,
      );
    } finally {
      await deleteTempVoiceFile(recordedPath);
      if (tempPath != null && tempPath != recordedPath) {
        await deleteTempVoiceFile(tempPath);
      }
    }
  }

  Future<void> cancelRecording() async {
    _maxCapTimer?.cancel();
    _maxCapTimer = null;
    _stopwatch?.stop();
    _stopwatch = null;
    final tempPath = _activeTempPath;
    _activeTempPath = null;
    try {
      await _recorder.cancel();
    } catch (_) {}
    await deleteTempVoiceFile(tempPath);
  }

  Future<void> dispose() async {
    _maxCapTimer?.cancel();
    _maxCapTimer = null;
    _stopwatch?.stop();
    _stopwatch = null;
    final tempPath = _activeTempPath;
    _activeTempPath = null;
    try {
      await _recorder.dispose();
    } catch (_) {}
    await deleteTempVoiceFile(tempPath);
  }
}

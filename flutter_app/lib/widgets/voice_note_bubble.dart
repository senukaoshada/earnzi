import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import '../models/shift_message_model.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';

/// Shared audio playback coordinator for a single chat session.
/// Guarantees that playing a new voice note automatically pauses/stops any
/// previously playing voice note.
class VoiceNotePlaybackCoordinator extends ChangeNotifier {
  final AudioPlayer _player = AudioPlayer();
  final List<StreamSubscription<dynamic>> _subs = [];

  String? _activeMessageId;
  bool _isLoading = false;
  bool _isPlaying = false;
  bool _completed = false;
  bool _disposed = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _errorMessageId;

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  VoiceNotePlaybackCoordinator() {
    _subs.add(
      _player.onPlayerStateChanged.listen((state) {
        if (_disposed) return;
        _isPlaying = state == PlayerState.playing;
        if (state == PlayerState.playing) {
          _isLoading = false;
          _completed = false;
        }
        _safeNotify();
      }),
    );
    _subs.add(
      _player.onPositionChanged.listen((pos) {
        if (_disposed) return;
        _position = pos;
        _safeNotify();
      }),
    );
    _subs.add(
      _player.onDurationChanged.listen((dur) {
        if (_disposed) return;
        if (dur > Duration.zero) {
          _duration = dur;
          _safeNotify();
        }
      }),
    );
    _subs.add(
      _player.onPlayerComplete.listen((_) {
        if (_disposed) return;
        _isPlaying = false;
        _completed = true;
        _position = Duration.zero;
        _safeNotify();
      }),
    );
  }

  String? get activeMessageId => _activeMessageId;
  bool get isLoading => _isLoading;
  bool get isPlaying => _isPlaying;
  Duration get position => _position;
  Duration get duration => _duration;
  String? get errorMessageId => _errorMessageId;

  Future<void> togglePlay(ShiftMessage msg) async {
    if (_disposed || !msg.hasPlayableAudio) return;

    final isRetry = _errorMessageId == msg.id;

    // Toggle pause / resume on the currently active voice note
    if (_activeMessageId == msg.id && !_isLoading && !isRetry) {
      if (_isPlaying) {
        await _player.pause();
        return;
      }
      if (!_completed) {
        try {
          await _player.resume();
          return;
        } catch (_) {
          // Fall through and reload URL cleanly
        }
      }
    }

    // Switch to new voice note (automatically stops previous one)
    final targetId = msg.id;
    _activeMessageId = targetId;
    _isLoading = true;
    _isPlaying = false;
    _completed = false;
    _errorMessageId = null;
    _position = Duration.zero;
    _duration = Duration(seconds: (msg.audioDurationSec ?? 1).clamp(1, 60));
    _safeNotify();

    try {
      await _player.stop();
      if (_disposed || _activeMessageId != targetId) return;
      final signedUrl = await EarnziService.instance.getVoiceNoteSignedUrl(
        msg.audioPath!,
        forceRefresh: isRetry,
      );
      if (_disposed || _activeMessageId != targetId) return;
      await _player.play(
        UrlSource(signedUrl, mimeType: msg.audioMime),
      );
    } catch (_) {
      EarnziService.instance.evictVoiceNoteSignedUrl(msg.audioPath!);
      if (!_disposed && _activeMessageId == targetId) {
        _isLoading = false;
        _isPlaying = false;
        _errorMessageId = targetId;
        _safeNotify();
      }
    }
  }

  void previewSeek(ShiftMessage msg, Duration target) {
    if (_disposed || _activeMessageId != msg.id || _isLoading) return;
    _position = target;
    _safeNotify();
  }

  Future<void> seek(ShiftMessage msg, Duration target) async {
    if (_disposed || _activeMessageId != msg.id || _isLoading) return;
    _position = target;
    _safeNotify();
    try {
      await _player.seek(target);
    } catch (_) {}
  }

  Future<void> stopAll() async {
    if (_disposed) return;
    _isLoading = false;
    _isPlaying = false;
    _position = Duration.zero;
    _activeMessageId = null;
    _safeNotify();
    try {
      await _player.stop();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _activeMessageId = null;
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    super.dispose();
  }
}

/// Inline voice note player bubble matching EarnZI's chat bubble theme.
class VoiceNoteBubble extends StatelessWidget {
  final ShiftMessage message;
  final bool isMine;
  final VoiceNotePlaybackCoordinator coordinator;

  const VoiceNoteBubble({
    super.key,
    required this.message,
    required this.isMine,
    required this.coordinator,
  });

  @override
  Widget build(BuildContext context) {
    if (message.isVoiceDeleted) {
      return _DeletedVoiceBubble(
        createdAt: message.createdAt,
        isMine: isMine,
      );
    }

    return ListenableBuilder(
      listenable: coordinator,
      builder: (context, _) {
        final isActive = coordinator.activeMessageId == message.id;
        final isLoading = isActive && coordinator.isLoading;
        final isPlaying = isActive && coordinator.isPlaying;
        final hasError = coordinator.errorMessageId == message.id;

        final fallbackTotal =
            Duration(seconds: (message.audioDurationSec ?? 1).clamp(1, 60));
        final total = (isActive && coordinator.duration > Duration.zero)
            ? coordinator.duration
            : fallbackTotal;
        final pos = isActive ? coordinator.position : Duration.zero;
        final maxMs = total.inMilliseconds > 0 ? total.inMilliseconds : 1000;
        final currentMs = pos.inMilliseconds.clamp(0, maxMs);

        final fgColor = isMine ? Colors.white : AppColors.textPrimary;
        final mutedColor = isMine
            ? Colors.white.withValues(alpha: 0.78)
            : AppColors.textSecondary;
        final buttonBg = isMine
            ? Colors.white.withValues(alpha: 0.2)
            : AppColors.primarySoft;
        final buttonIconColor = isMine ? Colors.white : AppColors.primary;
        final activeTrackColor = isMine ? Colors.white : AppColors.primary;
        final inactiveTrackColor = isMine
            ? Colors.white.withValues(alpha: 0.32)
            : AppColors.border;

        final timeLabel = isActive && (isPlaying || pos > Duration.zero)
            ? '${ShiftMessage.formatDurationSeconds(pos.inSeconds)} / ${ShiftMessage.formatDurationSeconds(total.inSeconds)}'
            : ShiftMessage.formatDurationSeconds(total.inSeconds);

        return SizedBox(
          width: 230,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Material(
                    color: buttonBg,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => coordinator.togglePlay(message),
                      child: SizedBox(
                        width: 38,
                        height: 38,
                        child: isLoading
                            ? Padding(
                                padding: const EdgeInsets.all(10),
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: buttonIconColor,
                                ),
                              )
                            : Icon(
                                isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 22,
                                color: buttonIconColor,
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3.5,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 6,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 12,
                        ),
                        activeTrackColor: activeTrackColor,
                        inactiveTrackColor: inactiveTrackColor,
                        thumbColor: activeTrackColor,
                      ),
                      child: Slider(
                        min: 0,
                        max: maxMs.toDouble(),
                        value: currentMs.toDouble(),
                        onChanged: isActive
                            ? (v) => coordinator.previewSeek(
                                  message,
                                  Duration(milliseconds: v.round()),
                                )
                            : null,
                        onChangeEnd: isActive
                            ? (v) => coordinator.seek(
                                  message,
                                  Duration(milliseconds: v.round()),
                                )
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  Icon(
                    Icons.mic_rounded,
                    size: 12,
                    color: mutedColor,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    hasError ? 'Tap to retry' : timeLabel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: hasError
                          ? (isMine ? Colors.amber.shade200 : AppColors.danger)
                          : fgColor.withValues(alpha: 0.9),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    Formatters.clockTime(message.createdAt),
                    style: TextStyle(
                      fontSize: 10.5,
                      color: mutedColor,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DeletedVoiceBubble extends StatelessWidget {
  final DateTime createdAt;
  final bool isMine;

  const _DeletedVoiceBubble({
    required this.createdAt,
    required this.isMine,
  });

  @override
  Widget build(BuildContext context) {
    final textColor = isMine
        ? Colors.white.withValues(alpha: 0.85)
        : AppColors.textSecondary;
    final timeColor = isMine
        ? Colors.white.withValues(alpha: 0.72)
        : AppColors.textMuted;

    return Column(
      crossAxisAlignment:
          isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.mic_off_rounded,
              size: 15,
              color: textColor,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'Voice note removed after shift completion',
                style: TextStyle(
                  fontSize: 12.5,
                  fontStyle: FontStyle.italic,
                  color: textColor,
                  height: 1.3,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Text(
          Formatters.clockTime(createdAt),
          style: TextStyle(
            fontSize: 10.5,
            color: timeColor,
          ),
        ),
      ],
    );
  }
}

/// Optimistic uploading indicator shown while a voice note is being uploaded.
class UploadingVoiceBubble extends StatelessWidget {
  final int durationSec;

  const UploadingVoiceBubble({
    super.key,
    required this.durationSec,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.82),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              'Sending voice note (${ShiftMessage.formatDurationSeconds(durationSec)})...',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

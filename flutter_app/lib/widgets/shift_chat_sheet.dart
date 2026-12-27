import 'dart:async';
import 'dart:ui' show FontFeature;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/shift_message_model.dart';
import '../services/active_chat_tracker.dart';
import '../services/supabase_service.dart';
import '../services/voice_recorder_service.dart';
import '../theme/app_theme.dart';
import 'voice_note_bubble.dart';

/// 100% In-App Realtime Shift Chat between Employer and Applicant/Worker.
/// Supports text messages and private low-bandwidth Voice Notes (up to 60s).
Future<void> showShiftChatSheet({
  required BuildContext context,
  required String shiftId,
  required String applicationId,
  required String peerId,
  required String peerName,
  required String shiftTitle,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _ShiftChatSheet(
      shiftId: shiftId,
      applicationId: applicationId,
      peerId: peerId,
      peerName: peerName,
      shiftTitle: shiftTitle,
    ),
  );
}

class _ShiftChatSheet extends StatefulWidget {
  final String shiftId;
  final String applicationId;
  final String peerId;
  final String peerName;
  final String shiftTitle;

  const _ShiftChatSheet({
    required this.shiftId,
    required this.applicationId,
    required this.peerId,
    required this.peerName,
    required this.shiftTitle,
  });

  @override
  State<_ShiftChatSheet> createState() => _ShiftChatSheetState();
}

class _ShiftChatSheetState extends State<_ShiftChatSheet> {
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final VoiceRecorderService _recorder = VoiceRecorderService();
  final VoiceNotePlaybackCoordinator _playback = VoiceNotePlaybackCoordinator();

  List<ShiftMessage> _messages = [];
  bool _loading = true;
  bool _sending = false;
  bool _hasText = false;

  // Voice recording state
  bool _isRecording = false;
  bool _isStoppingRecording = false;
  int _recordSeconds = 0;
  int? _uploadingVoiceDurationSec;
  Timer? _recordTimer;
  StreamSubscription<double>? _ampSub;
  final List<double> _recentLevels = List<double>.filled(14, 0.14, growable: true);

  RealtimeChannel? _channel;

  @override
  void initState() {
    super.initState();
    ActiveChatTracker.enter(widget.applicationId);
    _inputCtrl.addListener(_onInputChanged);
    _loadMessages();
    _channel = EarnziService.instance.subscribeToShiftMessagesRealtime(
      widget.applicationId,
      (msg) {
        if (!mounted) return;
        if (_messages.any((m) => m.id == msg.id)) return;
        setState(() => _messages = [..._messages, msg]);
        _scrollToBottom();
      },
      onMessageUpdated: (updated) {
        if (!mounted) return;
        final idx = _messages.indexWhere((m) => m.id == updated.id);
        if (idx == -1) return;
        if (updated.isVoiceDeleted && _playback.activeMessageId == updated.id) {
          _playback.stopAll();
        }
        setState(() {
          final next = [..._messages];
          next[idx] = updated;
          _messages = next;
        });
      },
    );
  }

  void _onInputChanged() {
    final hasText = _inputCtrl.text.trim().isNotEmpty;
    if (hasText != _hasText) {
      setState(() => _hasText = hasText);
    }
  }

  @override
  void dispose() {
    ActiveChatTracker.leave(widget.applicationId);
    _noticeTimer?.cancel();
    _recordTimer?.cancel();
    _ampSub?.cancel();
    _recorder.dispose();
    _playback.dispose();
    EarnziService.instance.unsubscribeChannel(_channel);
    _inputCtrl.removeListener(_onInputChanged);
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadMessages() async {
    try {
      final list =
          await EarnziService.instance.fetchShiftMessages(widget.applicationId);
      if (!mounted) return;
      setState(() {
        _messages = list;
        _loading = false;
      });
      _scrollToBottom();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  String? _inlineNotice;
  bool _inlineNoticeIsError = false;
  Timer? _noticeTimer;
  bool _isStartingRecording = false;

  void _showNotice(String message, {bool isError = false}) {
    if (!mounted) return;
    _noticeTimer?.cancel();
    setState(() {
      _inlineNotice = message;
      _inlineNoticeIsError = isError;
    });
    _noticeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _inlineNotice = null);
    });
  }

  Future<void> _sendText() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final sent = await EarnziService.instance.sendShiftMessage(
        shiftId: widget.shiftId,
        applicationId: widget.applicationId,
        recipientId: widget.peerId,
        body: text,
      );
      if (!mounted) return;
      _inputCtrl.clear();
      if (!_messages.any((m) => m.id == sent.id)) {
        setState(() => _messages = [..._messages, sent]);
      }
      setState(() => _sending = false);
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      _showNotice(
        e.toString().replaceFirst('Exception: ', ''),
        isError: true,
      );
    }
  }

  Future<void> _startVoiceRecording() async {
    if (_isRecording ||
        _isStartingRecording ||
        _sending ||
        _uploadingVoiceDurationSec != null) {
      return;
    }
    _isStartingRecording = true;

    // Pause any active voice note playback so it does not bleed into the mic
    await _playback.stopAll();

    try {
      await _recorder.startRecording(
        onMaxDurationReached: () {
          if (mounted && _isRecording) {
            _stopAndSendVoiceRecording(hitMaxLimit: true);
          }
        },
      );
      if (!mounted) {
        await _recorder.cancelRecording();
        return;
      }

      setState(() {
        _isRecording = true;
        _recordSeconds = 0;
        _recentLevels
          ..clear()
          ..addAll(List<double>.filled(14, 0.14));
      });

      _ampSub?.cancel();
      _ampSub = _recorder.amplitudeStream.listen((level) {
        if (!mounted || !_isRecording) return;
        setState(() {
          if (_recentLevels.length >= 14) _recentLevels.removeAt(0);
          _recentLevels.add(level);
        });
      });

      _recordTimer?.cancel();
      final startedAt = DateTime.now();
      _recordTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!mounted || !_isRecording) return;
        final secs = DateTime.now().difference(startedAt).inSeconds;
        if (secs != _recordSeconds) {
          setState(() {
            _recordSeconds = secs.clamp(0, VoiceRecorderService.maxDurationSeconds);
          });
        }
        if (secs >= VoiceRecorderService.maxDurationSeconds) {
          _stopAndSendVoiceRecording(hitMaxLimit: true);
        }
      });
    } on VoicePermissionException catch (e) {
      _showNotice(e.message, isError: true);
    } on VoiceRecordingException catch (e) {
      _showNotice(e.message, isError: true);
    } catch (_) {
      _showNotice(
        'Microphone is unavailable on this device. You can still send text messages.',
        isError: true,
      );
    } finally {
      _isStartingRecording = false;
    }
  }

  Future<void> _cancelVoiceRecording() async {
    if (!_isRecording) return;
    _recordTimer?.cancel();
    _ampSub?.cancel();
    setState(() {
      _isRecording = false;
      _recordSeconds = 0;
    });
    await _recorder.cancelRecording();
  }

  Future<void> _stopAndSendVoiceRecording({bool hitMaxLimit = false}) async {
    if (!_isRecording || _isStoppingRecording) return;
    _isStoppingRecording = true;
    _recordTimer?.cancel();
    _ampSub?.cancel();

    final previewDuration =
        _recordSeconds.clamp(1, VoiceRecorderService.maxDurationSeconds);
    setState(() {
      _isRecording = false;
      _recordSeconds = 0;
    });

    try {
      final recorded = await _recorder.stopAndCollect();
      if (recorded == null) {
        _isStoppingRecording = false;
        _showNotice('Recording too short. Tap or hold the mic to record.');
        return;
      }

      if (hitMaxLimit) {
        _showNotice('60-second limit reached — sending voice note.');
      }

      if (!mounted) return;
      setState(() {
        _uploadingVoiceDurationSec = recorded.durationSec;
      });
      _scrollToBottom();

      final sent = await EarnziService.instance.sendVoiceShiftMessage(
        shiftId: widget.shiftId,
        applicationId: widget.applicationId,
        recipientId: widget.peerId,
        audioBytes: recorded.bytes,
        mimeType: recorded.mimeType,
        fileExtension: recorded.extension,
        durationSec: recorded.durationSec,
      );

      if (!mounted) return;
      setState(() {
        _uploadingVoiceDurationSec = null;
        if (!_messages.any((m) => m.id == sent.id)) {
          _messages = [..._messages, sent];
        }
      });
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploadingVoiceDurationSec = null);
      final cleanMsg = e.toString().replaceFirst('Exception: ', '');
      _showNotice(
        cleanMsg.isEmpty
            ? 'Could not upload voice note (${ShiftMessage.formatDurationSeconds(previewDuration)}).'
            : cleanMsg,
        isError: true,
      );
    } finally {
      _isStoppingRecording = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final myId = EarnziService.instance.currentUserId ?? '';
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final hasUploadingBubble = _uploadingVoiceDurationSec != null;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.74,
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: AppColors.primarySoft,
                    child: Text(
                      (widget.peerName.isNotEmpty ? widget.peerName[0] : 'E')
                          .toUpperCase(),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryDark,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.peerName,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        Text(
                          widget.shiftTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            Expanded(
              child: _loading
                  ? const Center(
                      child:
                          CircularProgressIndicator(color: AppColors.primary),
                    )
                  : (_messages.isEmpty && !hasUploadingBubble)
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.chat_bubble_outline_rounded,
                                  size: 40,
                                  color: AppColors.textMuted,
                                ),
                                SizedBox(height: 10),
                                Text(
                                  'Start an in-app chat',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                                SizedBox(height: 4),
                                Text(
                                  'Send a quick text or voice note to coordinate arrival, shift instructions, or backup availability.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.builder(
                          controller: _scrollCtrl,
                          padding: const EdgeInsets.all(14),
                          itemCount:
                              _messages.length + (hasUploadingBubble ? 1 : 0),
                          itemBuilder: (_, i) {
                            if (hasUploadingBubble && i == _messages.length) {
                              return UploadingVoiceBubble(
                                durationSec: _uploadingVoiceDurationSec!,
                              );
                            }
                            final msg = _messages[i];
                            final isMine = msg.senderId == myId;
                            return Align(
                              alignment: isMine
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                constraints: BoxConstraints(
                                  maxWidth:
                                      MediaQuery.of(context).size.width * 0.78,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 13,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: isMine
                                      ? AppColors.primary
                                      : AppColors.background,
                                  borderRadius: BorderRadius.circular(14),
                                  border: isMine
                                      ? null
                                      : Border.all(color: AppColors.border),
                                ),
                                child: msg.isVoice
                                    ? VoiceNoteBubble(
                                        message: msg,
                                        isMine: isMine,
                                        coordinator: _playback,
                                      )
                                    : Column(
                                        crossAxisAlignment: isMine
                                            ? CrossAxisAlignment.end
                                            : CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            msg.body,
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              color: isMine
                                                  ? Colors.white
                                                  : AppColors.textPrimary,
                                              height: 1.35,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            Formatters.clockTime(msg.createdAt),
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              color: isMine
                                                  ? Colors.white
                                                      .withValues(alpha: 0.78)
                                                  : AppColors.textMuted,
                                            ),
                                          ),
                                        ],
                                      ),
                              ),
                            );
                          },
                        ),
            ),
            if (_inlineNotice != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: _inlineNoticeIsError
                      ? AppColors.dangerSoft
                      : AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _inlineNoticeIsError
                        ? const Color(0xFFFCA5A5)
                        : AppColors.border,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      _inlineNoticeIsError
                          ? Icons.error_outline_rounded
                          : Icons.info_outline_rounded,
                      size: 16,
                      color: _inlineNoticeIsError
                          ? AppColors.danger
                          : AppColors.primaryDark,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _inlineNotice!,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _inlineNoticeIsError
                              ? AppColors.danger
                              : AppColors.textPrimary,
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: () => setState(() => _inlineNotice = null),
                      child: const Icon(Icons.close_rounded, size: 16),
                    ),
                  ],
                ),
              ),
            const Divider(height: 1, color: AppColors.border),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: _isRecording
                    ? _buildRecordingBar()
                    : _buildInputBar(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecordingBar() {
    final nearLimit = _recordSeconds >= 50;
    final timerColor = nearLimit ? AppColors.amber : AppColors.danger;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.dangerSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: _cancelVoiceRecording,
            tooltip: 'Discard voice note',
            icon: const Icon(
              Icons.delete_outline_rounded,
              color: AppColors.danger,
            ),
          ),
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: timerColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${ShiftMessage.formatDurationSeconds(_recordSeconds)} / 1:00',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: timerColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SizedBox(
              height: 26,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: _recentLevels.map((lvl) {
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 110),
                    width: 3,
                    height: (lvl * 22).clamp(4.0, 22.0),
                    decoration: BoxDecoration(
                      color: timerColor.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 40,
            width: 40,
            child: ElevatedButton(
              onPressed: () => _stopAndSendVoiceRecording(),
              style: ElevatedButton.styleFrom(
                padding: EdgeInsets.zero,
                backgroundColor: AppColors.primary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(11),
                ),
              ),
              child: const Icon(Icons.send_rounded, size: 18),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInputBar() {
    final isBusy = _sending || _uploadingVoiceDurationSec != null;

    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _inputCtrl,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _sendText(),
            decoration: const InputDecoration(
              hintText: 'Write a message...',
              isDense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 11,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 160),
          transitionBuilder: (child, anim) => ScaleTransition(
            scale: anim,
            child: child,
          ),
          child: _hasText
              ? SizedBox(
                  key: const ValueKey('send-btn'),
                  height: 44,
                  width: 44,
                  child: ElevatedButton(
                    onPressed: isBusy ? null : _sendText,
                    style: ElevatedButton.styleFrom(
                      padding: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: _sending
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.send_rounded, size: 19),
                  ),
                )
              : SizedBox(
                  key: const ValueKey('mic-btn'),
                  height: 44,
                  width: 44,
                  child: Tooltip(
                    message: 'Record voice note (up to 60s)',
                    child: ElevatedButton(
                      onPressed: isBusy ? null : _startVoiceRecording,
                      style: ElevatedButton.styleFrom(
                        padding: EdgeInsets.zero,
                        backgroundColor: AppColors.primary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Icon(Icons.mic_rounded, size: 21),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

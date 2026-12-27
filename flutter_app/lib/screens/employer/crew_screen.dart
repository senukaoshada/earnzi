import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/application_model.dart';
import '../../models/shift_model.dart';
import '../../models/user_profile.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/ez_components.dart';
import '../../widgets/invite_favorite_shift_sheet.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/shift_chat_sheet.dart';
import '../../widgets/trust_badges.dart';

/// Standalone Employer "My Crew" screen (Blueprint Section 4 · Screen 10):
/// - Dedicated screen (no shift card, no Shift Crew tab).
/// - Empty state with 96 dp blue-tint circle + group-and-heart icon,
///   "Build your go-to crew" and contextual CTA ("View Completed Shifts" or "Post a Shift").
/// - "Worked with you before" list below with one-tap heart to add to favorites.
class CrewScreen extends StatefulWidget {
  final int unreadNotifications;
  final VoidCallback? onOpenNotifications;
  final VoidCallback onViewCompletedShifts;
  final VoidCallback onPostShift;

  const CrewScreen({
    super.key,
    this.unreadNotifications = 0,
    this.onOpenNotifications,
    required this.onViewCompletedShifts,
    required this.onPostShift,
  });

  @override
  State<CrewScreen> createState() => _CrewScreenState();
}

class _CrewScreenState extends State<CrewScreen> {
  List<UserProfile> _favorites = [];
  List<UserProfile> _workedBefore = [];
  List<ShiftModel> _shifts = [];
  bool _loading = true;
  bool _hasCompletedShifts = false;
  final Set<String> _busyWorkerIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    await _fetchData();
  }

  Future<void> _fetchData() async {
    try {
      final results = await Future.wait([
        EarnziService.instance.fetchFavoriteCrew(),
        EarnziService.instance.fetchEmployerShifts(),
      ]);
      final favs = results[0] as List<UserProfile>;
      final shifts = results[1] as List<ShiftModel>;
      final favIds = favs.map((w) => w.id).toSet();

      final completedOrPast = shifts.where((s) => s.isPastShift).toList();
      final Map<String, UserProfile> pastWorkers = {};
      final pastBatch = await Future.wait(
        completedOrPast.take(5).map((s) async {
          try {
            return await EarnziService.instance.fetchShiftApplicants(s.id);
          } catch (_) {
            return <ApplicationModel>[];
          }
        }),
      );
      for (final apps in pastBatch) {
        for (final a in apps) {
          final w = a.worker;
          if (a.isCompleted && w != null && !favIds.contains(w.id)) {
            pastWorkers.putIfAbsent(w.id, () => w);
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _favorites = favs;
        _shifts = shifts;
        _hasCompletedShifts = completedOrPast.isNotEmpty;
        _workedBefore = pastWorkers.values.toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleFavorite(UserProfile worker) async {
    if (_busyWorkerIds.contains(worker.id)) return;
    setState(() => _busyWorkerIds.add(worker.id));
    HapticFeedback.selectionClick();
    try {
      final nowFav =
          await EarnziService.instance.toggleFavoriteWorker(worker.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            nowFav
                ? 'Saved ${worker.fullName} to My Crew.'
                : 'Removed ${worker.fullName} from My Crew.',
          ),
          backgroundColor: nowFav ? Ez.money : Ez.primaryDeep,
          behavior: SnackBarBehavior.floating,
        ),
      );
      await _fetchData();
    } catch (e) {
      HapticFeedback.heavyImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: Ez.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyWorkerIds.remove(worker.id));
    }
  }

  void _openChat(UserProfile worker) {
    if (worker.lastApplicationId != null &&
        worker.lastApplicationId!.isNotEmpty &&
        worker.lastShiftId != null &&
        worker.lastShiftId!.isNotEmpty) {
      showShiftChatSheet(
        context: context,
        shiftId: worker.lastShiftId!,
        applicationId: worker.lastApplicationId!,
        peerId: worker.id,
        peerName: worker.fullName,
        shiftTitle: worker.lastShiftTitle ?? 'My Crew Chat',
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Invite ${worker.fullName} to a shift to start a new chat thread.',
        ),
        backgroundColor: Ez.primaryDeep,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _inviteWorker(UserProfile worker) async {
    final openShifts = _shifts.where((s) => !s.hasEnded).toList();
    final invited = await showInviteFavoriteToShiftSheet(
      context: context,
      worker: worker,
      openShifts: openShifts,
    );
    if (invited == true && mounted) {
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Shift invite sent to ${worker.fullName}.'),
          backgroundColor: Ez.money,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ez.canvas,
      appBar: AppBar(
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Image.asset(
                'assets/icon/earnzi_icon.png',
                width: 28,
                height: 28,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const Icon(
                  Icons.groups_rounded,
                  color: Ez.primary,
                  size: 26,
                ),
              ),
            ),
            const SizedBox(width: 10),
            const Text('My Crew'),
          ],
        ),
        actions: [
          if (widget.onOpenNotifications != null)
            NotificationBellButton(
              unreadCount: widget.unreadNotifications,
              onTap: widget.onOpenNotifications!,
            ),
        ],
      ),
      body: RefreshIndicator(
        color: Ez.primary,
        onRefresh: _load,
        child: _loading
            ? const EzShiftSkeletonList(count: 3, showStepperDots: false)
            : ListView(
                padding: const EdgeInsets.all(Ez.s16),
                children: [
                  if (_favorites.isEmpty)
                    _buildEmptyState()
                  else ...[
                    Text(
                      'Saved Crew (${_favorites.length})',
                      style: EzText.cardTitle,
                    ),
                    const SizedBox(height: 10),
                    ..._favorites.map(_buildFavoriteCard),
                  ],

                  if (_workedBefore.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    const Text(
                      'Worked with you before',
                      style: EzText.cardTitle,
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Tap the heart to invite them first next time.',
                      style: TextStyle(fontSize: 12.5, color: Ez.inkSecondary),
                    ),
                    const SizedBox(height: 10),
                    ..._workedBefore.map(_buildWorkedBeforeCard),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      decoration: BoxDecoration(
        color: Ez.surface,
        borderRadius: BorderRadius.circular(Ez.rCard),
        border: Border.all(color: Ez.divider),
        boxShadow: Ez.e1,
      ),
      child: Column(
        children: [
          Container(
            width: 96,
            height: 96,
            decoration: const BoxDecoration(
              color: Ez.tint,
              shape: BoxShape.circle,
            ),
            child: const Stack(
              alignment: Alignment.center,
              children: [
                Icon(Icons.groups_rounded, size: 46, color: Ez.primaryDeep),
                Positioned(
                  right: 17,
                  bottom: 18,
                  child: CircleAvatar(
                    radius: 13,
                    backgroundColor: Ez.tint,
                    child: Icon(
                      Icons.favorite_rounded,
                      size: 16,
                      color: Ez.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'Build your go-to crew',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: Ez.ink,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Save good workers and invite them first next time.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: Ez.inkSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _hasCompletedShifts
                  ? widget.onViewCompletedShifts
                  : widget.onPostShift,
              style: FilledButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
              ),
              child: Text(
                _hasCompletedShifts ? 'View Completed Shifts' : 'Post a Shift',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFavoriteCard(UserProfile w) {
    final busy = _busyWorkerIds.contains(w.id);
    final shiftsTogether = w.shiftsWithEmployer > 0
        ? '${w.shiftsWithEmployer} shift${w.shiftsWithEmployer == 1 ? '' : 's'} with you'
        : '${w.shiftsCompleted} completed';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Ez.surface,
        borderRadius: BorderRadius.circular(Ez.rCard),
        border: Border.all(color: Ez.divider),
        boxShadow: Ez.e1,
      ),
      child: Column(
        children: [
          Row(
            children: [
              _CrewAvatar(worker: w),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            w.fullName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: Ez.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        WorkerTierBadge.fromProfile(w, compact: true),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${w.reviewCount > 0 ? '${w.ratingAvg.toStringAsFixed(1)} ★ (${w.reviewCount})' : 'New worker'} · $shiftsTogether'
                      '${w.city.trim().isNotEmpty ? ' · ${w.city}' : ''}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Ez.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Remove from My Crew',
                onPressed: busy ? null : () => _toggleFavorite(w),
                icon: const Icon(Icons.favorite_rounded, color: Ez.danger),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  onPressed: () => _openChat(w),
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                  label: const Text('Chat'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  onPressed: () => _inviteWorker(w),
                  icon: const Icon(Icons.send_rounded, size: 16),
                  label: const Text('Invite to Shift'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWorkedBeforeCard(UserProfile w) {
    final busy = _busyWorkerIds.contains(w.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Ez.surface,
        borderRadius: BorderRadius.circular(Ez.rCard),
        border: Border.all(color: Ez.divider),
      ),
      child: Row(
        children: [
          _CrewAvatar(worker: w),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  w.fullName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Ez.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${w.reviewCount > 0 ? '${w.ratingAvg.toStringAsFixed(1)} ★' : 'Completed a shift with you'}'
                  '${w.city.trim().isNotEmpty ? ' · ${w.city}' : ''}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Ez.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Save to My Crew',
            onPressed: busy ? null : () => _toggleFavorite(w),
            icon: const Icon(
              Icons.favorite_border_rounded,
              color: Ez.primaryDeep,
            ),
          ),
        ],
      ),
    );
  }
}

class _CrewAvatar extends StatelessWidget {
  final UserProfile worker;
  const _CrewAvatar({required this.worker});

  @override
  Widget build(BuildContext context) {
    final url = worker.avatarUrl?.trim();
    final parts = worker.fullName
        .trim()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .toList();
    final initials = parts.length >= 2
        ? '${parts[0][0]}${parts[1][0]}'.toUpperCase()
        : (parts.isNotEmpty ? parts[0][0].toUpperCase() : 'W');
    return CircleAvatar(
      radius: 22,
      backgroundColor: Ez.tint,
      backgroundImage:
          (url != null && url.isNotEmpty) ? NetworkImage(url) : null,
      child: (url == null || url.isEmpty)
          ? Text(
              initials,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                color: Ez.primaryDeep,
              ),
            )
          : null,
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/notification_model.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';
import 'ez_components.dart';

/// Shared bell icon with Material 3 Badge (offset so the bell is never covered).
/// Used on every main screen (Explore, My Shifts, Earnings, Profile, Employer).
class NotificationBellButton extends StatelessWidget {
  final int unreadCount;
  final VoidCallback onTap;
  final bool onDark;

  const NotificationBellButton({
    super.key,
    required this.unreadCount,
    required this.onTap,
    this.onDark = false,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Notifications',
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      onPressed: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      icon: Badge(
        isLabelVisible: unreadCount > 0,
        backgroundColor: Ez.rose,
        textColor: Colors.white,
        offset: const Offset(6, -6),
        label: Text(
          unreadCount > 9 ? '9+' : '$unreadCount',
          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800),
        ),
        child: Icon(
          Icons.notifications_none_rounded,
          color: onDark ? Colors.white : Ez.ink,
        ),
      ),
    );
  }
}

/// Realtime In-App Notifications Inbox Bottom Sheet grouped into
/// "Needs action" and "Updates", each opening its relevant shift.
Future<void> showNotificationsSheet({
  required BuildContext context,
  required List<AppNotification> initialNotifications,
  required VoidCallback onUpdated,
  void Function(AppNotification notif)? onSelectNotification,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _NotificationsSheet(
      initialNotifications: initialNotifications,
      onUpdated: onUpdated,
      onSelectNotification: onSelectNotification,
    ),
  );
}

class _NotificationsSheet extends StatefulWidget {
  final List<AppNotification> initialNotifications;
  final VoidCallback onUpdated;
  final void Function(AppNotification notif)? onSelectNotification;

  const _NotificationsSheet({
    required this.initialNotifications,
    required this.onUpdated,
    this.onSelectNotification,
  });

  @override
  State<_NotificationsSheet> createState() => _NotificationsSheetState();
}

class _NotificationsSheetState extends State<_NotificationsSheet> {
  late List<AppNotification> _items;
  bool _loading = false;

  static const _actionTypes = {
    'confirm_attendance_t3h',
    'unconfirmed_no_show_risk',
    'standby_urgent_shift',
    'standby_response',
    'favorite_shift_invite',
    'check_in_requested',
    'check_out_requested',
    'time_confirmation',
    'time_disputed',
    'absence_disputed',
    'payment_issue_reported',
    'payment_received',
  };

  @override
  void initState() {
    super.initState();
    _items = List<AppNotification>.from(widget.initialNotifications);
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    try {
      final list = await EarnziService.instance.fetchNotifications();
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _markAllRead() async {
    HapticFeedback.selectionClick();
    try {
      await EarnziService.instance.markAllNotificationsRead();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _items = _items.map((n) => n.copyWith(isRead: true)).toList();
    });
    widget.onUpdated();
  }

  IconData _iconFor(String type) {
    switch (type) {
      case 'tier_upgrade':
        return Icons.workspace_premium_rounded;
      case 'streak_milestone':
        return Icons.local_fire_department_rounded;
      case 'favorite_shift_invite':
      case 'invite_accepted':
        return Icons.favorite_rounded;
      case 'confirm_attendance_t3h':
        return Icons.event_available_rounded;
      case 'attendance_confirmed':
        return Icons.verified_rounded;
      case 'worker_en_route':
        return Icons.directions_walk_rounded;
      case 'unconfirmed_no_show_risk':
      case 'released_unconfirmed':
      case 'auto_released_standby':
      case 'absence_disputed':
      case 'time_confirmation':
      case 'time_disputed':
        return Icons.warning_amber_rounded;
      case 'standby_urgent_shift':
      case 'standby_filled':
      case 'standby_accepted':
      case 'standby_response':
      case 'instant_booked':
        return Icons.bolt_rounded;
      case 'backup_accepted':
      case 'application_accepted':
        return Icons.celebration_rounded;
      case 'check_in_requested':
      case 'check_in_confirmed':
      case 'manual_check_in':
        return Icons.login_rounded;
      case 'check_out_requested':
      case 'shift_completed':
      case 'manual_check_out':
        return Icons.check_circle_rounded;
      case 'payment_received':
      case 'payment_issue_resolved':
        return Icons.payments_rounded;
      case 'earning_pending':
        return Icons.schedule_rounded;
      case 'payment_issue_reported':
        return Icons.report_problem_rounded;
      case 'shift_message':
        return Icons.chat_bubble_outline_rounded;
      default:
        return Icons.notifications_active_outlined;
    }
  }

  Color _colorFor(String type) {
    switch (type) {
      case 'tier_upgrade':
        return Ez.indigo;
      case 'streak_milestone':
      case 'standby_urgent_shift':
      case 'standby_response':
        return Ez.coral;
      case 'favorite_shift_invite':
      case 'worker_en_route':
        return Ez.blue;
      case 'invite_accepted':
      case 'attendance_confirmed':
      case 'standby_filled':
      case 'standby_accepted':
      case 'instant_booked':
      case 'backup_accepted':
      case 'application_accepted':
      case 'check_in_confirmed':
      case 'shift_completed':
      case 'manual_check_out':
      case 'payment_received':
      case 'payment_issue_resolved':
        return Ez.money;
      case 'confirm_attendance_t3h':
      case 'auto_released_standby':
      case 'earning_pending':
      case 'time_confirmation':
        return Ez.warn;
      case 'unconfirmed_no_show_risk':
      case 'released_unconfirmed':
      case 'marked_absent':
      case 'absence_disputed':
      case 'time_disputed':
      case 'payment_issue_reported':
        return Ez.danger;
      default:
        return Ez.blue;
    }
  }

  Widget _buildRow(AppNotification n) {
    final accent = _colorFor(n.type);
    return ListTile(
      tileColor: n.isRead ? null : Ez.blueTint.withValues(alpha: 0.65),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(Ez.rTile),
        ),
        child: Icon(_iconFor(n.type), color: accent, size: 20),
      ),
      title: Text(
        n.title,
        style: EzText.body.copyWith(
          fontSize: 14,
          fontWeight: n.isRead ? FontWeight.w600 : FontWeight.w700,
          color: Ez.ink,
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 2),
          Text(
            n.body,
            style: EzText.meta.copyWith(color: Ez.ink2),
          ),
          const SizedBox(height: 3),
          Text(
            Formatters.timeAgo(n.createdAt),
            style: EzText.chip.copyWith(color: Ez.ink3),
          ),
        ],
      ),
      trailing: const Icon(
        Icons.chevron_right_rounded,
        size: 18,
        color: Ez.ink3,
      ),
      onTap: () async {
        HapticFeedback.selectionClick();
        if (!n.isRead) {
          try {
            await EarnziService.instance.markNotificationRead(n.id);
          } catch (_) {}
          widget.onUpdated();
        }
        if (mounted) Navigator.pop(context);
        widget.onSelectNotification?.call(n);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasUnread = _items.any((n) => !n.isRead);
    final needsAction =
        _items.where((n) => !n.isRead && _actionTypes.contains(n.type)).toList();
    final needsActionIds = needsAction.map((n) => n.id).toSet();
    final updates =
        _items.where((n) => !needsActionIds.contains(n.id)).toList();

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.80,
      ),
      decoration: const BoxDecoration(
        color: Ez.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(Ez.rHero)),
        boxShadow: Ez.e3,
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).padding.bottom + 12,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Ez.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 12, 10),
            child: Row(
              children: [
                Text('Notifications', style: EzText.title),
                const Spacer(),
                if (hasUnread)
                  TextButton(
                    onPressed: _markAllRead,
                    child: const Text('Mark all read'),
                  ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Ez.border),
          if (_loading && _items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(36),
              child: CircularProgressIndicator(color: Ez.blue),
            )
          else if (_items.isEmpty)
            EzEmptyState(
              icon: Icons.notifications_none_rounded,
              headline: 'You’re all caught up',
              subtitle:
                  'Shift confirmations, check-in updates, and payout notices appear here.',
              actionLabel: 'Close',
              onAction: () => Navigator.pop(context),
            )
          else
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  if (needsAction.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: Ez.rose,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Needs action (${needsAction.length})',
                            style: EzText.meta.copyWith(
                              fontWeight: FontWeight.w700,
                              color: Ez.ink,
                            ),
                          ),
                        ],
                      ),
                    ),
                    for (int i = 0; i < needsAction.length; i++) ...[
                      _buildRow(needsAction[i]),
                      if (i < needsAction.length - 1)
                        const Divider(height: 1, color: Ez.border),
                    ],
                    const SizedBox(height: 12),
                  ],
                  if (updates.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                      child: Text(
                        'Updates',
                        style: EzText.meta.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Ez.ink2,
                        ),
                      ),
                    ),
                    for (int i = 0; i < updates.length; i++) ...[
                      _buildRow(updates[i]),
                      if (i < updates.length - 1)
                        const Divider(height: 1, color: Ez.border),
                    ],
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

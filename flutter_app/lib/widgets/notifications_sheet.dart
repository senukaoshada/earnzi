import 'package:flutter/material.dart';
import '../models/notification_model.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';

/// Compact bell icon with unread badge used in Worker and Employer headers.
class NotificationBellButton extends StatelessWidget {
  final int unreadCount;
  final VoidCallback onTap;

  const NotificationBellButton({
    super.key,
    required this.unreadCount,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        IconButton(
          tooltip: 'Notifications',
          onPressed: onTap,
          icon: const Icon(
            Icons.notifications_none_rounded,
            color: AppColors.textPrimary,
          ),
        ),
        if (unreadCount > 0)
          Positioned(
            right: 6,
            top: 6,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: AppColors.danger,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white, width: 1.5),
                ),
                constraints: const BoxConstraints(minWidth: 18),
                child: Text(
                  unreadCount > 9 ? '9+' : '$unreadCount',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Realtime In-App Notifications Inbox Bottom Sheet.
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

  @override
  void initState() {
    super.initState();
    _items = List<AppNotification>.from(widget.initialNotifications);
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final list = await EarnziService.instance.fetchNotifications();
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  Future<void> _markAllRead() async {
    await EarnziService.instance.markAllNotificationsRead();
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
      case 'check_in_reverted':
      case 'check_out_reverted':
      case 'marked_absent':
      case 'booking_removed':
      case 'worker_cancelled':
      case 'shift_cancelled':
        return Icons.info_outline_rounded;
      case 'shift_message':
        return Icons.chat_bubble_outline_rounded;
      default:
        return Icons.notifications_active_outlined;
    }
  }

  Color _colorFor(String type) {
    switch (type) {
      case 'tier_upgrade':
        return const Color(0xFF4338CA);
      case 'streak_milestone':
        return const Color(0xFFEA580C);
      case 'favorite_shift_invite':
      case 'worker_en_route':
        return AppColors.primary;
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
        return AppColors.emerald;
      case 'confirm_attendance_t3h':
      case 'standby_urgent_shift':
      case 'standby_response':
      case 'auto_released_standby':
      case 'earning_pending':
      case 'booking_removed':
      case 'worker_cancelled':
      case 'shift_cancelled':
      case 'invite_declined':
        return AppColors.urgentText;
      case 'unconfirmed_no_show_risk':
      case 'released_unconfirmed':
      case 'check_in_reverted':
      case 'check_out_reverted':
      case 'marked_absent':
      case 'payment_issue_reported':
        return AppColors.danger;
      default:
        return AppColors.primary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasUnread = _items.any((n) => !n.isRead);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.78,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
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
              color: AppColors.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 12, 10),
            child: Row(
              children: [
                const Text(
                  'Notifications',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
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
          const Divider(height: 1, color: AppColors.border),
          if (_loading && _items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(36),
              child: CircularProgressIndicator(color: AppColors.primary),
            )
          else if (_items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(36),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.notifications_off_outlined,
                    size: 40,
                    color: AppColors.textMuted,
                  ),
                  SizedBox(height: 10),
                  Text(
                    'All caught up!',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Check-in requests, confirmations, and backup shift alerts appear here in realtime.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: _items.length,
                separatorBuilder: (_, __) =>
                    const Divider(height: 1, color: AppColors.border),
                itemBuilder: (_, i) {
                  final n = _items[i];
                  final accent = _colorFor(n.type);
                  return ListTile(
                    tileColor: n.isRead ? null : AppColors.primarySoft.withValues(alpha: 0.45),
                    leading: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(_iconFor(n.type), color: accent, size: 20),
                    ),
                    title: Text(
                      n.title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: n.isRead ? FontWeight.w600 : FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 2),
                        Text(
                          n.body,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          Formatters.timeAgo(n.createdAt),
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                    onTap: () async {
                      if (!n.isRead) {
                        await EarnziService.instance.markNotificationRead(n.id);
                        widget.onUpdated();
                      }
                      if (context.mounted) Navigator.pop(context);
                      widget.onSelectNotification?.call(n);
                    },
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

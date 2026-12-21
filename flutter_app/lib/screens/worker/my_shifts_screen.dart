import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../models/application_model.dart';
import '../../models/user_profile.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';

class MyShiftsScreen extends StatefulWidget {
  final UserProfile profile;
  const MyShiftsScreen({super.key, required this.profile});

  @override
  State<MyShiftsScreen> createState() => _MyShiftsScreenState();
}

class _MyShiftsScreenState extends State<MyShiftsScreen> {
  List<ApplicationModel> _apps = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await EarnziService.instance.fetchMyApplications();
      if (!mounted) return;
      setState(() {
        _apps = list;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openWhatsApp(String? rawPhone, String shiftTitle) async {
    if (rawPhone == null || rawPhone.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Employer WhatsApp number unavailable.')),
      );
      return;
    }
    var digits = rawPhone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.startsWith('0')) {
      digits = '94${digits.substring(1)}';
    }
    final msg = Uri.encodeComponent(
        'Hi! I was accepted on EarnZI for the shift "$shiftTitle".');
    final uri = Uri.parse('https://wa.me/$digits?text=$msg');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _rateEmployerDialog(ApplicationModel app) {
    int stars = 5;
    final commentCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Rate Employer'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(5, (i) {
                  return IconButton(
                    icon: Icon(
                      i < stars ? Icons.star_rounded : Icons.star_border_rounded,
                      color: AppColors.starGold,
                      size: 32,
                    ),
                    onPressed: () => setS(() => stars = i + 1),
                  );
                }),
              ),
              TextField(
                controller: commentCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  hintText: 'How was the shift & payment?',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(ctx);
                if (app.shift != null) {
                  await EarnziService.instance.submitReview(
                    shiftId: app.shiftId,
                    revieweeId: app.shift!.employerId,
                    rating: stars,
                    comment: commentCtrl.text,
                  );
                }
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Thanks for rating!'),
                      backgroundColor: AppColors.primaryDark,
                    ),
                  );
                }
              },
              child: const Text('Submit'),
            ),
          ],
        ),
      ),
    );
  }

  Color _statusBg(String status) {
    switch (status) {
      case 'accepted':
      case 'completed':
        return AppColors.primarySoft;
      case 'rejected':
      case 'no_show':
        return AppColors.dangerSoft;
      default:
        return AppColors.urgentBg;
    }
  }

  Color _statusFg(String status) {
    switch (status) {
      case 'accepted':
      case 'completed':
        return AppColors.primaryDark;
      case 'rejected':
      case 'no_show':
        return AppColors.danger;
      default:
        return AppColors.urgentText;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('My Shifts')),
      body: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: _load,
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.primary))
            : _apps.isEmpty
                ? ListView(
                    children: const [
                      SizedBox(height: 120),
                      Icon(Icons.calendar_today_outlined,
                          size: 48, color: AppColors.textMuted),
                      SizedBox(height: 12),
                      Center(
                        child: Text(
                          'No shifts applied yet',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                      ),
                      SizedBox(height: 6),
                      Center(
                        child: Text(
                          'Explore shifts and tap Apply to get started!',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      ),
                    ],
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: _apps.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (_, i) {
                      final app = _apps[i];
                      final s = app.shift;
                      return Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    s?.title ?? 'Shift',
                                    style: const TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: _statusBg(app.status),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    app.status.toUpperCase(),
                                    style: TextStyle(
                                      color: _statusFg(app.status),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (s != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                '${s.venueName} • ${Formatters.shortDate(s.shiftDate)} (${s.startTime})',
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Text(
                                    Formatters.lkr(s.payAmount),
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.primaryDark,
                                    ),
                                  ),
                                  const Spacer(),
                                  if (app.status == 'accepted')
                                    OutlinedButton.icon(
                                      onPressed: () => _openWhatsApp(
                                          s.employerWhatsapp, s.title),
                                      icon: const Icon(
                                        Icons.chat_bubble_outline_rounded,
                                        size: 16,
                                        color: AppColors.primaryDark,
                                      ),
                                      label: const Text('WhatsApp'),
                                    ),
                                  if (app.status == 'completed')
                                    OutlinedButton.icon(
                                      onPressed: () => _rateEmployerDialog(app),
                                      icon: const Icon(Icons.star_outline_rounded,
                                          size: 16, color: AppColors.starGold),
                                      label: const Text('Rate'),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}

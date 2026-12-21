import 'package:flutter/material.dart';
import '../../config/app_config.dart';
import '../../models/user_profile.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/earnzi_logo.dart';

/// Employer "Post a Shift" Screen matching Mockup 1 (Left Phone).
class PostShiftScreen extends StatefulWidget {
  final UserProfile profile;
  final VoidCallback onShiftPosted;

  const PostShiftScreen({
    super.key,
    required this.profile,
    required this.onShiftPosted,
  });

  @override
  State<PostShiftScreen> createState() => _PostShiftScreenState();
}

class _PostShiftScreenState extends State<PostShiftScreen> {
  static const _roles = [
    ('Cafe Barista', 'Cafe', Icons.local_cafe_outlined),
    ('Event Crew', 'Events', Icons.celebration_outlined),
    ('Retail Cashier', 'Retail', Icons.point_of_sale_outlined),
    ('Delivery Rider / Helper', 'Delivery', Icons.delivery_dining_outlined),
    ('Brand Promoter', 'Promotions', Icons.campaign_outlined),
    ('Home / Online Tutor', 'Tutoring', Icons.menu_book_outlined),
    ('Online / Remote Micro-Job', 'Online', Icons.laptop_mac_outlined),
    ('Other Part-Time Shift', 'Other', Icons.work_outline_rounded),
  ];

  String _selectedRole = 'Cafe Barista';
  String _selectedCategory = 'Cafe';
  String _workMode = 'physical';

  DateTime _shiftDate = DateTime.now();
  String _startTime = '08:00 AM';
  String _endTime = '04:00 PM';
  double _durationHours = 8.0;

  final _customTitleCtrl = TextEditingController();
  final _payCtrl = TextEditingController(text: '3200');
  final _slotsCtrl = TextEditingController(text: '3');
  final _cityCtrl = TextEditingController(text: 'Nugegoda, Colombo');
  final _venueCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _reqCtrl = TextEditingController();

  bool _mealsIncluded = true;
  bool _transportAllowance = true;
  bool _instantPayout = true;
  bool _isUrgent = false;
  bool _submitting = false;

  @override
  void dispose() {
    _customTitleCtrl.dispose();
    _payCtrl.dispose();
    _slotsCtrl.dispose();
    _cityCtrl.dispose();
    _venueCtrl.dispose();
    _descCtrl.dispose();
    _reqCtrl.dispose();
    super.dispose();
  }

  void _pickRole() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Select Job Role',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            for (final r in _roles)
              ListTile(
                leading: Icon(r.$3, color: AppColors.primary),
                title: Text(r.$1,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(r.$2),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() {
                    _selectedRole = r.$1;
                    _selectedCategory = r.$2;
                    _workMode = r.$2 == 'Online' ? 'online' : 'physical';
                  });
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _shiftDate,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 60)),
    );
    if (picked != null) {
      setState(() => _shiftDate = picked);
    }
  }

  Future<void> _pickTime(bool isStart) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart
          ? const TimeOfDay(hour: 8, minute: 0)
          : const TimeOfDay(hour: 16, minute: 0),
    );
    if (picked != null && mounted) {
      setState(() {
        final formatted = picked.format(context);
        if (isStart) {
          _startTime = formatted;
        } else {
          _endTime = formatted;
        }
      });
    }
  }

  Future<void> _submit() async {
    final pay = double.tryParse(_payCtrl.text.replaceAll(',', '').trim()) ?? 0;
    final slots = int.tryParse(_slotsCtrl.text.trim()) ?? 1;
    if (pay <= 0) {
      _snack('Please enter a valid pay amount in LKR.', isError: true);
      return;
    }
    if (_venueCtrl.text.trim().isEmpty && _workMode == 'physical') {
      _snack('Please enter the Venue / Business location.', isError: true);
      return;
    }

    final cityParts = _cityCtrl.text.trim().split(',');
    final city = cityParts.first.trim().isEmpty ? 'Colombo' : cityParts.first.trim();
    final title = _customTitleCtrl.text.trim().isNotEmpty
        ? _customTitleCtrl.text.trim()
        : '$_selectedRole - $city';
    final hourly = _durationHours > 0 ? (pay / _durationHours) : pay;

    setState(() => _submitting = true);
    try {
      await EarnziService.instance.createShift(
        title: title,
        category: _selectedCategory,
        workMode: _workMode,
        venueName: _workMode == 'online'
            ? 'Remote • Work from Home'
            : _venueCtrl.text.trim(),
        city: city,
        address: _cityCtrl.text.trim(),
        shiftDate: _shiftDate,
        startTime: _startTime,
        endTime: _endTime,
        durationHours: _durationHours,
        payRateType: 'fixed',
        payAmount: pay,
        hourlyRate: hourly,
        slotsTotal: slots < 1 ? 1 : slots,
        mealsIncluded: _mealsIncluded,
        transportAllowance: _transportAllowance,
        instantPayout: _instantPayout,
        isUrgent: _isUrgent,
        description: _descCtrl.text.trim(),
        requirements: _reqCtrl.text.trim(),
      );
      if (!mounted) return;
      _snack(
        widget.profile.isVerified
            ? 'Shift posted LIVE on EarnZI!'
            : 'Shift submitted! It will go live once Admin verifies it.',
      );
      widget.onShiftPosted();
    } catch (e) {
      _snack('Could not post shift: $e', isError: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _snack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? AppColors.danger : AppColors.primaryDark,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 28),
          children: [
            const EarnziLogo(
              iconSize: 36,
              fontSize: 21,
              subtitle: AppConfig.appTagline,
            ),
            const SizedBox(height: 16),

            // Employer Dashboard Badge + Title (Matching Mockup 1 Left!)
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Text(
                  'Employer Dashboard',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Post a Shift',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Create Shift Details',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 14),

            // Job Role Selector Card
            const _FieldLabel('Job Role'),
            InkWell(
              onTap: _pickRole,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.work_outline_rounded,
                        color: AppColors.textPrimary, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _selectedRole,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const Icon(Icons.keyboard_arrow_down_rounded,
                        color: AppColors.textSecondary),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            TextField(
              controller: _customTitleCtrl,
              decoration: InputDecoration(
                labelText: 'Custom Shift Title (Optional)',
                hintText: 'e.g. $_selectedRole - Weekend Shift',
              ),
            ),
            const SizedBox(height: 14),

            // Date & Time
            const _FieldLabel('Date & Time'),
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: _pickDate,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 13),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.calendar_today_outlined, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              Formatters.shortDate(_shiftDate),
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 13.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: () => _pickTime(true),
                  child: _TimePill(_startTime),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Text('-'),
                ),
                InkWell(
                  onTap: () => _pickTime(false),
                  child: _TimePill(_endTime),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Pay Rate & Workers Needed
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _FieldLabel('Total Shift Pay (LKR)'),
                      TextField(
                        controller: _payCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          prefixText: 'Rs. ',
                          hintText: '2500',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _FieldLabel('Crew Needed'),
                      TextField(
                        controller: _slotsCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(hintText: '3'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Location
            const _FieldLabel('Location'),
            TextField(
              controller: _cityCtrl,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.location_on_outlined),
                hintText: 'Nugegoda, Colombo',
              ),
            ),
            if (_workMode == 'physical') ...[
              const SizedBox(height: 10),
              TextField(
                controller: _venueCtrl,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.storefront_outlined),
                  hintText: 'Venue / Business Name (e.g. Coffee Bean Nugegoda)',
                ),
              ),
            ],
            const SizedBox(height: 14),

            // Toggle Switches Card (Matching Mockup 1 Left!)
            _ToggleTile(
              icon: Icons.restaurant_rounded,
              label: 'Meals Included',
              value: _mealsIncluded,
              onChanged: (v) => setState(() => _mealsIncluded = v),
            ),
            const SizedBox(height: 8),
            _ToggleTile(
              icon: Icons.directions_car_outlined,
              label: 'Transport Allowance',
              value: _transportAllowance,
              onChanged: (v) => setState(() => _transportAllowance = v),
            ),
            const SizedBox(height: 8),
            _ToggleTile(
              icon: Icons.bolt_rounded,
              label: 'Instant Payout (Same Day)',
              value: _instantPayout,
              onChanged: (v) => setState(() => _instantPayout = v),
            ),
            const SizedBox(height: 8),
            _ToggleTile(
              icon: Icons.notification_important_outlined,
              label: 'Urgent Shift Alert',
              value: _isUrgent,
              onChanged: (v) => setState(() => _isUrgent = v),
            ),
            const SizedBox(height: 14),

            TextField(
              controller: _descCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Job Description',
                hintText: 'Brief duties for the shift...',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _reqCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Requirements (Optional)',
                hintText: 'e.g. Smart casual attire, uni students welcome',
              ),
            ),
            const SizedBox(height: 22),

            // Primary CTA matching Mockup 1 Left ("Post Shift Now >")
            SizedBox(
              height: 54,
              child: ElevatedButton(
                onPressed: _submitting ? null : _submit,
                child: _submitting
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 2.5),
                      )
                    : const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            'Post Shift Now',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          SizedBox(width: 8),
                          Icon(Icons.chevron_right_rounded, size: 22),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
        ),
      ),
    );
  }
}

class _TimePill extends StatelessWidget {
  final String time;
  const _TimePill(this.time);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        time,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _ToggleTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _ToggleTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: AppColors.textPrimary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Switch(
            value: value,
            activeTrackColor: AppColors.primary,
            thumbColor: const WidgetStatePropertyAll(Colors.white),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

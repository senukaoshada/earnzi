import 'package:flutter/material.dart';
import '../../models/shift_model.dart';
import '../../models/user_profile.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/earnzi_logo.dart';
import '../../widgets/shift_card.dart';
import 'shift_detail_screen.dart';

/// Worker Explore Home Screen matching Mockup 2 (Left Phone).
class ExploreScreen extends StatefulWidget {
  final UserProfile profile;
  final VoidCallback onOpenProfile;

  const ExploreScreen({
    super.key,
    required this.profile,
    required this.onOpenProfile,
  });

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> {
  static const _categories = [
    'All',
    'Events',
    'Retail',
    'Cafe',
    'Delivery',
    'Promotions',
    'Tutoring',
    'Online',
  ];

  static const _cities = [
    'All Sri Lanka',
    'Colombo',
    'Nugegoda',
    'Maharagama',
    'Kandy',
    'Galle',
    'Gampaha',
    'Negombo',
    'Kurunegala',
  ];

  String _selectedCity = 'Colombo';
  String _selectedCategory = 'All';
  bool _urgentOnly = false;
  String? _workMode; // null = both, 'physical', 'online'
  final _searchCtrl = TextEditingController();

  List<ShiftModel> _shifts = [];
  Set<String> _appliedShiftIds = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _selectedCity = _cities.contains(widget.profile.city)
        ? widget.profile.city
        : 'All Sri Lanka';
    _loadData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        EarnziService.instance.fetchExploreShifts(
          category: _selectedCategory,
          search: _searchCtrl.text,
          city: _selectedCity,
          urgentOnly: _urgentOnly,
          workMode: _workMode,
        ),
        EarnziService.instance.fetchMyApplications(),
      ]);
      if (!mounted) return;
      final shifts = results[0] as List<ShiftModel>;
      final apps = results[1] as List;
      setState(() {
        _shifts = shifts;
        _appliedShiftIds = apps.map((a) => a.shiftId.toString()).toSet();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to load shifts: $e')),
      );
    }
  }

  Future<void> _quickApply(ShiftModel shift) async {
    try {
      await EarnziService.instance.applyToShift(shift.id);
      if (!mounted) return;
      setState(() => _appliedShiftIds.add(shift.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Applied to "${shift.title}"! Check My Shifts.'),
          backgroundColor: AppColors.primaryDark,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  void _pickCity() {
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
            const Text(
              'Select Area / District',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            for (final c in _cities)
              ListTile(
                leading: Icon(
                  Icons.location_on_outlined,
                  color: c == _selectedCity
                      ? AppColors.primary
                      : AppColors.textSecondary,
                ),
                title: Text(
                  c,
                  style: TextStyle(
                    fontWeight: c == _selectedCity
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                ),
                trailing: c == _selectedCity
                    ? const Icon(Icons.check_circle, color: AppColors.primary)
                    : null,
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _selectedCity = c);
                  _loadData();
                },
              ),
          ],
        ),
      ),
    );
  }

  void _openFilterSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Filter Shifts',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 16),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  activeTrackColor: AppColors.primary,
                  thumbColor: const WidgetStatePropertyAll(Colors.white),
                  title: const Text('Urgent Shifts Only',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text('Shifts needing immediate crew'),
                  value: _urgentOnly,
                  onChanged: (v) => setModalState(() => _urgentOnly = v),
                ),
                const SizedBox(height: 10),
                const Text('Work Mode',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('All'),
                      selected: _workMode == null,
                      selectedColor: AppColors.primarySoft,
                      onSelected: (_) => setModalState(() => _workMode = null),
                    ),
                    ChoiceChip(
                      label: const Text('Physical / On-site'),
                      selected: _workMode == 'physical',
                      selectedColor: AppColors.primarySoft,
                      onSelected: (_) =>
                          setModalState(() => _workMode = 'physical'),
                    ),
                    ChoiceChip(
                      label: const Text('Online / Remote'),
                      selected: _workMode == 'online',
                      selectedColor: AppColors.primarySoft,
                      onSelected: (_) =>
                          setModalState(() => _workMode = 'online'),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _loadData();
                    },
                    child: const Text('Apply Filters'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: _loadData,
          child: CustomScrollView(
            slivers: [
              // Top Bar: EarnZI logo + Avatar + Bell
              SliverToBoxAdapter(
                child: Container(
                  color: AppColors.surface,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const EarnziLogo(iconSize: 32, fontSize: 20),
                          const Spacer(),
                          GestureDetector(
                            onTap: widget.onOpenProfile,
                            child: CircleAvatar(
                              radius: 17,
                              backgroundColor: AppColors.primarySoft,
                              backgroundImage: widget.profile.avatarUrl != null
                                  ? NetworkImage(widget.profile.avatarUrl!)
                                  : null,
                              child: widget.profile.avatarUrl == null
                                  ? Text(
                                      widget.profile.fullName.isNotEmpty
                                          ? widget.profile.fullName[0]
                                              .toUpperCase()
                                          : 'E',
                                      style: const TextStyle(
                                        color: AppColors.primaryDark,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            onPressed: () {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                      'Urgent shift alerts are active for your area!'),
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            },
                            icon: const Icon(Icons.notifications_none_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Location Selector Pill (Colombo, LK v)
                      InkWell(
                        onTap: _pickCity,
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.location_on_outlined,
                                  size: 16, color: AppColors.primary),
                              const SizedBox(width: 5),
                              Text(
                                _selectedCity == 'All Sri Lanka'
                                    ? 'All Sri Lanka'
                                    : '$_selectedCity, LK',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(Icons.keyboard_arrow_down_rounded,
                                  size: 18, color: AppColors.textSecondary),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Search Bar + Filter Button
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _searchCtrl,
                              onSubmitted: (_) => _loadData(),
                              onChanged: (v) {
                                if (v.isEmpty) _loadData();
                              },
                              decoration: InputDecoration(
                                hintText: 'Search shifts, roles...',
                                prefixIcon: const Icon(Icons.search_rounded,
                                    color: AppColors.textSecondary),
                                suffixIcon: IconButton(
                                  icon: Icon(
                                    Icons.tune_rounded,
                                    color: (_urgentOnly || _workMode != null)
                                        ? AppColors.primary
                                        : AppColors.textSecondary,
                                  ),
                                  onPressed: _openFilterSheet,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Category Pills (All, Events, Retail, Cafe, Delivery...)
                      SizedBox(
                        height: 36,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _categories.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (_, i) {
                            final cat = _categories[i];
                            final selected = cat == _selectedCategory;
                            return GestureDetector(
                              onTap: () {
                                setState(() => _selectedCategory = cat);
                                _loadData();
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 8),
                                decoration: BoxDecoration(
                                  color: selected
                                      ? AppColors.primary
                                      : AppColors.surface,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: selected
                                        ? AppColors.primary
                                        : AppColors.border,
                                  ),
                                ),
                                child: Text(
                                  cat,
                                  style: TextStyle(
                                    color: selected
                                        ? Colors.white
                                        : AppColors.textPrimary,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Shift Feed List
              if (_loading)
                const SliverFillRemaining(
                  child: Center(
                    child: CircularProgressIndicator(color: AppColors.primary),
                  ),
                )
              else if (_shifts.isEmpty)
                SliverFillRemaining(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.work_off_outlined,
                              size: 48, color: AppColors.textMuted),
                          const SizedBox(height: 12),
                          const Text(
                            'No shifts match your filters right now',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextButton(
                            onPressed: () {
                              setState(() {
                                _selectedCity = 'All Sri Lanka';
                                _selectedCategory = 'All';
                                _urgentOnly = false;
                                _workMode = null;
                                _searchCtrl.clear();
                              });
                              _loadData();
                            },
                            child: const Text('Show All Sri Lanka Shifts'),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.all(16),
                  sliver: SliverList.separated(
                    itemCount: _shifts.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (_, i) {
                      final shift = _shifts[i];
                      final applied = _appliedShiftIds.contains(shift.id);
                      return ShiftCard(
                        shift: shift,
                        alreadyApplied: applied,
                        onApply: () => _quickApply(shift),
                        onTap: () async {
                          final didApply = await Navigator.push<bool>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ShiftDetailScreen(
                                shift: shift,
                                alreadyApplied: applied,
                              ),
                            ),
                          );
                          if (didApply == true) {
                            setState(() => _appliedShiftIds.add(shift.id));
                          }
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Curated Sri Lankan part-time skill tags and 1-tap quick badges
/// for frictionless (< 60s) worker onboarding and profile cards.
class WorkerSkillCatalog {
  static const int minSkills = 1;
  static const int maxSkills = 8;

  static const Map<String, List<String>> groupedSkills = {
    'Events & Promo': [
      'Event Crew',
      'Catering / Waiter',
      'Ushering',
      'Brand Promoter',
    ],
    'Retail & Warehouse': [
      'Cashier',
      'Store Helper',
      'Packing & Sorting',
      'Stock Counting',
    ],
    'Delivery & Field': [
      'Bike Rider',
      'Three-Wheel Rider',
      'Delivery Helper',
      'Flyer Distribution',
    ],
    'General & Office': [
      'Cleaning',
      'Moving / Loading',
      'Data Entry',
      'Photography / Video',
    ],
  };

  static const List<String> languages = [
    'Sinhala',
    'English',
    'Tamil',
  ];

  static const List<String> availabilityOptions = [
    'Weekends',
    'Flexible',
    'After Lectures',
  ];
}

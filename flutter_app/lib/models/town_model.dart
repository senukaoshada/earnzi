/// Zero-cost Sri Lankan Town entry synced with `public.sri_lanka_towns`.
class SriLankaTown {
  final int id;
  final String nameEn;
  final String nameSi;
  final String district;
  final String province;
  final double lat;
  final double lng;

  const SriLankaTown({
    required this.id,
    required this.nameEn,
    required this.nameSi,
    required this.district,
    required this.province,
    required this.lat,
    required this.lng,
  });

  factory SriLankaTown.fromMap(Map<String, dynamic> map) {
    return SriLankaTown(
      id: (map['id'] as num?)?.toInt() ?? 0,
      nameEn: (map['name_en'] ?? '').toString(),
      nameSi: (map['name_si'] ?? '').toString(),
      district: (map['district'] ?? '').toString(),
      province: (map['province'] ?? '').toString(),
      lat: (map['lat'] as num?)?.toDouble() ?? 6.9271,
      lng: (map['lng'] as num?)?.toDouble() ?? 79.8612,
    );
  }

  bool matchesQuery(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return nameEn.toLowerCase().contains(q) ||
        nameSi.contains(query.trim()) ||
        district.toLowerCase().contains(q) ||
        province.toLowerCase().contains(q);
  }

  static const SriLankaTown defaultColombo = SriLankaTown(
    id: 1,
    nameEn: 'Colombo',
    nameSi: 'කොළඹ',
    district: 'Colombo',
    province: 'Western',
    lat: 6.9271,
    lng: 79.8612,
  );

  /// Built-in Sri Lankan towns fallback (mirrors `public.sri_lanka_towns` for
  /// instant offline/cold-start search at $0 API cost).
  static const List<SriLankaTown> builtInFallbackTowns = [
    defaultColombo,
    SriLankaTown(id: 2, nameEn: 'Nugegoda', nameSi: 'නුගේගොඩ', district: 'Colombo', province: 'Western', lat: 6.8649, lng: 79.8997),
    SriLankaTown(id: 3, nameEn: 'Maharagama', nameSi: 'මහරගම', district: 'Colombo', province: 'Western', lat: 6.8480, lng: 79.9265),
    SriLankaTown(id: 4, nameEn: 'Kaduwela', nameSi: 'කඩුවෙල', district: 'Colombo', province: 'Western', lat: 6.9333, lng: 79.9833),
    SriLankaTown(id: 5, nameEn: 'Dehiwala', nameSi: 'දෙහිවල', district: 'Colombo', province: 'Western', lat: 6.8511, lng: 79.8659),
    SriLankaTown(id: 6, nameEn: 'Mount Lavinia', nameSi: 'ගල්කිස්ස', district: 'Colombo', province: 'Western', lat: 6.8301, lng: 79.8638),
    SriLankaTown(id: 7, nameEn: 'Moratuwa', nameSi: 'මොරටුව', district: 'Colombo', province: 'Western', lat: 6.7730, lng: 79.8816),
    SriLankaTown(id: 8, nameEn: 'Panadura', nameSi: 'පානදුර', district: 'Kalutara', province: 'Western', lat: 6.7132, lng: 79.9026),
    SriLankaTown(id: 9, nameEn: 'Kiribathgoda', nameSi: 'කිරිබත්ගොඩ', district: 'Gampaha', province: 'Western', lat: 6.9794, lng: 79.9288),
    SriLankaTown(id: 10, nameEn: 'Wattala', nameSi: 'වත්තල', district: 'Gampaha', province: 'Western', lat: 6.9892, lng: 79.8917),
    SriLankaTown(id: 11, nameEn: 'Gampaha', nameSi: 'ගම්පහ', district: 'Gampaha', province: 'Western', lat: 7.0873, lng: 80.0144),
    SriLankaTown(id: 12, nameEn: 'Negombo', nameSi: 'මීගමුව', district: 'Gampaha', province: 'Western', lat: 7.2008, lng: 79.8737),
    SriLankaTown(id: 13, nameEn: 'Kandy', nameSi: 'මහනුවර', district: 'Kandy', province: 'Central', lat: 7.2906, lng: 80.6337),
    SriLankaTown(id: 14, nameEn: 'Peradeniya', nameSi: 'පේරාදෙණිය', district: 'Kandy', province: 'Central', lat: 7.2699, lng: 80.5938),
    SriLankaTown(id: 15, nameEn: 'Galle', nameSi: 'ගාල්ල', district: 'Galle', province: 'Southern', lat: 6.0535, lng: 80.2210),
    SriLankaTown(id: 16, nameEn: 'Matara', nameSi: 'මාතර', district: 'Matara', province: 'Southern', lat: 5.9549, lng: 80.5550),
    SriLankaTown(id: 17, nameEn: 'Battaramulla', nameSi: 'බත්තරමුල්ල', district: 'Colombo', province: 'Western', lat: 6.8984, lng: 79.9182),
    SriLankaTown(id: 18, nameEn: 'Rajagiriya', nameSi: 'රාජගිරිය', district: 'Colombo', province: 'Western', lat: 6.9094, lng: 79.8965),
    SriLankaTown(id: 19, nameEn: 'Malabe', nameSi: 'මාලබේ', district: 'Colombo', province: 'Western', lat: 6.9061, lng: 79.9696),
    SriLankaTown(id: 20, nameEn: 'Homagama', nameSi: 'හෝමාගම', district: 'Colombo', province: 'Western', lat: 6.8440, lng: 80.0024),
    SriLankaTown(id: 21, nameEn: 'Piliyandala', nameSi: 'පිළියන්දල', district: 'Colombo', province: 'Western', lat: 6.8018, lng: 79.9227),
    SriLankaTown(id: 22, nameEn: 'Boralesgamuwa', nameSi: 'බොරලැස්ගමුව', district: 'Colombo', province: 'Western', lat: 6.8412, lng: 79.9017),
    SriLankaTown(id: 23, nameEn: 'Kottawa', nameSi: 'කොට්ටාව', district: 'Colombo', province: 'Western', lat: 6.8415, lng: 79.9652),
    SriLankaTown(id: 24, nameEn: 'Kelaniya', nameSi: 'කැලණිය', district: 'Gampaha', province: 'Western', lat: 6.9553, lng: 79.9220),
    SriLankaTown(id: 25, nameEn: 'Kadawatha', nameSi: 'කඩවත', district: 'Gampaha', province: 'Western', lat: 7.0019, lng: 79.9528),
    SriLankaTown(id: 26, nameEn: 'Ja-Ela', nameSi: 'ජා-ඇල', district: 'Gampaha', province: 'Western', lat: 7.0744, lng: 79.8919),
    SriLankaTown(id: 27, nameEn: 'Ragama', nameSi: 'රාගම', district: 'Gampaha', province: 'Western', lat: 7.0274, lng: 79.9242),
    SriLankaTown(id: 28, nameEn: 'Wellawatte', nameSi: 'වැල්ලවත්ත', district: 'Colombo', province: 'Western', lat: 6.8741, lng: 79.8606),
    SriLankaTown(id: 29, nameEn: 'Bambalapitiya', nameSi: 'බම්බලපිටිය', district: 'Colombo', province: 'Western', lat: 6.8935, lng: 79.8555),
    SriLankaTown(id: 30, nameEn: 'Kollupitiya', nameSi: 'කොල්ලුපිටිය', district: 'Colombo', province: 'Western', lat: 6.9106, lng: 79.8505),
    SriLankaTown(id: 31, nameEn: 'Borella', nameSi: 'බොරැල්ල', district: 'Colombo', province: 'Western', lat: 6.9147, lng: 79.8778),
    SriLankaTown(id: 32, nameEn: 'Kalutara', nameSi: 'කළුතර', district: 'Kalutara', province: 'Western', lat: 6.5854, lng: 79.9607),
    SriLankaTown(id: 33, nameEn: 'Kurunegala', nameSi: 'කුරුණෑගල', district: 'Kurunegala', province: 'North Western', lat: 7.4863, lng: 80.3647),
    SriLankaTown(id: 34, nameEn: 'Ratnapura', nameSi: 'රත්නපුර', district: 'Ratnapura', province: 'Sabaragamuwa', lat: 6.7056, lng: 80.3847),
    SriLankaTown(id: 35, nameEn: 'Anuradhapura', nameSi: 'අනුරාධපුරය', district: 'Anuradhapura', province: 'North Central', lat: 8.3114, lng: 80.4037),
    SriLankaTown(id: 36, nameEn: 'Jaffna', nameSi: 'යාපනය', district: 'Jaffna', province: 'Northern', lat: 9.6615, lng: 80.0255),
  ];
}

enum LocationSource {
  manualTown,
  manualPin,
  gps,
  homeTown,
  defaultFallback,
}

/// Active reference point used to compute shift distances in the Worker feed.
class ActiveLocation {
  final double lat;
  final double lng;
  final String label;
  final LocationSource source;
  final bool needsHomeTownPrompt;

  const ActiveLocation({
    required this.lat,
    required this.lng,
    required this.label,
    required this.source,
    this.needsHomeTownPrompt = false,
  });

  bool get isManual =>
      source == LocationSource.manualTown || source == LocationSource.manualPin;
  bool get isGps => source == LocationSource.gps;

  String get chipText {
    switch (source) {
      case LocationSource.gps:
        return 'Current Location (GPS)';
      case LocationSource.manualPin:
        return '$label • Change';
      case LocationSource.manualTown:
      case LocationSource.homeTown:
      case LocationSource.defaultFallback:
        return '$label • Change';
    }
  }
}

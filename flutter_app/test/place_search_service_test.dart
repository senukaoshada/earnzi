import 'package:flutter_test/flutter_test.dart';
import 'package:earnzi/services/place_search_service.dart';

void main() {
  group('PlaceSearchService parsing & Sri Lanka filtering', () {
    test('parsePhotonResponse keeps only Sri Lankan results', () {
      final results = PlaceSearchService.parsePhotonResponse({
        'features': [
          {
            'geometry': {
              'coordinates': [79.84493, 6.92763],
            },
            'properties': {
              'name': 'One Galle Face',
              'street': 'Center Road',
              'city': 'Colombo',
              'countrycode': 'LK',
              'osm_value': 'mall',
            },
          },
          {
            'geometry': {
              'coordinates': [-0.1276, 51.5072],
            },
            'properties': {
              'name': 'London',
              'countrycode': 'GB',
            },
          },
        ],
      });

      expect(results.length, 1);
      expect(results.single.name, 'One Galle Face');
      expect(results.single.subtitle, 'Center Road, Colombo');
      expect(results.single.osmValue, 'mall');
    });

    test('parseNominatimResponse extracts name and subtitle cleanly', () {
      final results = PlaceSearchService.parseNominatimResponse([
        {
          'lat': '6.9522',
          'lon': '80.2126',
          'name': 'Avissawella',
          'display_name':
              'Avissawella, Colombo District, Western Province, 10700, Sri Lanka',
          'type': 'town',
        },
      ]);

      expect(results.length, 1);
      expect(results.single.name, 'Avissawella');
      expect(results.single.subtitle, contains('Colombo District'));
    });

    test('deduplicate removes identical nearby places', () {
      const a = PlaceSuggestion(
        name: 'Avissawella',
        subtitle: 'Colombo District',
        lat: 6.9522,
        lng: 80.2126,
      );
      const b = PlaceSuggestion(
        name: 'Avissawella',
        subtitle: 'Western Province',
        lat: 6.9525,
        lng: 80.2128,
      );
      const c = PlaceSuggestion(
        name: 'Homagama',
        subtitle: 'Colombo District',
        lat: 6.8412,
        lng: 80.0034,
      );
      final out = PlaceSearchService.deduplicate([a, b, c]);
      expect(out.length, 2);
      expect(out.first.name, 'Avissawella');
      expect(out.last.name, 'Homagama');
    });
  });
}

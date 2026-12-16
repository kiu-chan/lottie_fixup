import 'package:flutter_test/flutter_test.dart';
import 'package:lottie_fixup/src/property_sampler.dart';

Map<String, dynamic> _keyframed(List<Map<String, dynamic>> keyframes) => {
  'a': 1,
  'k': keyframes,
};

/// CSS's ease-in-out, as an After Effects departure/arrival handle pair.
const _out = {'x': 0.42, 'y': 0};
const _in = {'x': 0.58, 'y': 1};

void main() {
  group('sampleProperty', () {
    test('reads a static value', () {
      expect(sampleProperty({'a': 0, 'k': 5}, 10), [5]);
      expect(
        sampleProperty({
          'a': 0,
          'k': [1, 2, 3],
        }, 10),
        [1, 2, 3],
      );
    });

    test('holds the first value before and the last after the keyframes', () {
      final prop = _keyframed([
        {
          't': 10,
          's': [0],
        },
        {
          't': 20,
          's': [100],
        },
      ]);

      expect(sampleProperty(prop, 0), [0]);
      expect(sampleProperty(prop, 15), [50]);
      expect(sampleProperty(prop, 30), [100]);
    });

    test('follows the bezier easing of each segment', () {
      final prop = _keyframed([
        {
          't': 0,
          's': [0],
          'o': _out,
          'i': _in,
        },
        {
          't': 100,
          's': [100],
        },
      ]);

      expect(sampleProperty(prop, 25).single, closeTo(12.916, 1e-3));
      expect(sampleProperty(prop, 50).single, closeTo(50, 1e-6));
    });

    test('eases each dimension with its own handles', () {
      final prop = _keyframed([
        {
          't': 0,
          's': [0, 0],
          'o': {
            'x': [0, 0.42],
            'y': [0, 0],
          },
          'i': {
            'x': [1, 0.58],
            'y': [1, 1],
          },
        },
        {
          't': 100,
          's': [100, 100],
        },
      ]);

      final value = sampleProperty(prop, 25);
      expect(value[0], closeTo(25, 1e-6));
      expect(value[1], closeTo(12.916, 1e-3));
    });

    test('keeps a hold keyframe until the next one', () {
      final prop = _keyframed([
        {
          't': 0,
          's': [0],
          'h': 1,
        },
        {
          't': 10,
          's': [90],
        },
      ]);

      expect(sampleProperty(prop, 9.9), [0]);
      expect(sampleProperty(prop, 10), [90]);
    });

    test("reads Bodymovin's legacy keyframes, which carry their end value", () {
      final prop = _keyframed([
        {
          't': 0,
          's': [0],
          'e': [90],
        },
        {
          't': 30,
          's': [90],
          'e': [180],
        },
        {'t': 60},
      ]);

      expect(sampleProperty(prop, 15), [45]);
      expect(sampleProperty(prop, 45), [135]);
      expect(sampleProperty(prop, 60), [180]);
      expect(sampleProperty(prop, 90), [180]);
    });

    test('moves along a spatial curve by distance', () {
      // A symmetric arch from (0, 0) to (100, 0) through its handles: half
      // way by distance is its apex.
      final prop = _keyframed([
        {
          't': 0,
          's': [0, 0],
          'to': [0, 50],
          'ti': [0, 50],
        },
        {
          't': 10,
          's': [100, 0],
        },
      ]);

      final apex = sampleProperty(prop, 5);
      expect(apex[0], closeTo(50, 1e-6));
      expect(apex[1], closeTo(37.5, 1e-3));
    });

    test('moves in a straight line with zero handles', () {
      final prop = _keyframed([
        {
          't': 0,
          's': [0, 0, 0],
          'to': [0, 0, 0],
          'ti': [0, 0, 0],
        },
        {
          't': 10,
          's': [100, 50, 0],
        },
      ]);

      expect(sampleProperty(prop, 5), [50, 25, 0]);
    });

    test('carries on past the curve when its easing overshoots', () {
      final prop = _keyframed([
        {
          't': 0,
          's': [0, 0],
          'to': [10, 0],
          'ti': [-10, 0],
          'o': {'x': 0.5, 'y': 0},
          'i': {'x': 0.5, 'y': 2},
        },
        {
          't': 10,
          's': [100, 0],
        },
      ]);

      expect(sampleProperty(prop, 8)[0], greaterThan(100));
    });

    test('combines separated dimensions', () {
      final prop = {
        's': true,
        'x': _keyframed([
          {
            't': 0,
            's': [0],
          },
          {
            't': 10,
            's': [100],
          },
        ]),
        'y': {'a': 0, 'k': 7},
      };

      expect(sampleProperty(prop, 5), [50, 7]);
    });

    test('refuses keyframes without a value', () {
      final prop = _keyframed([
        {'t': 0},
        {
          't': 10,
          's': [1],
        },
      ]);

      expect(() => sampleProperty(prop, 5), throwsFormatException);
      expect(() => sampleProperty({'a': 0}, 5), throwsFormatException);
    });
  });
}

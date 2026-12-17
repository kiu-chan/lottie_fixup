import 'dart:math' as math;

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

    test('reads linear easing exactly', () {
      final prop = _keyframed([
        {
          't': 0,
          's': [0],
          'o': {'x': 0, 'y': 0},
          'i': {'x': 1, 'y': 1},
        },
        {
          't': 30,
          's': [280],
        },
      ]);

      expect(sampleProperty(prop, 15), [140]);
      expect(sampleProperty(prop, 1)[0], closeTo(280 / 30, 1e-12));
    });
  });

  group('keyframesFromSamples', () {
    /// [values] sampled a frame apart, those at [holds] holding.
    List<Map<String, dynamic>> samples(
      List<List<num>> values, {
      Set<int> holds = const {},
    }) => [
      for (var i = 0; i < values.length; i++)
        {'t': i, 's': values[i], if (holds.contains(i)) 'h': 1},
    ];
    List<num> times(List<Map<String, dynamic>> keyframes) => [
      for (final keyframe in keyframes) keyframe['t'] as num,
    ];

    test('keeps only where a steady motion starts and ends', () {
      final keyframes = keyframesFromSamples(
        samples([
          for (var f = 0; f <= 60; f++) [f * 140 / 30],
        ]),
      );

      expect(keyframes, [
        {
          't': 0,
          's': [0],
          'o': {'x': 0, 'y': 0},
          'i': {'x': 1, 'y': 1},
        },
        {
          't': 60,
          's': [280],
        },
      ]);
    });

    test('keeps each sample where the speed changes', () {
      // Up 2 a frame, then down 1 a frame.
      final values = [
        for (var f = 0; f <= 10; f++) [f <= 4 ? f * 2 : 8 - (f - 4)],
      ];

      expect(times(keyframesFromSamples(samples(values))), [0, 4, 10]);
    });

    test('drops a sample only when every dimension lies on the line', () {
      // x moves steadily; y turns back at frame 3.
      final values = [
        for (var f = 0; f <= 6; f++) [f * 10, f <= 3 ? f : 6 - f],
      ];

      expect(times(keyframesFromSamples(samples(values))), [0, 3, 6]);
    });

    test('keeps every sample of a curve', () {
      final values = [
        for (var f = 0; f <= 20; f++) [math.sin(f / 3) * 100],
      ];

      expect(keyframesFromSamples(samples(values)), hasLength(21));
    });

    test('drops a sample that is on the line but for rounding', () {
      final values = [
        for (var f = 0; f <= 30; f++) [f * 0.1 * 3, 1e6 + f * 0.7],
      ];

      expect(times(keyframesFromSamples(samples(values))), [0, 30]);
    });

    test('drops a sample within the tolerance of the line', () {
      final values = [
        for (var f = 0; f <= 10; f++) [f + (f.isOdd ? 0.004 : 0)],
      ];

      expect(keyframesFromSamples(samples(values)), hasLength(11));
      expect(times(keyframesFromSamples(samples(values), tolerance: 0.005)), [
        0,
        10,
      ]);
    });

    test('keeps a hold, and the sample it jumps to', () {
      final keyframes = keyframesFromSamples(
        samples(
          [
            [0],
            [5],
            [10],
            [20],
            [30],
          ],
          holds: {2},
        ),
      );

      expect(keyframes, [
        {
          't': 0,
          's': [0],
          'o': {'x': 0, 'y': 0},
          'i': {'x': 1, 'y': 1},
        },
        {
          't': 2,
          's': [10],
          'h': 1,
        },
        {
          't': 3,
          's': [20],
          'o': {'x': 0, 'y': 0},
          'i': {'x': 1, 'y': 1},
        },
        {
          't': 4,
          's': [30],
        },
      ]);
    });

    test('lets a value hold from where it was first reached', () {
      // Posterized: each value held three frames.
      final keyframes = keyframesFromSamples(
        samples(
          [
            [0],
            [0],
            [0],
            [10],
            [10],
            [10],
            [20],
          ],
          holds: {2, 5},
        ),
      );

      expect(keyframes, [
        {
          't': 0,
          's': [0],
          'h': 1,
        },
        {
          't': 3,
          's': [10],
          'h': 1,
        },
        {
          't': 6,
          's': [20],
        },
      ]);
    });

    test('keeps each held value that differs from the one before', () {
      final values = [
        for (var f = 0; f <= 10; f++) [(f * 37) % 11],
      ];
      final keyframes = keyframesFromSamples(
        samples(values, holds: {for (var f = 0; f < 10; f++) f}),
      );

      expect(times(keyframes), [for (var f = 0; f <= 10; f++) f]);
      expect([for (final k in keyframes.take(10)) k['h']], everyElement(1));
      expect(keyframes.last.containsKey('h'), isFalse);
    });

    test('leaves one keyframe when the value never changes', () {
      final keyframes = keyframesFromSamples(
        samples(
          [
            [7, 1],
            [7, 1],
            [7, 1],
            [7, 1],
          ],
          holds: {1},
        ),
      );

      expect(keyframes, [
        {
          't': 0,
          's': [7, 1],
        },
      ]);
      expect(
        keyframesFromSamples([
          {
            't': 5,
            's': [3],
          },
        ]),
        [
          {
            't': 5,
            's': [3],
          },
        ],
      );
    });

    test('thins a shape whose points all move steadily', () {
      Map<String, dynamic> shape(num x) => {
        'i': [
          [0, 0],
          [0, 0],
        ],
        'o': [
          [0, 0],
          [0, 0],
        ],
        'v': [
          [x, 0],
          [40, x * 2],
        ],
        'c': false,
      };
      final keyframes = keyframesFromSamples([
        for (var f = 0; f <= 10; f++)
          {
            't': f,
            's': [shape(f * 3)],
          },
      ]);

      expect(times(keyframes), [0, 10]);
      expect(keyframes.last['s'], [shape(30)]);
    });

    test('keeps a color changing, which lottie blends in linear light', () {
      // White to dark gray and on to black, then holding still.
      final values = [
        for (var f = 0; f <= 10; f++)
          [for (var c = 0; c < 3; c++) math.max(0, 1 - f * 0.25), 1],
      ];

      expect(times(keyframesFromSamples(samples(values))), [0, 4, 10]);
      expect(times(keyframesFromSamples(samples(values), color: true)), [
        0, 1, 2, 3, 4, 10, //
      ]);
    });

    test('thins a color changing where linear light is linear too', () {
      // sRGB is linear in light below 0.04045.
      final values = [
        for (var f = 0; f <= 8; f++) [0.04 - f * 0.005, 0, 0, 1],
      ];

      expect(times(keyframesFromSamples(samples(values), color: true)), [0, 8]);
    });

    test('keeps every sample when their values differ in kind', () {
      final keyframes = keyframesFromSamples([
        {
          't': 0,
          's': [0],
        },
        {
          't': 1,
          's': [1, 1],
        },
        {
          't': 2,
          's': [2],
        },
      ]);

      expect(times(keyframes), [0, 1, 2]);
      expect(keyframes.first['o'], {'x': 0, 'y': 0});
    });
  });
}

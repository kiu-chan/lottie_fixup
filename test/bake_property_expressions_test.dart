import 'dart:math' as math;

import 'package:lottie_fixup/lottie_fixup.dart';
import 'package:lottie_fixup/src/property_sampler.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _layer(String name, Map<String, dynamic> ks, {int? ind}) {
  return {'nm': name, 'ind': ?ind, 'ty': 4, 'ks': ks};
}

Map<String, dynamic> _static(Object value) => {'a': 0, 'k': value};

/// A shape layer holding [shapes].
Map<String, dynamic> _shapeLayer(
  String name,
  List<Map<String, dynamic>> shapes, {
  int? ind,
  int? parent,
  Map<String, dynamic>? ks,
}) => {
  'nm': name,
  'ind': ?ind,
  'parent': ?parent,
  'ty': 4,
  'ks': ks ?? <String, dynamic>{},
  'shapes': shapes,
};

/// A group of [items], ended by its [transform] (an identity one if none).
Map<String, dynamic> _group(
  String name,
  List<Map<String, dynamic>> items, {
  Map<String, dynamic>? transform,
}) => {
  'ty': 'gr',
  'nm': name,
  'mn': 'ADBE Vector Group',
  'it': [
    ...items,
    transform ??
        {
          'ty': 'tr',
          'nm': 'Transform',
          'p': _static([0, 0]),
          'a': _static([0, 0]),
          's': _static([100, 100]),
          'r': _static(0),
          'o': _static(100),
        },
  ],
};

/// A closed square path of [size].
Map<String, dynamic> _square(num size) => {
  'i': [
    [0, 0],
    [0, 0],
    [0, 0],
    [0, 0],
  ],
  'o': [
    [0, 0],
    [0, 0],
    [0, 0],
    [0, 0],
  ],
  'v': [
    [0, 0],
    [size, 0],
    [size, size],
    [0, size],
  ],
  'c': true,
};

/// The value [prop] was baked to at each frame up to 60.
Map<num, List<num>> _bakedValues(Map<String, dynamic> prop) => {
  for (var frame = 0; frame <= 60; frame++) frame: sampleProperty(prop, frame),
};

/// The frames [prop] was baked to keyframes at.
List<num> _keyframeTimes(Map<String, dynamic> prop) => [
  for (final kf in (prop['k'] as List).cast<Map<String, dynamic>>())
    kf['t'] as num,
];

void main() {
  group('bakePropertyExpressions', () {
    test('continuous time-based rotation bakes into the keyframes that play '
        'it', () {
      final layer = _layer('spin box', {
        'r': {'a': 0, 'k': 0, 'x': 'var \$bm_rt;\n\$bm_rt = time * 180;'},
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      final r = layer['ks']!['r'] as Map<String, dynamic>;
      expect(r.containsKey('x'), isFalse);
      expect(r['a'], 1);
      final k = (r['k'] as List).cast<Map<String, dynamic>>();
      // Sampled every frame, but turning at a constant rate needs only a
      // keyframe at each end. Linear easing on every keyframe but the last:
      // lottie-web stops drawing at a keyframe without it.
      expect(k, hasLength(2));
      expect(k.first, {
        't': 0,
        's': [0],
        'o': {'x': 0, 'y': 0},
        'i': {'x': 1, 'y': 1},
      });
      expect(k.last.keys, unorderedEquals(['t', 's']));
      expect(k.last['t'], 60);
      expect((k.last['s'] as List).first, closeTo(360, 1e-9)); // 2s * 180/s
      _bakedValues(r).forEach((frame, value) {
        expect(value.single, closeTo(frame * 6, 1e-9));
      });
    });

    test('a bare cross-layer transform reference copies keyframes exactly', () {
      final driver = _layer('Driver', {
        'p': {
          'a': 1,
          'k': [
            {
              'i': {'x': 0.667, 'y': 1},
              'o': {'x': 0.333, 'y': 0},
              't': 0,
              's': [60, 60, 0],
            },
            {
              't': 30,
              's': [140, 140, 0],
            },
          ],
        },
      });
      final follower = _layer('Follower', {
        'p': {
          'a': 0,
          'k': [60, 60, 0],
          'x': "var \$bm_rt;\n\$bm_rt = thisComp.layer('Driver').transform.position;",
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [driver, follower],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      final p = follower['ks']!['p'] as Map<String, dynamic>;
      expect(p.containsKey('x'), isFalse);
      expect(p['a'], 1);
      // Exact copy: same keyframe count/values/easing as the source, not a
      // dense per-frame resample.
      expect(p['k'], driver['ks']!['p']!['k']);
    });

    test(
      'a cross-layer reference combined with arithmetic is densely sampled',
      () {
        final driver = _layer('Driver', {
          'r': {
            'a': 1,
            'k': [
              {
                't': 0,
                's': [0],
              },
              {
                't': 10,
                's': [100],
              },
            ],
          },
        });
        final follower = _layer('Follower', {
          'r': {
            'a': 0,
            'k': 0,
            'x': "var \$bm_rt;\n\$bm_rt = thisComp.layer('Driver').transform.rotation + 10;",
          },
        });
        final doc = {
          'fr': 30,
          'ip': 0,
          'op': 10,
          'layers': [driver, follower],
        };

        final result = bakePropertyExpressions(doc);

        expect(result.propertiesBaked, 1);
        final r = follower['ks']!['r'] as Map<String, dynamic>;
        expect(r['a'], 1);
        final k = (r['k'] as List).cast<Map<String, dynamic>>();
        expect(k.first['s'], [10]); // driver=0 at t=0, +10
        expect(k.last['s'], [110]); // driver=100 at t=10, +10
      },
    );

    test('random(min, max) bakes a deterministic, held per-frame value', () {
      final layer = _layer('random box', {
        'o': {
          'a': 0,
          'k': 100,
          'x': 'var \$bm_rt;\n\$bm_rt = random(50, 100);',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      final o = layer['ks']!['o'] as Map<String, dynamic>;
      expect(o['a'], 1);
      final k = (o['k'] as List).cast<Map<String, dynamic>>();
      expect(k.length, 61);
      for (final kf in k) {
        final v = (kf['s'] as List).first as num;
        expect(v, greaterThanOrEqualTo(50));
        expect(v, lessThanOrEqualTo(100));
      }
      // Held (not interpolated) between frames, matching AE's per-frame
      // flicker — every non-last keyframe is a hold.
      for (final kf in k.sublist(0, k.length - 1)) {
        expect(kf['h'], 1);
      }
      expect(k.last.containsKey('h'), isFalse);

      // Deterministic: baking an identical document again yields the same
      // sequence of values (same seed derived from layer name + expression).
      final again = _layer('random box', {
        'o': {
          'a': 0,
          'k': 100,
          'x': 'var \$bm_rt;\n\$bm_rt = random(50, 100);',
        },
      });
      final againDoc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [again],
      };
      bakePropertyExpressions(againDoc);
      expect((again['ks']!['o'] as Map)['k'], k);
    });

    test('wiggle(freq, amp) jitters around the base value, per axis', () {
      final layer = _layer('wiggle box', {
        'p': {
          'a': 0,
          'k': [100, 100, 0],
          'x': 'var \$bm_rt;\n\$bm_rt = wiggle(2, 40);',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      final p = layer['ks']!['p'] as Map<String, dynamic>;
      expect(p['a'], 1);
      // Straight from one random knot to the next, half a second apart: a
      // keyframe at each knot plays it.
      expect(_keyframeTimes(p), [0, 15, 30, 45, 60]);
      final values = _bakedValues(p).values;
      for (final s in values) {
        expect(s.length, 3);
        expect(s[0], inInclusiveRange(60, 140));
        expect(s[1], inInclusiveRange(60, 140));
        expect(s[2], inInclusiveRange(-40, 40));
      }
      // Not every sample is identical — it's actually wiggling.
      final distinctFirstComponents = values.map((s) => s.first).toSet();
      expect(distinctFirstComponents.length, greaterThan(1));
    });

    test('wiggle() layered on top of real keyframes jitters around the '
        'interpolated original curve, matching how AE evaluates it', () {
      final layer = _layer('box', {
        'o': {
          'x': 'wiggle(2, 10)',
          'k': [
            {
              't': 0,
              's': [0],
            },
            {
              't': 5,
              's': [10],
            },
          ],
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 24,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      final o = layer['ks']!['o'] as Map<String, dynamic>;
      expect(o.containsKey('x'), isFalse);
      expect(o['a'], 1);
      // A keyframe at each knot, as where the wiggle starts and the
      // sampling ends.
      expect(_keyframeTimes(o), [0, 15, 24]);
      // The base curve ramps 0 -> 10 over frames 0..5, then holds at 10;
      // wiggle(2, 10) jitters +/-10 around whatever that base is.
      final values = _bakedValues(o);
      expect(values[0]!.single, inInclusiveRange(-10, 10));
      expect(values[24]!.single, inInclusiveRange(0, 20));
    });

    test('an unresolvable cross-layer reference is reported, not guessed', () {
      final layer = _layer('Follower', {
        'p': {
          'a': 0,
          'k': [0, 0, 0],
          'x': "var \$bm_rt;\n\$bm_rt = thisComp.layer('Missing').transform.position;",
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 0);
      expect(result.skippedExpressions, [
        "var \$bm_rt;\n\$bm_rt = thisComp.layer('Missing').transform.position;",
      ]);
    });

    test('is a no-op on a document with no expressions', () {
      final layer = _layer('plain', {
        'o': {'a': 0, 'k': 100},
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.changed, isFalse);
    });

    test('if/else branches on time, switching the value at the boundary', () {
      final layer = _layer('conditional box', {
        'p': {
          'a': 0,
          'k': [100, 100, 0],
          'x':
              'var \$bm_rt;\n'
              'if (time < 1) {\n'
              '\$bm_rt = [40, 100, 0];\n'
              '} else {\n'
              '\$bm_rt = [160, 100, 0];\n'
              '}',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      final p = layer['ks']!['p'] as Map<String, dynamic>;
      final byFrame = _bakedValues(p);
      expect(byFrame[29], [40, 100, 0]);
      expect(byFrame[30], [160, 100, 0]); // t=30/30fr = 1.0s, else branch
      expect(byFrame[60], [160, 100, 0]);
      // Held, then switched: a keyframe where each branch starts.
      expect(_keyframeTimes(p), [0, 30, 60]);
      expect((p['k'] as List).first['h'], 1);
    });

    test('Math.* namespace functions and constants are supported', () {
      final layer = _layer('pulsing box', {
        's': {
          'a': 0,
          'k': [100, 100, 100],
          'x':
              'var \$bm_rt;\n'
              'var s = 100 + Math.sin(time * Math.PI) * 30;\n'
              '\$bm_rt = [s, s, 100];',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      final k = ((layer['ks']!['s'] as Map)['k'] as List)
          .cast<Map<String, dynamic>>();
      // At t=0, sin(0) == 0, so s == 100.
      expect((k.first['s'] as List)[0], closeTo(100, 1e-9));
      expect((k.first['s'] as List)[2], 100); // untouched third component
      // Actually oscillates, not stuck at 100.
      final distinct = k.map((kf) => (kf['s'] as List)[0]).toSet();
      expect(distinct.length, greaterThan(1));
    });

    test('posterizeTime() holds each value until the next step', () {
      final layer = _layer('steps', {
        'r': {
          'a': 0,
          'k': 0,
          'x': 'var \$bm_rt;\nposterizeTime(10);\n\$bm_rt = time * 100;',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 9,
        'layers': [layer],
      };

      expect(bakePropertyExpressions(doc).propertiesBaked, 1);
      final r = layer['ks']!['r'] as Map<String, dynamic>;
      // Ten steps a second at 30 fps: a new value every third frame, held
      // until then.
      expect(
        [for (var frame = 0; frame <= 9; frame++) _bakedValues(r)[frame]],
        [
          [0], [0], [0], [10], [10], [10], [20], [20], [20], [30], //
        ],
      );
      expect(r['k'], [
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
          'h': 1,
        },
        {
          't': 9,
          's': [30],
        },
      ]);
    });

    test('linear() ramps between two values over a time window', () {
      final layer = _layer('fading box', {
        'o': {
          'a': 0,
          'k': 100,
          'x': 'var \$bm_rt;\n\$bm_rt = linear(time, 0, 1, 0, 100);',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      final o = layer['ks']!['o'] as Map<String, dynamic>;
      final byFrame = _bakedValues(o).map((t, s) => MapEntry(t, s.single));
      expect(byFrame[0], closeTo(0, 1e-9));
      expect(byFrame[15], closeTo(50, 1e-9)); // halfway through the 1s ramp
      expect(byFrame[30], closeTo(100, 1e-9)); // t=1s, ramp complete
      expect(byFrame[60], closeTo(100, 1e-9)); // held past the ramp
      expect(_keyframeTimes(o), [0, 30, 60]);
    });

    test('add()/value combine to offset a property by a constant vector', () {
      final layer = _layer('offset box', {
        'p': {
          'a': 0,
          'k': [100, 100, 0],
          'x': 'var \$bm_rt;\n\$bm_rt = add(value, [0, -60, 0]);',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 10,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      // The same every frame: a static value.
      expect(layer['ks']!['p'], {
        'a': 0,
        'k': [100, 40, 0],
      });
    });

    test('an expression giving the same value every frame bakes to a static '
        'value', () {
      final layer = _layer('Head', {
        // As Bodymovin exports a constant.
        'r': {'a': 0, 'k': 0, 'ix': 10, 'x': 'var \$bm_rt;\n\$bm_rt = -90;'},
        'o': {
          'a': 1,
          'k': [
            {
              't': 0,
              's': [0],
              'o': {'x': 0.3, 'y': 0},
              'i': {'x': 0.7, 'y': 1},
            },
            {
              't': 30,
              's': [100],
            },
          ],
          'x': 'var \$bm_rt;\n\$bm_rt = 50;',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      expect(bakePropertyExpressions(doc).propertiesBaked, 2);
      expect(layer['ks']!['r'], {'a': 0, 'k': -90, 'ix': 10});
      expect(layer['ks']!['o'], {'a': 0, 'k': 50});
    });

    test('an effect color read onto a color with alpha bakes to a static '
        'value', () {
      // As in a swap-arrows icon: the Color Control holds three values and
      // the fill four, so the color can't be copied as it is.
      final control = _layer('Color  & Stroke Change', {}, ind: 1)
        ..['ef'] = [
          {
            'ty': 5,
            'nm': 'Primary',
            'mn': 'ADBE Color Control',
            'ef': [
              {
                'ty': 2,
                'nm': 'Color',
                'mn': 'ADBE Color Control-0001',
                'v': _static([0.89, 0.89, 0.89]),
              },
            ],
          },
        ];
      final color = {
        'a': 0,
        'k': [0.07, 0.07, 0.19, 1],
        'x':
            'var \$bm_rt;\n\$bm_rt = '
            "thisComp.layer('Color  & Stroke Change').effect('Primary')"
            "('Color');",
      };
      final arrow = _shapeLayer('Shape Layer 6', [
        _group('Group 1', [
          {'ty': 'fl', 'nm': 'Fill 1', 'c': color, 'o': _static(100)},
        ]),
      ], ind: 2);
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [control, arrow],
      };

      expect(bakePropertyExpressions(doc).propertiesBaked, 1);
      expect(color, {
        'a': 0,
        'k': [0.89, 0.89, 0.89, 1],
      });
    });

    test('a color keeps a keyframe a frame while it changes', () {
      // lottie blends two keyframes' colors in linear light, not as the
      // expression does: only where the color holds still can they go.
      const fade =
          'var \$bm_rt;\n'
          '\$bm_rt = linear(time, 0, 1, [1, 1, 1, 1], [0.25, 0.25, 0.25, 1]);';
      final fill = {
        'ty': 'fl',
        'nm': 'Fill 1',
        'c': {
          'a': 0,
          'k': [1, 1, 1, 1],
          'x': fade,
        },
        'o': _static(100),
      };
      final layer = _shapeLayer(
        'Top',
        [
          _group('Group 1', [fill]),
        ],
        ks: {
          'o': {
            'a': 0,
            'k': 100,
            'x': 'var \$bm_rt;\n\$bm_rt = linear(time, 0, 1, 100, 25);',
          },
        },
      );
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      expect(bakePropertyExpressions(doc).propertiesBaked, 2);
      final color = fill['c'] as Map<String, dynamic>;
      expect(_keyframeTimes(color), [for (var f = 0; f <= 30; f++) f, 60]);
      expect(_bakedValues(color)[15]![0], closeTo(0.625, 1e-9));
      // The same motion on a number keeps a keyframe at each end.
      final opacity = (layer['ks'] as Map)['o'] as Map<String, dynamic>;
      expect(_keyframeTimes(opacity), [0, 30, 60]);
    });

    test('.valueAtTime(t) samples a cross-layer reference at a different time, '
        'not the current frame', () {
      final driver = _layer('Driver', {
        'p': {
          'a': 1,
          'k': [
            {
              't': 0,
              's': [40, 100, 0],
            },
            {
              't': 30,
              's': [160, 100, 0],
            },
          ],
        },
      });
      final follower = _layer('Follower', {
        'p': {
          'a': 0,
          'k': [40, 100, 0],
          'x':
              "var \$bm_rt;\n\$bm_rt = "
              "thisComp.layer('Driver').transform.position.valueAtTime(time - 0.3);",
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [driver, follower],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      final byFrame = _bakedValues(
        follower['ks']!['p'] as Map<String, dynamic>,
      );
      // 0.3s == 9 frames at 30fps: the follower should lag the driver by
      // exactly that many frames.
      expect(byFrame[9], [40, 100, 0]); // driver hasn't started moving yet
      expect(byFrame[10]![0], closeTo(44, 1e-9)); // == driver's at t=1
      expect(byFrame[10]!.skip(1), [100, 0]);
      expect(byFrame[39], [160, 100, 0]); // == driver's value at t=30
    });

    test('posterizeTime(fps) holds wiggle() to a fixed number of updates per '
        'second instead of interpolating every frame', () {
      final layer = _layer('stepped box', {
        'r': {
          'a': 0,
          'k': 0,
          'x': 'var \$bm_rt;\nposterizeTime(6);\n\$bm_rt = wiggle(3, 30);',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 20,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      final byFrame = _bakedValues(layer['ks']!['r'] as Map<String, dynamic>)
          .map((t, s) => MapEntry(t, s.single));
      // 30fps posterized to 6 updates/second == held for 5-frame windows.
      expect(byFrame[0], byFrame[1]);
      expect(byFrame[1], byFrame[2]);
      expect(byFrame[2], byFrame[3]);
      expect(byFrame[3], byFrame[4]);
      expect(byFrame[4], isNot(byFrame[5])); // next window, new value
      expect(byFrame[5], byFrame[9]);
    });

    test('wiggle()-only expression on a shape path wiggles each vertex '
        'independently, leaving tangents and closedness untouched', () {
      final pathProp = {
        'a': 0,
        'k': {
          'i': [
            [0, 0],
            [0, 0],
          ],
          'o': [
            [0, 0],
            [0, 0],
          ],
          'v': [
            [-40, 0],
            [40, 0],
          ],
          'c': false,
        },
        'x': 'var \$bm_rt;\n\$bm_rt = wiggle(2, 15);',
      };
      final layer = {
        'nm': 'wiggly path',
        'ty': 4,
        'ks': {
          'p': {
            'a': 0,
            'k': [0, 0, 0],
          },
        },
        'shapes': [
          {
            'ty': 'gr',
            'it': [
              {'ty': 'sh', 'ks': pathProp},
            ],
          },
        ],
      };
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 30,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      expect(pathProp.containsKey('x'), isFalse);
      expect(pathProp['a'], 1);
      final k = (pathProp['k'] as List).cast<Map<String, dynamic>>();
      // Every vertex goes straight from one knot to the next, half a
      // second apart: a keyframe at each knot plays it.
      expect(_keyframeTimes(pathProp), [0, 15, 30]);
      for (final kf in k.take(2)) {
        expect(kf['o'], {'x': 0, 'y': 0});
        expect(kf['i'], {'x': 1, 'y': 1});
      }
      for (final kf in k) {
        final shape = (kf['s'] as List).single as Map;
        expect(shape['c'], false);
        expect(shape['i'], [
          [0, 0],
          [0, 0],
        ]);
        expect(shape['o'], [
          [0, 0],
          [0, 0],
        ]);
        final v = (shape['v'] as List).cast<List>();
        expect(v.length, 2);
      }
      // Vertices actually move, and the two vertices don't move in lockstep
      // (each has its own seed).
      final firstVertexXs = k
          .map((kf) => ((kf['s'] as List).single as Map)['v'][0][0])
          .toSet();
      expect(firstVertexXs.length, greaterThan(1));
      expect(k.first['s'][0]['v'][0], isNot(k.first['s'][0]['v'][1]));
    });

    test(
      'a cross-layer target keyframed without "a" is read like lottie does',
      () {
        final driver = _layer('Driver', {
          // No 'a' (a well-formed export always has it set to 1 alongside a
          // keyframe list), but 'k' is shaped like keyframes: `lottie` goes
          // by that shape, and so does this package.
          'r': {
            'k': [
              {
                't': 0,
                's': [0],
              },
              {
                't': 10,
                's': [100],
              },
            ],
          },
        });
        final follower = _layer('Follower', {
          'r': {
            'a': 0,
            'k': 0,
            'x':
                "var \$bm_rt;\n\$bm_rt = "
                "thisComp.layer('Driver').transform.rotation + 10;",
          },
        });
        final doc = {
          'fr': 30,
          'ip': 0,
          'op': 10,
          'layers': [driver, follower],
        };

        final result = bakePropertyExpressions(doc);

        expect(result.propertiesBaked, 1);
        final r = follower['ks']!['r'] as Map<String, dynamic>;
        expect(_bakedValues(r)[5], [60]);
      },
    );

    test(
      'a malformed cross-layer target property is reported, not crashed on',
      () {
        final driver = _layer('Driver', {
          // Keyframes with no values at all: nothing to sample.
          'r': {
            'a': 1,
            'k': [
              {'t': 0},
              {'t': 10},
            ],
          },
        });
        final follower = _layer('Follower', {
          'r': {
            'a': 0,
            'k': 0,
            'x':
                "var \$bm_rt;\n\$bm_rt = "
                "thisComp.layer('Driver').transform.rotation + 10;",
          },
        });
        final doc = {
          'fr': 30,
          'ip': 0,
          'op': 10,
          'layers': [driver, follower],
        };

        final result = bakePropertyExpressions(doc);

        expect(result.propertiesBaked, 0);
        expect(result.skippedExpressions, [
          "var \$bm_rt;\n\$bm_rt = "
              "thisComp.layer('Driver').transform.rotation + 10;",
        ]);
        expect((follower['ks']!['r'] as Map).containsKey('x'), isTrue);
      },
    );

    test('a division that hits exactly zero at a sampled frame is reported, '
        'not baked with a non-finite value', () {
      final layer = _layer('divide by zero box', {
        'o': {'a': 0, 'k': 100, 'x': 'var \$bm_rt;\n\$bm_rt = 1 / (time - 1);'},
      });
      // fr=30, so frame 30 lands at time == 1.0s exactly, where the
      // expression divides by zero.
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 0);
      expect(result.skippedExpressions, [
        'var \$bm_rt;\n\$bm_rt = 1 / (time - 1);',
      ]);
      expect((layer['ks']!['o'] as Map).containsKey('x'), isTrue);
    });

    test('two wiggle() calls with different amplitudes in one expression are '
        'independent, not sharing one knot cache', () {
      final single = _layer('single wiggle', {
        'r': {'a': 0, 'k': 0, 'x': 'var \$bm_rt;\n\$bm_rt = wiggle(2, 10);'},
      });
      final combined = _layer('combined wiggle', {
        'r': {
          'a': 0,
          'k': 0,
          'x': 'var \$bm_rt;\n\$bm_rt = wiggle(2, 10) + wiggle(2, 1000);',
        },
      });
      final singleDoc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [single],
      };
      final combinedDoc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [combined],
      };

      bakePropertyExpressions(singleDoc);
      bakePropertyExpressions(combinedDoc);

      num maxAbs(Map<String, dynamic> layer) {
        final k = ((layer['ks']!['r'] as Map)['k'] as List)
            .cast<Map<String, dynamic>>();
        return k
            .map((kf) => ((kf['s'] as List).first as num).abs())
            .reduce((a, b) => a > b ? a : b);
      }

      // wiggle(2, 10) alone can never exceed +/-10 (a wiggle's value is
      // always a convex combination of two knots, each within +/-amp of
      // the base value). Combined with a second, independent
      // wiggle(2, 1000) call, the result must be able to range far beyond
      // that — if the two calls wrongly shared one knot cache (keyed only
      // by knot index, which collides here since both use the same
      // frequency), the second call's own amplitude would be ignored in
      // favor of the first call's cached knots, and the combined result
      // would be bounded the same as the single-wiggle case instead.
      expect(maxAbs(single), lessThanOrEqualTo(10));
      expect(maxAbs(combined), greaterThan(100));
    });

    test('a cross-layer reference to a property that itself has a pending '
        'expression is baked after that property, not against its stale '
        'pre-expression value', () {
      final follower = _layer('Follower', {
        'r': {
          'a': 0,
          'k': 0,
          'x':
              "var \$bm_rt;\n\$bm_rt = "
              "thisComp.layer('Driver').transform.rotation;",
        },
      });
      final driver = _layer('Driver', {
        'r': {'a': 0, 'k': 0, 'x': 'var \$bm_rt;\n\$bm_rt = time * 180;'},
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        // Driver is declared *after* the layer that references it —
        // walking the array top-down without dependency ordering would
        // copy Driver's still-raw pre-expression value (0) instead of
        // its real animated curve.
        'layers': [follower, driver],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 2);
      final followerR = follower['ks']!['r'] as Map<String, dynamic>;
      final driverR = driver['ks']!['r'] as Map<String, dynamic>;
      expect(followerR.containsKey('x'), isFalse);
      expect(driverR.containsKey('x'), isFalse);
      // The follower's bare-copied keyframes must equal Driver's own
      // final baked (time * 180) keyframes exactly, not a frozen
      // [rotation: 0].
      expect(followerR['k'], driverR['k']);
      final k = (driverR['k'] as List).cast<Map<String, dynamic>>();
      expect((k.last['s'] as List).first, closeTo(360, 1e-9)); // 2s*180/s
    });

    test(
      'skew and skewAxis are supported cross-layer transform properties',
      () {
        final driver = _layer('Driver', {
          'sk': {'a': 0, 'k': 15},
          'sa': {'a': 0, 'k': 90},
        });
        final follower = _layer('Follower', {
          'sk': {
            'a': 0,
            'k': 0,
            'x': "var \$bm_rt;\n\$bm_rt = thisComp.layer('Driver').transform.skew;",
          },
        });
        final doc = {
          'fr': 30,
          'ip': 0,
          'op': 10,
          'layers': [driver, follower],
        };

        final result = bakePropertyExpressions(doc);

        expect(result.propertiesBaked, 1);
        final sk = follower['ks']!['sk'] as Map<String, dynamic>;
        expect(sk.containsKey('x'), isFalse);
        expect(sk['a'], 0);
        expect(sk['k'], 15);
      },
    );

    test("thisLayer.transform.<prop> resolves to the layer's own property", () {
      final layer = _layer('self box', {
        'p': {
          'a': 0,
          'k': [40, 100, 0],
        },
        'r': {
          'a': 0,
          'k': 0,
          'x': 'var \$bm_rt;\n\$bm_rt = thisLayer.transform.position[0] * 2;',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 10,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      expect(layer['ks']!['r'], {'a': 0, 'k': 80}); // 40 * 2
    });

    test('bare transform.<prop> is sugar for thisLayer.transform.<prop>', () {
      final layer = _layer('self box 2', {
        's': {
          'a': 0,
          'k': [50, 50, 100],
        },
        'o': {
          'a': 0,
          'k': 100,
          'x': 'var \$bm_rt;\n\$bm_rt = transform.scale[0] * 2;',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 10,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      expect(layer['ks']!['o'], {'a': 0, 'k': 100}); // 50 * 2
    });

    test('a bare thisLayer self-reference copies keyframes exactly', () {
      final layer = _layer('mirror box', {
        'p': {
          'a': 1,
          'k': [
            {
              'i': {'x': 0.667, 'y': 1},
              'o': {'x': 0.333, 'y': 0},
              't': 0,
              's': [60, 60, 0],
            },
            {
              't': 30,
              's': [140, 140, 0],
            },
          ],
        },
        'a': {
          'a': 0,
          'k': [0, 0, 0],
          'x': 'var \$bm_rt;\n\$bm_rt = thisLayer.transform.position;',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 30,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      final anchorProp = layer['ks']!['a'] as Map<String, dynamic>;
      expect(anchorProp.containsKey('x'), isFalse);
      expect(anchorProp['a'], 1);
      expect(anchorProp['k'], layer['ks']!['p']!['k']);
    });

    test('a same-layer reference to a property that itself has a pending '
        'expression is baked after that property, not against its stale '
        'value', () {
      final layer = _layer('self chain box', {
        // Declared before 'r' in the map, so the old top-down-only walk
        // would visit and bake it before rotation's own expression has
        // run.
        'a': {
          'a': 0,
          'k': [0, 0, 0],
          'x': 'var \$bm_rt;\n\$bm_rt = [transform.rotation[0], 0, 0];',
        },
        'r': {'a': 0, 'k': 0, 'x': 'var \$bm_rt;\n\$bm_rt = time * 180;'},
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 2);
      final anchorK = ((layer['ks']!['a'] as Map)['k'] as List)
          .cast<Map<String, dynamic>>();
      final rotationK = ((layer['ks']!['r'] as Map)['k'] as List)
          .cast<Map<String, dynamic>>();
      // anchorPoint's baked x-component must track rotation's real
      // animated curve (0 -> 360 over 2s), not a frozen [0, 0, 0].
      expect((anchorK.last['s'] as List).first, closeTo(360, 1e-9));
      expect(
        (anchorK.last['s'] as List).first,
        (rotationK.last['s'] as List).first,
      );
    });

    test('a chained \$bm_rt = \$bm_rt = … assignment bakes', () {
      final layer = _layer('thumb', {
        'r': {
          'a': 0,
          'k': 0,
          // What Bodymovin writes when an expression it already converted
          // is exported again.
          'x': 'var \$bm_rt;\nvar \$bm_rt;\n\$bm_rt = \$bm_rt = wiggle(4, 4);',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.skippedExpressions, isEmpty);
      expect(result.propertiesBaked, 1);
      final r = layer['ks']!['r'] as Map<String, dynamic>;
      expect(r.containsKey('x'), isFalse);
      final values = [for (final s in _bakedValues(r).values) s.single];
      expect(values, hasLength(61));
      expect(values, everyElement(inInclusiveRange(-4, 4)));
      expect(values.toSet().length, greaterThan(1));
    });

    test('a chained cross-layer reference still copies keyframes exactly', () {
      final driver = _layer('Driver', {
        'p': {
          'a': 1,
          'k': [
            {
              'i': {'x': 0.667, 'y': 1},
              'o': {'x': 0.333, 'y': 0},
              't': 0,
              's': [60, 60, 0],
            },
            {
              't': 30,
              's': [140, 140, 0],
            },
          ],
        },
      });
      final follower = _layer('Follower', {
        'p': {
          'a': 0,
          'k': [60, 60, 0],
          'x':
              'var \$bm_rt;\nvar \$bm_rt;\n'
              "\$bm_rt = \$bm_rt = thisComp.layer('Driver').transform.position;",
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [driver, follower],
      };

      expect(bakePropertyExpressions(doc).propertiesBaked, 1);
      expect(follower['ks']!['p']!['k'], driver['ks']!['p']!['k']);
    });

    test('a chained assignment gives each variable the value, and one var '
        'declares several variables', () {
      final layer = _layer('box', {
        'r': {
          'a': 0,
          'k': 0,
          'x':
              'var \$bm_rt;\n'
              'var a = 2, b, c;\n'
              'b = c = time * a;\n'
              '\$bm_rt = b + c;',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      expect(bakePropertyExpressions(doc).propertiesBaked, 1);
      final k = ((layer['ks']!['r'] as Map)['k'] as List)
          .cast<Map<String, dynamic>>();
      expect((k.first['s'] as List).single, 0);
      expect((k.last['s'] as List).single, closeTo(8, 1e-9)); // 2 * (2s * 2)
    });

    test('an empty statement Bodymovin leaves in a block is read', () {
      final layer = _layer('box', {
        'r': {
          'a': 0,
          'k': 0,
          'x':
              'var \$bm_rt;\nvar x;\n'
              'if (time >= 1) {\n    x = 90;\n    ;\n} else {\n    x = 0;\n}\n'
              '\$bm_rt = x;',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.skippedExpressions, isEmpty);
      final values = _bakedValues(layer['ks']!['r'] as Map<String, dynamic>);
      expect(values[29], [0]);
      expect(values[30], [90]);
    });

    test('the var Bodymovin declares all of an expression\'s variables in '
        'is read', () {
      // As Bodymovin exports `veloc = 15; amplitude = 65; decay = 4;
      // amplitude * Math.sin(veloc * time) / Math.exp(decay * time)`.
      final layer = _layer('bell', {
        'r': {
          'a': 0,
          'k': 0,
          'x':
              'var \$bm_rt;\n'
              'var veloc, amplitude, decay;\n'
              'veloc = 15;\n'
              'amplitude = 65;\n'
              'decay = 4;\n'
              '\$bm_rt = div(mul(amplitude, Math.sin(mul(veloc, time))), '
              'Math.exp(mul(decay, time)));',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.skippedExpressions, isEmpty);
      expect(result.propertiesBaked, 1);
      final k = ((layer['ks']!['r'] as Map)['k'] as List)
          .cast<Map<String, dynamic>>();
      final at3 = k.firstWhere((kf) => kf['t'] == 3);
      expect(
        (at3['s'] as List).single,
        closeTo(65 * math.sin(15 * 0.1) / math.exp(4 * 0.1), 1e-9),
      );
    });
  });

  group('shape contents', () {
    test("a fill linked to another layer's fill copies its keyframes", () {
      List<Map<String, dynamic>> colors() => [
        {
          'i': {
            'x': [0.667],
            'y': [1],
          },
          'o': {
            'x': [0.333],
            'y': [0],
          },
          't': 0,
          's': [1, 0, 0, 1],
        },
        {
          't': 30,
          's': [0, 0, 1, 1],
        },
      ];
      final control = _shapeLayer('Color CTRL', [
        _group('Color A', [
          {
            'ty': 'fl',
            'nm': 'Fill 1',
            'c': {'a': 1, 'k': colors()},
            'o': _static(100),
          },
        ]),
      ]);
      final fill = {
        'ty': 'fl',
        'nm': 'Fill 1',
        'c': {
          'a': 0,
          'k': [0, 0, 0, 1],
          'x':
              'var \$bm_rt;\n'
              "\$bm_rt = thisComp.layer('Color CTRL').content('Color A')"
              ".content('Fill 1').color;",
        },
        'o': _static(100),
      };
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [
          control,
          _shapeLayer('Icon', [
            _group('Shape 1', [fill]),
          ]),
        ],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.skippedExpressions, isEmpty);
      expect(result.propertiesBaked, 1);
      expect(fill['c'], {'a': 1, 'k': colors()});
    });

    test('a stroke reading its own width keeps its keyframes', () {
      List<Map<String, dynamic>> widths() => [
        {
          'i': {
            'x': [0.667],
            'y': [1],
          },
          'o': {
            'x': [0.167],
            'y': [0],
          },
          't': 9,
          's': [2],
        },
        {
          't': 25,
          's': [6],
        },
      ];
      final stroke = {
        'ty': 'st',
        'nm': 'Stroke 1',
        'c': _static([0, 0, 1, 1]),
        'o': _static(100),
        'w': {
          'a': 1,
          'k': widths(),
          // As in LottieFiles' thumb-up emoji.
          'x':
              'var \$bm_rt;\nvar \$bm_rt;\n'
              "\$bm_rt = \$bm_rt = content('Shape 1').content('Stroke 1')"
              '.strokeWidth;',
        },
      };
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [
          _shapeLayer('Line', [
            _group('Shape 1', [stroke]),
          ]),
        ],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 1);
      expect(stroke['w'], {'a': 1, 'k': widths()});
    });

    test("a path linked to another shape's path is copied", () {
      List<Map<String, dynamic>> morph() => [
        {
          'i': {'x': 0.5, 'y': 1},
          'o': {'x': 0.5, 'y': 0},
          't': 0,
          's': [_square(10)],
        },
        {
          't': 30,
          's': [_square(40)],
        },
      ];
      final path = {
        'ty': 'sh',
        'nm': 'Path 1',
        'ks': {
          'a': 0,
          'k': _square(10),
          'x':
              'var \$bm_rt;\n'
              "\$bm_rt = thisComp.layer('Badge').content('Group 1')"
              ".content('Path 1').path;",
        },
      };
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [
          _shapeLayer('Badge', [
            _group('Group 1', [
              {
                'ty': 'sh',
                'nm': 'Path 1',
                'ks': {'a': 1, 'k': morph()},
              },
            ]),
          ]),
          _shapeLayer('Shadow', [
            _group('Group 1', [path]),
          ]),
        ],
      };

      expect(bakePropertyExpressions(doc).propertiesBaked, 1);
      expect(path['ks'], {'a': 1, 'k': morph()});
    });

    test("a parent's group, read with After Effects names, is copied", () {
      List<Map<String, dynamic>> slide() => [
        {
          't': 0,
          's': [0, 0],
        },
        {
          't': 30,
          's': [50, 20],
        },
      ];
      final parent = _shapeLayer('Path Layer', [
        _group(
          'Simple Path',
          [
            {'ty': 'sh', 'nm': 'Path 1', 'ks': _static(_square(30))},
          ],
          transform: {
            'ty': 'tr',
            'p': {'a': 1, 'k': slide()},
            'a': _static([0, 0]),
            's': _static([100, 100]),
            'r': _static(0),
            'o': _static(100),
          },
        ),
      ], ind: 1);
      final path = {
        'ty': 'sh',
        'nm': 'Path 1',
        'ks': {
          'a': 0,
          'k': _square(5),
          // As in Telegram's mnemonics sticker, lottie-flutter's example.
          'x':
              'var \$bm_rt;\n'
              "\$bm_rt = parent.content('Simple Path')('Contents')('Path 1')"
              "('Path');",
        },
      };
      final position = {
        'a': 0,
        'k': [0, 0],
        'x':
            'var \$bm_rt;\n'
            "\$bm_rt = parent.content('Simple Path')('Transform')('Position');",
      };
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [
          parent,
          _shapeLayer(
            'Follower',
            [
              _group(
                'Simple Path',
                [path],
                transform: {
                  'ty': 'tr',
                  'p': position,
                  'a': _static([0, 0]),
                  's': _static([100, 100]),
                  'r': _static(0),
                  'o': _static(100),
                },
              ),
            ],
            ind: 2,
            parent: 1,
          ),
        ],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.skippedExpressions, isEmpty);
      expect(path['ks'], _static(_square(30)));
      expect(position, {'a': 1, 'k': slide()});
    });

    test('picks shapes by index and match name', () {
      final line = _shapeLayer('Line', [
        _group('Shape 1', [
          {'ty': 'sh', 'nm': 'Path 1', 'ix': 1, 'ks': _static(_square(9))},
          {
            'ty': 'st',
            'nm': 'Stroke 1',
            'mn': 'ADBE Vector Graphic - Stroke',
            'c': _static([0.2, 0.4, 0.6, 1]),
            'o': _static(100),
            'w': _static(7),
          },
        ]),
      ]);
      final fill = {
        'ty': 'fl',
        'c': {
          'a': 0,
          'k': [0, 0, 0, 1],
          'x':
              "thisComp.layer('Line').content('ADBE Vector Group')"
              ".content('ADBE Vector Graphic - Stroke').color",
        },
        'o': {
          'a': 0,
          'k': 100,
          // The second item, the group's transform not counted.
          'x': "thisComp.layer('Line').content(1).content(2).strokeWidth",
        },
      };
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [
          line,
          _shapeLayer('Dot', [fill]),
        ],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.skippedExpressions, isEmpty);
      expect(fill['c'], _static([0.2, 0.4, 0.6, 1]));
      expect(fill['o'], _static(7));
    });

    test('reads shape properties in arithmetic, at other times too', () {
      final layer = _shapeLayer(
        'Bar',
        [
          _group('Rectangle 1', [
            {
              'ty': 'rc',
              'nm': 'Rectangle Path 1',
              'p': _static([0, 0]),
              'r': _static(0),
              's': {
                'a': 1,
                'k': [
                  {
                    't': 0,
                    's': [100, 20],
                  },
                  {
                    't': 60,
                    's': [40, 20],
                  },
                ],
              },
            },
            {
              'ty': 'tm',
              'nm': 'Trim Paths 1',
              's': {
                'a': 1,
                'k': [
                  {
                    't': 0,
                    's': [0],
                  },
                  {
                    't': 60,
                    's': [100],
                  },
                ],
              },
              'e': _static(100),
              'o': _static(0),
            },
          ]),
        ],
        ks: {
          'r': {
            'a': 0,
            'k': 0,
            'x':
                'var \$bm_rt;\n'
                "\$bm_rt = \$bm_div(content('Rectangle 1')"
                ".content('Rectangle Path 1').size[0], 2);",
          },
          'o': {
            'a': 0,
            'k': 100,
            'x':
                'var \$bm_rt;\nvar inp;\n'
                "inp = content('Rectangle 1').content('Trim Paths 1').start;\n"
                '\$bm_rt = linear(inp, 0, 100, 100, 0);',
          },
          'sk': {
            'a': 0,
            'k': 0,
            'x':
                "content('Rectangle 1').content('Trim Paths 1').start"
                '.valueAtTime(\$bm_sub(time, 1))',
          },
        },
      );
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.skippedExpressions, isEmpty);
      final ks = layer['ks'] as Map<String, dynamic>;
      final rotation = _bakedValues(ks['r'] as Map<String, dynamic>);
      expect(rotation[0]!.single, closeTo(50, 1e-9));
      expect(rotation[60]!.single, closeTo(20, 1e-9));
      final opacity = _bakedValues(ks['o'] as Map<String, dynamic>);
      expect(opacity[30]!.single, closeTo(50, 1e-9));
      expect(opacity[60]!.single, closeTo(0, 1e-9));
      // A second late: the trim's start at frame 30 shows at frame 60.
      final skew = _bakedValues(ks['sk'] as Map<String, dynamic>);
      expect(skew[60]!.single, closeTo(50, 1e-9));
    });

    test('a shape property with its own expression is baked first', () {
      final end = {'a': 0, 'k': 100, 'x': 'time * 50'};
      // `ks` comes before `shapes`, so the rotation is reached first.
      final layer = _shapeLayer(
        'Loader',
        [
          _group('Group 1', [
            {
              'ty': 'tm',
              'nm': 'Trim Paths 1',
              's': _static(0),
              'e': end,
              'o': _static(0),
            },
          ]),
        ],
        ks: {
          'r': {
            'a': 0,
            'k': 0,
            'x': "content('Group 1').content('Trim Paths 1').end",
          },
        },
      );
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      expect(bakePropertyExpressions(doc).propertiesBaked, 2);
      final rotation = (layer['ks'] as Map<String, dynamic>)['r'];
      expect(rotation, end);
      expect(_bakedValues(end)[60]!.single, closeTo(100, 1e-9));
    });

    test('picks a shape by a name built from a string', () {
      // As in the Bezier expression samples of lottie-types and relottie.
      Map<String, dynamic> point(String name, List<num> at) => {
        'ty': 'el',
        'nm': name,
        'p': _static(at),
        's': _static([4, 4]),
      };
      final layer = _shapeLayer(
        'Curve',
        [
          _group('Linear Points', [
            point('p0', [0, 0]),
            point('p1', [100, 40]),
          ]),
        ],
        ks: {
          'p': {
            'a': 0,
            'k': [0, 0, 0],
            'x':
                'var group = thisLayer.content("Linear Points");\n'
                'var i = 0;\n'
                'var from = group.content("p" + i).position;\n'
                'var to = group.content("p" + (i + 1)).position;\n'
                'var \$bm_rt = linear(0.25, from, to);',
          },
        },
      );
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 30,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.skippedExpressions, isEmpty);
      final position = (layer['ks'] as Map<String, dynamic>)['p'];
      expect(_bakedValues(position as Map<String, dynamic>)[0], [25, 10, 0]);
    });

    test('a held shape property read in arithmetic jumps where it does', () {
      // As in the camera icon of Mood-Map: a flicker made of hold keyframes.
      final flicker = _shapeLayer('Warstwa 8', [
        _group('Group 3', [
          {
            'ty': 'fl',
            'nm': 'Fill 1',
            'c': _static([1, 1, 1, 1]),
            'o': {
              'a': 1,
              'k': [
                {
                  't': 0,
                  's': [0],
                  'h': 1,
                },
                {
                  't': 12,
                  's': [100],
                  'h': 1,
                },
                {
                  't': 14,
                  's': [0],
                },
              ],
            },
          },
        ]),
      ]);
      final glow = _layer('Glow', {
        'o': {
          'a': 0,
          'k': 49,
          'x':
              'var \$bm_rt;\n'
              "\$bm_rt = \$bm_mul(0.2, thisComp.layer('Warstwa 8')"
              ".content('Group 3').content('Fill 1').opacity);",
        },
      });
      final doc = {
        'fr': 24,
        'ip': 0,
        'op': 20,
        'layers': [flicker, glow],
      };

      expect(bakePropertyExpressions(doc).propertiesBaked, 1);
      // Off up to frame 12, on for two frames, then off: never in between,
      // as the hold keyframes it reads.
      expect((glow['ks']!['o'] as Map)['k'], [
        {
          't': 0,
          's': [0],
          'h': 1,
        },
        {
          't': 12,
          's': [20],
          'h': 1,
        },
        {
          't': 14,
          's': [0],
          'o': {'x': 0, 'y': 0},
          'i': {'x': 1, 'y': 1},
        },
        {
          't': 20,
          's': [0],
        },
      ]);
    });

    test('a shape that is not there is reported, not guessed', () {
      final layer = _shapeLayer(
        'Icon',
        [
          _group('Shape 1', [
            {
              'ty': 'fl',
              'nm': 'Fill 1',
              'c': _static([1, 0, 0, 1]),
            },
          ]),
        ],
        ks: {
          'o': {
            'a': 0,
            'k': 100,
            'x': "content('Shape 1').content('Fill 2').opacity",
          },
        },
      );
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 30,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(doc);

      expect(result.propertiesBaked, 0);
      expect(result.skippedExpressions, [
        "content('Shape 1').content('Fill 2').opacity",
      ]);
    });
  });

  group('BakeOptions', () {
    test('bakeRandomAndWiggle: false leaves random()/wiggle() unsupported', () {
      final layer = _layer('wiggle box', {
        'p': {
          'a': 0,
          'k': [100, 100, 0],
          'x': 'var \$bm_rt;\n\$bm_rt = wiggle(2, 40);',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(
        doc,
        options: const BakeOptions(bakeRandomAndWiggle: false),
      );

      expect(result.propertiesBaked, 0);
      expect(result.skippedExpressions, [
        'var \$bm_rt;\n\$bm_rt = wiggle(2, 40);',
      ]);
      expect((layer['ks']!['p'] as Map).containsKey('x'), isTrue);
    });

    test('bakeOnKeyframedProperties: false leaves an expression on real '
        'keyframes unsupported, matching pre-0.3.0 behavior', () {
      final layer = _layer('box', {
        'o': {
          'x': 'wiggle(2, 10)',
          'k': [
            {
              't': 0,
              's': [0],
            },
            {
              't': 5,
              's': [10],
            },
          ],
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 24,
        'layers': [layer],
      };

      final result = bakePropertyExpressions(
        doc,
        options: const BakeOptions(bakeOnKeyframedProperties: false),
      );

      expect(result.propertiesBaked, 0);
      expect(result.skippedExpressions, ['wiggle(2, 10)']);
      expect((layer['ks']!['o'] as Map).containsKey('x'), isTrue);
    });

    test(
      'bakeShapePathWiggle: false leaves wiggle() on a shape path unsupported',
      () {
        final pathProp = {
          'a': 0,
          'k': {
            'i': [
              [0, 0],
              [0, 0],
            ],
            'o': [
              [0, 0],
              [0, 0],
            ],
            'v': [
              [-40, 0],
              [40, 0],
            ],
            'c': false,
          },
          'x': 'var \$bm_rt;\n\$bm_rt = wiggle(2, 15);',
        };
        final layer = {
          'nm': 'wiggly path',
          'ty': 4,
          'ks': {
            'p': {
              'a': 0,
              'k': [0, 0, 0],
            },
          },
          'shapes': [
            {
              'ty': 'gr',
              'it': [
                {'ty': 'sh', 'ks': pathProp},
              ],
            },
          ],
        };
        final doc = {
          'fr': 30,
          'ip': 0,
          'op': 30,
          'layers': [layer],
        };

        final result = bakePropertyExpressions(
          doc,
          options: const BakeOptions(bakeShapePathWiggle: false),
        );

        expect(result.propertiesBaked, 0);
        expect(pathProp.containsKey('x'), isTrue);
      },
    );

    test('bakeApproximateEasing: false leaves ease()/easeIn()/easeOut() '
        'unsupported but linear() still bakes', () {
      final easedLayer = _layer('eased box', {
        'o': {
          'a': 0,
          'k': 100,
          'x': 'var \$bm_rt;\n\$bm_rt = ease(time, 0, 1, 0, 100);',
        },
      });
      final linearLayer = _layer('linear box', {
        'o': {
          'a': 0,
          'k': 100,
          'x': 'var \$bm_rt;\n\$bm_rt = linear(time, 0, 1, 0, 100);',
        },
      });
      final doc = {
        'fr': 30,
        'ip': 0,
        'op': 60,
        'layers': [easedLayer, linearLayer],
      };

      final result = bakePropertyExpressions(
        doc,
        options: const BakeOptions(bakeApproximateEasing: false),
      );

      expect(result.propertiesBaked, 1); // only the linear() one
      expect((easedLayer['ks']!['o'] as Map).containsKey('x'), isTrue);
      expect((linearLayer['ks']!['o'] as Map).containsKey('x'), isFalse);
    });
  });
}

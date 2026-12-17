import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:lottie_fixup/lottie_fixup.dart';

/// Parses [doc] with `lottie` and draws it across its timeline.
void _load(Map<String, dynamic> doc) {
  final drawable = LottieDrawable(
    LottieComposition.parseJsonBytes(utf8.encode(jsonEncode(doc))),
  );
  for (final progress in [0.0, 0.25, 0.5, 0.99]) {
    drawable
      ..setProgress(progress)
      ..draw(Canvas(PictureRecorder()), const Rect.fromLTWH(0, 0, 100, 100));
  }
}

void main() {
  test('fix applies both sanitize and bake, and settles after one pass', () {
    final doc = {
      'op': 24,
      'layers': [
        {'ty': 6, 'refId': 'audio_0'},
        {
          'ty': 4,
          'ks': {},
          'ks_wiggle': {
            'x': "loopOut('cycle')",
            'k': [
              {
                't': 0,
                's': [0],
              },
              {
                't': 5,
                's': [10],
              },
              {
                't': 10,
                's': [0],
              },
            ],
          },
        },
      ],
      'assets': [
        {'id': 'audio_0', 'p': 'tutti.wav'},
      ],
    };

    final first = fix(doc);
    expect(first.changed, isTrue);
    expect(first.sanitize.audioLayersRemoved, 1);
    expect(first.sanitize.unreferencedAssetsRemoved, 1);
    expect(first.bake.propertiesBaked, 1);

    final second = fix(doc);
    expect(second.changed, isFalse);
  });

  test('fix forwards options to bakePropertyExpressions', () {
    final doc = {
      'fr': 30,
      'ip': 0,
      'op': 60,
      'layers': [
        {
          'ty': 4,
          'ks': {
            'p': {
              'a': 0,
              'k': [100, 100, 0],
              'x': 'var \$bm_rt;\n\$bm_rt = wiggle(2, 40);',
            },
          },
        },
      ],
    };

    final result = fix(
      doc,
      options: const BakeOptions(bakeRandomAndWiggle: false),
    );

    expect(result.propertyBake.propertiesBaked, 0);
    expect(result.propertyBake.skippedExpressions, isNotEmpty);
  });

  test('fix orients a layer along the position the loop bake just baked', () {
    final doc = jsonDecode(
      jsonEncode({
        'op': 40,
        'layers': [
          {
            'ty': 3,
            'nm': 'layer',
            'ao': 1,
            'ks': {
              'p': {
                'a': 1,
                'x': "loopOut('cycle')",
                'k': [
                  {
                    't': 0,
                    's': [0, 0],
                  },
                  {
                    't': 10,
                    's': [100, 0],
                  },
                ],
              },
            },
          },
        ],
      }),
    ) as Map<String, dynamic>;

    final result = fix(doc);

    expect(result.bake.propertiesBaked, 1);
    expect(result.autoOrient.layersBaked, 1);
    expect(result.autoOrient.skippedLayers, isEmpty);
    // Always heading right: the loop's jump back to the start is a teleport,
    // not a heading, so the layer never turns around to face it.
    final r = ((doc['layers'] as List).single as Map)['ks']['r'] as Map;
    expect(r, {'a': 0, 'k': 0});
    expect(fix(doc).changed, isFalse);
  });

  test(
    'fix holds keyframes without an end value and strips ignored effects',
    () {
      final doc = {
        'op': 24,
        'layers': [
          {
            'ty': 4,
            'ks': {
              'r': {
                'a': 1,
                'k': [
                  {
                    't': 0,
                    's': [90],
                  },
                ],
              },
            },
            'ef': [
              {'ty': 5, 'nm': 'Speed', 'ef': <dynamic>[]},
            ],
          },
        ],
        'assets': <dynamic>[],
      };

      final first = fix(doc);
      expect(first.changed, isTrue);
      expect(first.sanitize.keyframesWithoutEndValueFixed, 1);
      expect(first.effects.effectsRemoved, 1);
      expect(first.effects.effectNames, ['Speed']);

      expect(fix(doc).changed, isFalse);
    },
  );

  test('keeps the effects an expression it could not bake reads', () {
    // lottie-web runs that expression, and draws nothing at all once it
    // can't find its effect.
    Map<String, dynamic> slider(String name, String value, num k) => {
      'ty': 5,
      'nm': name,
      'mn': 'ADBE Slider Control',
      'ef': [
        {
          'ty': 0,
          'nm': value,
          'v': {'a': 0, 'k': k},
        },
      ],
    };
    final controls = {
      'ty': 3,
      'ind': 1,
      'nm': 'Controls',
      'ip': 0,
      'op': 30,
      'st': 0,
      'ks': {},
      'ef': [
        slider('Speed', 'Slider', 10),
        slider('Limber', 'Upper Length', 4),
      ],
    };
    final arm = {
      'ty': 4,
      'ind': 2,
      'nm': 'Arm',
      'ip': 0,
      'op': 30,
      'st': 0,
      'ks': {
        'r': {
          'a': 0,
          'k': 0,
          'x':
              'var \$bm_rt;\n\$bm_rt = '
              "\$bm_mul(thisComp.layer('Controls').effect('Speed')('Slider'), 2);",
        },
        'o': {
          'a': 0,
          'k': 100,
          'x':
              "var \$bm_rt;\nvar ctrl = thisComp.layer('Controls');\n"
              'var n = 0;\nwhile (n < 3) {\n  n += 1;\n}\n'
              "\$bm_rt = ctrl.effect('Limber')('Upper Length') * n;",
        },
      },
      'shapes': [],
    };
    final doc = {
      'v': '5.7.0',
      'fr': 30,
      'ip': 0,
      'op': 30,
      'w': 100,
      'h': 100,
      'layers': [controls, arm],
    };

    final result = fix(doc);

    expect(result.propertyBake.propertiesBaked, 1);
    expect(result.propertyBake.skippedExpressions, hasLength(1));
    expect(result.effects.effectNames, ['Speed']);
    expect(result.effects.keptEffectNames, ['Limber']);
    expect([for (final e in controls['ef'] as List) e['nm']], ['Limber']);
    _load(doc);
    expect(fix(doc).changed, isFalse);
  });

  group('repairs what expression baking leaves lottie unable to draw', () {
    Map<String, dynamic> withShape(Map<String, dynamic> ks, List shapes) => {
      'v': '5.7.0',
      'fr': 30,
      'ip': 0,
      'op': 30,
      'w': 100,
      'h': 100,
      'layers': [
        {
          'ty': 4,
          'ind': 1,
          'ip': 0,
          'op': 30,
          'st': 0,
          'ks': ks,
          'shapes': shapes,
        },
      ],
    };

    test('a drift too small for float32 to tell apart', () {
      // 1e-5 a second: frame to frame, far below float32's step at 500.
      Map<String, dynamic> doc() => withShape({
        'p': {
          'a': 0,
          'k': [500, 500, 0],
          'x':
              'var \$bm_rt;\n'
              '\$bm_rt = \$bm_sum(value, [\$bm_mul(time, 0.00001), 0]);',
        },
      }, []);

      final bakedOnly = doc();
      bakePropertyExpressions(bakedOnly);
      expect(() => _load(bakedOnly), throwsA(isA<StateError>()));

      final fixed = doc();
      final result = fix(fixed);

      expect(result.propertyBake.propertiesBaked, 1);
      expect(result.sanitize.tooSmallMovesSnapped, greaterThan(0));
      _load(fixed);
      expect(fix(fixed).changed, isFalse);
    });

    test('a rounded polygon whose radius starts at 0', () {
      final doc = withShape({}, [
        {
          'ty': 'gr',
          'it': [
            {
              'ty': 'sr',
              'sy': 2,
              'pt': {'a': 0, 'k': 5},
              'p': {
                'a': 0,
                'k': [50, 50],
              },
              'r': {'a': 0, 'k': 0},
              'or': {
                'a': 0,
                'k': 0,
                'x': 'var \$bm_rt;\n\$bm_rt = \$bm_mul(time, 50);',
              },
              'os': {'a': 0, 'k': 50},
            },
            {
              'ty': 'fl',
              'c': {
                'a': 0,
                'k': [1, 0, 0, 1],
              },
              'o': {'a': 0, 'k': 100},
            },
          ],
        },
      ]);

      final result = fix(doc);

      expect(result.sanitize.zeroRadiusPolygonsFixed, 1);
      final polygon =
          ((doc['layers'] as List).single['shapes'] as List).single['it'][0]
              as Map;
      // Still rounded: the radius only starts at 0, it isn't always 0.
      expect(polygon['os'], {'a': 0, 'k': 50});
      final radius = polygon['or']['k'] as List;
      expect(radius.first['s'], [0.0001]);
      expect(radius.last['s'].single, closeTo(50, 1e-9));
      _load(doc);
    });
  });
}

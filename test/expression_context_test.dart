import 'package:flutter_test/flutter_test.dart';
import 'package:lottie_fixup/lottie_fixup.dart';
import 'package:lottie_fixup/src/property_sampler.dart';

/// A layer whose [key] transform property (`'o'` by default) holds
/// [expression], on a value of [value].
Map<String, dynamic> _layer(
  String expression, {
  String key = 'o',
  Object value = 100,
  Map<String, dynamic> extra = const {},
}) => {
  'ty': 4,
  'ind': 1,
  'nm': 'layer',
  'ip': 0,
  'op': 60,
  'ks': {
    key: {'a': 0, 'k': value, 'x': 'var \$bm_rt;\n\$bm_rt = $expression;'},
  },
  ...extra,
};

Map<String, dynamic> _doc(List layers, {List assets = const []}) => {
  'fr': 30,
  'ip': 0,
  'op': 60,
  'w': 200,
  'h': 100,
  'layers': [...layers],
  'assets': [...assets],
};

/// The values [layer]'s [key] property was baked to, frame by frame over
/// the comp's 60 frames.
List<Object?> _baked(Map<String, dynamic> layer, [String key = 'o']) {
  final property = (layer['ks'] as Map)[key] as Map;
  expect(property, isNot(contains('x')), reason: 'not baked');
  return [
    for (var frame = 0; frame <= 60; frame++)
      switch (sampleProperty(property, frame)) {
        [final num single] => single,
        final value => value,
      },
  ];
}

/// A Slider Control effect named [name] holding [value].
Map<String, dynamic> _slider(String name, Map<String, dynamic> value) => {
  'ty': 5,
  'nm': name,
  'np': 3,
  'mn': 'ADBE Slider Control',
  'ix': 1,
  'en': 1,
  'ef': [
    {
      'ty': 0,
      'nm': 'Slider',
      'mn': 'ADBE Slider Control-0001',
      'ix': 1,
      'v': value,
    },
  ],
};

/// A slider easing from 0 to 50 over the first second.
Map<String, dynamic> _easedSlider() => {
  'a': 1,
  'k': [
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
      's': [0],
    },
    {
      't': 30,
      's': [50],
    },
  ],
  'ix': 1,
};

void main() {
  group('a layer\'s own values', () {
    test('index is its ind', () {
      final layer = _layer('index * 10')..['ind'] = 3;
      bakePropertyExpressions(_doc([layer]));
      expect(_baked(layer).toSet(), {30});
    });

    test('thisLayer.index and another layer\'s index', () {
      final other = {
        'ty': 3,
        'ind': 7,
        'nm': 'Other',
        'ks': <String, dynamic>{},
      };
      final layer = _layer("thisLayer.index + thisComp.layer('Other').index");
      bakePropertyExpressions(_doc([layer, other]));
      expect(_baked(layer).toSet(), {8});
    });

    test('inPoint and outPoint are its in and out frames, in seconds', () {
      final layer = _layer('linear(time, inPoint, outPoint, 0, 100)')
        ..['ip'] = 15
        ..['op'] = 45;
      bakePropertyExpressions(_doc([layer]));
      final values = _baked(layer);
      expect(values[15], 0);
      expect(values[30], closeTo(50, 1e-9));
      expect(values[45], 100);
    });
  });

  group('thisComp', () {
    test('width, height, frameDuration, numLayers and duration', () {
      final layer = _layer(
        '[thisComp.width / 2, thisComp.height / 2]',
        key: 'p',
        value: [0, 0],
      );
      final rotation = _layer(
        'thisComp.numLayers * 100 + thisComp.duration * 10 + '
        'thisComp.frameDuration * 30',
        key: 'r',
        value: 0,
      )..['ind'] = 2;
      bakePropertyExpressions(_doc([layer, rotation]));
      expect(_baked(layer, 'p').first, [100, 50]);
      expect(_baked(rotation, 'r').first, 200 + 20 + 1);
    });

    test('in a precomp, its size is where its layers place it', () {
      final inner = _layer('thisComp.width', key: 'r', value: 0);
      final doc = _doc(
        [
          {'ty': 0, 'ind': 1, 'refId': 'p', 'w': 300, 'h': 40, 'ks': {}},
          {'ty': 0, 'ind': 2, 'refId': 'p', 'w': 300, 'h': 40, 'ks': {}},
        ],
        assets: [
          {
            'id': 'p',
            'layers': [inner],
          },
        ],
      );
      bakePropertyExpressions(doc);
      expect(_baked(inner, 'r').toSet(), {300});
    });

    test('in a precomp placed at two sizes, its size is not known', () {
      final inner = _layer('thisComp.width', key: 'r', value: 0);
      final doc = _doc(
        [
          {'ty': 0, 'ind': 1, 'refId': 'p', 'w': 300, 'h': 40, 'ks': {}},
          {'ty': 0, 'ind': 2, 'refId': 'p', 'w': 100, 'h': 40, 'ks': {}},
        ],
        assets: [
          {
            'id': 'p',
            'layers': [inner],
          },
        ],
      );
      final result = bakePropertyExpressions(doc);
      expect(result.propertiesBaked, 0);
      expect(result.skippedExpressions, hasLength(1));
    });

    test('in a precomp, its duration is not known', () {
      final inner = _layer('thisComp.duration', key: 'r', value: 0);
      final doc = _doc(
        [
          {'ty': 0, 'ind': 1, 'refId': 'p', 'w': 100, 'h': 100, 'ks': {}},
        ],
        assets: [
          {
            'id': 'p',
            'layers': [inner],
          },
        ],
      );
      expect(bakePropertyExpressions(doc).skippedExpressions, hasLength(1));
    });
  });

  group('math helpers', () {
    test('degreesToRadians and radiansToDegrees', () {
      final layer = _layer(
        'radiansToDegrees(Math.PI / 2) + degreesToRadians(180)',
        key: 'r',
        value: 0,
      );
      bakePropertyExpressions(_doc([layer]));
      expect(_baked(layer, 'r').first as num, closeTo(90 + 3.14159265, 1e-6));
    });

    test('length of a number, a point, and between two points', () {
      final layer = _layer(
        'length(5, 2) + length([3, 4]) + length([1, 1], [4, 5])',
        key: 'r',
        value: 0,
      );
      bakePropertyExpressions(_doc([layer]));
      expect(_baked(layer, 'r').first, 3 + 5 + 5);
    });

    test('normalize', () {
      final layer = _layer(
        'mul(normalize([3, 4]), 10)',
        key: 'p',
        value: [0, 0],
      );
      bakePropertyExpressions(_doc([layer]));
      final value = _baked(layer, 'p').first as List;
      expect(value[0], closeTo(6, 1e-9));
      expect(value[1], closeTo(8, 1e-9));
    });

    test('Math.random() bakes held, the same every time, like random()', () {
      Map<String, dynamic> layer() => _layer('Math.random() * 100');
      final first = layer();
      final second = layer();
      bakePropertyExpressions(_doc([first]));
      bakePropertyExpressions(_doc([second]));

      final keyframes = (first['ks'] as Map)['o']['k'] as List;
      expect((keyframes.first as Map)['h'], 1);
      final values = _baked(first).cast<num>();
      expect(values.every((v) => v >= 0 && v < 100), isTrue);
      expect(values.toSet().length, greaterThan(1));
      expect(_baked(second), values);
    });

    test('Math.random() is left when random() is', () {
      final result = bakePropertyExpressions(
        _doc([_layer('Math.random() * 100')]),
        options: const BakeOptions(bakeRandomAndWiggle: false),
      );
      expect(result.propertiesBaked, 0);
    });
  });

  group('effect controls', () {
    test('one that is the whole expression is copied as it is', () {
      final slider = _easedSlider();
      final layer = _layer(
        "effect('Slider Control')('Slider')",
        extra: {
          'ef': [_slider('Slider Control', slider)],
        },
      );

      final result = bakePropertyExpressions(_doc([layer]));

      expect(result.propertiesBaked, 1);
      final opacity = (layer['ks'] as Map)['o'] as Map;
      expect(opacity['a'], 1);
      expect(opacity['k'], slider['k']);
    });

    test('is found by match name, index, param() and with .value', () {
      for (final reference in [
        "effect('ADBE Slider Control')('ADBE Slider Control-0001')",
        'effect(1)(1)',
        "effect('Slider Control').param('Slider')",
        "thisLayer.effect('Slider Control')('Slider').value",
      ]) {
        final slider = _easedSlider();
        final layer = _layer(
          reference,
          extra: {
            'ef': [_slider('Slider Control', slider)],
          },
        );
        bakePropertyExpressions(_doc([layer]));
        expect(
          ((layer['ks'] as Map)['o'] as Map)['k'],
          slider['k'],
          reason: reference,
        );
      }
    });

    test('on another layer, in arithmetic, is sampled', () {
      final controls = {
        'ty': 3,
        'ind': 2,
        'nm': 'Controls',
        'ks': <String, dynamic>{},
        'ef': [
          _slider('Speed', {
            'a': 1,
            'k': [
              {
                't': 0,
                's': [0],
              },
              {
                't': 30,
                's': [30],
              },
            ],
          }),
        ],
      };
      final layer = _layer(
        "thisComp.layer('Controls').effect('Speed')('Slider') * 2",
        key: 'r',
        value: 0,
      );
      bakePropertyExpressions(_doc([layer, controls]));
      final values = _baked(layer, 'r');
      expect(values[0], 0);
      expect(values[15], 30);
      expect(values[30], 60);
    });

    test('a color control colors a fill', () {
      const color = [0.2, 0.4, 0.6, 1];
      final fill = {
        'ty': 'fl',
        'c': {
          'a': 0,
          'k': [1, 1, 1, 1],
          'x': "\$bm_rt = effect('Tint')('Color');",
        },
        'o': {'a': 0, 'k': 100},
      };
      final layer = {
        'ty': 4,
        'ind': 1,
        'nm': 'layer',
        'ks': <String, dynamic>{},
        'ef': [
          {
            'ty': 5,
            'nm': 'Tint',
            'mn': 'ADBE Color Control',
            'ef': [
              {
                'ty': 2,
                'nm': 'Color',
                'mn': 'ADBE Color Control-0001',
                'ix': 1,
                'v': {'a': 0, 'k': color},
              },
            ],
          },
        ],
        'shapes': [fill],
      };
      bakePropertyExpressions(_doc([layer]));
      expect(fill['c'], {'a': 0, 'k': color});
    });

    test('with an expression of its own is baked first', () {
      final layer = _layer(
        "thisComp.layer('Controls').effect('Speed')('Slider') + 0",
        key: 'r',
        value: 0,
      );
      // After the layer reading it, so the walk reaches it second.
      final controls = {
        'ty': 3,
        'ind': 2,
        'nm': 'Controls',
        'ks': <String, dynamic>{},
        'ef': [
          _slider('Speed', {'a': 0, 'k': 0, 'x': 'time * 30'}),
        ],
      };
      final result = bakePropertyExpressions(_doc([layer, controls]));
      expect(result.propertiesBaked, 2);
      final values = _baked(layer, 'r');
      expect(values[10], closeTo(10, 1e-9));
      expect(values[45], closeTo(45, 1e-9));
    });

    test('that does not exist is reported', () {
      final result = bakePropertyExpressions(
        _doc([_layer("effect('Missing')('Slider')")]),
      );
      expect(result.propertiesBaked, 0);
      expect(result.skippedExpressions, hasLength(1));
    });
  });

  test('a one-dimensional property read is a number, so it compares', () {
    final spinner = {
      'ty': 3,
      'ind': 2,
      'nm': 'Spinner',
      'ks': {
        'r': {
          'a': 1,
          'k': [
            {
              't': 0,
              's': [0],
            },
            {
              't': 60,
              's': [180],
            },
          ],
        },
      },
    };
    final layer = _layer(
      "thisComp.layer('Spinner').transform.rotation > 90 ? 100 : 0",
    );
    bakePropertyExpressions(_doc([layer, spinner]));
    final values = _baked(layer);
    expect(values[20], 0);
    expect(values[40], 100);
  });
}

import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:lottie_fixup/lottie_fixup.dart';

/// Bodymovin's own boilerplate around an expression body.
String _bodymovin(String body) => 'var \$bm_rt;\n\$bm_rt = $body;';

Map<String, dynamic> _layer(String name, Map<String, dynamic> ks) => {
  'nm': name,
  'ind': 1,
  'ty': 4,
  'ip': 0,
  'op': 30,
  'st': 0,
  'ks': ks,
  'shapes': <dynamic>[],
};

Map<String, dynamic> _doc(List<Map<String, dynamic>> layers) => {
  'v': '5.7.0',
  'fr': 30,
  'ip': 0,
  'op': 30,
  'w': 100,
  'h': 100,
  'layers': layers,
};

/// Bakes the expression [x] on a property whose own value is [k] (a static
/// value, or keyframes), on a layer of its own, and returns the baked
/// property — or fails if it wasn't baked.
Map<String, dynamic> _bake(String key, dynamic k, String x) {
  final layer = _layer('L', {
    key: {'a': k is List && k.isNotEmpty && k.first is Map ? 1 : 0, 'k': k},
  });
  (layer['ks'] as Map)[key]['x'] = x;
  final result = bakePropertyExpressions(_doc([layer]));
  expect(result.skippedExpressions, isEmpty, reason: x);
  expect(result.propertiesBaked, 1);
  return (layer['ks'] as Map)[key] as Map<String, dynamic>;
}

/// The baked value at [frame].
List<num> _at(Map<String, dynamic> prop, int frame) => List<num>.from(
  ((prop['k'] as List).firstWhere((kf) => kf['t'] == frame) as Map)['s']
      as List,
);

void main() {
  group("Bodymovin's rewritten operators", () {
    test(r'$bm_mul and friends bake like the operators they stand for', () {
      expect(_at(_bake('r', 0, _bodymovin(r'$bm_mul(time, 140)')), 15), [70]);
      expect(_at(_bake('r', 0, _bodymovin(r'$bm_div(time, 2)')), 30), [0.5]);
      expect(
        _at(_bake('r', 0, _bodymovin(r'$bm_sub(360, $bm_mul(time, 45))')), 30),
        [315],
      );
      expect(
        _at(_bake('r', 0, _bodymovin(r'$bm_neg($bm_mul(time, 90))')), 30),
        [-90],
      );
    });

    test(r"$bm_mod keeps JavaScript's sign", () {
      expect(
        _at(_bake('r', 0, _bodymovin(r'$bm_mod($bm_mul(time, -100), 30)')), 15),
        [-20],
      );
    });

    test('adding a number to an array changes only its first element', () {
      final p = _bake('p', [100, 100, 0], _bodymovin(r'$bm_sum(value, 10)'));
      expect(_at(p, 0), [110, 100, 0]);

      // As After Effects does for the plain operator too.
      final q = _bake('p', [100, 100, 0], _bodymovin('value - 10'));
      expect(_at(q, 0), [90, 100, 0]);
    });

    test('arrays of different lengths combine element by element', () {
      final p = _bake('p', [
        100,
        100,
        0,
      ], _bodymovin(r'$bm_sum(value, [0, 10])'));
      expect(_at(p, 0), [100, 110, 0]);
    });

    test('arrays scale and negate element by element', () {
      expect(
        _at(_bake('s', [100, 50, 100], _bodymovin(r'$bm_div(value, 2)')), 0),
        [50, 25, 50],
      );
      expect(_at(_bake('a', [10, -20, 0], _bodymovin(r'$bm_neg(value)')), 0), [
        -10,
        20,
        0,
      ]);
    });

    test(r'$bm_transform is the layer transform', () {
      final layer = _layer('L', {
        'p': {
          'a': 0,
          'k': [40, 60, 0],
        },
        'a': {
          'a': 0,
          'k': [0, 0, 0],
          'x': _bodymovin(r'$bm_transform.position'),
        },
      });

      expect(bakePropertyExpressions(_doc([layer])).propertiesBaked, 1);
      expect(layer['ks']['a']['k'], [40, 60, 0]);
    });

    test(r'$bm_isInstanceOfArray tells arrays from numbers', () {
      final x = _bodymovin(r'$bm_isInstanceOfArray(value) ? 25 : 75');
      expect(_at(_bake('o', 100, x), 0), [75]);
      expect(_at(_bake('s', [100, 100, 100], x), 0), [25, 25, 25]);
    });
  });

  group('the value an expression builds on', () {
    test('follows the easing of the original keyframes', () {
      final r = _bake('r', [
        {
          't': 0,
          's': [0],
          'o': {
            'x': [0.42],
            'y': [0],
          },
          'i': {
            'x': [0.58],
            'y': [1],
          },
        },
        {
          't': 20,
          's': [100],
        },
      ], _bodymovin(r'$bm_sum(value, 0)'));

      expect(_at(r, 5).single, closeTo(12.916, 1e-3));
      expect(_at(r, 10).single, closeTo(50, 1e-6));
    });

    test('keeps the original hold keyframes', () {
      final r = _bake('r', [
        {
          't': 0,
          's': [0],
          'h': 1,
        },
        {
          't': 20,
          's': [100],
        },
      ], _bodymovin(r'$bm_sum(value, 0)'));

      expect(_at(r, 19), [0]);
      expect(_at(r, 20), [100]);
    });

    test("reads Bodymovin's legacy keyframes", () {
      final r = _bake('r', [
        {
          't': 0,
          's': [0],
          'e': [90],
        },
        {'t': 30},
      ], _bodymovin(r'$bm_sum(value, 0)'));

      expect(_at(r, 15), [45]);
      expect(_at(r, 30), [90]);
    });

    test('of another layer with separated dimensions is sampled', () {
      final driver = _layer('Driver', {
        'p': {
          's': true,
          'x': {
            'a': 1,
            'k': [
              {
                't': 0,
                's': [0],
              },
              {
                't': 30,
                's': [90],
              },
            ],
          },
          'y': {'a': 0, 'k': 50},
        },
      });
      final follower = _layer('Follower', {
        'p': {
          'a': 0,
          'k': [0, 0, 0],
          'x': _bodymovin("thisComp.layer('Driver').transform.position"),
        },
      })..['ind'] = 2;
      final doc = _doc([driver, follower]);

      expect(bakePropertyExpressions(doc).propertiesBaked, 1);
      final p = follower['ks']['p'] as Map<String, dynamic>;
      // [x, y] from the driver, the z the follower's own value has.
      expect(_at(p, 15), [45, 50, 0]);

      final composition = LottieComposition.parseJsonBytes(
        utf8.encode(jsonEncode(doc)),
      );
      LottieDrawable(composition)
        ..setProgress(0.5)
        ..draw(Canvas(PictureRecorder()), const Rect.fromLTWH(0, 0, 100, 100));
    });
  });
}

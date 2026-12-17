import 'package:flutter_test/flutter_test.dart';
import 'package:lottie_fixup/lottie_fixup.dart';

Map<String, dynamic> _slider(String name) => {
  'ty': 5,
  'nm': name,
  'mn': 'ADBE Slider Control',
  'ef': [
    {
      'ty': 0,
      'nm': 'Slider',
      'v': {'a': 0, 'k': 1},
    },
  ],
};

void main() {
  group('stripUnsupportedEffects', () {
    test('removes expression controls and the emptied "ef" key', () {
      final doc = {
        'layers': [
          {
            'ty': 4,
            'ks': {},
            'ef': [_slider('Speed'), _slider('Amount')],
          },
        ],
        'assets': <dynamic>[],
      };

      final result = stripUnsupportedEffects(doc);

      expect(result.effectsRemoved, 2);
      expect(result.layersCleared, 1);
      expect(result.effectNames, ['Speed', 'Amount']);
      expect(result.changed, isTrue);
      expect((doc['layers'] as List).single, isNot(contains('ef')));
    });

    test('keeps blur and drop shadow, removing only the rest', () {
      final doc = {
        'layers': [
          {
            'ty': 4,
            'ks': {},
            'ef': [
              {'ty': 29, 'nm': 'Gaussian Blur', 'ef': <dynamic>[]},
              _slider('Speed'),
              {'ty': 25, 'nm': 'Drop Shadow', 'ef': <dynamic>[]},
            ],
          },
        ],
        'assets': <dynamic>[],
      };

      final result = stripUnsupportedEffects(doc);

      expect(result.effectsRemoved, 1);
      expect(result.layersCleared, 0);
      final ef = ((doc['layers'] as List).single as Map)['ef'] as List;
      expect(ef.map((e) => e['ty']), [29, 25]);
    });

    test('removes a disabled blur or drop shadow, which lottie draws', () {
      final doc = {
        'layers': [
          {
            'ty': 4,
            'ks': {},
            'ef': [
              {'ty': 29, 'nm': 'Blur', 'en': 0, 'ef': <dynamic>[]},
              {'ty': 25, 'nm': 'Shadow', 'en': 1, 'ef': <dynamic>[]},
              {'ty': 25, 'nm': 'Off', 'en': 0, 'ef': <dynamic>[]},
            ],
          },
        ],
        'assets': <dynamic>[],
      };

      final result = stripUnsupportedEffects(doc);

      expect(result.effectNames, ['Blur', 'Off']);
      final ef = ((doc['layers'] as List).single as Map)['ef'] as List;
      expect(ef.map((e) => e['nm']), ['Shadow']);
    });

    test('removes an "ef" key that is already empty', () {
      final doc = {
        'layers': [
          {'ty': 4, 'ks': {}, 'ef': <dynamic>[]},
        ],
        'assets': <dynamic>[],
      };

      final result = stripUnsupportedEffects(doc);

      expect(result.effectsRemoved, 0);
      expect(result.layersCleared, 1);
      expect(result.changed, isTrue);
    });

    test('strips layers inside precomp assets, and is idempotent', () {
      final doc = {
        'layers': [
          {'ty': 0, 'refId': 'comp_0', 'ks': {}},
        ],
        'assets': [
          {
            'id': 'comp_0',
            'layers': [
              {
                'ty': 4,
                'ks': {},
                'ef': [_slider('Speed')],
              },
            ],
          },
        ],
      };

      final first = stripUnsupportedEffects(doc);
      final second = stripUnsupportedEffects(doc);

      expect(first.effectsRemoved, 1);
      expect(second.changed, isFalse);
    });

    test('leaves a layer with no effects untouched', () {
      final doc = {
        'layers': [
          {'ty': 4, 'ks': {}},
        ],
        'assets': <dynamic>[],
      };

      expect(stripUnsupportedEffects(doc).changed, isFalse);
    });
  });

  // lottie-web runs the expressions left in a file, and stops drawing the
  // whole animation at one that reads an effect no longer there.
  group('an effect an expression left in the file reads', () {
    Map<String, dynamic> layer(
      String name,
      List<Map<String, dynamic>> effects, {
      String? expression,
    }) => {
      'ty': 4,
      'nm': name,
      'ks': {
        if (expression != null) 'o': {'a': 0, 'k': 100, 'x': expression},
      },
      if (effects.isNotEmpty) 'ef': effects,
    };
    Map<String, dynamic> doc(List<Map<String, dynamic>> layers) => {
      'layers': layers,
      'assets': <dynamic>[],
    };
    List<Object?> effectNames(Map<String, dynamic> layer) => [
      for (final effect in layer['ef'] as List) (effect as Map)['nm'],
    ];

    test('stays when the expression names it', () {
      final rig = layer(
        'Ball',
        [_slider('Elastic Controller'), _slider('Unused')],
        expression:
            "var eff = effect('Elastic Controller');\n"
            'try { \$bm_rt = eff(1) * 2; } catch (e) { \$bm_rt = value; }',
      );

      final result = stripUnsupportedEffects(doc([rig]));

      expect(result.effectNames, ['Unused']);
      expect(result.keptEffectNames, ['Elastic Controller']);
      expect(effectNames(rig), ['Elastic Controller']);
    });

    test('stays when another layer names it, through the Effects group or '
        'by match name', () {
      // As Joystick 'n Sliders exports its controls.
      final controls = layer('catFace', [
        _slider('joystickLimit'),
        {..._slider('Joystick'), 'mn': 'Pseudo/1k48264d77gIB'},
        _slider('Unused'),
      ]);
      final face = layer(
        'Face',
        [],
        expression:
            "var c = thisComp.layer('catFace');\n"
            "\$bm_rt = c('ADBE Effect Parade')('joystickLimit')(1)"
            ' + c("ADBE Effect Parade")("Pseudo/1k48264d77gIB")(1);',
      );

      final result = stripUnsupportedEffects(doc([controls, face]));

      expect(result.effectNames, ['Unused']);
      expect(effectNames(controls), ['joystickLimit', 'Joystick']);
    });

    test('stays when an expression names it after the Effects group\'s '
        'index', () {
      // As RubberHose 2 reads its controls.
      final hose = layer('Arm', [
        _slider('RubberHose 2'),
        _slider('Unused'),
      ], expression: "let eff = thisLayer(4)('RubberHose 2');\neff('Bend')");
      final hand = layer(
        'Hand',
        [],
        expression:
            "thisComp.layer(thisLayer(2)('Admin')(2)('A')(2)(1)._name)(4)"
            "('RubberHose 2')('Parent Scale')",
      );

      final result = stripUnsupportedEffects(doc([hose, hand]));

      expect(result.effectNames, ['Unused']);
      expect(effectNames(hose), ['RubberHose 2']);
    });

    test('keeps every effect when one is read by index', () {
      final rig = layer('Ball', [
        _slider('Speed'),
        _slider('Amount'),
      ], expression: "effect(1)('Slider') * 2");

      final result = stripUnsupportedEffects(doc([rig]));

      expect(result.changed, isFalse);
      expect(result.keptEffectNames, ['Speed', 'Amount']);
      for (final read in [
        "thisLayer(4)(1)('Slider')",
        "var fx = thisLayer(4);\nfx('Speed')",
        "thisComp.layer('Ball')(4)(index)",
        "thisLayer('Effects')(name)",
      ]) {
        final again = layer('Ball', [_slider('Speed')], expression: read);
        stripUnsupportedEffects(doc([again]));
        expect(effectNames(again), ['Speed'], reason: read);
      }
    });

    test('a disabled blur stays as values no player draws', () {
      final blur = {
        'ty': 29,
        'nm': 'Blur',
        'en': 0,
        'ef': [
          {
            'ty': 0,
            'nm': 'Blurriness',
            'v': {'a': 0, 'k': 10},
          },
        ],
      };
      final d = doc([
        layer('Glow', [blur], expression: "effect('Blur')('Blurriness') * 2"),
      ]);

      final first = stripUnsupportedEffects(d);
      final second = stripUnsupportedEffects(d);

      expect(first.effectsRemoved, 0);
      expect(first.effectsKeptAsValues, 1);
      expect(first.changed, isTrue);
      expect(blur['ty'], 5);
      expect(blur['en'], 0);
      expect(second.changed, isFalse);
      expect(second.keptEffectNames, ['Blur']);
    });
  });
}

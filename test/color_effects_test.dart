import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:lottie_fixup/lottie_fixup.dart';

Map<String, dynamic> _static(Object value) => {'a': 0, 'k': value};

Map<String, dynamic> _transform({Object opacity = 100, num x = 0}) => {
  'o': opacity is Map ? opacity : _static(opacity),
  'r': _static(0),
  'p': _static([x, 0, 0]),
  'a': _static([0, 0, 0]),
  's': _static([100, 100, 100]),
};

Map<String, dynamic> _rect(num x, num y, num w, num h) => {
  'ty': 'rc',
  'p': _static([x + w / 2, y + h / 2]),
  's': _static([w, h]),
  'r': _static(0),
};

Map<String, dynamic> _fill(List<num> color) => {
  'ty': 'fl',
  'c': _static(color),
  'o': _static(100),
  'r': 1,
};

Map<String, dynamic> _group(List<Map<String, dynamic>> items) => {
  'ty': 'gr',
  'it': [
    ...items,
    {'ty': 'tr', ..._transform()},
  ],
};

/// A shape layer filling a [w] by 100 rectangle with [color].
Map<String, dynamic> _rectLayer(
  int ind,
  List<num> color, {
  num w = 100,
  List<Map<String, dynamic>> effects = const [],
  Map<String, dynamic> extra = const {},
}) => {
  'ty': 4,
  'ind': ind,
  'nm': 'layer $ind',
  'ip': 0,
  'op': 30,
  'st': 0,
  'ks': _transform(),
  'shapes': [
    _group([_rect(0, 0, w, 100), _fill(color)]),
  ],
  if (effects.isNotEmpty) 'ef': effects,
  ...extra,
};

Map<String, dynamic> _doc(List layers, {List assets = const []}) => {
  'v': '5.12.0',
  'fr': 30,
  'ip': 0,
  'op': 30,
  'w': 100,
  'h': 100,
  'layers': [...layers],
  'assets': [...assets],
};

/// A Fill effect, as Bodymovin exports one.
Map<String, dynamic> _fillEffect(
  List<num> color, {
  num opacity = 1,
  num fillMask = 0,
  num invert = 0,
  Map<String, dynamic>? colorValue,
  Map<String, dynamic>? opacityValue,
  int enabled = 1,
}) => {
  'ty': 21,
  'nm': 'Fill',
  'np': 9,
  'mn': 'ADBE Fill',
  'ix': 1,
  'en': enabled,
  'ef': [
    {
      'ty': 10,
      'nm': 'Fill Mask',
      'mn': 'ADBE Fill-0001',
      'v': _static(fillMask),
    },
    {'ty': 7, 'nm': 'All Masks', 'mn': 'ADBE Fill-0007', 'v': _static(0)},
    {
      'ty': 2,
      'nm': 'Color',
      'mn': 'ADBE Fill-0002',
      'v': colorValue ?? _static(color),
    },
    {'ty': 7, 'nm': 'Invert', 'mn': 'ADBE Fill-0006', 'v': _static(invert)},
    {'ty': 0, 'nm': 'Horizontal Feather', 'v': _static(0)},
    {'ty': 0, 'nm': 'Vertical Feather', 'v': _static(0)},
    {
      'ty': 0,
      'nm': 'Opacity',
      'mn': 'ADBE Fill-0005',
      'v': opacityValue ?? _static(opacity),
    },
  ],
};

/// A Tint effect, as Bodymovin exports one.
Map<String, dynamic> _tintEffect(
  List<num> black,
  List<num> white, {
  num amount = 100,
  Map<String, dynamic>? blackValue,
}) => {
  'ty': 20,
  'nm': 'Tint',
  'np': 6,
  'mn': 'ADBE Tint',
  'ix': 1,
  'en': 1,
  'ef': [
    {'ty': 2, 'nm': 'Map Black To', 'v': blackValue ?? _static(black)},
    {'ty': 2, 'nm': 'Map White To', 'v': _static(white)},
    {'ty': 0, 'nm': 'Amount to Tint', 'v': _static(amount)},
    {'ty': 6, 'nm': '', 'v': 0},
  ],
};

Map<String, dynamic> _dropShadow(List<num> color) => {
  'ty': 25,
  'nm': 'Drop Shadow',
  'mn': 'ADBE Drop Shadow',
  'en': 1,
  'ef': [
    {'ty': 2, 'nm': 'Shadow Color', 'v': _static(color)},
    {'ty': 0, 'nm': 'Opacity', 'v': _static(128)},
    {'ty': 1, 'nm': 'Direction', 'v': _static(135)},
    {'ty': 0, 'nm': 'Distance', 'v': _static(10)},
    {'ty': 0, 'nm': 'Softness', 'v': _static(0)},
  ],
};

Map<String, dynamic> _slider() => {
  'ty': 5,
  'nm': 'Slider Control',
  'mn': 'ADBE Slider Control',
  'en': 1,
  'ef': [
    {'ty': 0, 'nm': 'Slider', 'v': _static(0)},
  ],
};

const _red = [1, 0, 0, 1];
const _blue = [0, 0, 1, 1];
const _white = [1, 1, 1, 1];
const _black = [0, 0, 0, 1];

Map<String, dynamic> _json(Map<String, dynamic> doc) =>
    jsonDecode(jsonEncode(doc)) as Map<String, dynamic>;

/// [doc] fixed, and what `fix` reported; a second `fix` must change nothing.
(Map<String, dynamic>, FixResult) _fixed(Map<String, dynamic> doc) {
  final copy = _json(doc);
  final result = fix(copy);
  expect(fix(_json(copy)).changed, isFalse, reason: 'second fix');
  return (copy, result);
}

/// The RGBA color (premultiplied) at ([x], [y]) of [doc] drawn by `lottie`
/// at [progress].
Future<List<int>> _pixel(
  Map<String, dynamic> doc,
  int x,
  int y, {
  double progress = 0,
}) async {
  final drawable = LottieDrawable(
    LottieComposition.parseJsonBytes(utf8.encode(jsonEncode(doc))),
  )..setProgress(progress);
  final recorder = PictureRecorder();
  drawable.draw(Canvas(recorder), const Rect.fromLTWH(0, 0, 100, 100));
  final image = await recorder.endRecording().toImage(100, 100);
  final data = await image.toByteData(format: ImageByteFormat.rawRgba);
  final pixels = Uint8List.sublistView(data!);
  final i = (y * 100 + x) * 4;
  return pixels.sublist(i, i + 4);
}

Map<String, dynamic> _layerAt(Map<String, dynamic> doc, int i) =>
    (doc['layers'] as List)[i] as Map<String, dynamic>;

Map<String, dynamic> _firstFill(Map<String, dynamic> layer) =>
    ((layer['shapes'] as List).first['it'] as List)[1] as Map<String, dynamic>;

void main() {
  group('Fill', () {
    test('paints a shape layer its color, as lottie-web does', () async {
      final doc = _doc([
        _rectLayer(1, _red, effects: [_fillEffect(_blue)]),
      ]);
      expect(await _pixel(doc, 50, 50), [255, 0, 0, 255]);

      final (fixed, result) = _fixed(doc);

      expect(result.colorEffects.effectsBaked, 1);
      expect(result.colorEffects.skippedEffects, isEmpty);
      expect(_layerAt(fixed, 0), isNot(contains('ef')));
      expect(result.effects.effectsRemoved, 0);
      expect(await _pixel(fixed, 50, 50), [0, 0, 255, 255]);
    });

    test('keeps one an expression left in the file reads, as values no '
        'player draws', () async {
      // lottie-web runs the expression, and draws nothing at all once it
      // can't find the effect; drawn, the Fill would fill a second time.
      final reader = _rectLayer(
        2,
        _red,
        extra: {
          'ks': _transform()
            ..['r'] = {
              'a': 0,
              'k': 0,
              'x':
                  "var c = thisComp.layer('layer 1').effect('Fill')('Color');\n"
                  'var n = 0;\nwhile (n < 2) {\n  n += 1;\n}\n'
                  '\$bm_rt = c[0] * 90;',
            },
        },
      );
      final doc = _doc([
        _rectLayer(1, _red, effects: [_fillEffect(_blue)]),
        reader,
      ]);

      final (fixed, result) = _fixed(doc);

      expect(result.colorEffects.effectsBaked, 1);
      expect(result.propertyBake.skippedExpressions, hasLength(1));
      final effect = (_layerAt(fixed, 0)['ef'] as List).single as Map;
      expect(effect['nm'], 'Fill');
      expect(effect['ty'], 5);
      expect(effect['en'], 0);
      expect(result.effects.keptEffectNames, ['Fill']);
      expect(await _pixel(fixed, 50, 50), [0, 0, 255, 255]);
    });

    test('multiplies the layer opacity by its own', () async {
      final doc = _doc([
        _rectLayer(1, _red, effects: [_fillEffect(_blue, opacity: 0.5)]),
      ]);

      final (fixed, _) = _fixed(doc);

      expect(_layerAt(fixed, 0)['ks']['o']['k'], 50);
      // As lottie draws a blue layer at half opacity.
      final half = _rectLayer(1, _blue)..['ks'] = _transform(opacity: 50);
      expect(await _pixel(fixed, 50, 50), await _pixel(_doc([half]), 50, 50));
    });

    test('animates the layer opacity with its animated opacity', () {
      final layer = _rectLayer(
        1,
        _red,
        effects: [
          _fillEffect(
            _blue,
            opacityValue: {
              'a': 1,
              'k': [
                {
                  't': 0,
                  's': [0],
                  'o': {
                    'x': [0.3],
                    'y': [0],
                  },
                  'i': {
                    'x': [0.7],
                    'y': [1],
                  },
                },
                {
                  't': 30,
                  's': [1],
                },
              ],
            },
          ),
        ],
      );
      layer['ks'] = _transform(opacity: 50);

      final (fixed, result) = _fixed(_doc([layer]));

      expect(result.colorEffects.effectsBaked, 1);
      final opacity = _layerAt(fixed, 0)['ks']['o'] as Map;
      expect(opacity['a'], 1);
      final keyframes = opacity['k'] as List;
      expect(keyframes.first['s'], [0]);
      expect(keyframes.first['o'], {
        'x': [0.3],
        'y': [0],
      });
      expect(keyframes.last['s'], [50]);
    });

    test('is left when both opacities are animated', () {
      final layer = _rectLayer(
        1,
        _red,
        effects: [
          _fillEffect(
            _blue,
            opacityValue: {
              'a': 1,
              'k': [
                {
                  't': 0,
                  's': [0],
                },
                {
                  't': 30,
                  's': [1],
                },
              ],
            },
          ),
        ],
      );
      layer['ks'] = _transform(
        opacity: {
          'a': 1,
          'k': [
            {
              't': 0,
              's': [100],
            },
            {
              't': 30,
              's': [0],
            },
          ],
        },
      );

      final (fixed, result) = _fixed(_doc([layer]));

      expect(result.colorEffects.effectsBaked, 0);
      expect(result.colorEffects.skippedEffects, [
        'nm=layer 1: Fill (a Fill and layer opacity both animated)',
      ]);
      // Removed as an effect lottie ignores, as before.
      expect(result.effects.effectNames, ['Fill']);
      expect(_firstFill(_layerAt(fixed, 0))['c']['k'], _red);
    });

    test('copies its animated color into every fill', () async {
      final color = {
        'a': 1,
        'k': [
          {'t': 0, 's': _blue},
          {'t': 30, 's': _white},
        ],
      };
      final doc = _doc([
        _rectLayer(1, _red, effects: [_fillEffect(_blue, colorValue: color)]),
      ]);

      final (fixed, _) = _fixed(doc);

      final fill = _firstFill(_layerAt(fixed, 0));
      expect(fill['c']['k'], color['k']);
      expect(await _pixel(fixed, 50, 50), [0, 0, 255, 255]);
      expect(await _pixel(fixed, 50, 50, progress: 1), [255, 255, 255, 255]);
    });

    test('recolors strokes and gradient color stops', () {
      final layer = _rectLayer(1, _red, effects: [_fillEffect(_blue)]);
      final items = (layer['shapes'] as List).first['it'] as List;
      items.insertAll(1, <Map<String, dynamic>>[
        {
          'ty': 'st',
          'c': _static(_white),
          'o': _static(100),
          'w': _static(4),
          'lc': 1,
          'lj': 1,
        },
        {
          'ty': 'gf',
          'o': _static(100),
          'r': 1,
          't': 1,
          's': _static([0, 50]),
          'e': _static([100, 50]),
          'g': {
            'p': 2,
            'k': _static([0, 1, 0, 0, 1, 0, 1, 0, 0, 1, 1, 0.5]),
          },
        },
      ]);

      final (fixed, _) = _fixed(_doc([layer]));

      final fixedItems = (_layerAt(fixed, 0)['shapes'] as List).first['it'];
      expect(fixedItems[1]['c']['k'], _blue);
      // Color stops blue, opacity stops as they were.
      expect(fixedItems[2]['g']['k']['k'], [
        0, 0, 0, 1, 1, 0, 0, 1, //
        0, 1, 1, 0.5,
      ]);
    });

    test('paints a solid its color, keeping the solid opaque', () async {
      final doc = _doc([
        {
          'ty': 1,
          'ind': 1,
          'nm': 'solid',
          'ip': 0,
          'op': 30,
          'st': 0,
          'ks': _transform(),
          'sc': '#ff0000',
          'sw': 100,
          'sh': 100,
          'ef': [_fillEffect(_blue)],
        },
      ]);

      final (fixed, _) = _fixed(doc);

      expect(_layerAt(fixed, 0)['sc'], '#0000ff');
      expect(await _pixel(fixed, 50, 50), [0, 0, 255, 255]);
    });

    Map<String, dynamic> solid(Map<String, dynamic> fill) => {
      'ty': 1,
      'ind': 1,
      'nm': 'solid',
      'ip': 0,
      'op': 30,
      'st': 0,
      'ks': _transform(),
      'sc': '#ff0000',
      'sw': 100,
      'sh': 100,
      'ef': [fill],
    };

    test('fades a solid as a shape layer, which lottie fades once', () async {
      final doc = _doc([solid(_fillEffect(_blue, opacity: 0.5))]);

      final (fixed, result) = _fixed(doc);

      expect(result.colorEffects.effectsBaked, 1);
      final layer = _layerAt(fixed, 0);
      expect(layer['ty'], 4);
      expect(layer['ks']['o']['k'], 50);
      expect((layer['shapes'] as List)[1]['c']['k'], [0, 0, 1, 1]);
      final half = _rectLayer(1, _blue)..['ks'] = _transform(opacity: 50);
      expect(await _pixel(fixed, 50, 50), await _pixel(_doc([half]), 50, 50));
    });

    test('animates a solid as a shape layer', () async {
      final color = {
        'a': 1,
        'k': [
          {'t': 0, 's': _blue},
          {'t': 30, 's': _white},
        ],
      };
      final doc = _doc([solid(_fillEffect(_blue, colorValue: color))]);

      final (fixed, result) = _fixed(doc);

      expect(result.colorEffects.effectsBaked, 1);
      final layer = _layerAt(fixed, 0);
      expect(layer['ty'], 4);
      expect((layer['shapes'] as List)[1]['c']['k'], color['k']);
      expect(await _pixel(fixed, 50, 50), [0, 0, 255, 255]);
      expect(await _pixel(fixed, 50, 50, progress: 1), [255, 255, 255, 255]);
    });

    test('recolors text and the colors its animators set', () {
      final doc = _doc([
        {
          'ty': 5,
          'ind': 1,
          'nm': 'text',
          'ip': 0,
          'op': 30,
          'st': 0,
          'ks': _transform(),
          't': {
            'd': {
              'k': [
                {
                  't': 0,
                  's': {
                    's': 20,
                    'f': 'Sans',
                    't': 'Hi',
                    'j': 0,
                    'tr': 0,
                    'lh': 24,
                    'ls': 0,
                    'fc': [1, 0, 0],
                    'sc': [1, 1, 1],
                    'sw': 1,
                    'of': true,
                  },
                },
              ],
            },
            'p': {},
            'm': {
              'g': 1,
              'a': _static([0, 0]),
            },
            'a': [
              {
                's': {'t': 0, 's': _static(0), 'e': _static(100), 'r': 1},
                'a': {
                  'fc': _static([0, 1, 0, 1]),
                },
              },
            ],
          },
          'ef': [_fillEffect(_blue)],
        },
      ]);
      doc['fonts'] = {
        'list': [
          {'fName': 'Sans', 'fFamily': 'Sans', 'fStyle': 'Regular'},
        ],
      };

      final (fixed, result) = _fixed(doc);

      expect(result.colorEffects.effectsBaked, 1);
      final text = _layerAt(fixed, 0)['t'] as Map;
      final style = text['d']['k'][0]['s'] as Map;
      expect(style['fc'], [0, 0, 1]);
      expect(style['sc'], [0, 0, 1]);
      expect(text['a'][0]['a']['fc']['k'], _blue);
    });

    test('recolors a precomp only one layer shows, in place', () async {
      final doc = _doc(
        [
          {
            'ty': 0,
            'ind': 1,
            'nm': 'comp layer',
            'refId': 'comp',
            'w': 100,
            'h': 100,
            'ip': 0,
            'op': 30,
            'st': 0,
            'ks': _transform(),
            'ef': [_fillEffect(_blue)],
          },
        ],
        assets: [
          {
            'id': 'comp',
            'layers': [_rectLayer(1, _red)],
          },
        ],
      );

      final (fixed, _) = _fixed(doc);

      expect((fixed['assets'] as List).length, 1);
      expect(await _pixel(fixed, 50, 50), [0, 0, 255, 255]);
    });

    test('recolors a copy of a precomp another layer shows', () async {
      Map<String, dynamic> compLayer(int ind, num x, {bool fill = false}) => {
        'ty': 0,
        'ind': ind,
        'nm': 'comp $ind',
        'refId': 'comp',
        'w': 100,
        'h': 100,
        'ip': 0,
        'op': 30,
        'st': 0,
        'ks': _transform(x: x),
        if (fill) 'ef': [_fillEffect(_blue)],
      };
      final doc = _doc(
        [compLayer(1, 0, fill: true), compLayer(2, 50)],
        assets: [
          {
            'id': 'comp',
            'layers': [_rectLayer(1, _red, w: 50)],
          },
        ],
      );

      final (fixed, result) = _fixed(doc);

      expect(result.colorEffects.effectsBaked, 1);
      final assets = fixed['assets'] as List;
      expect(assets.map((a) => a['id']), ['comp', 'comp_1']);
      expect(_layerAt(fixed, 0)['refId'], 'comp_1');
      expect(_layerAt(fixed, 1)['refId'], 'comp');
      expect(await _pixel(fixed, 25, 50), [0, 0, 255, 255]);
      expect(await _pixel(fixed, 75, 50), [255, 0, 0, 255]);
    });

    test(
      'recolors the drop shadows in a precomp, not its matte layers',
      () async {
        final matte = _rectLayer(1, _white, w: 50, extra: {'td': 1});
        final matted = _rectLayer(
          2,
          _red,
          effects: [_dropShadow(_black)],
          extra: {'tt': 1},
        );
        final doc = _doc(
          [
            {
              'ty': 0,
              'ind': 1,
              'nm': 'comp layer',
              'refId': 'comp',
              'w': 100,
              'h': 100,
              'ip': 0,
              'op': 30,
              'st': 0,
              'ks': _transform(),
              'ef': [_fillEffect(_blue)],
            },
          ],
          assets: [
            {
              'id': 'comp',
              'layers': [matte, matted],
            },
          ],
        );

        final (fixed, _) = _fixed(doc);

        final layers = (fixed['assets'] as List).single['layers'] as List;
        expect(_firstFill(layers[0] as Map<String, dynamic>)['c']['k'], _white);
        expect(_firstFill(layers[1] as Map<String, dynamic>)['c']['k'], _blue);
        expect(layers[1]['ef'][0]['ef'][0]['v']['k'], _blue);
        expect(await _pixel(fixed, 25, 50), [0, 0, 255, 255]);
        expect(await _pixel(fixed, 75, 50), [0, 0, 0, 0]);
      },
    );

    test('is left over a precomp layer with a blend mode', () {
      final doc = _doc(
        [
          {
            'ty': 0,
            'ind': 1,
            'nm': 'comp layer',
            'refId': 'comp',
            'w': 100,
            'h': 100,
            'ip': 0,
            'op': 30,
            'st': 0,
            'ks': _transform(),
            'ef': [_fillEffect(_blue)],
          },
        ],
        assets: [
          {
            'id': 'comp',
            'layers': [
              _rectLayer(1, _red, extra: {'bm': 1}),
            ],
          },
        ],
      );

      final (_, result) = _fixed(doc);

      expect(result.colorEffects.skippedEffects, [
        'nm=comp layer: Fill (a layer in its precomp has a blend mode)',
      ]);
    });

    test('is left when it fills a mask or is inverted', () {
      final doc = _doc([
        _rectLayer(1, _red, effects: [_fillEffect(_blue, fillMask: 1)]),
        _rectLayer(2, _red, effects: [_fillEffect(_blue, invert: 1)]),
      ]);

      final (fixed, result) = _fixed(doc);

      expect(result.colorEffects.skippedEffects, [
        'nm=layer 1: Fill (fills a mask)',
        'nm=layer 2: Fill (inverted)',
      ]);
      expect(_firstFill(_layerAt(fixed, 0))['c']['k'], _red);
    });

    test('is left after an effect it would recolor too', () {
      final doc = _doc([
        _rectLayer(1, _red, effects: [_dropShadow(_black), _fillEffect(_blue)]),
      ]);

      final (fixed, result) = _fixed(doc);

      expect(result.colorEffects.skippedEffects, [
        'nm=layer 1: Fill (after Drop Shadow)',
      ]);
      expect((_layerAt(fixed, 0)['ef'] as List).single['ty'], 25);
    });

    test('is baked after an expression control or a disabled effect', () {
      final doc = _doc([
        _rectLayer(
          1,
          _red,
          effects: [
            _slider(),
            {..._dropShadow(_black), 'en': 0},
            _fillEffect(_blue),
          ],
        ),
      ]);

      final (fixed, result) = _fixed(doc);

      expect(result.colorEffects.effectsBaked, 1);
      expect(_firstFill(_layerAt(fixed, 0))['c']['k'], _blue);
      // The control and the disabled shadow go as effects lottie ignores.
      expect(result.effects.effectNames, ['Slider Control', 'Drop Shadow']);
      expect(_layerAt(fixed, 0), isNot(contains('ef')));
    });

    test('is not baked when disabled', () {
      final doc = _doc([
        _rectLayer(1, _red, effects: [_fillEffect(_blue, enabled: 0)]),
      ]);

      final (fixed, result) = _fixed(doc);

      expect(result.colorEffects.effectsBaked, 0);
      expect(result.colorEffects.skippedEffects, isEmpty);
      expect(result.effects.effectNames, ['Fill']);
      expect(_firstFill(_layerAt(fixed, 0))['c']['k'], _red);
    });

    test('is left on an image layer, or with an expression', () {
      final doc = _doc(
        [
          {
            'ty': 2,
            'ind': 1,
            'nm': 'image',
            'refId': 'image',
            'ip': 0,
            'op': 30,
            'st': 0,
            'ks': _transform(),
            'ef': [_fillEffect(_blue)],
          },
          _rectLayer(
            2,
            _red,
            effects: [
              _fillEffect(
                _blue,
                colorValue: {
                  'a': 0,
                  'k': _blue,
                  'x': 'var \$bm_rt = comp("Other").layer(1).color;',
                },
              ),
            ],
          ),
        ],
        assets: [
          {'id': 'image', 'w': 10, 'h': 10, 'u': '', 'p': 'image.png', 'e': 0},
        ],
      );

      final (_, result) = _fixed(doc);

      expect(result.colorEffects.skippedEffects, [
        'nm=image: Fill (an image)',
        'nm=layer 2: Fill (an expression)',
      ]);
    });
  });

  group('Tint', () {
    test('maps white and gray between its two colors', () async {
      final doc = _doc([
        _rectLayer(1, _white, effects: [_tintEffect(_red, _blue)]),
        _rectLayer(2, [0.5, 0.5, 0.5, 1], effects: [_tintEffect(_red, _blue)]),
      ]);
      // Layer 2, under layer 1, shows on the right.
      (doc['layers'] as List).first['shapes'][0]['it'][0] = _rect(
        0,
        0,
        50,
        100,
      );

      final (fixed, result) = _fixed(doc);

      expect(result.colorEffects.effectsBaked, 2);
      expect(_firstFill(_layerAt(fixed, 0))['c']['k'], _blue);
      expect(_firstFill(_layerAt(fixed, 1))['c']['k'], [0.5, 0, 0.5, 1]);
      expect(await _pixel(fixed, 25, 50), [0, 0, 255, 255]);
      expect(await _pixel(fixed, 75, 50), [128, 0, 128, 255]);
    });

    test('mixes in only its amount', () {
      final doc = _doc([
        _rectLayer(1, _white, effects: [_tintEffect(_black, _red, amount: 50)]),
      ]);

      final (fixed, _) = _fixed(doc);

      expect(_firstFill(_layerAt(fixed, 0))['c']['k'], [1, 0.5, 0.5, 1]);
    });

    test('maps any color when black and white map to one', () {
      final doc = _doc([
        _rectLayer(1, _red, effects: [_tintEffect(_blue, _blue)]),
      ]);

      final (fixed, _) = _fixed(doc);

      expect(_firstFill(_layerAt(fixed, 0))['c']['k'], _blue);
    });

    test('maps gray gradient stops and what a Fill painted', () {
      final layer = _rectLayer(
        1,
        _red,
        effects: [_fillEffect(_white), _tintEffect(_red, _blue)],
      );
      final items = (layer['shapes'] as List).first['it'] as List;
      items[1] = {
        'ty': 'gf',
        'o': _static(100),
        'r': 1,
        't': 1,
        's': _static([0, 50]),
        'e': _static([100, 50]),
        'g': {
          'p': 2,
          'k': _static([0, 0, 0, 0, 1, 1, 1, 1]),
        },
      };

      final (fixed, result) = _fixed(_doc([layer]));

      expect(result.colorEffects.effectsBaked, 2);
      // The Fill made both stops white, which the Tint maps to blue.
      expect(
        ((_layerAt(fixed, 0)['shapes'] as List).first['it']
            as List)[1]['g']['k']['k'],
        [0, 0, 0, 1, 1, 0, 0, 1],
      );
    });

    test("is left over colors that aren't gray, or animated", () {
      final doc = _doc([
        _rectLayer(1, _red, effects: [_tintEffect(_black, _blue)]),
        _rectLayer(
          2,
          _white,
          effects: [
            _tintEffect(
              _black,
              _blue,
              blackValue: {
                'a': 1,
                'k': [
                  {'t': 0, 's': _black},
                  {'t': 30, 's': _red},
                ],
              },
            ),
          ],
        ),
      ]);

      final (fixed, result) = _fixed(doc);

      expect(result.colorEffects.skippedEffects, [
        "nm=layer 1: Tint (colors that aren't gray)",
        'nm=layer 2: Tint (animated values)',
      ]);
      expect(_firstFill(_layerAt(fixed, 0))['c']['k'], _red);
      expect(_firstFill(_layerAt(fixed, 1))['c']['k'], _white);
    });
  });

  test('diagnose reports what fix bakes and leaves', () {
    final doc = _doc([
      _rectLayer(1, _red, effects: [_fillEffect(_blue)]),
      _rectLayer(2, _red, effects: [_tintEffect(_black, _blue)]),
    ]);
    final raw = jsonEncode(doc);

    final report = diagnose(raw, _json(doc));

    expect(report.hasIssues, isTrue);
    expect(report.colorEffects.effectsBaked, 1);
    expect(report.colorEffects.skippedEffects, [
      "nm=layer 2: Tint (colors that aren't gray)",
    ]);
    expect(report.effects.effectNames, ['Tint']);
  });
}

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:lottie_fixup/lottie_fixup.dart';

Map<String, dynamic> _static(Object value) => {'a': 0, 'k': value};

Map<String, dynamic> _transform({List<num> position = const [0, 0, 0]}) => {
  'o': _static(100),
  'r': _static(0),
  'p': _static(position),
  'a': _static([0, 0, 0]),
  's': _static([100, 100, 100]),
};

Map<String, dynamic> _rect(num x, num y, num w, num h) => {
  'ty': 'rc',
  'p': _static([x + w / 2, y + h / 2]),
  's': _static([w, h]),
  'r': _static(0),
};

/// A shape layer drawing a rectangle with [paint].
Map<String, dynamic> _layer(
  Map<String, dynamic> paint, {
  num x = 0,
  num y = 0,
  num w = 100,
  num h = 100,
  Map<String, dynamic> extra = const {},
}) => {
  'ty': 4,
  'ind': 1,
  'nm': 'layer',
  'ip': 0,
  'op': 30,
  'st': 0,
  'ks': _transform(),
  'shapes': [
    {
      'ty': 'gr',
      'it': [
        _rect(x, y, w, h),
        paint,
        {'ty': 'tr', ..._transform()},
      ],
    },
  ],
  ...extra,
};

Map<String, dynamic> _fill(Object color) => {
  'ty': 'fl',
  'c': color is Map ? color : _static(color),
  'o': _static(100),
  'r': 1,
};

Map<String, dynamic> _doc(List layers, {Map<String, dynamic>? fonts}) => {
  'v': '5.12.0',
  'fr': 30,
  'ip': 0,
  'op': 30,
  'w': 100,
  'h': 100,
  'layers': [...layers],
  'assets': <dynamic>[],
  'fonts': ?fonts,
};

Map<String, dynamic> _json(Map<String, dynamic> doc) =>
    jsonDecode(jsonEncode(doc)) as Map<String, dynamic>;

/// [doc] fixed, and what `fix` reported; a second `fix` must change nothing.
(Map<String, dynamic>, FixResult) _fixed(Map<String, dynamic> doc) {
  final copy = _json(doc);
  final result = fix(copy);
  expect(fix(_json(copy)).changed, isFalse, reason: 'second fix');
  return (copy, result);
}

/// [doc] drawn by `lottie` into 100x100 RGBA pixels.
Future<Uint8List> _render(Map<String, dynamic> doc) async {
  final drawable = LottieDrawable(
    LottieComposition.parseJsonBytes(utf8.encode(jsonEncode(doc))),
  );
  final recorder = PictureRecorder();
  drawable.draw(Canvas(recorder), const Rect.fromLTWH(0, 0, 100, 100));
  final image = await recorder.endRecording().toImage(100, 100);
  final data = await image.toByteData(format: ImageByteFormat.rawRgba);
  return data!.buffer.asUint8List();
}

Future<List<int>> _pixel(Map<String, dynamic> doc, int x, int y) async {
  final pixels = await _render(doc);
  final i = (y * 100 + x) * 4;
  return pixels.sublist(i, i + 4);
}

/// How many pixels of [doc] `lottie` paints.
Future<int> _painted(Map<String, dynamic> doc) async {
  final pixels = await _render(doc);
  var painted = 0;
  for (var i = 3; i < pixels.length; i += 4) {
    if (pixels[i] != 0) painted++;
  }
  return painted;
}

/// The first shape layer's paint in [doc].
Map _paintOf(Map<String, dynamic> doc) =>
    (((((doc['layers'] as List).first as Map)['shapes'] as List).first
                as Map)['it']
            as List)[1]
        as Map;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a color out of range', () {
    test('above 1 is clamped, not read as 0 to 255', () async {
      final doc = _doc([
        _layer(_fill([1.2, 0.5, 0.1, 1])),
      ]);
      // lottie reads it as 0 to 255: near black.
      expect(await _pixel(doc, 50, 50), [1, 1, 0, 255]);

      final (fixed, result) = _fixed(doc);

      expect(result.sanitize.outOfRangeColorsFixed, 1);
      expect(_paintOf(fixed)['c'], _static([1, 0.5, 0.1, 1]));
      expect(await _pixel(fixed, 50, 50), [255, 128, 26, 255]);
    });

    test('above 1 by a rounding error is clamped', () async {
      final (fixed, result) = _fixed(
        _doc([
          _layer(_fill([1.0000001, 0.5, 0.2, 1])),
        ]),
      );

      expect(result.sanitize.outOfRangeColorsFixed, 1);
      expect(await _pixel(fixed, 50, 50), [255, 128, 51, 255]);
    });

    test('below 0 is clamped, not wrapped around', () async {
      final doc = _doc([
        _layer(_fill([-0.01, 0.5, 1, 1])),
      ]);
      expect(await _pixel(doc, 50, 50), [253, 128, 255, 255]);

      final (fixed, result) = _fixed(doc);

      expect(result.sanitize.outOfRangeColorsFixed, 1);
      expect(await _pixel(fixed, 50, 50), [0, 128, 255, 255]);
    });

    test('in keyframes is clamped in each', () {
      final (fixed, result) = _fixed(
        _doc([
          _layer(
            _fill({
              'a': 1,
              'k': [
                {
                  't': 0,
                  's': [1.5, 0, 0, 1],
                },
                {
                  't': 30,
                  's': [0, 0, -1, 1],
                },
              ],
            }),
          ),
        ]),
      );

      expect(result.sanitize.outOfRangeColorsFixed, 2);
      final keyframes = (_paintOf(fixed)['c'] as Map)['k'] as List;
      expect((keyframes[0] as Map)['s'], [1, 0, 0, 1]);
      expect((keyframes[1] as Map)['s'], [0, 0, 0, 1]);
    });

    test('of whole numbers is read as 0 to 255, as lottie does', () async {
      final doc = _doc([
        _layer(_fill([255, 128, 0, 1])),
      ]);
      final copy = _json(doc);

      expect(fix(copy).changed, isFalse);
      expect(copy, doc);
      expect(await _pixel(copy, 50, 50), [255, 128, 0, 255]);
    });

    test('of whole numbers past 255 is clamped to 0 to 255', () {
      final (fixed, result) = _fixed(
        _doc([
          _layer(_fill([300, -5, 0, 1])),
        ]),
      );

      expect(result.sanitize.outOfRangeColorsFixed, 1);
      expect(_paintOf(fixed)['c'], _static([255, 0, 0, 1]));
    });

    test('in a gradient is clamped, not wrapped around', () async {
      final doc = _doc([
        _layer({
          'ty': 'gf',
          'o': _static(100),
          'r': 1,
          't': 1,
          's': _static([0, 0]),
          'e': _static([100, 0]),
          'g': {
            'p': 2,
            'k': _static([0, 1.2, 0.5, 0.1, 1, 1.2, 0.5, 0.1]),
          },
        }),
      ]);
      expect(await _pixel(doc, 50, 50), [50, 128, 26, 255]);

      final (fixed, result) = _fixed(doc);

      expect(result.sanitize.outOfRangeColorsFixed, 1);
      expect(
        (_paintOf(fixed)['g'] as Map)['k'],
        _static([0, 1, 0.5, 0.1, 1, 1, 0.5, 0.1]),
      );
      expect(await _pixel(fixed, 50, 50), [255, 128, 26, 255]);
    });

    test('in text is clamped', () {
      final (fixed, result) = _fixed(
        _doc([
          _textLayer('Arial', color: [1.2, 0.5, -0.1]),
        ], fonts: _arial),
      );

      expect(result.sanitize.outOfRangeColorsFixed, 1);
      expect(_documentOf(fixed)['fc'], [1, 0.5, 0]);
    });
  });

  group('a Drop Shadow exported in another language', () {
    Map<String, dynamic> shadowed(List<String> names) {
      const types = [2, 0, 1, 0, 0, 7];
      final values = <Object>[
        [0, 0, 0, 1],
        255,
        135,
        20,
        0,
        0,
      ];
      return _doc([
        _layer(
          _fill([1, 0, 0, 1]),
          x: 20,
          y: 20,
          w: 40,
          h: 40,
          extra: {
            'ef': [
              {
                'ty': 25,
                'nm': 'Schlagschatten',
                'mn': 'ADBE Drop Shadow',
                'ef': [
                  for (var i = 0; i < names.length; i++)
                    {
                      'ty': types[i],
                      'nm': names[i],
                      'mn': 'ADBE Drop Shadow-000${i + 1}',
                      'v': _static(values[i]),
                    },
                ],
              },
            ],
          },
        ),
      ]);
    }

    const german = [
      'Schattenfarbe',
      'Deckkraft',
      'Richtung',
      'Entfernung',
      'Weichheit',
      'Nur Schatten',
    ];

    test('gets the names lottie finds its values by', () async {
      final doc = shadowed(german);
      // The shadow falls 20 pixels down and right; lottie draws none.
      expect(await _pixel(doc, 70, 70), [0, 0, 0, 0]);

      final (fixed, result) = _fixed(doc);

      expect(result.sanitize.dropShadowNamesFixed, 1);
      final values =
          (((fixed['layers'] as List).first as Map)['ef'] as List).first['ef']
              as List;
      expect(
        [for (final value in values) (value as Map)['nm']],
        [
          'Shadow Color',
          'Opacity',
          'Direction',
          'Distance',
          'Softness',
          'Nur Schatten',
        ],
      );
      expect(await _pixel(fixed, 70, 70), [0, 0, 0, 255]);
    });

    test('keeps English names as they are', () {
      final doc = shadowed(const [
        'Shadow Color',
        'Opacity',
        'Direction',
        'Distance',
        'Softness',
        'Shadow Only',
      ]);
      final copy = _json(doc);

      expect(fix(copy).changed, isFalse);
      expect(copy, doc);
    });

    test('with fewer than five values is left as it is', () {
      final doc = shadowed(german.sublist(0, 4));
      final copy = _json(doc);

      expect(fix(copy).sanitize.dropShadowNamesFixed, 0);
    });

    test('names a value with none before the value', () {
      final doc = shadowed(german);
      final first =
          ((((doc['layers'] as List).first as Map)['ef'] as List).first
                      as Map)['ef']
                  .first
              as Map;
      first.remove('nm');

      final (fixed, _) = _fixed(doc);

      final value =
          ((((fixed['layers'] as List).first as Map)['ef'] as List).first
                      as Map)['ef']
                  .first
              as Map;
      expect(value['nm'], 'Shadow Color');
      expect(
        value.keys.toList().indexOf('nm'),
        lessThan(value.keys.toList().indexOf('v')),
      );
    });
  });

  group('a font a text layer names but the file does not declare', () {
    test('is declared under its own name in a file with no fonts', () async {
      final doc = _doc([_textLayer('Arial')]);
      expect(await _painted(doc), 0);

      final (fixed, result) = _fixed(doc);

      expect(result.sanitize.missingFontsDeclared, 1);
      expect((fixed['fonts'] as Map)['list'], [
        {
          'fName': 'Arial',
          'fFamily': 'Arial',
          'fStyle': 'Regular',
          'ascent': 75,
        },
      ]);
      expect(await _painted(fixed), greaterThan(0));
    });

    test(
      'is declared as the first declared font, as lottie-web uses',
      () async {
        final doc = _doc([_textLayer('Missing')], fonts: _arial);
        expect(await _painted(doc), 0);

        final (fixed, result) = _fixed(doc);

        expect(result.sanitize.missingFontsDeclared, 1);
        expect((fixed['fonts'] as Map)['list'], [
          _arial['list']!.first,
          {..._arial['list']!.first, 'fName': 'Missing'},
        ]);
        expect(await _painted(fixed), greaterThan(0));
      },
    );

    test('declared already, leaves the fonts alone', () {
      final doc = _doc([_textLayer('Arial')], fonts: _arial);
      final copy = _json(doc);

      expect(fix(copy).changed, isFalse);
      expect(copy, doc);
    });
  });
}

const _arial = {
  'list': [
    {'fName': 'Arial', 'fFamily': 'Arial', 'fStyle': 'Regular', 'ascent': 75},
  ],
};

Map<String, dynamic> _textLayer(
  String font, {
  List<num> color = const [1, 0, 0],
}) => {
  'ty': 5,
  'ind': 1,
  'nm': 'text',
  'ip': 0,
  'op': 30,
  'st': 0,
  'ks': _transform(position: [10, 60, 0]),
  't': {
    'd': {
      'k': [
        {
          's': {
            's': 40,
            'f': font,
            't': 'HHH',
            'j': 0,
            'tr': 0,
            'lh': 48,
            'ls': 0,
            'fc': color,
          },
          't': 0,
        },
      ],
    },
    'p': <String, dynamic>{},
    'm': {
      'g': 1,
      'a': _static([0, 0]),
    },
    'a': <dynamic>[],
  },
};

Map _documentOf(Map<String, dynamic> doc) =>
    ((((((doc['layers'] as List).first as Map)['t'] as Map)['d'] as Map)['k']
                    as List)
                .first
            as Map)['s']
        as Map;

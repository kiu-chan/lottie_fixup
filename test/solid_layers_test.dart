import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:lottie_fixup/lottie_fixup.dart';

Map<String, dynamic> _static(Object value) => {'a': 0, 'k': value};

Map<String, dynamic> _transform({Object opacity = 100}) => {
  'o': opacity is Map ? opacity : _static(opacity),
  'r': _static(0),
  'p': _static([0, 0, 0]),
  'a': _static([0, 0, 0]),
  's': _static([100, 100, 100]),
};

/// A solid layer of [color], [w] by 100, at [opacity].
Map<String, dynamic> _solid(
  String color, {
  Object opacity = 100,
  num w = 100,
  Map<String, dynamic> extra = const {},
}) => {
  'ty': 1,
  'ind': 1,
  'nm': 'solid',
  'ip': 0,
  'op': 30,
  'st': 0,
  'ks': _transform(opacity: opacity),
  'sc': color,
  'sw': w,
  'sh': 100,
  ...extra,
};

/// A shape layer filling the same 100 by 100 square with [color], at
/// [opacity]: what `lottie` should draw for a solid.
Map<String, dynamic> _square(List<num> color, {Object opacity = 100}) => {
  'ty': 4,
  'ind': 1,
  'ip': 0,
  'op': 30,
  'st': 0,
  'ks': _transform(opacity: opacity),
  'shapes': [
    {
      'ty': 'rc',
      'p': _static([50, 50]),
      's': _static([100, 100]),
      'r': _static(0),
    },
    {'ty': 'fl', 'c': _static(color), 'o': _static(100), 'r': 1},
  ],
};

Map<String, dynamic> _doc(List layers) => {
  'v': '5.12.0',
  'fr': 30,
  'ip': 0,
  'op': 30,
  'w': 100,
  'h': 100,
  'layers': [...layers],
  'assets': <dynamic>[],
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

Map<String, dynamic> _layerOf(Map<String, dynamic> doc) =>
    (doc['layers'] as List).first as Map<String, dynamic>;

void main() {
  group('a solid at partial opacity', () {
    test('draws at its opacity, not its square', () async {
      final doc = _doc([_solid('#ff0000', opacity: 50)]);
      final half = _doc([
        _square([1, 0, 0, 1], opacity: 50),
      ]);
      // lottie fades the solid twice: to a quarter.
      expect(await _pixel(doc, 50, 50), [64, 0, 0, 64]);

      final (fixed, result) = _fixed(doc);

      expect(result.sanitize.translucentSolidsConverted, 1);
      final layer = _layerOf(fixed);
      expect(layer['ty'], 4);
      expect(layer, isNot(contains('sc')));
      expect(layer['nm'], 'solid');
      expect(layer['ks']['o']['k'], 50);
      expect(await _pixel(fixed, 50, 50), await _pixel(half, 50, 50));
    });

    test('draws right while its opacity animates', () async {
      final fade = {
        'a': 1,
        'k': [
          {
            't': 0,
            's': [0],
          },
          {
            't': 30,
            's': [100],
          },
        ],
      };
      final doc = _doc([_solid('#ff0000', opacity: fade)]);

      final (fixed, result) = _fixed(doc);

      expect(result.sanitize.translucentSolidsConverted, 1);
      expect(
        await _pixel(fixed, 50, 50, progress: 0.5),
        await _pixel(
          _doc([
            _square([1, 0, 0, 1], opacity: fade),
          ]),
          50,
          50,
          progress: 0.5,
        ),
      );
    });

    test('keeps the alpha of an #aarrggbb color', () async {
      final doc = _doc([_solid('#80ff0000', opacity: 50)]);

      final (fixed, _) = _fixed(doc);

      final fill = (_layerOf(fixed)['shapes'] as List)[1] as Map;
      expect(fill['c']['k'], [1, 0, 0, 1]);
      expect(fill['o']['k'], closeTo(50.2, 0.01));
      expect((await _pixel(fixed, 50, 50))[3], closeTo(64, 1));
    });

    test('keeps its matte, which now lends half its alpha', () async {
      final doc = _doc([
        _solid('#ffffff', opacity: 50, w: 50, extra: {'td': 1}),
        {
          ..._square([1, 0, 0, 1]),
          'ind': 2,
          'tt': 1,
        },
      ]);

      final (fixed, _) = _fixed(doc);

      expect(_layerOf(fixed)['td'], 1);
      expect((await _pixel(fixed, 25, 50))[3], closeTo(128, 1));
      expect(await _pixel(fixed, 75, 50), [0, 0, 0, 0]);
    });

    test('is converted when an expression leaves it so', () {
      final doc = _doc([
        _solid(
          '#ff0000',
          opacity: {'a': 0, 'k': 100, 'x': 'var \$bm_rt;\n\$bm_rt = 50;'},
        ),
      ]);

      final (fixed, result) = _fixed(doc);

      expect(result.propertyBake.propertiesBaked, 1);
      expect(result.sanitize.translucentSolidsConverted, 1);
      expect(_layerOf(fixed)['ty'], 4);
    });

    test('is reported by diagnose', () {
      final raw = jsonEncode(_doc([_solid('#ff0000', opacity: 50)]));

      final report = diagnose(raw, jsonDecode(raw) as Map<String, dynamic>);

      expect(report.hasIssues, isTrue);
      expect(report.sanitize.translucentSolidsConverted, 1);
    });
  });

  test('a solid at 0 or 100% opacity stays a solid', () {
    for (final opacity in [0, 100]) {
      final doc = _json(_doc([_solid('#ff0000', opacity: opacity)]));

      expect(fix(doc).changed, isFalse);
      expect(_layerOf(doc)['ty'], 1);
    }
  });

  group('a solid color lottie misreads', () {
    test('is black when it is no hex number, which lottie throws on', () {
      final doc = _doc([_solid('#zzzzzz')]);
      expect(
        () => LottieComposition.parseJsonBytes(utf8.encode(jsonEncode(doc))),
        throwsFormatException,
      );

      final (fixed, result) = _fixed(doc);

      expect(result.sanitize.mistypedValuesFixed, 1);
      expect(_layerOf(fixed)['sc'], '#000000');
    });

    test('is written out when it has three digits', () async {
      final (fixed, _) = _fixed(_doc([_solid('#f00')]));

      expect(_layerOf(fixed)['sc'], '#ff0000');
      expect(await _pixel(fixed, 50, 50), [255, 0, 0, 255]);
    });
  });
}

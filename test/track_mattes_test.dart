import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:lottie_fixup/lottie_fixup.dart';

Map<String, dynamic> _static(Object value) => {'a': 0, 'k': value};

Map<String, dynamic> _transform() => {
  'o': _static(100),
  'r': _static(0),
  'p': _static([0, 0, 0]),
  'a': _static([0, 0, 0]),
  's': _static([100, 100, 100]),
};

Map<String, dynamic> _rect(num x, num y, num w, num h) => {
  'ty': 'rc',
  'p': _static([x + w / 2, y + h / 2]),
  's': _static([w, h]),
  'r': _static(0),
};

Map<String, dynamic> _fill(List<num> color, {num opacity = 100}) => {
  'ty': 'fl',
  'c': _static(color),
  'o': _static(opacity),
  'r': 1,
};

/// A group drawing [items], the first on top.
Map<String, dynamic> _group(List<Map<String, dynamic>> items) => {
  'ty': 'gr',
  'it': [
    ...items,
    {'ty': 'tr', ..._transform()},
  ],
};

const _white = [1, 1, 1, 1];
const _black = [0, 0, 0, 1];
const _red = [1, 0, 0, 1];
const _blue = [0, 0, 1, 1];

/// A shape layer drawing [groups], the first on top.
Map<String, dynamic> _layer(
  int ind,
  List<Map<String, dynamic>> groups, {
  Map<String, dynamic> extra = const {},
}) => {
  'ty': 4,
  'ind': ind,
  'nm': 'layer $ind',
  'ip': 0,
  'op': 30,
  'st': 0,
  'ks': _transform(),
  'shapes': groups,
  ...extra,
};

/// A shape layer filling one rectangle with [color].
Map<String, dynamic> _rectLayer(
  int ind,
  List<num> color, {
  num x = 0,
  num y = 0,
  num w = 100,
  num h = 100,
  Map<String, dynamic> extra = const {},
}) => _layer(ind, [
  _group([_rect(x, y, w, h), _fill(color)]),
], extra: extra);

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

/// The RGBA color at ([x], [y]) of [doc] drawn by `lottie`.
Future<List<int>> _pixel(Map<String, dynamic> doc, int x, int y) async {
  final pixels = await _render(doc);
  final i = (y * 100 + x) * 4;
  return pixels.sublist(i, i + 4);
}

const _transparent = [0, 0, 0, 0];
const _redPixel = [255, 0, 0, 255];
const _whitePixel = [255, 255, 255, 255];

List<dynamic> _layersOf(Map<String, dynamic> doc) => doc['layers'] as List;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a track matte named by tp (After Effects 2023)', () {
    // The matted layer, then a layer in between, then the matte layer it
    // names, at the bottom — the layout lottie-ios issue #2702 shows.
    Map<String, dynamic> named() => _doc([
      _rectLayer(1, _red, extra: {'tt': 1, 'tp': 2}),
      _rectLayer(3, _blue, x: 80, y: 80, w: 20, h: 20),
      _rectLayer(2, _white, w: 50, extra: {'td': 1}),
    ]);

    test('mattes with the layer it names, which is no longer drawn', () async {
      final doc = named();
      // lottie mattes with nothing above, and draws the matte layer.
      expect(await _pixel(doc, 75, 50), _redPixel);

      final (fixed, result) = _fixed(doc);

      expect(result.mattes.mattesRelinked, 1);
      expect(result.mattes.matteLayersHidden, 1);
      final layers = _layersOf(fixed);
      expect(layers, hasLength(4));
      expect(layers[0], containsPair('td', 1));
      expect(layers[0]['nm'], 'layer 2');
      expect(layers[0]['ind'], 4);
      expect(layers[1], containsPair('tt', 1));
      expect(layers[1], containsPair('tp', 4));
      expect(layers[3], containsPair('hd', true));
      expect(await _pixel(fixed, 25, 50), _redPixel);
      expect(await _pixel(fixed, 75, 50), _transparent);
      // The layer in between is drawn under the matted one.
      expect(await _pixel(fixed, 90, 90), [0, 0, 255, 255]);
    });

    test('leaves a matte named right above alone', () {
      final doc = _doc([
        _rectLayer(1, _white, w: 50, extra: {'td': 1}),
        _rectLayer(2, _red, extra: {'tt': 1, 'tp': 1}),
      ]);
      final copy = _json(doc);
      expect(fix(copy).changed, isFalse);
      expect(copy, doc);
    });

    test(
      'drops the matte of a layer naming no layer, as lottie-web does',
      () async {
        final doc = _doc([
          _rectLayer(1, _blue, w: 50),
          _rectLayer(2, _red, extra: {'tt': 1, 'tp': 9}),
        ]);
        // lottie takes the layer above as the matte, and doesn't draw it.
        expect(await _pixel(doc, 25, 50), _redPixel);
        expect(await _pixel(doc, 75, 50), _transparent);

        final (fixed, result) = _fixed(doc);

        expect(result.mattes.mattesRelinked, 1);
        expect(_layersOf(fixed)[1], isNot(contains('tt')));
        expect(_layersOf(fixed)[1], isNot(contains('tp')));
        expect(await _pixel(fixed, 25, 50), [0, 0, 255, 255]);
        expect(await _pixel(fixed, 75, 50), _redPixel);
      },
    );

    test('names the matte of a copied matte layer for lottie-web', () {
      final doc = _doc([
        _rectLayer(1, _white, extra: {'td': 1}),
        _rectLayer(2, _white, w: 50, extra: {'td': 1, 'tt': 1}),
        _rectLayer(3, _blue),
        _rectLayer(4, _red, extra: {'tt': 1, 'tp': 2}),
      ]);

      final (fixed, result) = _fixed(doc);

      expect(result.mattes.mattesRelinked, 1);
      final copy = _layersOf(fixed)[3] as Map;
      expect(copy['nm'], 'layer 2');
      expect(copy, containsPair('tt', 1));
      expect(copy, containsPair('tp', 1));
    });

    test('works in a precomp', () {
      final doc = _doc(
        [
          {
            'ty': 0,
            'ind': 1,
            'refId': 'comp',
            'ip': 0,
            'op': 30,
            'st': 0,
            'w': 100,
            'h': 100,
            'ks': _transform(),
          },
        ],
        assets: [
          {'id': 'comp', 'layers': named()['layers']},
        ],
      );

      final (fixed, result) = _fixed(doc);

      expect(result.mattes.mattesRelinked, 1);
      expect(((fixed['assets'] as List).single as Map)['layers'], hasLength(4));
    });

    test('is reported by diagnose', () {
      final doc = named();
      final report = diagnose(jsonEncode(doc), _json(doc));
      expect(report.mattes.mattesRelinked, 1);
      expect(report.hasIssues, isTrue);
    });
  });

  group('a matte layer no layer uses', () {
    test('is hidden: lottie-web never draws it', () async {
      final doc = _doc([
        _rectLayer(1, _white, w: 50, extra: {'td': 1}),
        _rectLayer(2, _red, x: 50, w: 50),
      ]);
      expect(await _pixel(doc, 25, 50), _whitePixel);

      final (fixed, result) = _fixed(doc);

      expect(result.mattes.matteLayersHidden, 1);
      expect(_layersOf(fixed)[0], containsPair('hd', true));
      expect(await _pixel(fixed, 25, 50), _transparent);
      expect(await _pixel(fixed, 75, 50), _redPixel);
    });
  });

  group('a luma matte', () {
    Map<String, dynamic> luma(
      Map<String, dynamic> matte, {
      int tt = 3,
      List assets = const [],
    }) => _doc([
      {...matte, 'td': 1},
      _rectLayer(2, _red, extra: {'tt': tt}),
    ], assets: assets);

    test('of white becomes an alpha matte', () async {
      final doc = luma(_rectLayer(1, _white, w: 50));
      // lottie draws the matte layer over the matted one.
      expect(await _pixel(doc, 25, 50), _whitePixel);
      expect(await _pixel(doc, 75, 50), _redPixel);

      final (fixed, result) = _fixed(doc);

      expect(result.mattes.lumaMattesConverted, 1);
      expect(_layersOf(fixed)[1], containsPair('tt', 1));
      expect(await _pixel(fixed, 25, 50), _redPixel);
      expect(await _pixel(fixed, 75, 50), _transparent);
    });

    test('inverted, of white, becomes an inverted alpha matte', () async {
      final (fixed, result) = _fixed(luma(_rectLayer(1, _white, w: 50), tt: 4));

      expect(result.mattes.lumaMattesConverted, 1);
      expect(_layersOf(fixed)[1], containsPair('tt', 2));
      expect(await _pixel(fixed, 25, 50), _transparent);
      expect(await _pixel(fixed, 75, 50), _redPixel);
    });

    test('of one gray fill lets the gray through as its alpha', () async {
      final (fixed, result) = _fixed(
        luma(_rectLayer(1, [0.5, 0.5, 0.5, 1], w: 50)),
      );

      expect(result.mattes.lumaMattesConverted, 1);
      final pixel = await _pixel(fixed, 25, 50);
      expect(pixel[3], closeTo(128, 2));
      expect(await _pixel(fixed, 75, 50), _transparent);
    });

    test('of black below white makes the black transparent', () async {
      final matte = _layer(1, [
        _group([_rect(0, 0, 50, 100), _fill(_white)]),
        _group([_rect(0, 0, 100, 100), _fill(_black)]),
      ]);

      final (fixed, result) = _fixed(luma(matte));

      expect(result.mattes.lumaMattesConverted, 1);
      expect(await _pixel(fixed, 25, 50), _redPixel);
      expect(await _pixel(fixed, 75, 50), _transparent);
    });

    test('of black above white is left, and reported', () {
      final matte = _layer(1, [
        _group([_rect(0, 0, 50, 100), _fill(_black)]),
        _group([_rect(0, 0, 100, 100), _fill(_white)]),
      ]);
      final doc = luma(matte);
      final copy = _json(doc);

      final result = fix(copy);

      expect(result.changed, isFalse);
      expect(result.mattes.lumaMattesLeft, 1);
      expect(copy, doc);
      expect(diagnose(jsonEncode(doc), _json(doc)).hasIssues, isTrue);
    });

    test('of a black-to-white gradient lets each gray through', () async {
      final matte = _layer(1, [
        _group([
          _rect(0, 0, 100, 100),
          {
            'ty': 'gf',
            'o': _static(100),
            'r': 1,
            't': 1,
            's': _static([0, 0]),
            'e': _static([100, 0]),
            'g': {
              'p': 2,
              'k': _static([0, 0, 0, 0, 1, 1, 1, 1]),
            },
          },
        ]),
      ]);

      final (fixed, result) = _fixed(luma(matte));

      expect(result.mattes.lumaMattesConverted, 1);
      final gradient =
          ((((_layersOf(fixed)[0] as Map)['shapes'] as List).single
                      as Map)['it']
                  as List)[1]
              as Map;
      expect(
        (gradient['g'] as Map)['k'],
        _static([0, 0, 0, 0, 1, 1, 1, 1, 0, 0, 1, 1]),
      );
      expect((await _pixel(fixed, 10, 50))[3], lessThan(60));
      expect((await _pixel(fixed, 90, 50))[3], greaterThan(200));
    });

    Map<String, dynamic> solid(String color) => {
      'ty': 1,
      'ind': 1,
      'ip': 0,
      'op': 30,
      'st': 0,
      'ks': _transform(),
      'sc': color,
      'sw': 50,
      'sh': 100,
    };

    test('of a black solid hides the whole layer', () async {
      final (fixed, result) = _fixed(luma(solid('#000000')));

      expect(result.mattes.lumaMattesConverted, 1);
      expect(await _pixel(fixed, 25, 50), _transparent);
      expect(await _pixel(fixed, 75, 50), _transparent);
    });

    test('of a gray solid lets its gray through', () async {
      final (fixed, result) = _fixed(luma(solid('#808080')));

      expect(result.mattes.lumaMattesConverted, 1);
      // As a shape layer, whose opacity `lottie` applies once.
      expect((_layersOf(fixed)[0] as Map)['ty'], 4);
      final pixel = await _pixel(fixed, 25, 50);
      expect(pixel[0], closeTo(128, 2));
      expect(pixel[3], closeTo(128, 2));
      expect(await _pixel(fixed, 75, 50), _transparent);
    });

    test('of a null layer hides or shows the whole layer', () async {
      final matte = {
        'ty': 3,
        'ind': 1,
        'ip': 0,
        'op': 30,
        'st': 0,
        'ks': _transform(),
      };

      final (hidden, _) = _fixed(luma(matte));
      final (shown, _) = _fixed(luma(matte, tt: 4));

      expect(await _pixel(hidden, 50, 50), _transparent);
      expect(await _pixel(shown, 50, 50), _redPixel);
    });

    test('of a precomp of white layers becomes an alpha matte', () async {
      final matte = {
        'ty': 0,
        'ind': 1,
        'refId': 'white',
        'ip': 0,
        'op': 30,
        'st': 0,
        'w': 100,
        'h': 100,
        'ks': _transform(),
      };
      final asset = {
        'id': 'white',
        'layers': [_rectLayer(1, _white, w: 50)],
      };

      final (fixed, result) = _fixed(luma(matte, assets: [asset]));

      expect(result.mattes.lumaMattesConverted, 1);
      expect((fixed['assets'] as List).single, _json(asset));
      expect(await _pixel(fixed, 25, 50), _redPixel);
      expect(await _pixel(fixed, 75, 50), _transparent);
    });

    test('of a color is left', () {
      final copy = _json(luma(_rectLayer(1, [0, 1, 0, 1], w: 50)));

      final result = fix(copy);

      expect(result.mattes.lumaMattesLeft, 1);
      expect(_layersOf(copy)[1], containsPair('tt', 3));
      expect(_layersOf(copy)[0], isNot(contains('hd')));
    });

    test('drawn as a layer too is only used unchanged', () {
      final doc = _doc([
        _rectLayer(1, [0.5, 0.5, 0.5, 1], w: 50),
        _rectLayer(2, _red, extra: {'tt': 3}),
      ]);

      final result = fix(_json(doc));

      expect(result.mattes.lumaMattesLeft, 1);
      expect(result.mattes.lumaMattesConverted, 0);
    });
  });
}

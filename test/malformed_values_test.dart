import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:lottie_fixup/lottie_fixup.dart';

Map<String, dynamic> _static(Object? value) => {'a': 0, 'k': value};

Map<String, dynamic> _transform({List<num> position = const [50, 50, 0]}) => {
  'o': _static(100),
  'r': _static(0),
  'p': _static(position),
  'a': _static([0, 0, 0]),
  's': _static([100, 100, 100]),
};

Map<String, dynamic> _rect({num size = 20}) => {
  'ty': 'rc',
  'p': _static([0, 0]),
  's': _static([size, size]),
  'r': _static(0),
};

Map<String, dynamic> _fill([List<num> color = const [1, 0, 0, 1]]) => {
  'ty': 'fl',
  'c': _static(color),
  'o': _static(100),
};

Map<String, dynamic> _stroke({Object? dashes}) => {
  'ty': 'st',
  'c': _static([0, 0, 0, 1]),
  'o': _static(100),
  'w': _static(2),
  'd': ?dashes,
};

Map<String, dynamic> _path({Object? closed = true, List? vertices}) => {
  'c': closed,
  'v':
      vertices ??
      [
        [0, 0],
        [10, 0],
        [10, 10],
      ],
  'i': [
    [0, 0],
    [0, 0],
    [0, 0],
  ],
  'o': [
    [0, 0],
    [0, 0],
    [0, 0],
  ],
};

/// A shape layer drawing [items] (then [fill]) inside one group.
Map<String, dynamic> _shapeLayer(
  List items, {
  int ind = 1,
  Map<String, dynamic>? transform,
  Map<String, dynamic>? fill,
  Map<String, dynamic> extra = const {},
}) => {
  'ty': 4,
  'ind': ind,
  'nm': 'layer $ind',
  'ip': 0,
  'op': 30,
  'st': 0,
  'ks': transform ?? _transform(),
  'shapes': [
    {
      'ty': 'gr',
      'it': [
        ...items,
        fill ?? _fill(),
        {
          'ty': 'tr',
          ..._transform(position: const [0, 0, 0]),
        },
      ],
    },
  ],
  ...extra,
};

/// A shape layer with [transform] replacing its own.
Map<String, dynamic> _withTransform(Map<String, dynamic> changes) =>
    _shapeLayer([_rect()], transform: {..._transform(), ...changes});

Map<String, dynamic> _keyframed(List keyframes) => {'a': 1, 'k': keyframes};

Map<String, dynamic> _textLayer({Map<String, dynamic> document = const {}}) => {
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
          's': {
            's': 12,
            'f': 'Arial',
            't': 'Hi',
            'j': 0,
            'tr': 0,
            'lh': 14,
            'ls': 0,
            'fc': [1, 0, 0],
            ...document,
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

const _fonts = {
  'list': [
    {'fName': 'Arial', 'fFamily': 'Arial', 'fStyle': 'Regular', 'ascent': 75},
  ],
};

Map<String, dynamic> _doc(
  List layers, {
  List assets = const [],
  Map<String, dynamic> extra = const {},
}) => {
  'v': '5.7.0',
  'fr': 30,
  'ip': 0,
  'op': 30,
  'w': 100,
  'h': 100,
  'layers': [...layers],
  'assets': [...assets],
  ...extra,
};

/// [doc] as `jsonDecode` gives it: the same shape a caller's file has, and
/// every list free to take any JSON value.
Map<String, dynamic> _json(Map<String, dynamic> doc) =>
    jsonDecode(jsonEncode(doc)) as Map<String, dynamic>;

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

/// [doc] drawn by `lottie` at [progress] into 100x100 RGBA pixels.
Future<Uint8List> _render(
  Map<String, dynamic> doc, {
  double progress = 0,
}) async {
  final drawable = LottieDrawable(
    LottieComposition.parseJsonBytes(utf8.encode(jsonEncode(doc))),
  )..setProgress(progress);
  final recorder = PictureRecorder();
  drawable.draw(Canvas(recorder), const Rect.fromLTWH(0, 0, 100, 100));
  final image = await recorder.endRecording().toImage(100, 100);
  final data = await image.toByteData(format: ImageByteFormat.rawRgba);
  return data!.buffer.asUint8List();
}

/// The RGBA color of the pixel at ([x], [y]) in [pixels].
List<int> _pixel(Uint8List pixels, int x, int y) {
  final i = (y * 100 + x) * 4;
  return pixels.sublist(i, i + 4);
}

/// A document `lottie` can't load as-is, and the [SanitizeResult] count
/// `fix` must report for it.
class _Case {
  const _Case(this.name, this.doc, this.count);

  final String name;
  final Map<String, dynamic> Function() doc;
  final int Function(SanitizeResult) count;
}

int _mistyped(SanitizeResult r) => r.mistypedValuesFixed;
int _entries(SanitizeResult r) => r.malformedEntriesRemoved;
int _components(SanitizeResult r) => r.componentCountsFixed;
int _noValue(SanitizeResult r) => r.propertiesWithEmptyKeyframes.length;

final _cases = <_Case>[
  // `null` where lottie reads a value.
  _Case('layer name null', () {
    return _doc([
      _shapeLayer([_rect()], extra: {'nm': null}),
    ]);
  }, _mistyped),
  _Case('shape name null', () {
    return _doc([
      _shapeLayer([
        {..._rect(), 'nm': null},
      ]),
    ]);
  }, _mistyped),
  _Case('layer hidden flag null', () {
    return _doc([
      _shapeLayer([_rect()], extra: {'hd': null}),
    ]);
  }, _mistyped),
  _Case('layer parent null', () {
    return _doc([
      _shapeLayer([_rect()], extra: {'parent': null}),
    ]);
  }, _mistyped),
  _Case('layer track matte null', () {
    return _doc([
      _shapeLayer([_rect()], extra: {'tt': null}),
    ]);
  }, _mistyped),
  _Case('in point null', () {
    return _doc(
      [
        _shapeLayer([_rect()]),
      ],
      extra: {'ip': null},
    );
  }, _mistyped),
  _Case('marker comment null', () {
    return _doc(
      [
        _shapeLayer([_rect()]),
      ],
      extra: {
        'markers': [
          {'cm': null, 'tm': 0, 'dr': 0},
        ],
      },
    );
  }, _mistyped),
  _Case('hold flag null', () {
    return _doc([
      _withTransform({
        'r': _keyframed([
          {
            't': 0,
            's': [0],
            'h': null,
          },
          {
            't': 10,
            's': [90],
          },
        ]),
      }),
    ]);
  }, _mistyped),
  _Case('slot id null', () {
    return _doc([
      _withTransform({
        'o': {'a': 0, 'k': 100, 'sid': null},
      }),
    ]);
  }, _mistyped),
  // A boolean written as a number, and the other way round.
  _Case('layer hidden flag 1', () {
    return _doc([
      _shapeLayer([_rect()], extra: {'hd': 1}),
    ]);
  }, _mistyped),
  _Case('shape hidden flag 0', () {
    return _doc([
      _shapeLayer([
        {..._rect(), 'hd': 0},
      ]),
    ]);
  }, _mistyped),
  _Case('path closed flag 1', () {
    return _doc([
      _shapeLayer([
        {'ty': 'sh', 'ks': _static(_path(closed: 1))},
      ]),
    ]);
  }, _mistyped),
  _Case('mask inverted flag 0', () {
    return _doc([
      _shapeLayer(
        [_rect()],
        extra: {
          'hasMask': true,
          'masksProperties': [
            {'mode': 'a', 'inv': 0, 'pt': _static(_path()), 'o': _static(100)},
          ],
        },
      ),
    ]);
  }, _mistyped),
  _Case('fill enabled flag 1', () {
    return _doc([
      _shapeLayer([_rect()], fill: {..._fill(), 'fillEnabled': 1}),
    ]);
  }, _mistyped),
  _Case('hold flag true', () {
    return _doc([
      _withTransform({
        'r': _keyframed([
          {
            't': 0,
            's': [0],
            'h': true,
          },
          {
            't': 10,
            's': [90],
          },
        ]),
      }),
    ]);
  }, _mistyped),
  _Case('auto-orient true', () {
    return _doc([
      _shapeLayer([_rect()], extra: {'ao': true}),
    ]);
  }, _mistyped),
  _Case('text stroke-over-fill 1', () {
    return _doc(
      [
        _textLayer(document: {'of': 1}),
      ],
      extra: {'fonts': _fonts},
    );
  }, _mistyped),
  // A fraction where lottie reads a whole number.
  _Case('text tracking 12.5', () {
    return _doc(
      [
        _textLayer(document: {'tr': 12.5}),
      ],
      extra: {'fonts': _fonts},
    );
  }, _mistyped),
  _Case('solid width 100.5', () {
    return _doc([
      {
        'ty': 1,
        'ind': 1,
        'ip': 0,
        'op': 30,
        'st': 0,
        'ks': _transform(),
        'sw': 100.5,
        'sh': 100,
        'sc': '#ff0000',
      },
    ]);
  }, _mistyped),
  _Case('image width 100.5', () {
    return _doc(
      [
        {
          'ty': 2,
          'ind': 1,
          'ip': 0,
          'op': 30,
          'st': 0,
          'ks': _transform(),
          'refId': 'image',
        },
      ],
      assets: [
        {
          'id': 'image',
          'w': 100.5,
          'h': 100,
          'u': '',
          'p': 'data:image/png;base64,iVBORw0KGgo=',
          'e': 1,
        },
      ],
    );
  }, _mistyped),
  _Case('layer index 1.5', () {
    return _doc([
      _shapeLayer([_rect()], extra: {'ind': 1.5}),
    ]);
  }, _mistyped),
  _Case('blend mode 1.5', () {
    return _doc([
      _shapeLayer([_rect()], extra: {'bm': 1.5}),
    ]);
  }, _mistyped),
  _Case('ellipse direction 1.5', () {
    return _doc([
      _shapeLayer([
        {
          'ty': 'el',
          'd': 1.5,
          'p': _static([0, 0]),
          's': _static([10, 10]),
        },
      ]),
    ]);
  }, _mistyped),
  // An index below 0.
  _Case('layer type -1', () {
    return _doc([
      _shapeLayer([_rect()], extra: {'ty': -1}),
    ]);
  }, _mistyped),
  _Case('track matte -1', () {
    return _doc([
      _shapeLayer([_rect()], extra: {'tt': -1}),
    ]);
  }, _mistyped),
  _Case('blend mode -1', () {
    return _doc([
      _shapeLayer([_rect()], extra: {'bm': -1}),
    ]);
  }, _mistyped),
  // An object or list of the wrong JSON type.
  _Case('layer shapes an object', () {
    return _doc([
      _shapeLayer([_rect()], extra: {'shapes': <String, dynamic>{}}),
    ]);
  }, _mistyped),
  _Case('easing handle a number', () {
    return _doc([
      _withTransform({
        'r': _keyframed([
          {
            't': 0,
            's': [0],
            'o': 0.5,
            'i': 0.5,
          },
          {
            't': 10,
            's': [90],
          },
        ]),
      }),
    ]);
  }, _mistyped),
  _Case('easing handle with an empty axis', () {
    return _doc([
      _withTransform({
        'r': _keyframed([
          {
            't': 0,
            's': [0],
            'o': {
              'x': <num>[],
              'y': [0],
            },
            'i': {
              'x': [1],
              'y': [1],
            },
          },
          {
            't': 10,
            's': [90],
          },
        ]),
      }),
    ]);
  }, _mistyped),
  _Case('spatial tangent a number', () {
    return _doc([
      _withTransform({
        'r': _keyframed([
          {
            't': 0,
            's': [0],
            'to': 5,
          },
          {
            't': 10,
            's': [90],
          },
        ]),
      }),
    ]);
  }, _mistyped),
  _Case('static path in a one-element list', () {
    return _doc([
      _shapeLayer([
        {
          'ty': 'sh',
          'ks': _static([_path()]),
        },
      ]),
    ]);
  }, _mistyped),
  // A list entry that isn't an object.
  _Case('layers [null]', () {
    return _doc([
      null,
      _shapeLayer([_rect()]),
    ]);
  }, _entries),
  _Case('markers [null]', () {
    return _doc(
      [
        _shapeLayer([_rect()]),
      ],
      extra: {
        'markers': [null],
      },
    );
  }, _entries),
  _Case('fonts [null]', () {
    return _doc(
      [
        _shapeLayer([_rect()]),
      ],
      extra: {
        'fonts': {
          'list': [null],
        },
      },
    );
  }, _entries),
  _Case('glyphs [null]', () {
    return _doc(
      [
        _shapeLayer([_rect()]),
      ],
      extra: {
        'chars': [null],
      },
    );
  }, _entries),
  _Case('layer effects [null]', () {
    return _doc([
      _shapeLayer(
        [_rect()],
        extra: {
          'ef': <dynamic>[null],
        },
      ),
    ]);
  }, _entries),
  _Case('dashes [null]', () {
    return _doc([
      _shapeLayer([
        _rect(),
        _stroke(dashes: <dynamic>[null]),
      ]),
    ]);
  }, _entries),
  _Case('dash without a length', () {
    return _doc([
      _shapeLayer([
        _rect(),
        _stroke(
          dashes: [
            {'n': 'd', 'nm': 'dash'},
          ],
        ),
      ]),
    ]);
  }, _entries),
  _Case('text animators [null]', () {
    final layer = _textLayer();
    (layer['t'] as Map)['a'] = <dynamic>[null];
    return _doc([layer], extra: {'fonts': _fonts});
  }, _entries),
  _Case('keyframes with a null among them', () {
    return _doc([
      _withTransform({
        'r': _keyframed([
          {
            't': 0,
            's': [0],
          },
          null,
          {
            't': 10,
            's': [90],
          },
        ]),
      }),
    ]);
  }, _entries),
  _Case('assets [null]', () {
    return _doc(
      [
        _shapeLayer([_rect()]),
      ],
      assets: [null],
    );
  }, (r) => r.assetsMissingIdRemoved),
  _Case('precomp layer naming an image', () {
    return _doc(
      [
        {
          'ty': 0,
          'ind': 1,
          'ip': 0,
          'op': 30,
          'st': 0,
          'ks': _transform(),
          'refId': 'image',
          'w': 100,
          'h': 100,
        },
      ],
      assets: [
        {
          'id': 'image',
          'w': 10,
          'h': 10,
          'u': '',
          'p': 'data:image/png;base64,iVBORw0KGgo=',
          'e': 1,
        },
      ],
    );
  }, (r) => r.precompLayersWithBadRefRemoved),
  // A property with no value lottie can read.
  _Case('opacity keyframes [{}]', () {
    return _doc([
      _withTransform({
        'o': _keyframed([<String, dynamic>{}]),
      }),
    ]);
  }, _noValue),
  _Case('position keyframes [{t: 0}]', () {
    return _doc([
      _withTransform({
        'p': _keyframed([
          {'t': 0},
        ]),
      }),
    ]);
  }, _noValue),
  _Case('3D rotation keyframes [{}]', () {
    return _doc([
      _shapeLayer(
        [_rect()],
        transform: {
          ..._transform(),
          'rx': _keyframed([<String, dynamic>{}]),
        },
        extra: {'ddd': 1},
      ),
    ]);
  }, _noValue),
  _Case('fill color keyframes [{}]', () {
    return _doc([
      _shapeLayer(
        [_rect()],
        fill: {
          ..._fill(),
          'c': _keyframed([<String, dynamic>{}]),
        },
      ),
    ]);
  }, _noValue),
  _Case('opacity keyframes []', () {
    return _doc([
      _withTransform({'o': _keyframed(<dynamic>[])}),
    ]);
  }, _noValue),
  _Case('opacity without k', () {
    return _doc([
      _withTransform({
        'o': {'a': 0},
      }),
    ]);
  }, _noValue),
  _Case('opacity k null', () {
    return _doc([
      _withTransform({'o': _static(null)}),
    ]);
  }, _noValue),
  _Case('fill opacity keyframes []', () {
    return _doc([
      _shapeLayer([_rect()], fill: {..._fill(), 'o': _keyframed(<dynamic>[])}),
    ]);
  }, _noValue),
  _Case('opacity written as a bare string', () {
    return _doc([
      _withTransform({'o': 'abc'}),
    ]);
  }, _noValue),
  _Case('scale whose first keyframe has no value', () {
    return _doc([
      _withTransform({
        's': _keyframed([
          {'t': 0},
          {
            't': 10,
            's': [50, 50, 100],
          },
        ]),
      }),
    ]);
  }, (r) => r.keyframesWithoutStartValueFixed),
  // A value with the wrong number of components.
  _Case('color with 2 numbers', () {
    return _doc([
      _shapeLayer([_rect()], fill: _fill([1, 0])),
    ]);
  }, _components),
  _Case('color with 5 numbers', () {
    return _doc([
      _shapeLayer([_rect()], fill: _fill([1, 0, 0, 1, 1])),
    ]);
  }, _components),
  _Case('scale with 1 number', () {
    return _doc([
      _withTransform({
        's': _static([100]),
      }),
    ]);
  }, _components),
  _Case('opacity with 2 numbers', () {
    return _doc([
      _withTransform({
        'o': _static([100, 100]),
      }),
    ]);
  }, _components),
  _Case('position with 1 number', () {
    return _doc([
      _withTransform({
        'p': _static([5]),
      }),
    ]);
  }, _components),
  _Case('rectangle size with 1 number', () {
    return _doc([
      _shapeLayer([
        {
          ..._rect(),
          's': _static([20]),
        },
      ]),
    ]);
  }, _components),
  _Case('size easing with 3 numbers per axis', () {
    return _doc([
      _shapeLayer([
        {
          ..._rect(),
          's': _keyframed([
            {
              't': 0,
              's': [10, 10],
              'o': {
                'x': [0.1, 0.2, 0.3],
                'y': [0, 0, 0],
              },
              'i': {
                'x': [1, 1, 1],
                'y': [1, 1, 1],
              },
            },
            {
              't': 10,
              's': [20, 20],
            },
          ]),
        },
      ]),
    ]);
  }, _components),
  _Case('text box size with 3 numbers', () {
    return _doc(
      [
        _textLayer(
          document: {
            'sz': [100, 50, 0],
            'ps': [0, 0],
          },
        ),
      ],
      extra: {'fonts': _fonts},
    );
  }, _components),
  _Case('text color with 2 numbers', () {
    return _doc(
      [
        _textLayer(
          document: {
            'fc': [1, 0],
          },
        ),
      ],
      extra: {'fonts': _fonts},
    );
  }, _components),
  // Other shapes lottie can't read.
  _Case('gradient whose opacity stops end with half a stop', () {
    return _doc([
      _shapeLayer(
        [_rect()],
        fill: {
          'ty': 'gf',
          'o': _static(100),
          's': _static([0, 0]),
          'e': _static([10, 0]),
          't': 1,
          'g': {
            'p': 2,
            'k': _static([0, 1, 0, 0, 1, 0, 0, 1, 0, 1, 1]),
          },
        },
      ),
    ]);
  }, (r) => r.gradientColorCountsFixed),
  _Case('glyph shape outside a group', () {
    return _doc(
      [_textLayer()],
      extra: {
        'fonts': _fonts,
        'chars': [
          {
            'ch': 'H',
            'size': 12,
            'style': 'Regular',
            'w': 50,
            'fFamily': 'Arial',
            'data': {
              'shapes': [
                {'ty': 'sh', 'ks': _static(_path())},
              ],
            },
          },
        ],
      },
    );
  }, (r) => r.glyphShapesGrouped),
  _Case('path with a vertex that is null', () {
    return _doc([
      _shapeLayer([
        {
          'ty': 'sh',
          'ks': _static(
            _path(
              vertices: [
                [0, 0],
                null,
                [10, 10],
              ],
            ),
          ),
        },
      ]),
    ]);
  }, (r) => r.malformedShapeContentRemoved),
  _Case('stroke whose dashes come before its type', () {
    return _doc([
      _shapeLayer([
        _rect(),
        {
          'd': [
            {'n': 'd', 'nm': 'dash', 'v': _static(2)},
          ],
          ..._stroke(),
        },
      ]),
    ]);
  }, (r) => r.keysReordered),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('fix makes lottie load', () {
    for (final c in _cases) {
      test(c.name, () {
        expect(
          () => _load(_json(c.doc())),
          throwsA(anything),
          reason: 'the raw file should not load',
        );

        final doc = _json(c.doc());
        final result = fix(doc);

        expect(c.count(result.sanitize), greaterThan(0));
        expect(result.sanitize.changed, isTrue);
        _load(doc);
        expect(fix(doc).changed, isFalse, reason: 'idempotent');
      });
    }
  });

  group('sanitizeCrashingLayers', () {
    test('renumbers a layer index that is not whole, keeping links to it', () {
      final doc = _json(
        _doc([
          _shapeLayer([_rect()], extra: {'ind': 1.5}),
          _shapeLayer([_rect()], ind: 2, extra: {'parent': 1.5}),
          _shapeLayer([_rect()], ind: 7, extra: {'parent': 2.5}),
        ]),
      );

      final result = sanitizeCrashingLayers(doc);

      final layers = (doc['layers'] as List).cast<Map>();
      expect(layers[0]['ind'], 8); // past every whole index in the list
      expect(layers[1]['parent'], 8); // still its parent
      // No layer is 2.5, so this one had no parent to keep.
      expect(layers[2].containsKey('parent'), isFalse);
      expect(result.mistypedValuesFixed, 3);
    });

    test('makes a layer type lottie can\'t read a null layer that keeps '
        'its children', () async {
      final doc = _json(
        _doc([
          // The square is drawn by the child, moved by the parent.
          {
            'ty': -1,
            'ind': 1,
            'ip': 0,
            'op': 30,
            'st': 0,
            'ks': _transform(position: const [70, 70, 0]),
          },
          _shapeLayer(
            [_rect()],
            ind: 2,
            transform: _transform(position: const [0, 0, 0]),
            extra: {'parent': 1},
          ),
        ]),
      );

      fix(doc);

      expect((doc['layers'] as List).first, containsPair('ty', 3));
      final pixels = await _render(doc);
      expect(_pixel(pixels, 70, 70), [255, 0, 0, 255]);
      expect(_pixel(pixels, 5, 5), [0, 0, 0, 0]);
    });

    test('reads null in a list of numbers as 0, as lottie-web does', () {
      final doc = _json(
        _doc([
          _withTransform({
            'p': _static([50, null, 0]),
            'a': _static([0, true, 0]),
          }),
        ]),
      );

      sanitizeCrashingLayers(doc);

      final ks = ((doc['layers'] as List).single as Map)['ks'] as Map;
      expect(ks['p'], _static([50, 0, 0]));
      expect(ks['a'], _static([0, 1, 0]));
    });

    test('rounds a quantity and drops a code that is not whole', () {
      final doc = _json(
        _doc([
          _shapeLayer(
            [
              {
                'ty': 'el',
                'd': 2.5,
                'p': _static([0, 0]),
                's': _static([10, 10]),
              },
            ],
            extra: {'bm': 1.5},
          ),
          _textLayer(document: {'tr': 12.5}),
        ]),
      );

      sanitizeCrashingLayers(doc);

      final layers = (doc['layers'] as List).cast<Map>();
      expect(layers[0].containsKey('bm'), isFalse); // normal
      final ellipse =
          ((layers[0]['shapes'] as List).first['it'] as List).first as Map;
      expect(ellipse.containsKey('d'), isFalse); // the default direction
      final document =
          (((layers[1]['t'] as Map)['d'] as Map)['k'] as List).single['s']
              as Map;
      expect(document['tr'], 13);
    });

    test('gives a legacy keyframe with no value the one the previous ends '
        'on', () {
      final doc = _json(
        _doc([
          _withTransform({
            'r': _keyframed([
              {
                't': 0,
                's': [0],
                'e': [90],
              },
              {
                't': 10,
                'e': [0],
              },
              {'t': 20},
            ]),
          }),
        ]),
      );

      final result = sanitizeCrashingLayers(doc);

      final r = ((doc['layers'] as List).single as Map)['ks']['r'] as Map;
      expect(r['k'], [
        {
          't': 0,
          's': [0],
          'e': [90],
        },
        {
          't': 10,
          'e': [0],
          's': [90],
        },
        {'t': 20}, // only ends the one before it
      ]);
      expect(result.keyframesWithoutStartValueFixed, 1);
      _load(doc);
    });

    test('drops a keyframe with no value to take', () {
      final doc = _json(
        _doc([
          _withTransform({
            'r': _keyframed([
              {
                't': 0,
                's': [0],
              },
              {'t': 10},
              {
                't': 20,
                's': [90],
              },
            ]),
          }),
        ]),
      );

      sanitizeCrashingLayers(doc);

      final r = ((doc['layers'] as List).single as Map)['ks']['r'] as Map;
      expect((r['k'] as List).map((k) => k['t']), [0, 20]);
    });

    test('lists a property with no value by where it was', () {
      final doc = _json(
        _doc([
          _shapeLayer(
            [_rect()],
            fill: {..._fill(), 'o': _keyframed(<dynamic>[])},
          ),
        ]),
      );

      final result = sanitizeCrashingLayers(doc);

      expect(result.propertiesWithEmptyKeyframes, [
        'ty=4 nm=layer 1: shapes[0].it[1].o',
      ]);
    });

    test('removes a slot with no value, so properties keep their own', () {
      final doc = _json(
        _doc(
          [
            _withTransform({
              'o': {'a': 0, 'k': 50, 'sid': 'opacity'},
            }),
          ],
          extra: {
            'slots': {
              'opacity': {
                'p': {'a': 1, 'k': <dynamic>[]},
              },
            },
          },
        ),
      );

      final result = sanitizeCrashingLayers(doc);

      expect(doc['slots'], isEmpty);
      expect(result.propertiesWithEmptyKeyframes, ['slots: opacity.p']);
      final o = ((doc['layers'] as List).single as Map)['ks']['o'] as Map;
      expect(o['k'], 50);
      _load(doc);
    });

    test('keeps a slotted property with no value of its own', () {
      final doc = _json(
        _doc(
          [
            _withTransform({
              'o': {'a': 0, 'sid': 'opacity'},
            }),
          ],
          extra: {
            'slots': {
              'opacity': {'p': _static(50)},
            },
          },
        ),
      );

      expect(() => _load(_json(doc)), throwsA(anything));

      final result = sanitizeCrashingLayers(doc);

      // lottie parses the layers before it knows the slots after them.
      expect(result.keysReordered, 1);
      expect(doc.keys.first, 'slots');
      _load(doc);
    });

    test('leaves slots after the layers when every property has a value', () {
      final doc = _json(
        _doc(
          [
            _withTransform({
              'o': {'a': 0, 'k': 100, 'sid': 'opacity'},
            }),
          ],
          extra: {
            'slots': {
              'opacity': {'p': _static(50)},
            },
          },
        ),
      );

      expect(sanitizeCrashingLayers(doc).changed, isFalse);
      expect(doc.keys.last, 'slots');
      _load(doc);
    });

    test('keeps a slot holding an animated path as it is', () {
      final doc = _json(
        _doc(
          [
            _shapeLayer([
              {
                'ty': 'sh',
                'ks': {'a': 0, 'k': _path(), 'sid': 'outline'},
              },
            ]),
          ],
          extra: {
            'slots': {
              'outline': {
                'p': _keyframed([
                  {
                    't': 0,
                    's': [_path()],
                  },
                  {
                    't': 10,
                    's': [
                      _path(
                        vertices: [
                          [0, 0],
                          [20, 0],
                          [20, 20],
                        ],
                      ),
                    ],
                  },
                ]),
              },
            },
          },
        ),
      );
      final before = jsonEncode(doc);

      expect(sanitizeCrashingLayers(doc).changed, isFalse);
      expect(jsonEncode(doc), before);
      _load(doc);
    });

    test('diagnose reports what it would fix', () {
      final raw = jsonEncode(
        _doc([
          _shapeLayer([_rect()], extra: {'hd': 1}),
        ]),
      );

      final report = diagnose(raw, jsonDecode(raw) as Map<String, dynamic>);

      expect(report.sanitize.mistypedValuesFixed, 1);
      expect(report.hasIssues, isTrue);
    });

    test('keeps a dash offset with no length, which lottie can do without', () {
      final doc = _json(
        _doc([
          _shapeLayer([
            _rect(),
            _stroke(
              dashes: [
                {'n': 'd', 'v': _static(4)},
                {'n': 'o'},
              ],
            ),
          ]),
        ]),
      );

      final result = sanitizeCrashingLayers(doc);

      expect(result.changed, isFalse);
      _load(doc);
    });

    test('groups each run of loose glyph shapes, a path with its fill', () {
      final doc = _json(
        _doc(
          [_textLayer()],
          extra: {
            'fonts': _fonts,
            'chars': [
              {
                'ch': 'H',
                'size': 12,
                'style': 'Regular',
                'w': 50,
                'fFamily': 'Arial',
                'data': {
                  'shapes': [
                    {'ty': 'sh', 'ks': _static(_path())},
                    _fill(),
                    {
                      'ty': 'gr',
                      'it': [
                        {'ty': 'sh', 'ks': _static(_path())},
                      ],
                    },
                    {'ty': 'sh', 'ks': _static(_path())},
                  ],
                },
              },
            ],
          },
        ),
      );

      final result = sanitizeCrashingLayers(doc);

      final shapes =
          ((doc['chars'] as List).single['data'] as Map)['shapes'] as List;
      expect(shapes.map((s) => s['ty']), ['gr', 'gr', 'gr']);
      expect((shapes[0]['it'] as List).map((s) => s['ty']), ['sh', 'fl']);
      expect((shapes[2]['it'] as List).map((s) => s['ty']), ['sh']);
      expect(result.glyphShapesGrouped, 3);
    });

    test('leaves a well-formed file alone, whatever its key order', () {
      // Bodymovin writes a path's index and a direction before `ty`;
      // `lottie` reads the one and never uses the other.
      final doc = _json(
        _doc([
          _shapeLayer([
            {'ind': 0, 'ty': 'sh', 'ks': _static(_path())},
            {
              'd': 1,
              'ty': 'el',
              'p': _static([0, 0]),
              's': _static([10, 10]),
            },
          ]),
        ]),
      );
      final before = jsonEncode(doc);

      final result = sanitizeCrashingLayers(doc);

      expect(result.changed, isFalse);
      expect(jsonEncode(doc), before);
    });
  });

  group('key order', () {
    /// [node] with every object's keys sorted by [compare].
    dynamic sorted(dynamic node, int Function(String, String) compare) {
      if (node is Map) {
        final keys = node.keys.cast<String>().toList()..sort(compare);
        return <String, dynamic>{
          for (final key in keys) key: sorted(node[key], compare),
        };
      }
      if (node is List) return [for (final e in node) sorted(e, compare)];
      return node;
    }

    final square = _doc([
      _shapeLayer([_rect(size: 40)]),
    ]);

    for (final (name, compare) in [
      ('sorted', (String a, String b) => a.compareTo(b)),
      // PostgreSQL jsonb: shorter keys first.
      (
        'stored as jsonb',
        (String a, String b) => a.length != b.length
            ? a.length.compareTo(b.length)
            : a.compareTo(b),
      ),
    ]) {
      test('a file whose keys were $name draws again', () async {
        final doc = sorted(square, compare) as Map<String, dynamic>;
        final raw = await _render(doc);
        expect(_pixel(raw, 50, 50), [0, 0, 0, 0], reason: 'draws nothing');

        final result = fix(doc);

        expect(result.sanitize.keysReordered, greaterThan(0));
        expect(_pixel(await _render(doc), 50, 50), [255, 0, 0, 255]);
        expect(await _render(doc), await _render(_json(square)));
      });
    }

    test('fixupLottieDecoder draws a sorted file', () async {
      final doc = sorted(square, (a, b) => a.compareTo(b));
      final composition = await LottieComposition.fromBytes(
        utf8.encode(jsonEncode(doc)),
        decoder: fixupLottieDecoder,
      );
      final recorder = PictureRecorder();
      LottieDrawable(composition)
          .draw(Canvas(recorder), const Rect.fromLTWH(0, 0, 100, 100));
      final image = await recorder.endRecording().toImage(100, 100);
      final pixels = (await image.toByteData(format: ImageByteFormat.rawRgba))!
          .buffer
          .asUint8List();

      expect(_pixel(pixels, 50, 50), [255, 0, 0, 255]);
    });

    test('a gradient reads its colors with its stop count', () async {
      Map<String, dynamic> gradient({required bool colorsFirst}) {
        // Red to blue, fading in from transparent on the left.
        final colors = _static([0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 1]);
        return _doc([
          _shapeLayer(
            [_rect(size: 100)],
            transform: _transform(position: const [50, 50, 0]),
            fill: {
              'ty': 'gf',
              'o': _static(100),
              's': _static([-50, 0]),
              'e': _static([50, 0]),
              't': 1,
              'g': colorsFirst ? {'k': colors, 'p': 2} : {'p': 2, 'k': colors},
            },
          ),
        ]);
      }

      final expected = await _render(_json(gradient(colorsFirst: false)));
      final doc = _json(gradient(colorsFirst: true));
      expect(await _render(doc), isNot(expected));

      final result = fix(doc);

      expect(result.sanitize.keysReordered, 1);
      expect(await _render(doc), expected);
      expect(_pixel(expected, 2, 50)[3], lessThan(32)); // faded out
    });

    test('a Gaussian Blur is read once its type is', () async {
      Map<String, dynamic> blurred({required bool valuesFirst}) {
        final values = [
          {'ty': 0, 'nm': 'Blurriness', 'v': _static(20)},
        ];
        return _doc([
          _shapeLayer(
            [_rect(size: 40)],
            extra: {
              'ef': [
                if (valuesFirst)
                  {'ef': values, 'ty': 29, 'nm': 'Gaussian Blur'}
                else
                  {'ty': 29, 'nm': 'Gaussian Blur', 'ef': values},
              ],
            },
          ),
        ]);
      }

      final expected = await _render(_json(blurred(valuesFirst: false)));
      final doc = _json(blurred(valuesFirst: true));
      expect(await _render(doc), isNot(expected));

      final result = fix(doc);

      expect(result.sanitize.keysReordered, 1);
      expect(await _render(doc), expected);
    });

    test('a drop shadow tells its values apart by name', () async {
      Map<String, dynamic> shadowed({required bool valueFirst}) {
        Map<String, dynamic> value(String name, Object v) => valueFirst
            ? {'v': _static(v), 'nm': name}
            : {'nm': name, 'v': _static(v)};
        return _doc([
          _shapeLayer(
            [_rect()],
            transform: _transform(position: const [40, 40, 0]),
            extra: {
              'ef': [
                {
                  'ty': 25,
                  'nm': 'Drop Shadow',
                  'ef': [
                    value('Shadow Color', [0, 0, 1, 1]),
                    value('Opacity', 255),
                    value('Direction', 135),
                    value('Distance', 20),
                    value('Softness', 0),
                  ],
                },
              ],
            },
          ),
        ]);
      }

      final expected = await _render(_json(shadowed(valueFirst: false)));
      final doc = _json(shadowed(valueFirst: true));
      expect(await _render(doc), isNot(expected));

      final result = fix(doc);

      expect(result.sanitize.keysReordered, 5);
      expect(await _render(doc), expected);
    });
  });
}

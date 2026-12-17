import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:lottie_fixup/lottie_fixup.dart';

Map<String, dynamic> _static(Object value) => {'a': 0, 'k': value};

Map<String, dynamic> _transform() => {
  'o': _static(100),
  'r': _static(0),
  'p': _static([50, 50, 0]),
  'a': _static([0, 0, 0]),
  's': _static([100, 100, 100]),
};

Map<String, dynamic> _rect() => {
  'ty': 'rc',
  'p': _static([0, 0]),
  's': _static([20, 20]),
  'r': _static(0),
};

Map<String, dynamic> _fill() => {
  'ty': 'fl',
  'c': _static([1, 0, 0, 1]),
  'o': _static(100),
};

Map<String, dynamic> _path({List? i, List? o, bool withV = true}) => {
  'c': true,
  if (withV)
    'v': [
      [0, 0],
      [20, 0],
      [20, 20],
    ],
  'i': ?i,
  'o': ?o,
};

List _zeros(int n) => [
  for (var j = 0; j < n; j++) [0, 0],
];

/// A shape layer drawing [items] (then a red fill) inside one group.
Map<String, dynamic> _shapeLayer(
  List items, {
  int? ind = 1,
  Map<String, dynamic> extra = const {},
}) => {
  'ty': 4,
  'ind': ?ind,
  'nm': 'layer $ind',
  'ip': 0,
  'op': 30,
  'st': 0,
  'ks': _transform(),
  'shapes': [
    {
      'ty': 'gr',
      'it': [
        ...items,
        _fill(),
        {'ty': 'tr', ..._transform()},
      ],
    },
  ],
  ...extra,
};

Map<String, dynamic> _doc(List layers, {List assets = const []}) => {
  'v': '5.7.0',
  'fr': 30,
  'ip': 0,
  'op': 30,
  'w': 100,
  'h': 100,
  // Copied: sanitizing removes entries in place.
  'layers': [...layers],
  'assets': [...assets],
};

Map<String, dynamic> _precompLayer(String refId, {int ind = 1}) => {
  'ty': 0,
  'ind': ind,
  'refId': refId,
  'w': 100,
  'h': 100,
  'ip': 0,
  'op': 30,
  'st': 0,
  'ks': _transform(),
};

Map<String, dynamic> _gradient(int points, Object colors) => {
  'ty': 'gf',
  'o': _static(100),
  's': _static([0, 0]),
  'e': _static([20, 0]),
  't': 1,
  'g': {'p': points, 'k': colors},
};

/// Parses [doc] with `lottie` and draws it across its timeline.
void _load(Map<String, dynamic> doc) {
  final composition = LottieComposition.parseJsonBytes(
    utf8.encode(jsonEncode(doc)),
  );
  final drawable = LottieDrawable(composition);
  for (final progress in [0.0, 0.25, 0.5, 0.99]) {
    drawable.setProgress(progress);
    drawable.draw(
      Canvas(PictureRecorder()),
      const Rect.fromLTWH(0, 0, 100, 100),
    );
  }
}

/// A document `lottie` can't load as-is, and the [SanitizeResult] count
/// that `fix` must report for it.
class _Case {
  const _Case(
    this.name,
    this.doc,
    this.count, {
    this.expected = 1,
    this.hangsRaw = false,
  });

  final String name;
  final Map<String, dynamic> Function() doc;
  final int Function(SanitizeResult) count;

  /// What [count] must be after `fix`.
  final int expected;

  /// Whether `lottie` hangs on the raw file instead of throwing, so it can't
  /// be loaded in a test.
  final bool hangsRaw;
}

int _removed(SanitizeResult r) => r.malformedShapeContentRemoved;
int _patched(SanitizeResult r) => r.shapeContentFieldsPatched;

final _cases = <_Case>[
  // Shape content missing a field lottie has no fallback for.
  _Case('rectangle without size', () {
    return _doc([
      _shapeLayer([_rect()..remove('s')]),
    ]);
  }, _removed),
  _Case('rectangle without position', () {
    return _doc([
      _shapeLayer([_rect()..remove('p')]),
    ]);
  }, _removed),
  _Case('path without shape', () {
    return _doc([
      _shapeLayer([
        {'ty': 'sh'},
      ]),
    ]);
  }, _removed),
  _Case('ellipse without position', () {
    return _doc([
      _shapeLayer([
        {
          'ty': 'el',
          's': _static([10, 10]),
        },
      ]),
    ]);
  }, _removed),
  _Case('star without inner radius', () {
    return _doc([
      _shapeLayer([
        {
          'ty': 'sr',
          'sy': 1,
          'pt': _static(5),
          'p': _static([0, 0]),
          'r': _static(0),
          'or': _static(10),
          'os': _static(0),
          'is': _static(0),
        },
      ]),
    ]);
  }, _removed),
  _Case('polygon without outer radius', () {
    return _doc([
      _shapeLayer([
        {
          'ty': 'sr',
          'sy': 2,
          'pt': _static(5),
          'p': _static([0, 0]),
          'r': _static(0),
          'os': _static(0),
        },
      ]),
    ]);
  }, _removed),
  _Case('round corners without radius', () {
    return _doc([
      _shapeLayer([
        _rect(),
        {'ty': 'rd'},
      ]),
    ]);
  }, _removed),
  _Case('trim paths without start', () {
    return _doc([
      _shapeLayer([
        _rect(),
        {'ty': 'tm', 'e': _static(50), 'o': _static(0)},
      ]),
    ]);
  }, _removed),
  _Case('repeater without copies', () {
    return _doc([
      _shapeLayer([
        _rect(),
        {
          'ty': 'rp',
          'o': _static(0),
          'tr': {..._transform(), 'so': _static(100), 'eo': _static(100)},
        },
      ]),
    ]);
  }, _removed),
  _Case('merge paths without mode', () {
    return _doc([
      _shapeLayer([
        _rect(),
        _rect(),
        {'ty': 'mm'},
      ]),
    ]);
  }, _removed),
  _Case('fill without color', () {
    return _doc([
      _shapeLayer([
        _rect(),
        {'ty': 'fl', 'o': _static(100)},
      ]),
    ]);
  }, _removed),
  _Case('shape entry that is not an object', () {
    return _doc([
      _shapeLayer([_rect(), 5]),
    ]);
  }, _removed),
  _Case('shape entry with a null type', () {
    return _doc([
      _shapeLayer([
        _rect(),
        {'ty': null},
      ]),
    ]);
  }, _removed),
  _Case('shape entry with no type', () {
    return _doc([
      _shapeLayer([
        _rect(),
        {'nm': 'untyped'},
      ]),
    ]);
  }, _removed),
  _Case('path whose shape has no vertices', () {
    return _doc([
      _shapeLayer([
        {
          'ty': 'sh',
          'ks': _static(_path(i: const [], o: const [], withV: false)),
        },
      ]),
    ]);
  }, _removed),
  _Case('gradient too short for one color stop', () {
    return _doc([
      _shapeLayer([
        _rect(),
        _gradient(1, _static([0, 1, 0])),
      ]),
    ]);
  }, _removed),

  // Shape content missing a field with a neutral default.
  _Case('rectangle without roundness', () {
    return _doc([
      _shapeLayer([_rect()..remove('r')]),
    ]);
  }, _patched),
  _Case('rectangle with a null roundness', () {
    return _doc([
      _shapeLayer([_rect()..['r'] = null]),
    ]);
  }, _patched),
  _Case(
    'polygon without rotation or outer roundness',
    () {
      return _doc([
        _shapeLayer([
          {
            'ty': 'sr',
            'sy': 2,
            'pt': _static(5),
            'p': _static([0, 0]),
            'or': _static(10),
          },
        ]),
      ]);
    },
    _patched,
    expected: 2,
  ),
  _Case('trim paths without offset', () {
    return _doc([
      _shapeLayer([
        _rect(),
        {'ty': 'tm', 's': _static(0), 'e': _static(50)},
      ]),
    ]);
  }, _patched),
  _Case('trim paths with an unknown mode', () {
    return _doc([
      _shapeLayer([
        _rect(),
        {
          'ty': 'tm',
          's': _static(0),
          'e': _static(50),
          'o': _static(0),
          'm': 9,
        },
      ]),
    ]);
  }, _patched),
  _Case(
    'repeater transform without start/end opacity',
    () {
      return _doc([
        _shapeLayer([
          _rect(),
          {'ty': 'rp', 'c': _static(3), 'tr': _transform()},
        ]),
      ]);
    },
    _patched,
    expected: 3,
  ),

  // Paths.
  _Case('path with a short in-tangent list', () {
    return _doc([
      _shapeLayer([
        {'ty': 'sh', 'ks': _static(_path(i: _zeros(1), o: _zeros(3)))},
      ]),
    ]);
  }, (r) => r.shapePathsRepaired),
  _Case('path without tangents', () {
    return _doc([
      _shapeLayer([
        {'ty': 'sh', 'ks': _static(_path())},
      ]),
    ]);
  }, (r) => r.shapePathsRepaired),
  _Case('animated path with a short tangent list', () {
    return _doc([
      _shapeLayer([
        {
          'ty': 'sh',
          'ks': {
            'a': 1,
            'k': [
              {
                't': 0,
                's': [_path(i: _zeros(1), o: _zeros(3))],
              },
              {
                't': 10,
                's': [_path(i: _zeros(3), o: _zeros(3))],
              },
            ],
          },
        },
      ]),
    ]);
  }, (r) => r.shapePathsRepaired),
  _Case('mask path with a short tangent list', () {
    return _doc([
      _shapeLayer(
        [_rect()],
        extra: {
          'hasMask': true,
          'masksProperties': [
            {
              'mode': 'a',
              'pt': _static(_path(i: _zeros(1), o: _zeros(3))),
              'o': _static(100),
            },
          ],
        },
      ),
    ]);
  }, (r) => r.shapePathsRepaired),
  _Case('mask path without vertices', () {
    return _doc([
      _shapeLayer(
        [_rect()],
        extra: {
          'hasMask': true,
          'masksProperties': [
            {
              'mode': 'a',
              'pt': _static(_path(i: const [], o: const [], withV: false)),
              'o': _static(100),
            },
          ],
        },
      ),
    ]);
  }, (r) => r.maskEntriesRemoved),

  // Gradients.
  _Case('gradient asking for more stops than it has', () {
    return _doc([
      _shapeLayer([
        _rect(),
        _gradient(3, _static([0, 1, 0, 0, 1, 0, 0, 1])),
      ]),
    ]);
  }, (r) => r.gradientColorCountsFixed),
  _Case('gradient asking for no stops', () {
    return _doc([
      _shapeLayer([
        _rect(),
        _gradient(0, _static([0, 1, 0, 0, 1, 0, 0, 1])),
      ]),
    ]);
  }, (r) => r.gradientColorCountsFixed),
  _Case('animated gradient asking for more stops than it has', () {
    return _doc([
      _shapeLayer([
        _rect(),
        _gradient(3, {
          'a': 1,
          'k': [
            {
              't': 0,
              's': [0, 1, 0, 0, 1, 0, 0, 1],
            },
            {
              't': 10,
              's': [0, 0, 0, 1, 1, 1, 0, 0],
            },
          ],
        }),
      ]),
    ]);
  }, (r) => r.gradientColorCountsFixed),

  // Separated-dimensions positions.
  _Case('layer position with x but no y', () {
    return _doc([
      _shapeLayer(
        [_rect()],
        extra: {
          'ks': {
            ..._transform(),
            'p': {'s': true, 'x': _static(10)},
          },
        },
      ),
    ]);
  }, (r) => r.splitPositionsFixed),
  _Case('layer position with neither a value nor an axis', () {
    return _doc([
      _shapeLayer(
        [_rect()],
        extra: {
          'ks': {
            ..._transform(),
            'p': {'s': true},
          },
        },
      ),
    ]);
  }, (r) => r.splitPositionsFixed),
  _Case('ellipse position with x but no y', () {
    return _doc([
      _shapeLayer([
        {
          'ty': 'el',
          'p': {'s': true, 'x': _static(0)},
          's': _static([10, 10]),
        },
      ]),
    ]);
  }, (r) => r.splitPositionsFixed),

  // Text layers.
  _Case('text layer whose document data has no keyframes', () {
    return _doc([
      {
        'ty': 5,
        'ind': 1,
        'ip': 0,
        'op': 30,
        'st': 0,
        'ks': _transform(),
        't': {
          'd': {'k': <dynamic>[]},
          'a': <dynamic>[],
        },
      },
    ]);
  }, (r) => r.textLayersMissingDataRemoved),
  _Case('text layer whose document data has no k', () {
    return _doc([
      {
        'ty': 5,
        'ind': 1,
        'ip': 0,
        'op': 30,
        'st': 0,
        'ks': _transform(),
        't': {'d': <String, dynamic>{}, 'a': <dynamic>[]},
      },
    ]);
  }, (r) => r.textLayersMissingDataRemoved),

  // Values and versions.
  _Case('position written as strings', () {
    return _doc([
      _shapeLayer(
        [_rect()],
        extra: {
          'ks': {
            ..._transform(),
            'p': _static(['50', '50', 0]),
          },
        },
      ),
    ]);
  }, (r) => r.numericStringValuesFixed),
  _Case('opacity written as a string', () {
    return _doc([
      _shapeLayer(
        [_rect()],
        extra: {
          'ks': {..._transform(), 'o': _static('100')},
        },
      ),
    ]);
  }, (r) => r.numericStringValuesFixed),
  _Case(
    'two-part version',
    () => _doc([
      _shapeLayer([_rect()]),
    ])..['v'] = '5.7',
    (r) => r.malformedVersionFixed,
  ),
  _Case(
    'version that is not a version',
    () => _doc([
      _shapeLayer([_rect()]),
    ])..['v'] = 'bodymovin',
    (r) => r.malformedVersionFixed,
  ),

  // Loops.
  _Case(
    'precomp containing itself',
    () => _doc(
      [_precompLayer('comp')],
      assets: [
        {
          'id': 'comp',
          'layers': [
            _shapeLayer([_rect()], ind: 1),
            _precompLayer('comp', ind: 2),
          ],
        },
      ],
    ),
    (r) => r.precompCycleLayersRemoved,
  ),
  _Case(
    'two precomps containing each other',
    () => _doc(
      [_precompLayer('a')],
      assets: [
        {
          'id': 'a',
          'layers': [_precompLayer('b')],
        },
        {
          'id': 'b',
          'layers': [
            _shapeLayer([_rect()], ind: 1),
            _precompLayer('a', ind: 2),
          ],
        },
      ],
    ),
    (r) => r.precompCycleLayersRemoved,
  ),
  _Case(
    'layer parented to itself',
    () => _doc([
      _shapeLayer([_rect()], extra: {'parent': 1}),
    ]),
    (r) => r.parentCyclesBroken,
    hangsRaw: true,
  ),
  _Case(
    'layer with no index parented to index 0',
    () => _doc([
      _shapeLayer([_rect()], ind: null, extra: {'parent': 0}),
    ]),
    (r) => r.parentCyclesBroken,
    hangsRaw: true,
  ),
  _Case(
    'two layers parented to each other',
    () => _doc([
      _shapeLayer([_rect()], ind: 1, extra: {'parent': 2}),
      _shapeLayer([_rect()], ind: 2, extra: {'parent': 1}),
    ]),
    (r) => r.parentCyclesBroken,
    hangsRaw: true,
  ),
  // lottie-flutter issue #471: a move float32 can't tell apart.
  _Case(
    'layer moving less than float32 can tell',
    () => _doc([
      _shapeLayer(
        [_rect()],
        extra: {
          'ks': {
            ..._transform(),
            'p': _move([10, 20], [10.00000001, 20]),
          },
        },
      ),
    ]),
    (r) => r.tooSmallMovesSnapped,
  ),
  _Case(
    'layer far from the origin moving less than float32 can tell',
    () => _doc([
      _shapeLayer(
        [_rect()],
        extra: {
          'ks': {
            ..._transform(),
            'p': _move([1000, 20, 0], [1000.00001, 20, 0]),
          },
        },
      ),
    ]),
    (r) => r.tooSmallMovesSnapped,
  ),
  _Case(
    'polystar moving less than float32 can tell',
    () => _doc([
      _shapeLayer([
        {
          'ty': 'sr',
          'sy': 2,
          'pt': _static(5),
          'p': _move([10, 20], [10.00000001, 20]),
          'r': _static(0),
          'or': _static(10),
          'os': _static(0),
        },
      ]),
    ]),
    (r) => r.tooSmallMovesSnapped,
  ),
  _Case(
    'rounded polygon with a zero radius',
    () => _doc([
      _shapeLayer([_polygon(_static(0))]),
    ]),
    (r) => r.zeroRadiusPolygonsFixed,
  ),
  _Case(
    'rounded polygon growing from a zero radius',
    () => _doc([
      _shapeLayer([
        _polygon({
          'a': 1,
          'k': [
            {
              't': 0,
              's': [0],
            },
            {
              't': 20,
              's': [40],
            },
          ],
        }),
      ]),
    ]),
    (r) => r.zeroRadiusPolygonsFixed,
  ),
];

/// A position moving from [from] to [to] over the layer's first second.
Map<String, dynamic> _move(List<num> from, List<num> to) => {
  'a': 1,
  'k': [
    {
      't': 0,
      's': from,
      'o': {'x': 0.33, 'y': 0.33},
      'i': {'x': 0.67, 'y': 0.67},
    },
    {'t': 30, 's': to},
  ],
};

/// A polygon with rounded corners and the outer radius [radius].
Map<String, dynamic> _polygon(
  Map<String, dynamic> radius, {
  num roundness = 50,
}) => {
  'ty': 'sr',
  'sy': 2,
  'pt': _static(5),
  'p': _static([0, 0]),
  'r': _static(0),
  'or': radius,
  'os': _static(roundness),
};

void main() {
  group('fix makes lottie load', () {
    for (final c in _cases) {
      test(c.name, () {
        if (!c.hangsRaw) {
          expect(
            () => _load(c.doc()),
            throwsA(anything),
            reason: 'the raw file should not load',
          );
        }

        final doc = c.doc();
        final result = fix(doc);

        expect(c.count(result.sanitize), c.expected);
        expect(result.sanitize.changed, isTrue);
        _load(doc);
        expect(fix(doc).sanitize.changed, isFalse, reason: 'idempotent');
      });
    }
  });

  group('sanitizeCrashingLayers', () {
    test('fills in neutral defaults with their After Effects values', () {
      final rect = _rect()..remove('r');
      final repeater = {'ty': 'rp', 'c': _static(3), 'tr': _transform()};
      final trim = {'ty': 'tm', 's': _static(0), 'e': _static(50), 'm': 9};
      final doc = _doc([
        _shapeLayer([rect, repeater, trim]),
      ]);

      final result = sanitizeCrashingLayers(doc);

      expect(result.shapeContentFieldsPatched, 6);
      expect(rect['r'], {'a': 0, 'k': 0});
      expect(repeater['o'], {'a': 0, 'k': 0});
      expect((repeater['tr'] as Map)['so'], {'a': 0, 'k': 100});
      expect((repeater['tr'] as Map)['eo'], {'a': 0, 'k': 100});
      expect(trim['o'], {'a': 0, 'k': 0});
      expect(trim.containsKey('m'), isFalse);
    });

    test('leaves a polygon without inner radius/roundness alone', () {
      final polygon = {
        'ty': 'sr',
        'sy': 2,
        'pt': _static(5),
        'p': _static([0, 0]),
        'r': _static(0),
        'or': _static(10),
        'os': _static(0),
      };
      final doc = _doc([
        _shapeLayer([polygon]),
      ]);

      final result = sanitizeCrashingLayers(doc);

      expect(result.changed, isFalse);
      expect(polygon.containsKey('ir'), isFalse);
      expect(polygon.containsKey('is'), isFalse);
    });

    test('pads tangent lists with straight segments', () {
      final path = _path(i: _zeros(1));
      final doc = _doc([
        _shapeLayer([
          {'ty': 'sh', 'ks': _static(path)},
        ]),
      ]);

      sanitizeCrashingLayers(doc);

      expect(path['i'], _zeros(3));
      expect(path['o'], _zeros(3));
    });

    test('lowers a gradient stop count to what its colors hold', () {
      final gradient = _gradient(3, _static([0, 1, 0, 0, 1, 0, 0, 1]));
      final doc = _doc([
        _shapeLayer([_rect(), gradient]),
      ]);

      sanitizeCrashingLayers(doc);

      expect((gradient['g'] as Map)['p'], 2);
    });

    test('leaves a gradient whose colors are followed by opacity stops', () {
      final gradient = _gradient(
        2,
        _static([0, 1, 0, 0, 1, 0, 0, 1, 0, 1, 1, 1]),
      );
      final doc = _doc([
        _shapeLayer([_rect(), gradient]),
      ]);

      expect(sanitizeCrashingLayers(doc).changed, isFalse);
    });

    test('fills a missing position axis with 0', () {
      final position = {'s': true, 'y': _static(10)};
      final doc = _doc([
        _shapeLayer(
          [_rect()],
          extra: {
            'ks': {..._transform(), 'p': position},
          },
        ),
      ]);

      sanitizeCrashingLayers(doc);

      expect(position['x'], {'a': 0, 'k': 0});
      expect(position['y'], _static(10));
    });

    test('leaves properties that take their value from a slot', () {
      final doc = _doc([
        _shapeLayer(
          [_rect()],
          extra: {
            'ks': {
              ..._transform(),
              'p': {'sid': 'where'},
            },
          },
        ),
        {
          'ty': 5,
          'ind': 2,
          'ip': 0,
          'op': 30,
          'st': 0,
          'ks': _transform(),
          't': {
            'd': {'sid': 'text'},
            'a': <dynamic>[],
          },
        },
      ]);
      doc['slots'] = {
        'where': {
          'p': _static([10, 10]),
        },
        'text': {
          'p': {
            'k': [
              {
                't': 0,
                's': {
                  't': 'Hi',
                  'f': 'Sans',
                  's': 12,
                  'fc': [0, 0, 0],
                  'j': 0,
                  'tr': 0,
                  'lh': 14,
                },
              },
            ],
          },
        },
      };

      final layers = jsonEncode(doc['layers']);
      final result = sanitizeCrashingLayers(doc);

      // Only moved first, so lottie knows them in its first parse.
      expect(result.keysReordered, 1);
      expect(doc.keys.first, 'slots');
      expect(jsonEncode(doc['layers']), layers);
      _load(doc);
    });

    test('leaves strings that are not numbers', () {
      final doc = _doc([
        _shapeLayer(
          [_rect()],
          extra: {
            'ks': {..._transform(), 'o': _static('NaN')},
          },
        ),
      ]);

      expect(sanitizeCrashingLayers(doc).numericStringValuesFixed, 0);
    });

    test('turns a numeric string in a keyframe into a number', () {
      final rotation = {
        'a': 1,
        'k': [
          {
            't': 0,
            's': ['0'],
          },
          {
            't': 10,
            's': [' 90 '],
          },
        ],
      };
      final doc = _doc([
        _shapeLayer(
          [_rect()],
          extra: {
            'ks': {..._transform(), 'r': rotation},
          },
        ),
      ]);

      expect(sanitizeCrashingLayers(doc).numericStringValuesFixed, 1);
      expect((rotation['k'] as List).map((kf) => (kf as Map)['s']), [
        [0],
        [90],
      ]);
    });

    test('pads a short version and keeps a full one', () {
      final short = _doc(const [])..['v'] = '5.7';
      final number = _doc(const [])..['v'] = 5;
      final full = _doc(const [])..['v'] = '5.12.2';

      sanitizeCrashingLayers(short);
      sanitizeCrashingLayers(number);

      expect(short['v'], '5.7.0');
      expect(number['v'], '5.0.0');
      expect(sanitizeCrashingLayers(full).malformedVersionFixed, 0);
      expect(full['v'], '5.12.2');
    });

    test('removes a version that is not dotted numbers', () {
      final doc = _doc(const [])..['v'] = '5.7.0-beta';

      expect(sanitizeCrashingLayers(doc).malformedVersionFixed, 1);
      expect(doc.containsKey('v'), isFalse);
    });

    test('breaks a parent loop at the link met last', () {
      final first = _shapeLayer([_rect()], ind: 1, extra: {'parent': 2});
      final second = _shapeLayer([_rect()], ind: 2, extra: {'parent': 1});
      final doc = _doc([first, second]);

      sanitizeCrashingLayers(doc);

      expect(first['parent'], 2);
      expect(second.containsKey('parent'), isFalse);
    });

    test('resolves a duplicate index to the first layer, as lottie does', () {
      // The second layer's parent is the first one, not itself.
      final doc = _doc([
        _shapeLayer([_rect()], ind: 1),
        _shapeLayer([_rect()], ind: 1, extra: {'parent': 1}),
      ]);

      expect(sanitizeCrashingLayers(doc).parentCyclesBroken, 0);
    });

    test('leaves a parent chain that ends', () {
      final doc = _doc([
        _shapeLayer([_rect()], ind: 1, extra: {'parent': 2}),
        _shapeLayer([_rect()], ind: 2, extra: {'parent': 3}),
        _shapeLayer([_rect()], ind: 3),
      ]);

      expect(sanitizeCrashingLayers(doc).changed, isFalse);
    });

    test('prunes a precomp left unreachable by breaking a loop', () {
      final doc = _doc(
        [_precompLayer('a')],
        assets: [
          {
            'id': 'a',
            'layers': [
              _shapeLayer([_rect()]),
              _precompLayer('a', ind: 2),
            ],
          },
        ],
      );

      final result = sanitizeCrashingLayers(doc);

      expect(result.precompCycleLayersRemoved, 1);
      final asset = (doc['assets'] as List).single as Map;
      expect(asset['layers'], hasLength(1));
    });

    test('keeps a precomp used twice without a loop', () {
      final doc = _doc(
        [_precompLayer('leaf', ind: 1), _precompLayer('mid', ind: 2)],
        assets: [
          {
            'id': 'mid',
            'layers': [_precompLayer('leaf')],
          },
          {
            'id': 'leaf',
            'layers': [
              _shapeLayer([_rect()]),
            ],
          },
        ],
      );

      expect(sanitizeCrashingLayers(doc).changed, isFalse);
    });

    test('reports composition settings lottie cannot play', () {
      final doc = _doc(const [])
        ..['fr'] = 0
        ..remove('w')
        ..['h'] = 0.5;

      final result = sanitizeCrashingLayers(doc);

      expect(result.compositionSettingsProblems, [
        'fr: frame rate is 0, must be above 0',
        'w: width is missing, must be at least 1',
        'h: height is 0.5, must be at least 1',
      ]);
      expect(result.changed, isFalse);
      expect(doc['fr'], 0);
    });

    test('reports an end frame missing or not after the start', () {
      expect(
        sanitizeCrashingLayers(_doc(const [])..remove('op'))
            .compositionSettingsProblems,
        ['op: end frame is missing, must be after the start frame ip (0)'],
      );
      expect(
        sanitizeCrashingLayers(_doc(const [])..['ip'] = 30)
            .compositionSettingsProblems,
        ['op: end frame is 30, must be after the start frame ip (30)'],
      );
    });

    test('fix and diagnose report, not throw on, a missing end frame', () {
      final doc = _doc([
        _shapeLayer([_rect()]),
      ])..remove('op');
      (doc['layers'] as List).single['ks']['r'] = {
        'a': 0,
        'k': 0,
        'x': 'loopOut()',
      };
      final raw = jsonEncode(doc);

      final result = fix(jsonDecode(raw) as Map<String, dynamic>);
      final report = diagnose(raw, jsonDecode(raw) as Map<String, dynamic>);

      expect(result.sanitize.compositionSettingsProblems, hasLength(1));
      expect(report.sanitize.compositionSettingsProblems, hasLength(1));
    });

    test('a valid document has no composition settings problems', () {
      expect(
        sanitizeCrashingLayers(_doc(const [])).compositionSettingsProblems,
        isEmpty,
      );
    });

    group('moves too small to measure', () {
      Map<String, dynamic> withPosition(Map<String, dynamic> position) => _doc([
        _shapeLayer(
          [_rect()],
          extra: {
            'ks': {..._transform(), 'p': position},
          },
        ),
      ]);
      Map position(Map<String, dynamic> doc) =>
          ((doc['layers'] as List).first as Map)['ks']['p'] as Map;

      test('snap the end onto the start, keeping its z', () {
        final doc = withPosition(_move([10, 20, 5], [10.00000001, 20, 7]));

        expect(sanitizeCrashingLayers(doc).tooSmallMovesSnapped, 1);
        expect((position(doc)['k'] as List)[1]['s'], [10, 20, 7]);
      });

      test("snap a legacy keyframe's own end value", () {
        final move = _move([10, 20], [10.00000001, 20]);
        final first = (move['k'] as List).first as Map<String, dynamic>;
        first['e'] = [10.00000001, 20];
        final doc = withPosition(move);

        expect(sanitizeCrashingLayers(doc).tooSmallMovesSnapped, 1);
        expect((position(doc)['k'] as List).first['e'], [10, 20]);
      });

      test('leave a move float32 can tell apart', () {
        final doc = withPosition(_move([10, 20], [10.001, 20]));

        expect(sanitizeCrashingLayers(doc).changed, isFalse);
      });

      test('leave a tiny move that curves through visible handles', () {
        final move = _move([10, 20], [10.00000001, 20]);
        final first = (move['k'] as List).first as Map<String, dynamic>;
        first['to'] = [5, 5];
        first['ti'] = [-5, 5];
        final doc = withPosition(move);

        expect(sanitizeCrashingLayers(doc).changed, isFalse);
        _load(doc);
      });

      test('leave a hold, equal ends and separated dimensions', () {
        final hold = _move([10, 20], [10.00000001, 20]);
        ((hold['k'] as List).first as Map)['h'] = 1;
        final separated = {
          's': true,
          'x': _move([10], [10.00000001]),
          'y': _static(20),
        };
        for (final p in [
          hold,
          _move([10, 20], [10, 20]),
          separated,
        ]) {
          expect(sanitizeCrashingLayers(withPosition(p)).changed, isFalse);
        }
      });
    });

    group('rounded polygons with a zero radius', () {
      Map polygonOf(Map<String, dynamic> doc) =>
          ((((doc['layers'] as List).first as Map)['shapes'] as List).first
                  as Map)['it'][0]
              as Map;

      test('lose their roundness when always a point', () {
        final doc = _doc([
          _shapeLayer([_polygon(_static(0))]),
        ]);

        expect(sanitizeCrashingLayers(doc).zeroRadiusPolygonsFixed, 1);
        expect(polygonOf(doc)['os'], {'a': 0, 'k': 0});
        expect(polygonOf(doc)['or'], {'a': 0, 'k': 0});
      });

      test('get a tiny radius at the keyframes where it is 0', () {
        final doc = _doc([
          _shapeLayer([
            _polygon({
              'a': 1,
              'k': [
                {
                  't': 0,
                  's': [0],
                  'e': [40],
                },
                {
                  't': 20,
                  's': [40],
                },
                {
                  't': 25,
                  's': [0],
                },
              ],
            }),
          ]),
        ]);

        expect(sanitizeCrashingLayers(doc).zeroRadiusPolygonsFixed, 1);
        final k = polygonOf(doc)['or']['k'] as List;
        expect(k[0]['s'], [0.0001]);
        expect(k[0]['e'], [40]);
        expect(k[1]['s'], [40]);
        expect(k[2]['s'], [0.0001]);
      });

      test('are left alone without roundness, or as a star', () {
        final star = _polygon(_static(0))
          ..['sy'] = 1
          ..['ir'] = _static(0)
          ..['is'] = _static(0);
        for (final item in [_polygon(_static(0), roundness: 0), star]) {
          final doc = _doc([
            _shapeLayer([item]),
          ]);
          expect(sanitizeCrashingLayers(doc).zeroRadiusPolygonsFixed, 0);
          _load(doc);
        }
      });
    });
  });

  test('diagnose reports composition settings problems as issues', () {
    final doc = _doc([
      _shapeLayer([_rect()]),
    ])..['fr'] = 0;
    final raw = jsonEncode(doc);

    final report = diagnose(raw, jsonDecode(raw) as Map<String, dynamic>);

    expect(report.hasIssues, isTrue);
    expect(report.sanitize.compositionSettingsProblems, hasLength(1));
  });
}

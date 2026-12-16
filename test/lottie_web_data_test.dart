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

/// A rounded square at ([x], [y]), its corners bulging by 8.
Map<String, dynamic> _blob(num x, num y) => {
  'c': true,
  'v': [
    [x, y],
    [x + 20, y],
    [x + 20, y + 20],
    [x, y + 20],
  ],
  'i': [
    [-8, 0],
    [0, -8],
    [8, 0],
    [0, 8],
  ],
  'o': [
    [8, 0],
    [0, 8],
    [-8, 0],
    [0, -8],
  ],
};

Map<String, dynamic> _fill(List<num> color) => {
  'ty': 'fl',
  'c': _static(color),
  'o': _static(100),
};

Map<String, dynamic> _group(List items) => {
  'ty': 'gr',
  'it': [
    ...items,
    {'ty': 'tr', ..._transform()},
  ],
};

Map<String, dynamic> _shapeLayer(
  int ind,
  List items, {
  Map<String, dynamic> extra = const {},
}) => {
  'ty': 4,
  'ind': ind,
  'nm': 'shape $ind',
  'ip': 0,
  'op': 30,
  'st': 0,
  'ks': _transform(),
  'shapes': [_group(items)],
  ...extra,
};

Map<String, dynamic> _precompLayer(int ind, List<num> position) => {
  'ty': 0,
  'ind': ind,
  'nm': 'precomp $ind',
  'refId': 'comp_0',
  'w': 100,
  'h': 100,
  'ip': 0,
  'op': 30,
  'st': 0,
  'ks': _transform(position: position),
};

/// An animation with what lottie-web completes: paths, keyframed paths and
/// masks in shape layers, a precomp used twice, and a glyph.
Map<String, dynamic> _animation({String version = '5.7.4'}) => jsonDecode(
  jsonEncode({
    'v': version,
    'fr': 30,
    'ip': 0,
    'op': 30,
    'w': 100,
    'h': 100,
    'assets': [
      {
        'id': 'comp_0',
        'layers': [
          _shapeLayer(
            1,
            [
              {'ty': 'sh', 'ks': _static(_blob(5, 5))},
              _fill([0, 0, 1, 1]),
            ],
            extra: {
              'hasMask': true,
              'masksProperties': [
                {
                  'mode': 'a',
                  'o': _static(100),
                  'pt': {
                    'a': 1,
                    'k': [
                      {
                        't': 0,
                        's': [_blob(0, 0)],
                        'e': [_blob(10, 0)],
                      },
                      {'t': 30},
                    ],
                  },
                },
              ],
            },
          ),
        ],
      },
    ],
    'layers': [
      _precompLayer(1, [0, 0, 0]),
      _precompLayer(2, [0, 50, 0]),
      _shapeLayer(
        3,
        [
          {'ty': 'sh', 'ks': _static(_blob(60, 10))},
          {
            'ty': 'sh',
            'ks': {
              'a': 1,
              'k': [
                {
                  't': 0,
                  's': [_blob(60, 60)],
                  'o': {'x': 0.3, 'y': 0},
                  'i': {'x': 0.7, 'y': 1},
                },
                {
                  't': 30,
                  's': [_blob(70, 60)],
                },
              ],
            },
          },
          _fill([1, 0, 0, 1]),
        ],
        extra: {
          // No `hasMask`, so lottie-web leaves this mask as it is.
          'masksProperties': [
            {'mode': 'a', 'o': _static(100), 'pt': _static(_blob(50, 0))},
          ],
        },
      ),
    ],
    'fonts': {
      'list': [
        {'fName': 'Sans', 'fFamily': 'Sans', 'fStyle': 'Regular', 'ascent': 75},
      ],
    },
    'chars': [
      {
        'ch': 'o',
        'size': 12,
        'style': 'Regular',
        'w': 50,
        'fFamily': 'Sans',
        'data': {
          'shapes': [
            _group([
              {'ty': 'sh', 'ks': _static(_blob(0, -20))},
            ]),
          ],
        },
      },
    ],
  }),
) as Map<String, dynamic>;

/// What lottie-web's data manager (`completeData`) does to an animation
/// before it plays it, ported as it is, for the parts that change what a
/// page saving the animation again saves.
void _completeLikeLottieWeb(Map<String, dynamic> doc) {
  if (doc['__complete'] == true) return;
  final comps = doc['assets'] as List;
  final handedOut = <List>[];

  List? findCompLayers(Object? id) {
    for (final comp in comps.cast<Map>()) {
      if (comp['id'] != id) continue;
      final layers = comp['layers'] as List;
      if (!handedOut.any((l) => identical(l, layers))) {
        handedOut.add(layers);
        return layers;
      }
      return jsonDecode(jsonEncode(layers)) as List;
    }
    return null;
  }

  void convertPathsToAbsoluteValues(Map path) {
    final v = path['v'] as List;
    final i = path['i'] as List;
    final o = path['o'] as List;
    for (var j = 0; j < i.length; j++) {
      i[j][0] += v[j][0];
      i[j][1] += v[j][1];
      o[j][0] += v[j][0];
      o[j][1] += v[j][1];
    }
  }

  void convertPathProperty(Map property) {
    final k = property['k'];
    if (k is Map && k['i'] != null) {
      convertPathsToAbsoluteValues(k);
    } else {
      for (final keyframe in (k as List).cast<Map>()) {
        if (keyframe['s'] != null) {
          convertPathsToAbsoluteValues((keyframe['s'] as List)[0] as Map);
        }
        if (keyframe['e'] != null) {
          convertPathsToAbsoluteValues((keyframe['e'] as List)[0] as Map);
        }
      }
    }
  }

  void completeShapes(List shapes) {
    for (var n = shapes.length - 1; n >= 0; n--) {
      final item = shapes[n] as Map;
      if (item['ty'] == 'sh') {
        convertPathProperty(item['ks'] as Map);
      } else if (item['ty'] == 'gr') {
        completeShapes(item['it'] as List);
      }
    }
  }

  void completeLayers(List layers) {
    for (final layer in layers.cast<Map>()) {
      if (!layer.containsKey('ks') || layer['completed'] == true) continue;
      layer['completed'] = true;
      if (layer['hasMask'] == true) {
        for (final mask in (layer['masksProperties'] as List).cast<Map>()) {
          convertPathProperty(mask['pt'] as Map);
        }
      }
      if (layer['ty'] == 0) {
        layer['layers'] = findCompLayers(layer['refId']);
        completeLayers(layer['layers'] as List);
      } else if (layer['ty'] == 4) {
        completeShapes(layer['shapes'] as List);
      }
    }
  }

  // checkChars: glyphs of Bodymovin 4.7.99 or later.
  final version = (doc['v'] as String).split('.').map(int.parse).toList();
  final glyphs = version[0] > 4 || (version[0] == 4 && version[1] > 7);
  if (glyphs) {
    for (final char in (doc['chars'] as List).cast<Map>()) {
      final data = char['data'] as Map;
      final shapes = data['shapes'] as List;
      completeShapes(shapes);
      data['ip'] = 0;
      data['op'] = 99999;
      data['st'] = 0;
      data['sr'] = 1;
      data['ks'] = {
        'p': {
          'k': [0, 0],
          'a': 0,
        },
        's': {
          'k': [100, 100],
          'a': 0,
        },
        'a': {
          'k': [0, 0],
          'a': 0,
        },
        'r': {'k': 0, 'a': 0},
        'o': {'k': 100, 'a': 0},
      };
      if (char['t'] == null) {
        shapes.add({'ty': 'no'});
        ((shapes[0] as Map)['it'] as List).add({
          'p': {
            'k': [0, 0],
            'a': 0,
          },
          's': {
            'k': [100, 100],
            'a': 0,
          },
          'a': {
            'k': [0, 0],
            'a': 0,
          },
          'r': {'k': 0, 'a': 0},
          'o': {'k': 100, 'a': 0},
          'sk': {'k': 0, 'a': 0},
          'sa': {'k': 0, 'a': 0},
          'ty': 'tr',
        });
      }
    }
  }
  completeLayers(doc['layers'] as List);
  doc['__complete'] = true;
}

/// [animation] as a page saves it after lottie-web played it.
Map<String, dynamic> _savedFromLottieWeb(Map<String, dynamic> animation) {
  final doc = jsonDecode(jsonEncode(animation)) as Map<String, dynamic>;
  _completeLikeLottieWeb(doc);
  return jsonDecode(jsonEncode(doc)) as Map<String, dynamic>;
}

Map _glyphPath(Map<String, dynamic> doc) {
  final glyph = (doc['chars'] as List).single as Map;
  final group = ((glyph['data'] as Map)['shapes'] as List).first as Map;
  return ((group['it'] as List).first as Map)['ks']['k'] as Map;
}

Future<Uint8List> _render(Map<String, dynamic> doc, double progress) async {
  final drawable = LottieDrawable(
    LottieComposition.parseJsonBytes(utf8.encode(jsonEncode(doc))),
  )..setProgress(progress);
  final recorder = PictureRecorder();
  drawable.draw(Canvas(recorder), const Rect.fromLTWH(0, 0, 100, 100));
  final image = await recorder.endRecording().toImage(100, 100);
  final data = await image.toByteData(format: ImageByteFormat.rawRgba);
  return data!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the animation is one sanitize leaves alone', () {
    expect(sanitizeCrashingLayers(_animation()).changed, isFalse);
  });

  test('restores what lottie-web changed in a file saved after it '
      'played', () {
    final original = _animation();
    final saved = _savedFromLottieWeb(original);
    expect(saved['__complete'], isTrue);
    expect(saved['layers'], isNot(original['layers']));

    final result = sanitizeCrashingLayers(saved);

    // The root's three layers and the precomp's one, then the glyph.
    expect(result.lottieWebLayersRestored, 5);
    expect(saved.containsKey('__complete'), isFalse);
    expect(saved['layers'], original['layers']);
    expect(saved['assets'], original['assets']);
    expect(_glyphPath(saved), _glyphPath(original));
    final glyphShapes =
        ((saved['chars'] as List).single['data'] as Map)['shapes'] as List;
    expect(glyphShapes.map((s) => s['ty']), ['gr']); // lottie-web's 'no' gone

    expect(
      sanitizeCrashingLayers(saved).changed,
      isFalse,
      reason: 'idempotent',
    );
  });

  test('draws it again as it was before lottie-web played it', () async {
    final original = _animation();
    final saved = _savedFromLottieWeb(original);
    for (final progress in [0.0, 0.5]) {
      expect(
        await _render(saved, progress),
        isNot(await _render(original, progress)),
        reason: 'the saved file draws wrong',
      );
    }

    fix(saved);

    for (final progress in [0.0, 0.5]) {
      expect(await _render(saved, progress), await _render(original, progress));
    }
  });

  test('restores a completed layer in a file that lost the document mark', () {
    final original = _animation();
    final saved = _savedFromLottieWeb(original)..remove('__complete');

    final result = sanitizeCrashingLayers(saved);

    expect(result.lottieWebLayersRestored, 4); // no mark, glyphs untouched
    expect(saved['layers'], original['layers']);
    expect(saved['assets'], original['assets']);
  });

  test('leaves the glyphs of a file before Bodymovin 4.7.99, which lottie-web '
      'leaves too', () {
    final original = _animation(version: '4.6.0');
    final saved = _savedFromLottieWeb(original);
    expect(_glyphPath(saved), _glyphPath(original));

    final result = sanitizeCrashingLayers(saved);

    expect(result.lottieWebLayersRestored, 4);
    expect(_glyphPath(saved), _glyphPath(original));
    expect(saved['layers'], original['layers']);
  });

  test('leaves a layer lottie-web did not complete', () {
    final doc = _animation();
    ((doc['layers'] as List)[2] as Map)['completed'] = false;
    final before = jsonEncode(doc);

    expect(sanitizeCrashingLayers(doc).changed, isFalse);
    expect(jsonEncode(doc), before);
  });
}

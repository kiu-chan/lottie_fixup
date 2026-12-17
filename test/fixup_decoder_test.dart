import 'dart:convert';
import 'dart:ui';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:lottie_fixup/lottie_fixup.dart';
import 'package:lottie_fixup/src/fixup_decoder.dart' show decodeFixed;

/// Draws [composition] at [progress] onto a throwaway canvas.
void _drawAt(LottieComposition composition, double progress) {
  final drawable = LottieDrawable(composition)..setProgress(progress);
  drawable.draw(Canvas(PictureRecorder()), const Rect.fromLTWH(0, 0, 200, 200));
}

void main() {
  // lottie loads a dotLottie's images through Flutter's image pipeline.
  TestWidgetsFlutterBinding.ensureInitialized();

  test('fixes a raw, unbaked After Effects export at load time', () async {
    // Simulates a raw Bodymovin export: 1 shape layer using loopOut('cycle')
    // on position (only 2 keyframes for a short cycle) + 1 audio layer
    // with no `ks` — exactly the two real-world issues lottie_fixup handles.
    final raw = jsonEncode({
      'v': '5.5.2',
      'fr': 30,
      'ip': 0,
      'op': 60,
      'w': 200,
      'h': 200,
      'nm': 'raw export',
      'ddd': 0,
      'assets': <dynamic>[],
      'layers': [
        {
          'ddd': 0,
          'ind': 1,
          'ty': 4,
          'nm': 'shape',
          'sr': 1,
          'ks': {
            'o': {'a': 0, 'k': 100},
            'r': {'a': 0, 'k': 0},
            'p': {
              'a': 1,
              'x': "loopOut('cycle')",
              'k': [
                {
                  't': 0,
                  's': [0, 0, 0],
                },
                {
                  't': 30,
                  's': [100, 0, 0],
                },
              ],
            },
            'a': {
              'a': 0,
              'k': [0, 0, 0],
            },
            's': {
              'a': 0,
              'k': [100, 100, 100],
            },
          },
          'ao': 0,
          'shapes': [
            {
              'ty': 'rc',
              'p': {
                'a': 0,
                'k': [0, 0],
              },
              's': {
                'a': 0,
                'k': [50, 50],
              },
              'r': {'a': 0, 'k': 0},
            },
          ],
          'ip': 0,
          'op': 60,
          'st': 0,
          'bm': 0,
        },
        {
          'ddd': 0,
          'ind': 2,
          'ty': 6,
          'nm': 'audio',
          'sr': 1,
          'ip': 0,
          'op': 60,
          'st': 0,
          'bm': 0,
        },
      ],
    });

    final composition = await fixupLottieDecoder(utf8.encode(raw));

    expect(composition, isNotNull);
    // Doesn't throw (the audio layer missing `ks` is no longer there to crash the parser)
    // and no more "doesn't support expressions" warning (loopOut has been baked).
    expect(composition!.warnings, isEmpty);
    expect(composition.layers, hasLength(1)); // audio layer was removed
  });

  test('is a no-op on an already-clean file', () async {
    final raw = jsonEncode({
      'v': '5.5.2',
      'fr': 30,
      'ip': 0,
      'op': 30,
      'w': 200,
      'h': 200,
      'nm': 'clean',
      'ddd': 0,
      'assets': <dynamic>[],
      'layers': [
        {
          'ddd': 0,
          'ind': 1,
          'ty': 4,
          'nm': 'shape',
          'sr': 1,
          'ks': {
            'o': {'a': 0, 'k': 100},
            'r': {'a': 0, 'k': 0},
            'p': {
              'a': 0,
              'k': [0, 0, 0],
            },
            'a': {
              'a': 0,
              'k': [0, 0, 0],
            },
            's': {
              'a': 0,
              'k': [100, 100, 100],
            },
          },
          'ao': 0,
          'shapes': [
            {
              'ty': 'rc',
              'p': {
                'a': 0,
                'k': [0, 0],
              },
              's': {
                'a': 0,
                'k': [50, 50],
              },
              'r': {'a': 0, 'k': 0},
            },
          ],
          'ip': 0,
          'op': 30,
          'st': 0,
          'bm': 0,
        },
      ],
    });

    final composition = await fixupLottieDecoder(utf8.encode(raw));

    expect(composition, isNotNull);
    expect(composition!.warnings, isEmpty);
    expect(composition.layers, hasLength(1));
  });

  test('fixupLottieDecoderWithOptions builds a working decoder', () async {
    final raw = jsonEncode({
      'v': '5.5.2',
      'fr': 30,
      'ip': 0,
      'op': 30,
      'w': 200,
      'h': 200,
      'nm': 'raw export',
      'ddd': 0,
      'assets': <dynamic>[],
      'layers': [
        {
          'ddd': 0,
          'ind': 1,
          'ty': 4,
          'nm': 'shape',
          'sr': 1,
          'ks': {
            'o': {'a': 0, 'k': 100},
            'r': {'a': 0, 'k': 0},
            'p': {
              'a': 0,
              'k': [0, 0, 0],
              'x': 'var \$bm_rt;\n\$bm_rt = wiggle(2, 40);',
            },
            'a': {
              'a': 0,
              'k': [0, 0, 0],
            },
            's': {
              'a': 0,
              'k': [100, 100, 100],
            },
          },
          'ao': 0,
          'shapes': [
            {
              'ty': 'rc',
              'p': {
                'a': 0,
                'k': [0, 0],
              },
              's': {
                'a': 0,
                'k': [50, 50],
              },
              'r': {'a': 0, 'k': 0},
            },
          ],
          'ip': 0,
          'op': 30,
          'st': 0,
          'bm': 0,
        },
      ],
    });

    final decoder = fixupLottieDecoderWithOptions(
      const BakeOptions(bakeRandomAndWiggle: false),
    );
    final composition = await decoder(utf8.encode(raw));

    expect(composition, isNotNull);
    expect(composition!.layers, hasLength(1));
  });

  test(
    'holds a keyframe with no end value and drops ignored effects',
    () async {
      // A shape layer whose rotation keyframe has no `e` and nothing to
      // borrow one from (the next keyframe has no `s`), plus an expression
      // control lottie never renders.
      final raw = jsonEncode({
        'v': '5.5.2',
        'fr': 30,
        'ip': 0,
        'op': 60,
        'w': 200,
        'h': 200,
        'nm': 'keyframe without end value',
        'ddd': 0,
        'assets': <dynamic>[],
        'layers': [
          {
            'ddd': 0,
            'ind': 1,
            'ty': 4,
            'nm': 'shape',
            'sr': 1,
            'ks': {
              'o': {'a': 0, 'k': 100},
              'r': {
                'a': 1,
                'k': [
                  {
                    'i': {
                      'x': [0.5],
                      'y': [1],
                    },
                    'o': {
                      'x': [0.5],
                      'y': [0],
                    },
                    't': 0,
                    's': [45],
                  },
                  // Marks where the first keyframe ends, but has no value
                  // for it to end on.
                  {'t': 30},
                ],
              },
              'p': {
                'a': 0,
                'k': [100, 100, 0],
              },
              'a': {
                'a': 0,
                'k': [0, 0, 0],
              },
              's': {
                'a': 0,
                'k': [100, 100, 100],
              },
            },
            'ao': 0,
            'ef': [
              {
                'ty': 5,
                'nm': 'Amount',
                'mn': 'ADBE Slider Control',
                'ef': [
                  {
                    'ty': 0,
                    'nm': 'Slider',
                    'v': {'a': 0, 'k': 1},
                  },
                ],
              },
            ],
            'shapes': [
              {
                'ty': 'gr',
                'it': [
                  {
                    'ty': 'rc',
                    'd': 1,
                    'p': {
                      'a': 0,
                      'k': [0, 0],
                    },
                    's': {
                      'a': 0,
                      'k': [50, 50],
                    },
                    'r': {'a': 0, 'k': 0},
                  },
                  {
                    'ty': 'fl',
                    'c': {
                      'a': 0,
                      'k': [1, 0, 0, 1],
                    },
                    'o': {'a': 0, 'k': 100},
                    'r': 1,
                  },
                  {
                    'ty': 'tr',
                    'p': {
                      'a': 0,
                      'k': [0, 0],
                    },
                    'a': {
                      'a': 0,
                      'k': [0, 0],
                    },
                    's': {
                      'a': 0,
                      'k': [100, 100],
                    },
                    'r': {'a': 0, 'k': 0},
                    'o': {'a': 0, 'k': 100},
                  },
                ],
              },
            ],
            'ip': 0,
            'op': 60,
            'st': 0,
            'bm': 0,
          },
        ],
      });

      // Unfixed: lottie warns about the effect, and throws as soon as the
      // rotation is drawn.
      final unfixed = await LottieComposition.fromBytes(utf8.encode(raw));
      expect(unfixed.warnings, isNotEmpty);
      expect(
        () => _drawAt(unfixed, 0.5),
        throwsA(
          isA<Exception>().having(
            (e) => '$e',
            'message',
            contains('Missing values for keyframe'),
          ),
        ),
      );

      final composition = await fixupLottieDecoder(utf8.encode(raw));

      expect(composition, isNotNull);
      expect(composition!.warnings, isEmpty);
      for (final progress in [0.0, 0.5, 1.0]) {
        _drawAt(composition, progress);
      }
    },
  );

  group('other formats', () {
    // A layer lottie can't load as-is (an audio layer), next to a shape
    // layer: the decoder must have fixed the animation it parses.
    Map<String, dynamic> broken() => {
      'v': '5.7.0',
      'fr': 30,
      'ip': 0,
      'op': 30,
      'w': 100,
      'h': 100,
      'assets': [
        {'id': 'image_0', 'w': 1, 'h': 1, 'u': 'images/', 'p': 'img_0.png'},
      ],
      'layers': [
        {'ty': 6, 'ind': 1, 'nm': 'audio', 'ip': 0, 'op': 30, 'st': 0},
        {
          'ty': 2,
          'ind': 2,
          'nm': 'image',
          'refId': 'image_0',
          'ip': 0,
          'op': 30,
          'st': 0,
          'ks': <String, dynamic>{},
        },
      ],
    };
    // A 1x1 PNG.
    final png = base64.decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9Q'
      'DwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );

    List<int> dotLottie(Map<String, dynamic> animation) {
      final json = utf8.encode(jsonEncode(animation));
      final manifest = utf8.encode('{"animations":[{"id":"a"}]}');
      return ZipEncoder().encode(
        Archive()
          ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
          ..addFile(ArchiveFile('animations/a.json', json.length, json))
          ..addFile(ArchiveFile('images/img_0.png', png.length, png)),
      );
    }

    test('fixes a dotLottie archive and still loads its images', () async {
      final bytes = dotLottie(broken());
      await expectLater(
        LottieComposition.fromBytes(bytes),
        throwsA(anything),
        reason: 'lottie alone fails on the audio layer',
      );

      final composition = await fixupLottieDecoder(bytes);

      expect(composition!.layers, hasLength(1));
      expect(composition.images['image_0']!.loadedImage, isNotNull);
      _drawAt(composition, 0.5);
    });

    test('loads the images of a dotLottie 2', () async {
      // dotLottie 2 keeps images in i/ and leaves u empty.
      final animation = broken()
        ..['assets'] = [
          {'id': 'image_0', 'w': 1, 'h': 1, 'u': '', 'p': 'img_0.png', 'e': 0},
        ];
      (animation['layers'] as List).removeAt(0);
      final json = utf8.encode(jsonEncode(animation));
      final manifest = utf8.encode('{"version":"2","animations":[{"id":"a"}]}');
      final bytes = ZipEncoder().encode(
        Archive()
          ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
          ..addFile(ArchiveFile('a/a.json', json.length, json))
          ..addFile(ArchiveFile('i/img_0.png', png.length, png)),
      );
      final unfixed = await LottieComposition.decodeZip(bytes);
      expect(
        unfixed!.images['image_0']!.loadedImage,
        isNull,
        reason: "lottie alone doesn't find the image",
      );

      final composition = await fixupLottieDecoder(bytes);

      expect(composition!.images['image_0']!.loadedImage, isNotNull);
      _drawAt(composition, 0.5);
    });

    test('fixes a gzipped Telegram sticker', () async {
      final animation = broken()..['assets'] = <dynamic>[];
      (animation['layers'] as List).removeLast();
      (animation['layers'] as List).add({
        'ty': 4,
        'ind': 2,
        'nm': 'shape',
        'ip': 0,
        'op': 30,
        'st': 0,
        'ks': <String, dynamic>{},
        'shapes': <dynamic>[],
      });
      final bytes = GZipEncoder().encode(utf8.encode(jsonEncode(animation)));

      final composition = await fixupLottieDecoder(bytes);

      expect(composition!.layers, hasLength(1));
    });

    group('when fixing fails', () {
      FixResult failing(
        Map<String, dynamic> doc, {
        BakeOptions options = const BakeOptions(),
      }) => throw StateError('a bug in the fix');

      final clean = {
        'v': '5.7.0',
        'fr': 30,
        'ip': 0,
        'op': 30,
        'w': 100,
        'h': 100,
        'layers': [
          {
            'ty': 4,
            'ind': 1,
            'nm': 'shape',
            'ip': 0,
            'op': 30,
            'st': 0,
            'ks': <String, dynamic>{},
            'shapes': <dynamic>[],
          },
        ],
      };

      test('loads the animation as lottie would', () async {
        final composition = await decodeFixed(
          utf8.encode(jsonEncode(clean)),
          const BakeOptions(),
          fixer: failing,
        );

        expect(composition!.layers, hasLength(1));
      });

      test('loads a dotLottie archive as lottie would', () async {
        final composition = await decodeFixed(
          dotLottie(clean),
          const BakeOptions(),
          fixer: failing,
        );

        expect(composition!.layers, hasLength(1));
      });

      test("throws lottie's own error when it can't load it either", () async {
        await expectLater(
          decodeFixed(utf8.encode('[1, 2]'), const BakeOptions()),
          throwsA(anything),
        );
      });
    });
  });
}

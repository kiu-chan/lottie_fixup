import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:lottie_fixup/lottie_fixup.dart';
import 'package:lottie_fixup/src/lottie_file.dart';

Map<String, dynamic> _static(Object value) => {'a': 0, 'k': value};

/// An animation of one red square, with a loopOut() rotation `fix` bakes.
Map<String, dynamic> _animation({String name = 'anim'}) => {
  'v': '5.12.0',
  'nm': name,
  'fr': 30,
  'ip': 0,
  'op': 30,
  'w': 100,
  'h': 100,
  'assets': <dynamic>[],
  'layers': [
    {
      'ty': 4,
      'ind': 1,
      'ip': 0,
      'op': 30,
      'st': 0,
      'ks': {
        'o': _static(100),
        'r': {
          'a': 1,
          'k': [
            {
              't': 0,
              's': [0],
            },
            {
              't': 10,
              's': [90],
            },
          ],
          'x': "loopOut('cycle')",
        },
        'p': _static([50, 50, 0]),
        'a': _static([0, 0, 0]),
        's': _static([100, 100, 100]),
      },
      'shapes': [
        {
          'ty': 'rc',
          'p': _static([0, 0]),
          's': _static([40, 40]),
          'r': _static(0),
        },
        {
          'ty': 'fl',
          'c': _static([1, 0, 0, 1]),
          'o': _static(100),
          'r': 1,
        },
      ],
    },
  ],
};

List<int> _json(Object value) => utf8.encode(jsonEncode(value));

/// A zip of [files], each a name and its bytes, in that order.
List<int> _zip(List<(String, List<int>)> files) {
  final archive = Archive();
  for (final (name, bytes) in files) {
    archive.addFile(
      name.endsWith('/')
          ? (ArchiveFile(name, 0, <int>[])..isFile = false)
          : ArchiveFile(name, bytes.length, bytes),
    );
  }
  return ZipEncoder().encodeBytes(archive);
}

/// Each file of the zip [bytes], by name, in order.
Map<String, List<int>> _unzip(List<int> bytes) => {
  for (final file in ZipDecoder().decodeBytes(bytes).files)
    file.name: file.content,
};

/// Fixes every animation of [file] and writes it back.
List<int> _fixAndWrite(LottieFile file) => file.write({
  for (final animation in file.animations)
    if (fix(animation.doc).changed) animation,
});

/// A 1x1 transparent PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAF'
  'AAH/iZk9HQAAAABJRU5ErkJggg==',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LottieFile', () {
    test('reads JSON, past a byte order mark', () {
      final file = LottieFile.read([0xEF, 0xBB, 0xBF, ..._json(_animation())]);

      expect(file.format, LottieFileFormat.json);
      final animation = file.animations.single;
      expect(animation.path, isNull);
      expect(animation.doc['nm'], 'anim');
      expect(animation.json, startsWith('{'));

      final written = _fixAndWrite(file);
      expect(jsonDecode(utf8.decode(written)), animation.doc);
      expect(animation.doc['layers'][0]['ks']['r'], isNot(contains('x')));
    });

    test('reads a gzipped sticker and writes it back gzipped', () async {
      final bytes = GZipEncoder().encodeBytes(_json(_animation()));
      final file = LottieFile.read(bytes);

      expect(file.format, LottieFileFormat.gzip);
      final written = _fixAndWrite(file);

      expect(written.take(2), [0x1F, 0x8B]);
      final doc = jsonDecode(utf8.decode(GZipDecoder().decodeBytes(written)));
      expect(doc, file.animations.single.doc);
      final composition = await LottieComposition.decodeGZip(written);
      expect(composition!.layers, hasLength(1));
    });

    test('reads every animation of a dotLottie and keeps its other files', () {
      final manifest = _json({
        'version': '1',
        'animations': [
          {'id': 'a'},
          {'id': 'b'},
        ],
      });
      final clean = _json({..._animation(name: 'b'), 'layers': <dynamic>[]});
      final bytes = _zip([
        ('manifest.json', manifest),
        ('animations/a.json', _json(_animation(name: 'a'))),
        ('animations/b.json', clean),
        ('images/img_0.png', _png),
      ]);

      final file = LottieFile.read(bytes);

      expect(file.format, LottieFileFormat.archive);
      expect(file.animations.map((a) => a.path), [
        'animations/a.json',
        'animations/b.json',
      ]);
      final files = _unzip(_fixAndWrite(file));
      expect(files.keys, [
        'manifest.json',
        'animations/a.json',
        'animations/b.json',
        'images/img_0.png',
      ]);
      expect(
        jsonDecode(utf8.decode(files['animations/a.json']!)),
        file.animations.first.doc,
      );
      // Nothing to fix in b: written back byte for byte, as the rest.
      expect(files['animations/b.json'], clean);
      expect(files['manifest.json'], manifest);
      expect(files['images/img_0.png'], _png);
    });

    test('reads dotLottie 2 animations, not its themes or state machines', () {
      final theme = _json({
        'rules': [
          {
            'id': 'fill',
            'type': 'Color',
            'value': [1, 0, 0, 1],
          },
        ],
      });
      final machine = _json({'initial': 'idle', 'states': <dynamic>[]});
      final bytes = _zip([
        ('manifest.json', _json({'version': '2'})),
        ('a/', <int>[]),
        ('a/main.json', _json(_animation())),
        ('t/red.json', theme),
        ('s/toggle.json', machine),
      ]);

      final file = LottieFile.read(bytes);

      expect(file.animations.single.path, 'a/main.json');
      final files = _unzip(_fixAndWrite(file));
      expect(files.keys, [
        'manifest.json',
        'a/',
        'a/main.json',
        't/red.json',
        's/toggle.json',
      ]);
      expect(files['t/red.json'], theme);
      expect(files['s/toggle.json'], machine);
    });

    test('reads a plain zip of an animation, by its layers', () {
      final bytes = _zip([
        ('notes.json', _json({'author': 'me'})),
        ('scene.json', _json(_animation())),
      ]);

      expect(LottieFile.read(bytes).animations.single.path, 'scene.json');
    });

    test('writes a dotLottie lottie still loads, with its image', () async {
      final animation = _animation()
        ..['assets'] = [
          {'id': 'image_0', 'w': 1, 'h': 1, 'u': 'images/', 'p': 'img_0.png'},
        ];
      (animation['layers'] as List).add({
        'ty': 2,
        'ind': 2,
        'refId': 'image_0',
        'ip': 0,
        'op': 30,
        'st': 0,
        'ks': <String, dynamic>{},
      });
      final file = LottieFile.read(
        _zip([
          ('manifest.json', _json({'version': '1'})),
          ('animations/a.json', _json(animation)),
          ('images/img_0.png', _png),
        ]),
      );

      final composition = await LottieComposition.decodeZip(_fixAndWrite(file));

      expect(composition!.layers, hasLength(2));
      expect(composition.images['image_0']!.loadedImage, isNotNull);
    });

    test('points the images of a dotLottie 2 at their files', () async {
      final animation = _animation()
        ..['assets'] = [
          {'id': 'image_0', 'w': 1, 'h': 1, 'u': '', 'p': 'img_0.png', 'e': 0},
        ];
      (animation['layers'] as List).add({
        'ty': 2,
        'ind': 2,
        'refId': 'image_0',
        'ip': 0,
        'op': 30,
        'st': 0,
        'ks': <String, dynamic>{},
      });
      final file = LottieFile.read(
        _zip([
          ('manifest.json', _json({'version': '2'})),
          ('a/a.json', _json(animation)),
          ('i/img_0.png', _png),
        ]),
      );
      final read = file.animations.single;

      expect(file.locateImages(read, apply: false), 1);
      expect(file.locateImages(read), 1);
      expect(file.locateImages(read), 0, reason: 'already pointed');
      final composition = await LottieComposition.decodeZip(file.write({read}));

      expect(composition!.images['image_0']!.loadedImage, isNotNull);
    });

    test('points no image of a file that is not an archive', () {
      final file = LottieFile.read(_json(_animation()));

      expect(file.locateImages(file.animations.single), 0);
    });

    test('throws a FormatException for a file it cannot read', () {
      void expectUnreadable(List<int> bytes, String message) => expect(
        () => LottieFile.read(bytes),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains(message),
          ),
        ),
      );

      expectUnreadable(_json([1, 2]), 'not an object');
      expectUnreadable([0x89, 0x50, 0x4E, 0x47, 0xFF], 'not JSON');
      expectUnreadable(utf8.encode('{"layers": ['), '');
      expectUnreadable(
        _zip([
          ('manifest.json', _json({'version': '1'})),
        ]),
        'no Lottie animation',
      );
      expectUnreadable(
        _zip([('animations/a.json', utf8.encode('{nope'))]),
        'animations/a.json',
      );
      expectUnreadable([0x50, 0x4B, 1, 2, 3, 4], '');
    });
  });
}

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiki/local_loudness.dart';
import 'package:shiki/local_music_catalog.dart';
import 'package:shiki/mp3_loudness_worker.dart';
import 'package:shiki/mp3_metadata.dart';

import 'fixtures/local_mp3.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('shiki-loudness-');
  });
  tearDown(() => root.delete(recursive: true));

  Future<({File file, String digest})> writeTrack({String? tag}) async {
    final bytes = fixtureMp3(
      tags: [
        if (tag != null) utf8Tag('TXXX', 'REPLAYGAIN_TRACK_GAIN\u0000$tag'),
      ],
    );
    final digest = sha256.convert(bytes).toString();
    final file = await localMusicAsset(
      root,
      localAudioName(digest),
    ).writeAsBytes(bytes);
    return (file: file, digest: digest);
  }

  test(
    'a valid zero or positive tag skips analysis; invalid tags do not',
    () async {
      final zero = await writeTrack(tag: '0 dB');
      final plus = await writeTrack(tag: '+6 dB');
      final minus = await writeTrack(tag: '-6.0206 dB');
      final invalid = await writeTrack(tag: '-Infinity');
      expect(await readMp3TrackGainTag(zero.file.path), 1);
      expect(await readMp3TrackGainTag(plus.file.path), 1);
      expect(await readMp3TrackGainTag(minus.file.path), closeTo(.5, 1e-6));
      expect(await readMp3TrackGainTag(invalid.file.path), isNull);

      final paths = <String>[];
      final store = LocalLoudnessStore(
        root,
        measure: (path, _, _) async {
          paths.add(path);
          return -8;
        },
      );
      final result = await store.scan([
        zero.digest,
        plus.digest,
        minus.digest,
        invalid.digest,
      ], cancellation: LoudnessCancellation());
      expect(result.tagged, 3);
      expect(result.measured, 1);
      expect(paths, [invalid.file.path]);
      expect(await store.gainForSource(zero.file.path), 1);
      expect(await store.gainForSource(minus.file.path), closeTo(.5, 1e-6));
    },
  );

  test(
    'saved gain is read without decoding and is bound to an owned version',
    () async {
      final track = await writeTrack();
      final store = LocalLoudnessStore(root, measure: (_, _, _) async => -8);
      final original = sha256.convert(await track.file.readAsBytes());
      await store.scan([track.digest], cancellation: LoudnessCancellation());
      expect(sha256.convert(await track.file.readAsBytes()), original);

      final reopened = LocalLoudnessStore(
        root,
        measure: (_, _, _) => throw StateError('must not decode'),
      );
      expect(
        await reopened.gainForSource(track.file.path),
        closeTo(.316228, 1e-6),
      );
      final repeated = await reopened.scan([
        track.digest,
        track.digest,
      ], cancellation: LoudnessCancellation());
      expect(repeated.cached, 1);
      expect(repeated.failed, 0);
      final foreign = await Directory('${root.path}/outside').create();
      final copy = await track.file.copy(
        '${foreign.path}/${localAudioName(track.digest)}',
      );
      expect(await reopened.gainForSource(copy.path), 1);

      final bytes = await track.file.readAsBytes();
      bytes[bytes.length - 1] ^= 1;
      final when = (await track.file.lastModified()).add(
        const Duration(seconds: 2),
      );
      await track.file.writeAsBytes(bytes);
      await track.file.setLastModified(when);
      expect(await reopened.gainForSource(track.file.path), 1);

      await track.file.writeAsBytes(
        fixtureMp3(tags: [utf8Tag('TXXX', 'REPLAYGAIN_TRACK_GAIN\u00000')]),
      );
      expect(await reopened.gainForSource(track.file.path), 1);
    },
  );

  test(
    'cancelling a batch leaves even earlier measurements uncommitted',
    () async {
      final a = await writeTrack();
      final b = await writeTrack(tag: 'invalid');
      final token = LoudnessCancellation();
      final seen = <String>[];
      final store = LocalLoudnessStore(
        root,
        measure: (path, cancellation, progress) async {
          seen.add(path);
          if (path == b.file.path) {
            progress(.5);
            cancellation.cancel();
          }
          return -8;
        },
      );
      final progress = <LoudnessProgress>[];
      final result = await store.scan(
        [a.digest, b.digest],
        cancellation: token,
        onProgress: progress.add,
      );
      expect(seen, [a.file.path, b.file.path]);
      expect(progress.any((p) => p.completed == 1 && p.current == .5), isTrue);
      expect(result.status, LoudnessStatus.cancelled);
      expect(await store.gainForSource(a.file.path), 1);
      expect(await store.gainForSource(b.file.path), 1);
      expect(File('${root.path}/$localLoudnessFileName').existsSync(), isFalse);
    },
  );

  test(
    'quiet measurements never amplify; an unreadable result leaves no gain',
    () async {
      final quiet = await writeTrack();
      final silent = await writeTrack(tag: 'not a number');
      final store = LocalLoudnessStore(
        root,
        measure: (path, _, _) async => path == quiet.file.path ? -29 : null,
      );
      final result = await store.scan([
        quiet.digest,
        silent.digest,
      ], cancellation: LoudnessCancellation());
      expect(result.measured, 1);
      expect(result.failed, 1);
      expect(await store.gainForSource(quiet.file.path), 1);
      expect(await store.gainForSource(silent.file.path), 1);
    },
  );

  test(
    'does not store a measurement if the file changes during the scan',
    () async {
      final track = await writeTrack();
      final store = LocalLoudnessStore(
        root,
        measure: (path, _, _) async {
          await File(path).writeAsBytes([0], mode: FileMode.append);
          return -8;
        },
      );
      final result = await store.scan([
        track.digest,
      ], cancellation: LoudnessCancellation());
      expect(result.failed, 1);
      expect(await store.gainForSource(track.file.path), 1);
    },
  );

  test('a failed atomic save does not apply the measured gain', () async {
    final track = await writeTrack();
    await Directory('${root.path}/$localLoudnessFileName').create();
    final store = LocalLoudnessStore(root, measure: (_, _, _) async => -8);
    final result = await store.scan([
      track.digest,
    ], cancellation: LoudnessCancellation());
    expect(result.status, LoudnessStatus.saveFailed);
    expect(result.measured, 0);
    expect(await store.gainForSource(track.file.path), 1);
  });
}

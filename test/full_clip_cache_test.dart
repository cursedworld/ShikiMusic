import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shiki/full_clip_cache.dart';

void main() {
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('shiki-full-clips-');
  });
  tearDown(() async {
    final prefix =
        '${Directory.systemTemp.absolute.path}${Platform.pathSeparator}shiki-full-clips-';
    if (!directory.absolute.path.startsWith(prefix)) {
      throw StateError('Unexpected test path');
    }
    await directory.delete(recursive: true);
  });

  File file(String name) => File('${directory.path}/$name');

  test(
    'a file which becomes busy between estimate and unlink survives',
    () async {
      final original = await file('video_1.mp4').writeAsString('in use');
      final cache = FullClipCache(directory);
      final result = await cache.clear(
        ownedKeys: {'video_1'},
        isBusy: (clip) => cache.isRemoving(clip.key),
      );
      expect(result.skippedFiles, 1);
      expect(result.removedBytes, 0);
      expect(await original.readAsString(), 'in use');
      expect(cache.isRemoving('video_1'), isFalse);
    },
  );

  test('never follows a link or descends outside the root scan', () async {
    final child = await Directory('${directory.path}/user-files').create();
    final original = await File(
      '${child.path}/video_1.mp4',
    ).writeAsString('original');
    final link = Link(file('video_1.mp4').path);
    try {
      await link.create(original.path);
    } on FileSystemException {
      if (!Platform.isWindows) rethrow;
      // Creating symlinks may require privileges on Windows.
    }
    final result = await FullClipCache(
      directory,
    ).clear(ownedKeys: {'video_1'}, isBusy: (_) => false);
    expect(result.removedFiles, 0);
    expect(await original.readAsString(), 'original');
  });

  test(
    'only removes known full clips; keeps busy videos and other media',
    () async {
      final digest = 'a' * 64;
      final keep = [
        'video_2.mp4',
        'video_3.mp4',
        'video_9.mp4',
        'video_1.mp4.part.resume',
        'clip_preview_$digest.mp4',
        'clip_preview_$digest.mp4.sha256',
        'track_1.mp3',
        'track_1.lrc',
        'cover_1.jpg',
        'custom_bg_2.mp4',
      ];
      for (final name in [
        ...keep,
        'video_1_$digest.mp4',
        'local_video_$digest.mp4',
      ]) {
        await file(name).writeAsString('test video');
      }
      final cache = FullClipCache(directory);
      await cache.load();
      final result = await cache.clear(
        ownedKeys: {'video_1', 'video_2', 'video_3', 'local_video_$digest'},
        isBusy: (clip) => clip.trackId == 2 || clip.trackId == 3,
      );
      expect(result.removedFiles, 2);
      expect(result.removedBytes, 20);
      expect(result.skippedFiles, 2);
      expect(result.failed, isFalse);
      for (final name in keep) {
        expect(await file(name).readAsString(), 'test video', reason: name);
      }
      expect(await file('video_1_$digest.mp4').exists(), isFalse);
      expect(await file('local_video_$digest.mp4').exists(), isFalse);

      final reopened = FullClipCache(directory);
      await reopened.load();
      expect(reopened.isSuppressed('video_1'), isTrue);
      expect(reopened.isSuppressed('local_video_$digest'), isTrue);
      expect(reopened.isSuppressed('video_2'), isFalse);
    },
  );

  test(
    'unlink failure does not prevent the other copy from being removed',
    () async {
      await file('video_1.mp4').writeAsString('locked');
      await file('video_2.mp4').writeAsString('done');
      final cache = FullClipCache(
        directory,
        deleteFile: (candidate) {
          if (candidate.uri.pathSegments.last == 'video_1.mp4') {
            throw const FileSystemException('Mock sharing violation');
          }
          candidate.deleteSync();
        },
      );
      final result = await cache.clear(
        ownedKeys: {'video_1', 'video_2'},
        isBusy: (_) => false,
      );
      expect(result.failed, isTrue);
      expect(result.removedBytes, 4);
      expect(result.removedFiles, 1);
      expect(await file('video_1.mp4').readAsString(), 'locked');
      expect(await file('video_2.mp4').exists(), isFalse);
    },
  );

  test(
    'does not delete a clip if the eviction intent cannot be persisted',
    () async {
      await file('video_1.mp4').writeAsString('full copy');
      await Directory(file('full_clip_evictions.json').path).create();
      final result = await FullClipCache(
        directory,
      ).clear(ownedKeys: {'video_1'}, isBusy: (_) => false);
      expect(result.failed, isTrue);
      expect(result.removedFiles, 0);
      expect(await file('video_1.mp4').readAsString(), 'full copy');
    },
  );
}

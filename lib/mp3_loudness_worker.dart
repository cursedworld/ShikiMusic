import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

typedef LoudnessMeasurement =
    Future<double?> Function(
      String path,
      LoudnessCancellation cancellation,
      void Function(double) onProgress,
    );

class LoudnessCancellation {
  bool _cancelled = false;
  SendPort? _worker;

  bool get cancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _worker?.send(null);
  }
}

bool get supportsMp3LoudnessAnalysis =>
    Platform.isWindows || Platform.isLinux || Platform.isAndroid;

typedef _Request = ({String path, String library, SendPort reply});

/// The decoder is opened only on this worker, and released before replying.
Future<double?> measureMp3Loudness(
  String path,
  LoudnessCancellation cancellation,
  void Function(double) onProgress,
) async {
  if (cancellation.cancelled || !supportsMp3LoudnessAnalysis) return null;
  final executableDir = File(Platform.resolvedExecutable).parent.path;
  final library = Platform.isWindows
      ? '$executableDir/shiki_loudness.dll'
      : Platform.isLinux
      ? '$executableDir/lib/libshiki_loudness.so'
      : 'libshiki_loudness.so';
  final messages = ReceivePort();
  try {
    await Isolate.spawn(
      _runScan,
      (path: path, library: library, reply: messages.sendPort),
      onError: messages.sendPort,
      onExit: messages.sendPort,
      debugName: 'mp3-loudness',
    );
    await for (final message in messages) {
      if (message is SendPort) {
        cancellation._worker = message;
        if (cancellation.cancelled) message.send(null);
      } else if (message is double) {
        if (!cancellation.cancelled) onProgress(message);
      } else if (message case (lufs: final double? lufs)) {
        return cancellation.cancelled ? null : lufs;
      } else {
        return null;
      }
    }
    return null;
  } on IsolateSpawnException {
    return null;
  } finally {
    cancellation._worker = null;
    messages.close();
  }
}

Future<void> _runScan(_Request request) async {
  final stop = ReceivePort();
  var cancelled = false;
  stop.listen((_) => cancelled = true);
  request.reply.send(stop.sendPort);
  double? result;
  try {
    final library = DynamicLibrary.open(request.library);
    try {
      result = await _measure(library, request, () => cancelled);
    } finally {
      library.close();
    }
  } on ArgumentError {
    // Missing or incompatible native library in this installation.
  } finally {
    stop.close();
  }
  request.reply.send((lufs: result));
}

Future<double?> _measure(
  DynamicLibrary library,
  _Request request,
  bool Function() cancelled,
) async {
  final open = library
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >('shiki_loudness_open');
  final step = library
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('shiki_loudness_step');
  final result = library
      .lookupFunction<
        Double Function(Pointer<Void>),
        double Function(Pointer<Void>)
      >('shiki_loudness_result');
  final close = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('shiki_loudness_close');

  await Future<void>.delayed(Duration.zero);
  if (cancelled()) return null;
  final handle = using((arena) {
    final path = Platform.isWindows
        ? request.path.toNativeUtf16(allocator: arena).cast<Void>()
        : request.path.toNativeUtf8(allocator: arena).cast<Void>();
    return open(path);
  });
  if (handle == nullptr) return null;
  try {
    final slice = Stopwatch()..start();
    var lastProgress = 0;
    while (!cancelled()) {
      final progress = step(handle);
      if (progress < 0) return null;
      if (progress == 1000) return result(handle);
      if (progress - lastProgress >= 50) {
        lastProgress = progress;
        request.reply.send(progress / 1000);
      }
      if (slice.elapsedMilliseconds >= 12) {
        await Future<void>.delayed(Duration.zero);
        slice.reset();
      }
    }
    return null;
  } finally {
    close(handle);
  }
}

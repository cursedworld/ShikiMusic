import 'package:flutter/material.dart';

import '../local_loudness.dart';
import '../localization.dart';
import '../mp3_loudness_worker.dart';

class LoudnessAnalysisDialog extends StatefulWidget {
  const LoudnessAnalysisDialog({
    super.key,
    required this.count,
    required this.scan,
  });

  final int count;
  final Future<LoudnessBatch> Function(
    LoudnessCancellation,
    void Function(LoudnessProgress),
  )
  scan;

  @override
  State<LoudnessAnalysisDialog> createState() => _LoudnessAnalysisDialogState();
}

class _LoudnessAnalysisDialogState extends State<LoudnessAnalysisDialog> {
  final _cancellation = LoudnessCancellation();
  LoudnessProgress? _progress;
  LoudnessBatch? _result;
  bool _running = false;

  Future<void> _start() async {
    setState(() => _running = true);
    final result = await widget.scan(_cancellation, (progress) {
      if (mounted && !_cancellation.cancelled) {
        setState(() => _progress = progress);
      }
    });
    if (!mounted) return;
    setState(() {
      _running = false;
      _result = result;
    });
  }

  @override
  void dispose() {
    _cancellation.cancel();
    super.dispose();
  }

  Widget _body() {
    if (_running) {
      final progress = _progress;
      final saving = progress?.saving ?? false;
      final status = _cancellation.cancelled
          ? tr('loudness_stopping')
          : saving
          ? tr('loudness_saving')
          : tr('loudness_progress')
                .replaceFirst('{index}', '${(progress?.completed ?? 0) + 1}')
                .replaceFirst('{count}', '${widget.count}');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(status),
          const SizedBox(height: 14),
          LinearProgressIndicator(
            semanticsLabel: tr('loudness_title'),
            value: progress == null || saving
                ? null
                : (progress.completed + progress.current) / progress.total,
          ),
        ],
      );
    }
    final result = _result;
    if (result == null) {
      return Text(
        tr('loudness_intro').replaceFirst('{count}', '${widget.count}'),
      );
    }
    return Semantics(
      liveRegion: true,
      child: Text(switch (result.status) {
        LoudnessStatus.cancelled => tr('loudness_cancelled'),
        LoudnessStatus.saveFailed => tr('loudness_save_failed'),
        LoudnessStatus.complete => [
          if (result.measured > 0)
            tr(
              'loudness_measured',
            ).replaceFirst('{count}', '${result.measured}'),
          if (result.tagged > 0)
            tr('loudness_tagged').replaceFirst('{count}', '${result.tagged}'),
          if (result.cached > 0)
            tr('loudness_cached').replaceFirst('{count}', '${result.cached}'),
          if (result.failed > 0)
            tr('loudness_failed').replaceFirst('{count}', '${result.failed}'),
          if (result.measured > 0) '\n${tr('loudness_apply_hint')}',
        ].join('\n'),
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final saving = _progress?.saving ?? false;
    return PopScope(
      canPop: !_running,
      child: AlertDialog(
        constraints: const BoxConstraints(maxWidth: 440),
        scrollable: true,
        title: Text(tr('loudness_title')),
        content: _body(),
        actions: [
          TextButton(
            onPressed: !_running
                ? () => Navigator.of(context).pop()
                : saving || _cancellation.cancelled
                ? null
                : () => setState(_cancellation.cancel),
            child: Text(tr(_result == null ? 'cancel' : 'close')),
          ),
          if (!_running && _result == null)
            FilledButton(onPressed: _start, child: Text(tr('loudness_start'))),
        ],
      ),
    );
  }
}

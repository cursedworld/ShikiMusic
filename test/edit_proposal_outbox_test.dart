import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shiki/edit_proposal_outbox.dart';
import 'package:shiki/lyric_timing_proposals.dart';

void main() {
  final version = 'a' * 64;
  late Directory directory;
  late bool online;
  late List<({int id, String endpoint, Map<String, Object> body})> sent;
  late Future<LyricTimingProposalResult> Function() reply;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('shiki-edit-queue-');
    online = true;
    sent = [];
    reply = () async => LyricTimingProposalResult.pending;
    addTearDown(() => directory.delete(recursive: true));
  });

  Future<EditProposalOutbox> open({
    String server = 'http://127.0.0.1:8000',
  }) async {
    final queue = EditProposalOutbox(
      directory,
      serverBase: server,
      canSend: () => online,
      deliver: (id, endpoint, body, _) {
        sent.add((id: id, endpoint: endpoint, body: body));
        return reply();
      },
    );
    await queue.load();
    addTearDown(queue.dispose);
    return queue;
  }

  test(
    'only a new opted-in save sends immediately on the current server',
    () async {
      final queue = await open();
      expect(queue.enabled, isFalse);
      await queue.recordDetails(5, version, {'title': 'Private'}, share: true);
      await queue.setEnabled(true);
      expect(sent, isEmpty);

      await queue.recordDetails(5, version, {
        'album': 'Corrected',
      }, share: true);
      expect(sent, hasLength(1));
      await queue.flush();
      expect(sent.single.endpoint, 'track-details-proposals');
      expect(sent.single.body['changes'], {'album': 'Corrected'});
      expect(sent.single.body['base_version'], version);
      expect(queue.pendingCount, 0);
    },
  );

  test('a missing reply keeps the same intent on disk for retry', () async {
    reply = () async => LyricTimingProposalResult.unavailable;
    final queue = await open();
    await queue.setEnabled(true);
    await queue.recordDetails(5, version, {
      'title': 'Local change',
    }, share: true);
    await queue.flush();
    expect(queue.pendingCount, 1);
    final key = sent.single.body['request_id'];

    reply = () async => LyricTimingProposalResult.pending;
    final retry = await open();
    await retry.flush();
    expect(retry.pendingCount, 0);
    expect(sent.last.body['request_id'], key);
  });

  test(
    'offline queue survives reopening without moving to another server',
    () async {
      online = false;
      final first = await open();
      await first.setEnabled(true);
      await first.recordDetails(5, version, {
        'title': 'Corrected',
      }, share: true);
      expect(sent, isEmpty);
      expect(first.pendingCount, 1);

      online = true;
      final other = await open(server: 'http://127.0.0.1:8001');
      await other.setEnabled(true);
      await other.flush();
      expect(sent, isEmpty);

      final same = await open();
      expect(same.enabled, isTrue);
      expect(same.pendingCount, 1);
      await same.flush();
      expect(sent.single.body['changes'], {'title': 'Corrected'});
      expect(same.pendingCount, 0);
    },
  );

  test(
    'changing fields locally removes only those fields from unsent proposals',
    () async {
      online = false;
      final queue = await open();
      await queue.setEnabled(true);
      await queue.recordDetails(5, version, {
        'title': 'Shared',
        'artist': 'Alias',
      }, share: true);
      await queue.recordDetails(5, version, {'title': 'Private'}, share: false);
      online = true;
      await queue.flush();
      expect(sent.single.body['changes'], {'artist': 'Alias'});

      online = false;
      await queue.recordDetails(5, version, {
        'artist': 'Other alias',
      }, share: true);
      await queue.recordDetails(5, version, null, share: false);
      online = true;
      await queue.flush();
      expect(sent, hasLength(1));
    },
  );

  test(
    'text queue only includes the lines explicitly saved for sharing',
    () async {
      online = false;
      final queue = await open();
      await queue.setEnabled(true);
      final correction = (
        trackId: 12,
        audioSha256: version,
        lrcSha256: 'b' * 64,
        edits: {0: 'Old private edit', 1: 'First change', 2: 'Second change'},
      );
      await queue.recordText(12, correction, 1, share: true);
      await queue.recordText(12, correction, 2, share: true);
      online = true;
      await queue.flush();
      expect(sent.single.body['edits'], [
        {'line_index': 1, 'text': 'First change'},
        {'line_index': 2, 'text': 'Second change'},
      ]);
    },
  );

  test(
    'a reply to an in-flight revision cannot delete a newer saved edit',
    () async {
      final response = Completer<LyricTimingProposalResult>();
      var count = 0;
      reply = () => ++count == 1
          ? response.future
          : Future.value(LyricTimingProposalResult.rejected);
      final queue = await open();
      await queue.setEnabled(true);
      await queue.recordDetails(5, version, {'title': 'First'}, share: true);
      await queue.recordDetails(5, version, {'title': 'Newer'}, share: true);
      response.complete(LyricTimingProposalResult.pending);
      await queue.flush();
      expect(sent.map((item) => item.body['changes']), [
        {'title': 'First'},
        {'title': 'Newer'},
      ]);
      expect(sent[0].body['request_id'], isNot(sent[1].body['request_id']));
      expect(queue.pendingCount, 0);
    },
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/content_resolver.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/persistence/app_store.dart';
import 'package:lineup_desktop/persistence/lineup_backup.dart';

import '../support/lineup_backup_fixture.dart';

void main() {
  LineupBackup roundTrip(LineupBackup backup) =>
      decodeLineupBackup(encodeLineupBackup(backup));

  ScheduleIndex scheduleOf(Channel channel) => buildChannelSchedule(
    channel,
    resolveContent(channel.source, backupMedia, backupPlaylists),
  );

  Map<String, Object?> decoded([LineupBackup? backup]) => jsonDecode(
    utf8.decode(encodeLineupBackup(backup ?? backupOf(backupChannels))),
  ) as Map<String, Object?>;

  Map<String, Object?> child(Object? parent, Object key) =>
      ((parent as dynamic)[key] as Map).cast<String, Object?>();

  Map<String, Object?> channelIn(Map<String, Object?> json, int index) =>
      child(child(json, 'lineup')['channels'], index);

  Matcher failsWith(LineupBackupProblem problem) => throwsA(
    isA<LineupBackupException>().having(
      (error) => error.problem,
      'problem',
      problem,
    ),
  );

  void expectProblem(Object? json, LineupBackupProblem problem) => expect(
    () => decodeLineupBackup(utf8.encode(jsonEncode(json))),
    failsWith(problem),
  );

  group('format', () {
    test('every source and mode survives a round trip', () {
      final backup = backupOf(backupChannels, order: ChannelOrder.grouped);
      final restored = roundTrip(backup);
      expect(restored.createdAt, backup.createdAt);
      expect(restored.appVersion, '0.2.0');
      expect(restored.platform, 'windows');
      expect(restored.serverName, 'Den');
      expect(restored.scope.profileKey, backupScope.profileKey);
      expect(restored.scope.serverId, backupScope.serverId);
      expect(restored.lineup.libraryIds, {'1', '2'});
      expect(restored.lineup.channelOrder, ChannelOrder.grouped);
      expect(restored.lineup.currentChannelId, isNull);
      expect(
        restored.lineup.channels.map((channel) => channel.toJson()),
        backupChannels.map((channel) => trimmedChannel(channel).toJson()),
      );
    });

    test('the schedule is the same before and after', () {
      final restored = roundTrip(backupOf(backupChannels)).lineup.channels;
      for (final (index, original) in backupChannels.indexed) {
        final before = scheduleOf(original);
        final after = scheduleOf(restored[index]);
        final start = original.scheduleTransition == null
            ? original.anchor
            : backupBoundary.subtract(const Duration(hours: 4));
        final end = start.add(before.loopDuration * 3);
        List<Object> programs(Channel channel, ScheduleIndex schedule) => [
          for (final program in scheduleWindow(
            start,
            end,
            channel.anchor,
            schedule,
          ))
            (program.item.id, program.start, program.end),
        ];
        expect(programs(original, before), isNotEmpty);
        expect(
          programs(restored[index], after),
          programs(original, before),
          reason: original.name,
        );
      }
    });

    test('nothing private or descriptive gets in, wherever programs occur', () {
      final manual = ManualSource([detailedItem('a')]);
      final text = utf8.decode(
        encodeLineupBackup(
          backupOf([
            Channel(
              id: 'channel',
              number: 1,
              name: 'Everywhere',
              source: MixedSource(
                sources: [
                  manual,
                  MixedSource(sources: [manual]),
                ],
              ),
              playbackMode: PlaybackMode.sequential,
              anchor: backupAnchor,
              shuffleSeed: 1,
              scheduleTransition: ScheduleTransition(
                boundary: backupBoundary,
                legacyCycleItems: [detailedItem('b')],
              ),
            ),
          ]),
        ),
      );
      expect('kept title'.allMatches(text), hasLength(3));
      expect(text, isNot(contains('dropped')));
      expect(text, isNot(contains('987654')));
      expect(text, isNot(contains('http')));
      expect(text.toLowerCase(), isNot(contains('token')));
    });

    test('exactly these fields are written', () {
      const reason = 'a new field needs a new backup version';
      void fields(Map<String, Object?> json, Set<String> names) =>
          expect(json.keys.toSet(), names, reason: reason);
      const item = {
        'id',
        'title',
        'durationMs',
        'showTitle',
        'year',
        'seasonNumber',
        'episodeNumber',
        'mediaKind',
        'seriesId',
      };
      final json = decoded();
      fields(json, {
        'format',
        'version',
        'createdAt',
        'app',
        'server',
        'profileKey',
        'lineup',
      });
      fields(child(json, 'app'), {'version', 'platform'});
      fields(child(json, 'server'), {'id', 'name'});
      fields(child(json, 'lineup'), {'libraryIds', 'channelOrder', 'channels'});
      final channels = child(json, 'lineup')['channels']! as List;
      final written = {
        for (final channel in channels) ...(channel as Map).keys,
      };
      expect(written, {
        'id',
        'number',
        'name',
        'source',
        'playbackMode',
        'anchor',
        'shuffleSeed',
        'blockSize',
        'builderKey',
        'includeSpecials',
        'scheduleVersion',
        'scheduleTransition',
        'kind',
        'sourceLibraries',
        'sourceLibrariesIncomplete',
        'favorite',
      }, reason: reason);
      fields(child(channelIn(json, 0), 'source'), {
        'type',
        'libraryId',
        'libraryType',
        'includeWatched',
        'filters',
        'order',
      });
      fields(child(channelIn(json, 3), 'source'), {'type', 'playlistId'});
      final manual = child(channelIn(json, 4), 'source');
      fields(manual, {'type', 'items'});
      fields(child(manual['items'], 0), item);
      fields(child(channelIn(json, 5), 'source'), {
        'type',
        'interleave',
        'sources',
      });
      final transition = child(channelIn(json, 6), 'scheduleTransition');
      fields(transition, {'boundary', 'legacyCycleItems'});
      fields(child(transition['legacyCycleItems'], 0), item);
    });

    test('version 1 files stay readable', () {
      // Never regenerate this file. It stands for the ones people already have.
      final backup = decodeLineupBackup(
        File('test/persistence/fixtures/lineup-backup-v1.json')
            .readAsBytesSync(),
      );
      expect(
        lineupFingerprint(backup.lineup),
        lineupFingerprint(backupOf(backupChannels).lineup),
      );
    });

    test('the same lineup gives the same text', () {
      final reversed = [
        for (final channel in backupChannels)
          Channel.fromJson(
            channel.toJson()
              ..['sourceLibraries'] = {'1': 'Movies', '2': 'Shows'},
          ),
      ];
      expect(
        encodeLineupBackup(backupOf(reversed, libraryIds: {'2', '1'})),
        encodeLineupBackup(backupOf(backupChannels)),
      );
    });

    test('a lineup with no channels can be read', () {
      expect(roundTrip(backupOf(const [])).lineup.channels, isEmpty);
    });
  });

  group('reading', () {
    test('something else is not a backup', () {
      for (final bytes in [
        <int>[],
        [0xff, 0xfe, 0x00],
        utf8.encode('not json'),
        utf8.encode('[]'),
        utf8.encode('{"format":"other","version":9}'),
      ]) {
        expect(
          () => decodeLineupBackup(bytes),
          failsWith(LineupBackupProblem.notABackup),
        );
      }
    });

    test('a newer version is recognized before any other field', () {
      expectProblem({
        'format': 'lineup-backup',
        'version': 2,
        'surprise': true,
      }, LineupBackupProblem.newerVersion);
    });

    test('anything else wrong is damaged', () {
      void damaged(void Function(Map<String, Object?> json) change) {
        final json = decoded();
        change(json);
        expectProblem(json, LineupBackupProblem.damaged);
      }

      damaged((json) => json['version'] = 0);
      damaged((json) => json['version'] = 1.5);
      damaged((json) => json['version'] = '1');
      damaged((json) => json.remove('version'));
      damaged((json) => json['surprise'] = true);
      damaged((json) => json.remove('server'));
      damaged((json) => json['createdAt'] = 'yesterday');
      damaged((json) => json['profileKey'] = '');
      damaged((json) => child(json, 'app')['platform'] = 5);
      damaged((json) => child(json, 'lineup')['libraryIds'] = [1]);
      damaged((json) => child(json, 'lineup')['libraryIds'] = ['1', '1']);
      damaged((json) => child(json, 'lineup')['channelOrder'] = 'other');
      damaged((json) => channelIn(json, 1)['id'] = 'channel-1');
      damaged((json) => channelIn(json, 1)['number'] = 1);
      damaged((json) => channelIn(json, 0)['number'] = 1001);
      damaged((json) => channelIn(json, 0)['surprise'] = true);
    });

    test('failures never repeat what was in the file', () {
      final json = decoded();
      channelIn(json, 0)['number'] = 'a private title';
      try {
        decodeLineupBackup(utf8.encode(jsonEncode(json)));
        fail('must be refused');
      } on LineupBackupException catch (error) {
        expect('$error', 'LineupBackupException(damaged)');
      }
    });

    test('the size limit is checked before the content', () {
      expect(
        () => decodeLineupBackup(List.filled(maxLineupBackupBytes, 0x20)),
        failsWith(LineupBackupProblem.notABackup),
      );
      expect(
        () => decodeLineupBackup(List.filled(maxLineupBackupBytes + 1, 0x20)),
        failsWith(LineupBackupProblem.tooBig),
      );
    });

    test('1,000 channels fit, and one more does not', () {
      List<Channel> many(int count) => [
        for (var index = 1; index <= count; index++)
          Channel(
            id: 'c$index',
            number: index,
            name: 'Channel $index',
            source: const PlaylistSource('playlist-1'),
            playbackMode: PlaybackMode.shuffle,
            anchor: backupAnchor,
            shuffleSeed: index,
          ),
      ];
      expect(roundTrip(backupOf(many(1000))).lineup.channels, hasLength(1000));
      expect(
        () => roundTrip(backupOf(many(1001))),
        failsWith(LineupBackupProblem.damaged),
      );
    });

    test('very deep nesting is damaged, not a crash', () {
      final json = jsonEncode(decoded());
      const depth = 200000;
      void nested(String open, String inner, String close) => expect(
        () => decodeLineupBackup(
          utf8.encode(
            json.replaceFirst(
              '"source":{',
              '"source":${open * depth}$inner${close * depth},"was":{',
            ),
          ),
        ),
        failsWith(LineupBackupProblem.damaged),
      );
      nested('[', '', ']');
      nested(
        '{"type":"mixed","interleave":false,"sources":[',
        '{"type":"playlist","playlistId":"p"}',
        ']}',
      );
    });

    test('fields that were edited back in are dropped again', () {
      final json = decoded();
      child(child(channelIn(json, 4), 'source')['items'], 0)['summary'] =
          'edited in';
      final restored = decodeLineupBackup(utf8.encode(jsonEncode(json)));
      final source = restored.lineup.channels[4].source as ManualSource;
      expect(source.items.first.summary, isNull);
    });
  });

  group('matching', () {
    test('two devices agree on what is on', () {
      final received = roundTrip(backupOf(backupChannels)).lineup.channels;
      var moments = 0;
      for (final (index, sent) in backupChannels.indexed) {
        expect(scheduleFingerprint(received[index]), scheduleFingerprint(sent));
        final here = scheduleOf(sent);
        final there = scheduleOf(received[index]);
        for (var step = 0; step < 400; step++) {
          final at = DateTime.utc(
            2026,
            12,
            1,
          ).add(Duration(minutes: step * 97, seconds: step));
          final a = programAt(at, sent.anchor, here);
          final b = programAt(at, received[index].anchor, there);
          expect((b.item.id, b.start, b.end), (a.item.id, a.start, a.end));
          moments++;
        }
      }
      expect(moments, greaterThanOrEqualTo(2000));
    });

    test('a channel matches on its schedule, not on how it is labelled', () {
      final channel = backupChannels[6];
      Channel changed(void Function(Map<String, Object?> json) change) {
        final json = trimmedChannel(channel).toJson();
        change(json);
        return Channel.fromJson(json);
      }

      final fingerprint = scheduleFingerprint(channel);
      for (final same in [
        channel.copyWith(name: 'Other', number: 88, favorite: true),
        changed((json) => json['sourceLibraries'] = {'1': 'Renamed'}),
        trimmedChannel(channel),
      ]) {
        expect(scheduleFingerprint(same), fingerprint);
      }
      final block = backupChannels[2];
      Channel changedBlock(String field, Object value) =>
          Channel.fromJson(trimmedChannel(block).toJson()..[field] = value);
      expect({
        fingerprint,
        for (final different in [
          changed(
            (json) =>
                json['source'] = const PlaylistSource('playlist-1').toJson(),
          ),
          changed((json) => child(json, 'source')['order'] = 'addedDescending'),
          changed((json) => json['playbackMode'] = 'sequential'),
          changed((json) => json['shuffleSeed'] = 1),
          changed((json) => json['anchor'] = '2026-03-01T00:00:00.000Z'),
          changed((json) => json.remove('scheduleTransition')),
          changed(
            (json) => json
              ..remove('scheduleTransition')
              ..['scheduleVersion'] = 1,
          ),
          block,
          changedBlock('blockSize', 5),
          changedBlock('includeSpecials', false),
        ])
          scheduleFingerprint(different),
      }, hasLength(11));
    });

    test('a lineup matches unless the person changed something', () {
      final lineup = backupOf(backupChannels).lineup;
      final fingerprint = lineupFingerprint(lineup);
      ScopedLineup lineupOf(
        List<Channel> channels, {
        ChannelOrder order = ChannelOrder.mixed,
      }) => ScopedLineup(
        libraryIds: const {'2', '1'},
        channels: channels,
        currentChannelId: 'channel-2',
        channelOrder: order,
      );
      expect(lineupFingerprint(lineupOf(backupChannels)), fingerprint);
      expect(
        lineupFingerprint(roundTrip(backupOf(backupChannels)).lineup),
        fingerprint,
      );
      final [first, second, ...rest] = backupChannels;
      expect({
        fingerprint,
        lineupFingerprint(
          lineupOf([first.copyWith(name: 'New'), second, ...rest]),
        ),
        lineupFingerprint(
          lineupOf([first.copyWith(favorite: true), second, ...rest]),
        ),
        lineupFingerprint(lineupOf([second, first, ...rest])),
        lineupFingerprint(
          lineupOf(backupChannels, order: ChannelOrder.grouped),
        ),
        lineupFingerprint(lineup.withLibraryIds({'1'})),
      }, hasLength(6));
    });
  });
}

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/app/lineup_controller.dart';
import 'package:lineup_desktop/channels/channel.dart';
import 'package:lineup_desktop/channels/channel_filter.dart';
import 'package:lineup_desktop/channels/scheduler.dart';
import 'package:lineup_desktop/channels/schedule_worker.dart';
import 'package:lineup_desktop/guide/guide_controller.dart';
import 'package:lineup_desktop/persistence/app_store.dart';
import 'package:lineup_desktop/plex/plex_client.dart';
import 'package:lineup_desktop/plex/plex_models.dart';
import 'package:lineup_desktop/settings/lineup_settings.dart';

import '../support/test_doubles.dart';

void main() {
  ScheduleIndex shortSchedule(String id, {int seconds = 420}) => buildSchedule(
    [
      ChannelItem(
        id: id,
        title: id,
        duration: Duration(seconds: seconds),
      ),
    ],
    mode: PlaybackMode.sequential,
    seed: 0,
  );

  test(
    'portrait projects only requested rows and reuses them across rollover',
    () async {
      final lineup = _TestLineup(_channels(64));
      addTearDown(lineup.dispose);
      var now = DateTime(2026, 8, 13, 12, 29);
      var loads = 0;
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async {
          loads++;
          return shortSchedule(channel.id);
        },
      )..requestChannels(lineup.channels);
      addTearDown(guide.dispose);
      await _settle();
      expect(loads, 64);
      expect(guide.debugPortraitProjectionCount, 0);
      final id = lineup.channels.first.id;
      final start = guide.windowStart;
      final desktop = guide.row(id);
      final right = now.add(const Duration(minutes: 50));
      final programs = guide.portraitPrograms(id, right);
      expect(programs.first.isCurrentAt(now), isTrue);
      expect(programs.last.scheduled.end.isAfter(right), isTrue);
      expect(programs.length, lessThan(25));
      expect(guide.debugPortraitProjectionCount, 1);
      expect(guide.windowStart, start);
      expect(guide.windowEnd, start.add(Duration(hours: guide.guideHours)));
      expect(guide.row(id), same(desktop));
      now = now.add(const Duration(minutes: 1));
      guide.refreshForPresentation();
      expect(guide.windowStart, start.add(const Duration(minutes: 30)));
      expect(guide.row(id), isNot(same(desktop)));
      for (var frame = 0; frame < 100; frame++) {
        final through = right.add(Duration(seconds: frame * 15));
        expect(
          guide
              .portraitPrograms(id, through)
              .last
              .scheduled
              .end
              .isBefore(through),
          isFalse,
        );
      }
      expect(guide.debugPortraitProjectionCount, 1);
      expect(loads, 64);
      final generation = guide.scheduleGeneration;
      final end = now.add(const Duration(days: 1));
      final last = guide
          .portraitPrograms(
            id,
            end,
            from: end.subtract(const Duration(hours: 1)),
          )
          .last;
      expect(last.scheduled.start.isBefore(end), isTrue);
      expect(last.scheduled.end.isBefore(end), isFalse);
      guide.focusProgram(last, retainOutsideWindow: true);
      expect(guide.focusedProgram, same(last));
      expect(guide.selectedProgramId, isNull);
      guide.moveWindow(1);
      expect(guide.windowStart, start.add(const Duration(hours: 1)));
      expect(guide.focusedProgram, same(last));
      expect(
        guide.portraitPrograms(id, right).any((p) => p.isCurrentAt(now)),
        isTrue,
      );
      guide.moveHorizontal(1);
      expect(guide.focusedProgram!.id, guide.row(id).programs.first.id);
      guide.setSearchQuery('channel');
      lineup.setSettings(const LineupSettings(guideHours: 2));
      expect(guide.scheduleGeneration, generation);
      lineup.setChannels(lineup.channels.reversed.toList());
      expect(guide.scheduleGeneration, generation);
      lineup.setChannels(lineup.channels.skip(1).toList());
      expect(guide.scheduleGeneration, greaterThan(generation));
    },
  );

  testWidgets('portrait resumes a truncated projection at its exact boundary', (
    tester,
  ) async {
    final lineup = _TestLineup(_channels(1));
    addTearDown(lineup.dispose);
    final channel = lineup.channels.single;
    final now = channel.anchor;
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (_) async => shortSchedule('short', seconds: 2),
    )..requestViewport(0, 1);
    addTearDown(guide.dispose);
    await tester.pump();
    var notifications = 0;
    guide.addListener(() => notifications++);
    final through = now.add(const Duration(hours: 1));
    final first = guide.portraitPrograms(channel.id, through);
    expect(first, hasLength(1000));
    final last = first.last;
    expect(last.scheduled.end.isBefore(through), isTrue);
    await tester.pump();
    expect(notifications, 1);
    final extended = guide.portraitPrograms(channel.id, through);
    expect(extended[999], same(last));
    expect(extended[1000].scheduled.start, last.scheduled.end);
    expect(extended.last.scheduled.end.isBefore(through), isFalse);
    await tester.pump();
    expect(notifications, 1);
    expect(guide.debugPortraitProjectionCount, 2);
    final horizon = now.add(const Duration(hours: 24));
    final tail = guide.portraitPrograms(
      channel.id,
      horizon,
      from: horizon.subtract(const Duration(minutes: 5)),
    );
    expect(tail.last.scheduled.end.isAtSameMomentAs(horizon), isTrue);
  });

  test(
    'portrait drops evicted projections and sheet reacquires the index once',
    () async {
      final lineup = _TestLineup(_channels(2));
      addTearDown(lineup.dispose);
      final channel = lineup.channels.first;
      final now = channel.anchor;
      var loads = 0;
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        maximumCachedRows: 1,
        loadSchedule: (_) async => shortSchedule('load-${++loads}'),
      )..requestChannels([channel]);
      addTearDown(guide.dispose);
      await _settle();
      final end = now.add(const Duration(hours: 24));
      List<GuideProgram> portrait() => guide.portraitPrograms(channel.id, end);
      final inspected = portrait().last;
      expect(inspected.scheduled.item.id, 'load-1');
      final later = guide.laterPrograms(inspected);
      expect(later, hasLength(5));
      expect(later.first.scheduled.start, inspected.scheduled.end);
      for (var i = 1; i < later.length; i++) {
        expect(later[i].scheduled.start, later[i - 1].scheduled.end);
      }
      expect(portrait().last, same(inspected));
      guide.requestChannels([lineup.channels.last]);
      await _settle();
      expect(portrait(), isEmpty);
      expect(guide.laterPrograms(inspected), isEmpty);
      expect(guide.laterPrograms(inspected), isEmpty);
      await _settle();
      expect(loads, 3);
      expect(guide.laterPrograms(inspected).first.scheduled.item.id, 'load-3');
      expect(portrait().first.scheduled.item.id, 'load-3');
    },
  );

  test('portrait profile change, same-id edit, stale load and retry never restore old rows', () async {
    final lineup = _TestLineup(_channels(1));
    addTearDown(lineup.dispose);
    final channel = lineup.channels.first;
    final now = channel.anchor;
    final pending = <Completer<ScheduleIndex>>[];
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (_) {
        final result = Completer<ScheduleIndex>();
        pending.add(result);
        return result.future;
      },
    )..requestViewport(0, 1);
    addTearDown(guide.dispose);
    List<GuideProgram> portrait() =>
        guide.portraitPrograms(channel.id, now.add(const Duration(hours: 1)));
    pending.single.complete(shortSchedule('old'));
    await _settle();
    expect(portrait().first.scheduled.item.id, 'old');
    final generation = guide.scheduleGeneration;
    lineup.changeContentScope();
    expect(guide.scheduleGeneration, greaterThan(generation));
    expect(portrait(), isEmpty);
    guide.requestViewport(0, 1);
    lineup.setChannels([
      Channel.fromJson({...channel.toJson(), 'shuffleSeed': 42}),
    ]);
    guide.requestViewport(0, 1);
    pending[1].complete(shortSchedule('stale'));
    await _settle();
    expect(portrait(), isEmpty);
    pending[2].completeError(StateError('failed'));
    await _settle();
    expect(guide.row(channel.id).state, GuideLoadState.error);
    expect(portrait(), isEmpty);
    await guide.retry(channel.id);
    expect(portrait(), isEmpty);
    pending.last.complete(shortSchedule('fresh'));
    await _settle();
    expect(portrait().first.scheduled.item.id, 'fresh');
  });

  GuideProgram castProgram(String id) {
    final start = DateTime.utc(2026);
    return GuideProgram(
      channelId: 'channel',
      scheduled: ScheduledProgram(
        item: ChannelItem(
          id: id,
          title: 'Fixture',
          duration: const Duration(hours: 1),
          cast: [ChannelCastMember(name: 'Actor A')],
        ),
        start: start,
        end: start.add(const Duration(hours: 1)),
        elapsed: Duration.zero,
        index: 0,
        loop: 0,
      ),
    );
  }

  test('cast surface deduplicates, shares display data, isolates items, and caches noRicherData', () async {
    final lineup = _CastLineup(_channels(1));
    addTearDown(lineup.dispose);
    final guide = GuideController(lineup: lineup);
    addTearDown(guide.dispose);
    guide.requestViewport(0, 1);
    await guide.ensureCurrentProgram(lineup.channels.single.id);
    await _settle();
    expect(lineup.requests, isEmpty);
    final a = castProgram('a');
    final b = castProgram('b');
    for (var i = 0; i < 20; i++) {
      expect(guide.castFor(a).cast.single.portrait, isNull);
    }
    await _settle();
    expect(lineup.requests, ['a']);
    lineup.pending.removeAt(0).complete(const [
      PlexCastMember(name: 'Actor A', thumbPath: '/filled'),
    ]);
    await _settle();
    expect(guide.castFor(a).cast.single.portrait?.path, '/filled');
    expect(guide.castFor(b).cast.single.portrait, isNull);
    await _settle();
    lineup.pending.removeAt(0).complete(const [
      PlexCastMember(name: 'Unmatched'),
    ]);
    await _settle();
    for (var i = 0; i < 20; i++) {
      guide.castFor(b);
    }
    await _settle();
    expect(lineup.requests, ['a', 'b']);
    expect(a.scheduled.item.cast.single.portrait, isNull);
  });

  test('cast failures retry only after the fixed interval and use bounded enum diagnostics', () async {
    var now = DateTime.utc(2026);
    final lineup = _CastLineup(_channels(1));
    addTearDown(lineup.dispose);
    lineup.diagnostics.enabled = true;
    final guide = GuideController(lineup: lineup, clock: () => now);
    addTearDown(guide.dispose);
    final a = castProgram('a');
    guide.castFor(a);
    await _settle();
    lineup.pending
        .removeAt(0)
        .completeError(const PlexException('network-timeout', 'private'));
    await _settle();
    for (var i = 0; i < 10; i++) {
      guide.castFor(a);
    }
    now = now.add(
      GuideController.castFailureRetryInterval -
          const Duration(microseconds: 1),
    );
    guide.castFor(a);
    await _settle();
    expect(lineup.requests, ['a']);
    expect(lineup.diagnostics.entries.last.context, {
      'castOutcome': 'failed',
      'castFailure': 'timeout',
    });
    now = now.add(const Duration(microseconds: 1));
    guide.castFor(a);
    await _settle();
    expect(lineup.requests, ['a', 'a']);
    lineup.pending.removeAt(0).complete(const []);
    await _settle();
    expect(lineup.diagnostics.entries.last.context, {
      'castOutcome': 'noRicherData',
    });
  });

  test(
    'cast LRU is bounded, pending work is pinned, and concurrency is two',
    () async {
      final lineup = _CastLineup(_channels(1));
      addTearDown(lineup.dispose);
      final guide = GuideController(lineup: lineup);
      addTearDown(guide.dispose);
      for (var i = 0; i < 40; i++) {
        guide.castFor(castProgram('$i'));
      }
      await _settle();
      expect(lineup.requests, ['0', '1']);
      for (var i = 0; i < 40; i++) {
        guide.castFor(castProgram('$i'));
      }
      for (
        var batch = 0;
        batch < GuideController.maximumCachedCastEntries ~/ 2;
        batch++
      ) {
        final pending = lineup.pending.toList();
        lineup.pending.clear();
        expect(pending, hasLength(2));
        for (final completer in pending) {
          completer.complete(const []);
        }
        await _settle();
      }
      expect(
        lineup.requests,
        hasLength(GuideController.maximumCachedCastEntries),
      );
      guide.castFor(castProgram('0')); // Most recently used.
      guide.castFor(castProgram('new'));
      await _settle();
      lineup.pending.removeAt(0).complete(const []);
      await _settle();
      guide.castFor(castProgram('0'));
      guide.castFor(castProgram('1')); // Oldest completed entry was evicted.
      await _settle();
      expect(lineup.requests.where((id) => id == '0'), hasLength(1));
      expect(lineup.requests.where((id) => id == '1'), hasLength(2));
      lineup.pending.removeAt(0).complete(const []);
      await _settle();
    },
  );

  test(
    'cast generation retirement drops late results and disposal never notifies',
    () async {
      final lineup = _CastLineup(_channels(1));
      addTearDown(lineup.dispose);
      final guide = GuideController(lineup: lineup);
      final a = castProgram('a');
      guide.castFor(a);
      await _settle();
      final stale = lineup.pending.removeAt(0);
      lineup.changeContentScope();
      expect(guide.castFor(a).cast.single.portrait, isNull);
      await _settle();
      stale.complete(const [
        PlexCastMember(name: 'Actor A', thumbPath: '/stale'),
      ]);
      await _settle();
      expect(guide.castFor(a).cast.single.portrait, isNull);
      final current = lineup.pending.removeAt(0);
      var notifications = 0;
      guide.addListener(() => notifications++);
      guide.dispose();
      current.complete(const [
        PlexCastMember(name: 'Actor A', thumbPath: '/late'),
      ]);
      await _settle();
      expect(notifications, 0);
      expect(lineup.requests, ['a', 'a']);
    },
  );

  test(
    'visible Guide snapshot refreshes saved identity without loading again',
    () async {
      final old = _channels(1).single;
      final lineup = _TestLineup([old]);
      addTearDown(lineup.dispose);
      var requests = 0;
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async {
          requests++;
          return _schedule(channel);
        },
      );
      addTearDown(guide.dispose);
      guide.requestChannels(guide.channels);
      await _settle();
      final schedule = guide.row(old.id);
      expect(schedule.state, GuideLoadState.ready);
      final changed = Channel.fromJson({
        ...old.toJson(),
        'favorite': true,
        'kind': 'film',
        'sourceLibraries': {'movies': 'Archive'},
      });
      lineup.setChannels([changed]);
      guide.requestChannels(guide.channels);
      await _settle();
      expect(guide.channels.single.favorite, isTrue);
      expect(guide.channels.single.kind, ChannelKind.film);
      expect(guide.channels.single.libraryTitle, 'Archive');
      expect(requests, 1);
      expect(guide.row(old.id), same(schedule));
    },
  );

  test('successful load with failed projection owns error, evicts cache, and retries', () async {
    final lineup = _TestLineup(_channels(1));
    addTearDown(lineup.dispose);
    var fail = true;
    var requests = 0;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        requests++;
        if (!fail) return _schedule(channel);
        return buildSchedule(
          [
            const ChannelItem(
              id: 'long',
              title: 'Long',
              duration: Duration(microseconds: 8640000000000000000),
            ),
          ],
          mode: PlaybackMode.sequential,
          seed: 1,
        );
      },
    );
    addTearDown(guide.dispose);
    final id = lineup.channels.single.id;
    guide.requestChannels(lineup.channels);
    await _settle();
    expect(guide.row(id).state, GuideLoadState.error);
    expect(guide.row(id).error, isA<ScheduleBuildException>());
    expect(guide.activeLoadCount, 0);
    expect(guide.currentProgram(id), isNull);
    fail = false;
    await guide.retry(id);
    await _settle();
    expect(requests, 2);
    expect(guide.row(id).state, GuideLoadState.ready);
    expect(guide.currentProgram(id), isNotNull);
  });

  test('cached Guide projection failure during later presentation evicts and retries', () async {
    final lineup = _TestLineup(_channels(1));
    addTearDown(lineup.dispose);
    var now = DateTime.utc(2026, 1, 1);
    final boundary = now.add(const Duration(days: 1));
    var requests = 0;
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) async {
        requests++;
        return buildSchedule(
          [
            const ChannelItem(
              id: 'long',
              title: 'Long',
              duration: Duration(microseconds: 8640000000000000000),
            ),
          ],
          mode: PlaybackMode.sequential,
          seed: 1,
          transition: ScheduleTransition(
            boundary: boundary,
            legacyCycleItems: _schedule(channel).items,
          ),
        );
      },
    );
    addTearDown(guide.dispose);
    final id = lineup.channels.single.id;
    guide.requestChannels(lineup.channels);
    await _settle();
    expect(guide.row(id).state, GuideLoadState.ready);
    now = boundary;
    guide.refreshForPresentation();
    expect(guide.row(id).state, GuideLoadState.error);
    expect(guide.row(id).error, isA<ScheduleBuildException>());
    expect(guide.currentProgram(id), isNull);
    now = boundary.subtract(const Duration(days: 1));
    guide.playToNow();
    await guide.retry(id);
    await _settle();
    expect(requests, 2);
    expect(guide.row(id).state, GuideLoadState.ready);
  });

  testWidgets('NF-29 query projection failure publishes once after the frame', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final lineup = _TestLineup(_channels(1));
    addTearDown(lineup.dispose);
    var now = DateTime.utc(2026, 1, 1);
    final boundary = now.add(const Duration(days: 1));
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) async => buildSchedule(
        [
          const ChannelItem(
            id: 'long',
            title: 'Long',
            duration: Duration(microseconds: 8640000000000000000),
          ),
        ],
        mode: PlaybackMode.sequential,
        seed: 1,
        transition: ScheduleTransition(
          boundary: boundary,
          legacyCycleItems: _schedule(channel).items,
        ),
      ),
    );
    addTearDown(guide.dispose);
    final id = lineup.channels.single.id;
    guide.requestChannels(lineup.channels);
    await tester.pump();
    expect(guide.row(id).state, GuideLoadState.ready);
    var notifications = 0;
    guide.addListener(() => notifications++);

    now = boundary;
    expect(guide.currentProgram(id), isNull);
    expect(guide.row(id).state, GuideLoadState.error);
    expect(notifications, 0);

    await tester.pump();
    expect(notifications, 1);
  });

  testWidgets(
    'build query failures coalesce and retire with invalidation or disposal',
    (tester) async {
      for (final retirement in ['none', 'invalidation', 'disposal']) {
        await tester.pumpWidget(const SizedBox.shrink());
        final lineup = _TestLineup(_channels(2));
        var now = DateTime.utc(2026, 1, 1);
        final boundary = now.add(const Duration(days: 1));
        final guide = GuideController(
          lineup: lineup,
          clock: () => now,
          loadSchedule: (channel) async => buildSchedule(
            [
              const ChannelItem(
                id: 'long',
                title: 'Long',
                duration: Duration(microseconds: 8640000000000000000),
              ),
            ],
            mode: PlaybackMode.sequential,
            seed: 1,
            transition: ScheduleTransition(
              boundary: boundary,
              legacyCycleItems: _schedule(channel).items,
            ),
          ),
        );
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);
        guide.requestChannels(lineup.channels);
        await tester.pump();
        for (final channel in lineup.channels) {
          expect(guide.row(channel.id).state, GuideLoadState.ready);
        }
        final publications = <SchedulerPhase>[];
        guide.addListener(() {
          publications.add(WidgetsBinding.instance.schedulerPhase);
        });
        now = boundary;
        await tester.pumpWidget(
          Builder(
            builder: (context) {
              for (final channel in lineup.channels) {
                expect(guide.currentProgram(channel.id), isNull);
                expect(guide.row(channel.id).state, GuideLoadState.error);
              }
              expect(
                publications,
                isEmpty,
                reason: 'No publication during build',
              );
              if (retirement == 'invalidation') {
                lineup.changeContentScope();
                publications.clear();
              } else if (retirement == 'disposal') {
                guide.dispose();
              }
              return const SizedBox.shrink();
            },
          ),
        );
        expect(
          publications,
          retirement == 'none' ? [SchedulerPhase.postFrameCallbacks] : isEmpty,
          reason: retirement,
        );
        await tester.pump();
        expect(publications.length, retirement == 'none' ? 1 : 0);
        await tester.pumpWidget(const SizedBox.shrink());
        guide.dispose();
        lineup.dispose();
      }
    },
  );

  test('NF-29 one successful row load publishes once', () async {
    final lineup = _TestLineup(_channels(1));
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    var notifications = 0;
    guide.addListener(() => notifications++);

    guide.requestViewport(0, 1);
    await _settle();

    expect(guide.row('channel-0').state, GuideLoadState.ready);
    expect(guide.activeLoadCount, 0);
    expect(notifications, 1);
  });

  test(
    'NF-29 stale final load publishes its active-count change once',
    () async {
      final lineup = _TestLineup(_channels(1));
      addTearDown(lineup.dispose);
      final staleLoad = Completer<ScheduleIndex>();
      final guide = GuideController(
        lineup: lineup,
        maximumConcurrentLoads: 1,
        loadSchedule: (_) => staleLoad.future,
      );
      addTearDown(guide.dispose);
      var notifications = 0;
      guide.addListener(() => notifications++);

      guide.requestViewport(0, 1);
      expect(guide.activeLoadCount, 1);
      lineup.changeContentScope();
      notifications = 0;

      staleLoad.complete(_schedule(lineup.channels.single));
      await _settle();

      expect(guide.activeLoadCount, 0);
      expect(guide.row('channel-0').state, GuideLoadState.loading);
      expect(notifications, 1);
    },
  );

  test(
    'NF-29 stale completion publishes after pumping current queued work',
    () async {
      final lineup = _TestLineup(_channels(2));
      addTearDown(lineup.dispose);
      final staleLoad = Completer<ScheduleIndex>();
      final currentLoad = Completer<ScheduleIndex>();
      final queuedLoad = Completer<ScheduleIndex>();
      final attempts = <String, int>{};
      final started = <String>[];
      final guide = GuideController(
        lineup: lineup,
        maximumConcurrentLoads: 1,
        loadSchedule: (channel) {
          final attempt = attempts.update(
            channel.id,
            (value) => value + 1,
            ifAbsent: () => 1,
          );
          started.add(channel.id);
          if (channel.id == 'channel-0' && attempt == 1) {
            return staleLoad.future;
          }
          if (channel.id == 'channel-0') return currentLoad.future;
          return queuedLoad.future;
        },
      );
      addTearDown(guide.dispose);
      var notifications = 0;
      guide.addListener(() => notifications++);

      guide.requestViewport(0, 1);
      expect(started, ['channel-0']);
      lineup.changeContentScope();
      notifications = 0;
      guide.requestViewport(0, 1);
      expect(guide.activeLoadCount, 1);

      staleLoad.complete(_schedule(lineup.channels.first));
      await _settle();

      expect(started, ['channel-0', 'channel-0']);
      expect(guide.activeLoadCount, 1);
      expect(guide.row('channel-0').state, GuideLoadState.loading);
      expect(notifications, 1);

      currentLoad.complete(_schedule(lineup.channels.first));
      await _settle();
      queuedLoad.complete(_schedule(lineup.channels[1]));
      await _settle();
      expect(guide.activeLoadCount, 0);
    },
  );

  test(
    'bulk retry includes offscreen failures and preserves concurrency bound',
    () async {
      final lineup = _TestLineup(_channels(20));
      final attempts = <String, int>{};
      final pending = <String, Completer<ScheduleIndex>>{};
      final guide = GuideController(
        lineup: lineup,
        maximumCachedRows: 4,
        loadSchedule: (channel) {
          final attempt = attempts.update(
            channel.id,
            (value) => value + 1,
            ifAbsent: () => 1,
          );
          if (attempt == 1) return Future.error(StateError('offline'));
          return (pending[channel.id] = Completer<ScheduleIndex>()).future;
        },
      );
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      guide.requestChannels(lineup.channels);
      for (var i = 0; i < 25; i++) {
        await _settle();
      }
      expect(attempts.length, 20);
      expect(attempts.values, everyElement(1));
      expect(guide.cachedRowCount, 4);
      expect(guide.row('channel-0').error, isNull, reason: 'payload evicted');
      expect(guide.row('channel-19').error, isNotNull);
      guide.setSearchQuery('Channel 0');
      expect(guide.channels.single.id, 'channel-0');
      guide.retryFailedRows();
      guide.retryFailedRows();
      expect(
        guide.activeLoadCount,
        lessThanOrEqualTo(guide.maximumConcurrentLoads),
      );
      for (var i = 0; i < 25; i++) {
        guide.retryFailedRows();
        for (final entry in pending.entries.toList()) {
          if (!entry.value.isCompleted) {
            await guide.retry(entry.key);
            guide.requestChannels([
              lineup.channels.firstWhere((c) => c.id == entry.key),
            ]);
          }
        }
        expect(guide.activeLoadCount, lessThanOrEqualTo(4));
        expect(guide.cachedRowCount, lessThanOrEqualTo(4));
        for (final entry in pending.entries.toList()) {
          if (!entry.value.isCompleted) {
            entry.value.complete(
              _schedule(lineup.channels.firstWhere((c) => c.id == entry.key)),
            );
          }
        }
        await _settle();
      }
      expect(attempts.values, everyElement(2));
      expect(attempts.length, 20);
      expect(pending.keys.toSet(), lineup.channels.map((c) => c.id).toSet());
      expect(guide.activeLoadCount, 0);
      expect(guide.cachedRowCount, 4);
      expect(guide.row('channel-19').state, GuideLoadState.ready);
      guide.setSearchQuery('');
      guide.retryFailedRows();
      await _settle();
      expect(attempts.values, everyElement(2));
    },
  );

  test('window rounding preserves a UTC clock', () {
    final lineup = _TestLineup(_channels(1));
    addTearDown(lineup.dispose);
    final guide = GuideController(
      lineup: lineup,
      clock: () => DateTime.utc(2026, 1, 15, 3, 17),
    );
    addTearDown(guide.dispose);

    expect(guide.windowStart, DateTime.utc(2026, 1, 15, 3));
    expect(guide.windowStart.isUtc, isTrue);
  });

  test('local half-hour rounding preserves both Eastern DST folds', () {
    final cases = [
      (
        instant: DateTime.utc(2026, 11, 1, 5, 47, 12, 345, 678),
        expected: DateTime.utc(2026, 11, 1, 5, 30),
        offset: const Duration(hours: -4),
      ),
      (
        instant: DateTime.utc(2026, 11, 1, 6, 47, 12, 345, 678),
        expected: DateTime.utc(2026, 11, 1, 6, 30),
        offset: const Duration(hours: -5),
      ),
      (
        instant: DateTime.utc(2026, 3, 8, 6, 47),
        expected: DateTime.utc(2026, 3, 8, 6, 30),
        offset: const Duration(hours: -5),
      ),
      (
        instant: DateTime.utc(2026, 3, 8, 7, 17),
        expected: DateTime.utc(2026, 3, 8, 7),
        offset: const Duration(hours: -4),
      ),
      (
        instant: DateTime.utc(2026, 1, 2, 5, 17),
        expected: DateTime.utc(2026, 1, 2, 5),
        offset: const Duration(hours: -5),
      ),
    ];
    if (cases.any((c) => c.instant.toLocal().timeZoneOffset != c.offset)) {
      markTestSkipped(
        'Requires Eastern DST offsets; use the documented timezone setup.',
      );
      return;
    }
    final lineup = _TestLineup(_channels(1));
    addTearDown(lineup.dispose);
    for (final c in cases) {
      final local = c.instant.toLocal();
      final guide = GuideController(lineup: lineup, clock: () => local);
      expect(guide.windowStart.toUtc(), c.expected);
      expect(guide.windowStart.isUtc, isFalse);
      expect(guide.windowStart.minute, anyOf(0, 30));
      expect(guide.windowStart.timeZoneOffset, c.offset);
      guide.playToNow();
      expect(guide.windowStart.toUtc(), c.expected);
      expect(guide.windowStart.isUtc, isFalse);
      expect(guide.windowStart.timeZoneOffset, c.offset);
      guide.dispose();
    }
  });

  test('live clock advances current focus and window without repeated schedule work', () async {
    var now = DateTime(2026, 8, 13, 23, 47);
    final lineup = _TestLineup(
      _channels(2),
      scenario: LineupScenario(settings: const LineupSettings(guideHours: 2)),
    );
    final loads = <String, int>{};
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) async {
        loads.update(channel.id, (n) => n + 1, ifAbsent: () => 1);
        return _schedule(channel);
      },
    );
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);
    guide.requestViewport(0, 2);
    await _settle();
    guide.moveVertical(1);
    final channel = guide.focusedChannelId;
    var notifications = 0;
    guide.addListener(() => notifications++);
    final row = guide.row(channel!);
    for (var i = 0; i < 100; i++) {
      guide.refreshForPresentation();
    }
    expect(guide.row(channel), same(row));
    expect(notifications, 0);
    expect(guide.followingLive, isTrue);
    now = DateTime(2026, 8, 14, 2, 17);
    guide.refreshForPresentation();
    expect(guide.windowStart, DateTime(2026, 8, 14, 2));
    expect(guide.focusedChannelId, channel);
    expect(guide.focusedProgram!.id, guide.currentProgram(channel)!.id);
    expect(notifications, 1);
    final rolled = guide.row(channel);
    for (var i = 0; i < 100; i++) {
      guide.refreshForPresentation();
    }
    expect(guide.row(channel), same(rolled));
    expect(notifications, 1);
    expect(loads.values, everyElement(1));
  });

  test(
    'live focus advances within one half-hour without reprojecting rows',
    () async {
      var now = DateTime(2026, 8, 13, 12, 7);
      final lineup = _TestLineup(_channels(1));
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async => buildSchedule(
          [
            const ChannelItem(
              id: 'a',
              title: 'First',
              duration: Duration(minutes: 10),
            ),
            const ChannelItem(
              id: 'b',
              title: 'Next',
              duration: Duration(minutes: 10),
            ),
          ],
          mode: PlaybackMode.sequential,
          seed: 0,
        ),
      );
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      guide.requestViewport(0, 1);
      await _settle();
      final row = guide.row('channel-0');
      final old = guide.focusedProgram!.id;
      now = DateTime(2026, 8, 13, 12, 10);
      guide.refreshForPresentation();
      expect(guide.row('channel-0'), same(row));
      expect(guide.windowStart, DateTime(2026, 8, 13, 12));
      expect(guide.focusedProgram!.id, isNot(old));
      expect(guide.focusedProgram!.id, guide.currentProgram('channel-0')!.id);
    },
  );

  test('live rollover preserves failed rows until explicit retry', () async {
    var now = DateTime(2026, 8, 13, 12, 47);
    final lineup = _TestLineup(_channels(1));
    var attempts = 0;
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) async {
        attempts++;
        if (attempts == 1) throw StateError('synthetic offline');
        return _schedule(channel);
      },
    );
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);
    guide.requestViewport(0, 1);
    await _settle();
    final failed = guide.row('channel-0');
    expect(failed.state, GuideLoadState.error);
    now = now.add(const Duration(hours: 4));
    guide.refreshForPresentation();
    guide.requestViewport(0, 1);
    await _settle();
    expect(guide.row('channel-0'), same(failed));
    expect(attempts, 1);
    await guide.retry('channel-0');
    await _settle();
    expect(attempts, 2);
    expect(guide.row('channel-0').state, GuideLoadState.ready);
  });

  test('live window retains explicitly inspected program even after it leaves projection', () async {
    var now = DateTime(2026, 8, 13, 12, 47);
    final lineup = _TestLineup(_channels(2));
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) async => _schedule(channel),
    );
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);
    guide.requestViewport(0, 2);
    await _settle();
    final inspected = guide.row('channel-1').programs[1];
    guide.focusProgram(inspected);
    now = now.add(const Duration(hours: 5));
    guide.refreshForPresentation();
    expect(guide.followingLive, isTrue);
    expect(guide.windowStart, DateTime(2026, 8, 13, 17, 30));
    expect(
      guide.row('channel-1').programs.any((p) => p.id == inspected.id),
      isFalse,
    );
    expect(guide.focusedProgram!.id, inspected.id);
    expect(guide.focusedProgram!.scheduled, inspected.scheduled);
    guide.playToNow();
    expect(guide.focusedProgram!.id, guide.currentProgram('channel-1')!.id);
    guide.moveHorizontal(-1);
    final header = guide.focusedProgramId;
    now = now.add(const Duration(hours: 1));
    guide.refreshForPresentation();
    expect(guide.focusedProgramId, header);
    lineup.changeContentScope();
    guide.requestViewport(0, 2);
    await _settle();
    expect(
      guide.focusedProgram!.id,
      guide.currentProgram(guide.focusedChannelId!)!.id,
    );
  });

  test('pending inspected navigation recovers the retained airing after clock rollover', () async {
    var now = DateTime(2026, 8, 13, 12, 17);
    final lineup = _TestLineup(
      _channels(2),
      scenario: LineupScenario(currentChannelId: 'channel-0'),
    );
    final target = Completer<ScheduleIndex>();
    final guide = GuideController(
      lineup: lineup,
      clock: () => now,
      loadSchedule: (channel) => channel.id == 'channel-1'
          ? target.future
          : Future.value(_schedule(channel)),
    );
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);
    guide.requestChannels(lineup.channels);
    await _settle();
    guide.selectProgram(guide.focusedProgram!);
    expect(guide.selectedChannelId, 'channel-0');
    expect(guide.selectedProgramId, guide.focusedProgramId);
    final retained = guide.focusTime;
    guide.moveVertical(1);
    expect(guide.focusedProgram, isNull);

    now = now.add(const Duration(hours: 5));
    guide.refreshForPresentation();
    expect(guide.focusTime, retained);
    final selectionAfterRollover = (
      channelId: guide.selectedChannelId,
      programId: guide.selectedProgramId,
    );
    expect(selectionAfterRollover, (channelId: null, programId: null));
    final tunedAfterRollover = lineup.currentChannelId;
    expect(tunedAfterRollover, 'channel-0');
    target.complete(_schedule(lineup.channels.last));
    await _settle();

    expect(guide.focusedChannelId, 'channel-1');
    expect(guide.focusedProgram!.isCurrentAt(retained), isTrue);
    expect(guide.focusedProgram!.isCurrentAt(now), isFalse);
    expect(guide.focusTime, retained);
    expect(guide.selectedChannelId, selectionAfterRollover.channelId);
    expect(guide.selectedProgramId, selectionAfterRollover.programId);
    expect(lineup.currentChannelId, tunedAfterRollover);
    expect(
      guide
          .row('channel-1')
          .programs
          .any((p) => p.id == guide.focusedProgramId),
      isFalse,
    );
  });

  test('later intent retires pending program navigation', () async {
    for (final action in [
      'header',
      'newer target',
      'Now',
      'invalidation',
      'filter',
      'disposal',
    ]) {
      var now = DateTime(2026, 8, 13, 12, 17);
      final lineup = _TestLineup(_channels(3));
      final target = Completer<ScheduleIndex>();
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) => channel.id == 'channel-1'
            ? target.future
            : Future.value(_schedule(channel)),
      );
      guide.requestChannels(lineup.channels);
      await _settle();
      guide.focusProgram(guide.focusedProgram!);
      guide.moveVertical(1);
      expect(guide.focusedProgram, isNull, reason: action);
      final retained = guide.focusTime;
      now = now.add(const Duration(minutes: 40));
      switch (action) {
        case 'header':
          guide.moveHorizontal(-1);
        case 'newer target':
          guide.moveVertical(1);
        case 'Now':
          guide.playToNow();
        case 'invalidation':
          lineup.changeContentScope();
        case 'filter':
          guide.setSearchQuery('Channel 0');
        case 'disposal':
          guide.dispose();
      }
      final latestChannel = guide.focusedChannelId;
      final latestProgram = guide.focusedProgramId;
      target.complete(_schedule(lineup.channels[1]));
      await _settle();
      expect(guide.focusedChannelId, latestChannel, reason: action);
      if (action == 'Now') {
        expect(guide.focusedProgram!.isCurrentAt(now), isTrue);
        expect(guide.focusTime, now);
        expect(guide.focusTime, isNot(retained));
      } else {
        expect(guide.focusedProgramId, latestProgram, reason: action);
      }
      expect(guide.selectedProgramId, isNull, reason: action);
      if (action != 'disposal') guide.dispose();
      lineup.dispose();
    }
  });

  test(
    'browsing earlier and later preserves its window and inspection until Now',
    () async {
      var now = DateTime(2026, 8, 13, 12, 47);
      final lineup = _TestLineup(_channels(1));
      final guide = GuideController(
        lineup: lineup,
        clock: () => now,
        loadSchedule: (channel) async => _schedule(channel),
      );
      addTearDown(guide.dispose);
      addTearDown(lineup.dispose);
      guide.requestViewport(0, 1);
      await _settle();
      guide.moveWindow(6);
      guide.moveWindow(-1);
      final browsed = guide.windowStart;
      final inspected = guide.row('channel-0').programs[1];
      guide.focusProgram(inspected);
      now = now.add(const Duration(hours: 8));
      guide.refreshForPresentation();
      expect(guide.windowStart, browsed);
      expect(guide.focusedProgram!.id, inspected.id);
      expect(guide.nowOffScreen, isTrue);
      guide.playToNow();
      expect(guide.followingLive, isTrue);
      expect(guide.nowOffScreen, isFalse);
      now = now.add(const Duration(minutes: 30));
      guide.refreshForPresentation();
      expect(guide.windowStart, DateTime(2026, 8, 13, 21));
    },
  );

  test(
    'live progression follows actual instants through Eastern DST transitions',
    () async {
      for (final (before, after, expected) in [
        (
          DateTime.utc(2026, 11, 1, 5, 17),
          DateTime.utc(2026, 11, 1, 5, 47),
          DateTime.utc(2026, 11, 1, 5, 30),
        ),
        (
          DateTime.utc(2026, 11, 1, 5, 47),
          DateTime.utc(2026, 11, 1, 6, 17),
          DateTime.utc(2026, 11, 1, 6),
        ),
        (
          DateTime.utc(2026, 11, 1, 6, 17),
          DateTime.utc(2026, 11, 1, 6, 47),
          DateTime.utc(2026, 11, 1, 6, 30),
        ),
        (
          DateTime.utc(2026, 3, 8, 6, 47),
          DateTime.utc(2026, 3, 8, 7, 17),
          DateTime.utc(2026, 3, 8, 7),
        ),
      ]) {
        var now = before.toLocal();
        final lineup = _TestLineup(_channels(1));
        final guide = GuideController(
          lineup: lineup,
          clock: () => now,
          loadSchedule: (channel) async => _schedule(channel),
        );
        guide.requestViewport(0, 1);
        await _settle();
        now = after.toLocal();
        guide.refreshForPresentation();
        expect(guide.windowStart.toUtc(), expected);
        expect(guide.windowStart.isUtc, isFalse);
        expect(guide.focusedProgram!.id, guide.currentProgram('channel-0')!.id);
        guide.dispose();
        lineup.dispose();
      }
    },
  );

  test('cardinality does not determine loaded or retained row count', () async {
    for (final count in [0, 1, 10, 200, 500, 1000]) {
      final lineup = _TestLineup(_channels(count));
      var loads = 0;
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async {
          loads++;
          return _schedule(channel);
        },
        clock: () => DateTime(2026, 8, 13, 12),
      );

      guide.requestViewport((count - 5).clamp(0, count), 5);
      await _settle();

      expect(loads, lessThanOrEqualTo(14), reason: '$count channels');
      expect(guide.cachedRowCount, lessThanOrEqualTo(14));
      expect(guide.channels, hasLength(count));
      guide.dispose();
      lineup.dispose();
    }
  });

  test(
    'stable identity survives reorder and falls back near deletion',
    () async {
      final lineup = _TestLineup(_channels(10, nonContiguous: true));
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
        clock: () => DateTime(2026, 8, 13, 12),
      );
      guide.moveVertical(5);
      final selected = guide.focusedChannelId;

      lineup.setChannels(lineup.channels.reversed.toList());
      expect(guide.focusedChannelId, selected);

      final selectedIndex = lineup.channels.indexWhere(
        (channel) => channel.id == selected,
      );
      final expectedFallback = lineup.channels[selectedIndex + 1].id;
      lineup.setChannels(
        lineup.channels.where((channel) => channel.id != selected).toList(),
      );
      expect(guide.focusedChannelId, expectedFallback);

      guide.dispose();
      lineup.dispose();
    },
  );

  test('lineup comparison preserves value-equal rebuilt sources', () async {
    final channel = _channels(1).single;
    final lineup = _TestLineup([channel]);
    var loads = 0;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        loads++;
        return _schedule(channel);
      },
    )..requestViewport(0, 1);
    await _settle();

    Channel copy(ContentSource source, {String? builderKey}) => Channel(
      id: channel.id,
      number: channel.number,
      name: channel.name,
      source: source,
      playbackMode: channel.playbackMode,
      anchor: channel.anchor,
      shuffleSeed: channel.shuffleSeed,
      blockSize: channel.blockSize,
      builderKey: builderKey,
    );

    lineup.setChannels([
      copy(channel.source, builderKey: 'replacement-provenance'),
    ]);
    guide.requestViewport(0, 1);
    await _settle();
    expect(loads, 1);

    final items = (channel.source as ManualSource).items;
    lineup.setChannels([copy(ManualSource(List.of(items)))]);
    guide.requestViewport(0, 1);
    await _settle();
    expect(loads, 1);

    lineup.setChannels([
      copy(
        ManualSource([
          ChannelItem(
            id: items.first.id,
            title: 'Changed title',
            duration: items.first.duration,
            showTitle: items.first.showTitle,
            showThumb: items.first.showThumb,
            poster: items.first.poster,
          ),
          ...items.skip(1),
        ]),
      ),
    ]);
    guide.requestViewport(0, 1);
    await _settle();
    expect(loads, 2);

    guide.dispose();
    lineup.dispose();
  });

  test('cast changes make Guide channel content non-current', () async {
    Channel channel(List<ChannelCastMember> cast) => Channel(
      id: 'cast-channel',
      number: 1,
      name: 'Cast',
      source: ManualSource([
        ChannelItem(
          id: 'episode',
          title: 'Episode',
          duration: const Duration(hours: 1),
          cast: cast,
        ),
      ]),
      playbackMode: PlaybackMode.sequential,
      anchor: DateTime(2026, 8, 13),
      shuffleSeed: 1,
    );

    final lineup = _TestLineup([
      channel([ChannelCastMember(name: 'Avery Vale')]),
    ]);
    var loads = 0;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (value) async {
        loads++;
        return _schedule(value);
      },
    )..requestViewport(0, 1);
    await _settle();

    lineup.setChannels([
      channel([ChannelCastMember(name: 'Avery Vale', role: 'Detective Rowan')]),
    ]);
    guide.requestViewport(0, 1);
    await _settle();

    expect(loads, 2);
    guide.dispose();
    lineup.dispose();
  });

  test('stale schedule result cannot repopulate a replaced lineup', () async {
    final old = _channels(1).single;
    final next = _channels(1, idPrefix: 'new').single;
    final lineup = _TestLineup([old]);
    final oldLoad = Completer<ScheduleIndex>();
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) => channel.id == old.id
          ? oldLoad.future
          : Future.value(_schedule(channel)),
      clock: () => DateTime(2026, 8, 13, 12),
    );
    guide.requestViewport(0, 1);
    lineup.setChannels([next]);
    guide.requestViewport(0, 1);
    oldLoad.complete(_schedule(old));
    await _settle();

    expect(guide.channels.single.id, next.id);
    expect(guide.row(old.id).state, GuideLoadState.loading);
    expect(guide.row(next.id).state, GuideLoadState.ready);

    guide.dispose();
    lineup.dispose();
  });

  test('content scope invalidates same-shaped schedules and artwork', () async {
    final lineup = _ArtworkLineup(_channels(1));
    var loads = 0;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        loads++;
        return _schedule(channel);
      },
    )..requestViewport(0, 1);
    await _settle();
    expect(loads, 1);

    final start = DateTime(2026, 8, 13, 12);
    final staleArtwork = guide.artworkFor(
      GuideProgram(
        channelId: lineup.channels.single.id,
        scheduled: ScheduledProgram(
          item: ChannelItem(
            id: 'old-art',
            title: 'Old artwork',
            duration: Duration(hours: 1),
            poster: Uri.parse('/old'),
          ),
          start: start,
          end: start.add(const Duration(hours: 1)),
          elapsed: Duration.zero,
          index: 0,
          loop: 0,
        ),
      ),
    );

    lineup.changeContentScope();
    lineup.completeArtwork();
    guide.requestViewport(0, 1);
    await _settle();

    expect(loads, 2);
    expect(await staleArtwork, isNull);
    expect(guide.row(lineup.channels.single.id).state, GuideLoadState.ready);
    guide.dispose();
    lineup.dispose();
  });

  test('time navigation reuses the bounded schedule index cache', () async {
    final lineup = _TestLineup(_channels(1));
    var loads = 0;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        loads++;
        return _schedule(channel);
      },
      clock: () => DateTime(2026, 8, 13, 12),
    );
    guide.requestViewport(0, 1);
    await _settle();
    for (var index = 0; index < 20; index++) {
      guide.moveHorizontal(1);
    }
    guide.requestViewport(0, 1);
    await _settle();

    expect(loads, 1);
    expect(guide.row(lineup.channels.single.id).state, GuideLoadState.ready);

    guide.dispose();
    lineup.dispose();
  });

  test(
    'cached schedules reproject synchronously across a half-hour shift',
    () async {
      final lineup = _TestLineup(_channels(1));
      var loads = 0;
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async {
          loads++;
          return _schedule(channel);
        },
        clock: () => DateTime(2026, 8, 13, 12),
      );
      guide.requestViewport(0, 1);
      await _settle();
      expect(guide.row('channel-0').state, GuideLoadState.ready);
      guide.selectProgram(guide.row('channel-0').programs[2]);
      final selected = guide.selectedProgramId;

      var shifted = false;
      for (var index = 0; index < 60; index++) {
        final before = guide.windowStart;
        guide.moveHorizontal(1);
        if (guide.windowStart != before) {
          shifted = true;
          expect(guide.row('channel-0').state, GuideLoadState.ready);
          break;
        }
      }

      expect(shifted, isTrue);
      expect(loads, 1);
      expect(guide.selectedProgramId, selected);
      guide.dispose();
      lineup.dispose();
    },
  );

  test('jumping to now keeps cached rows ready without reloading', () async {
    var now = DateTime(2026, 8, 13, 12);
    final lineup = _TestLineup(_channels(1));
    var loads = 0;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        loads++;
        return _schedule(channel);
      },
      clock: () => now,
    );
    guide.requestViewport(0, 1);
    await _settle();

    now = now.add(const Duration(hours: 1));
    guide.playToNow();

    expect(guide.row('channel-0').state, GuideLoadState.ready);
    expect(loads, 1);
    guide.dispose();
    lineup.dispose();
  });

  test('tuning resolves now after the Guide browses another window', () async {
    final lineup = _TestLineup(_channels(65));
    final oldest = lineup.channels.first;
    final pending = lineup.channels.last;
    final pendingSchedule = Completer<ScheduleIndex>();
    final loads = <String, int>{};
    final now = DateTime(2026, 8, 13, 12);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        loads.update(channel.id, (count) => count + 1, ifAbsent: () => 1);
        return channel == pending ? pendingSchedule.future : _schedule(channel);
      },
      clock: () => now,
    );
    addTearDown(guide.dispose);
    addTearDown(lineup.dispose);
    guide.requestChannels(lineup.channels.take(64));
    await _settle();
    expect(guide.cachedRowCount, 64);
    expect(guide.activeLoadCount, 0);
    guide.moveWindow(12);
    expect(guide.nowOffScreen, isTrue);

    guide.requestChannels([pending]);
    expect(guide.activeLoadCount, 1);
    expect(guide.row(oldest.id).state, GuideLoadState.loading);
    guide.requestChannels([oldest]);
    expect(guide.row(oldest.id).state, GuideLoadState.ready);
    expect(loads[oldest.id], 1);

    pendingSchedule.complete(_schedule(pending));
    await _settle();
    final current = await guide.ensureCurrentProgram(oldest.id);
    expect(current, isNotNull);
    expect(current!.isCurrentAt(now), isTrue);
    expect(loads[oldest.id], 1, reason: 'reprojection promotes the schedule');
  });

  test('tuning after disposal returns null without loading', () async {
    final lineup = _TestLineup(_channels(1));
    var loads = 0;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async {
        loads++;
        return _schedule(channel);
      },
    );
    guide.dispose();

    expect(await guide.ensureCurrentProgram(lineup.channels.single.id), isNull);
    expect(loads, 0);
    lineup.dispose();
  });

  test(
    'schedule loader timeout returns null and records a diagnostic',
    () async {
      final lineup = _TestLineup(_channels(1));
      lineup.diagnostics.enabled = true;
      final load = Completer<ScheduleIndex>();
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (_) => load.future,
        scheduleLoadTimeout: Duration.zero,
      );

      expect(
        await guide.ensureCurrentProgram(lineup.channels.single.id),
        isNull,
      );
      final diagnostic = lineup.diagnostics.entries.single;
      expect(diagnostic.area, 'guide');
      expect(diagnostic.message, contains('timed out'));
      expect(diagnostic.context, {'code': 'timeout'});

      guide.dispose();
      load.complete(_schedule(lineup.channels.single));
      await _settle();
      lineup.dispose();
    },
  );

  test('current program wait is bounded before queue admission', () async {
    final lineup = _TestLineup(_channels(10));
    lineup.diagnostics.enabled = true;
    final active = Completer<ScheduleIndex>();
    final started = <String>[];
    final guide = GuideController(
      lineup: lineup,
      maximumConcurrentLoads: 1,
      currentProgramWaitTimeout: Duration.zero,
      loadSchedule: (channel) {
        started.add(channel.id);
        return active.future;
      },
    );
    guide.requestViewport(0, 1);

    expect(await guide.ensureCurrentProgram('channel-9'), isNull);
    expect(started, ['channel-0']);
    expect(lineup.diagnostics.entries.single.context, {'code': 'wait_timeout'});

    guide.dispose();
    active.complete(_schedule(lineup.channels.first));
    await _settle();
    lineup.dispose();
  });

  test('same-ID content invalidation cannot strand a program wait', () async {
    final lineup = _TestLineup(_channels(1));
    lineup.diagnostics.enabled = true;
    final stale = Completer<ScheduleIndex>();
    final guide = GuideController(
      lineup: lineup,
      currentProgramWaitTimeout: const Duration(seconds: 1),
      loadSchedule: (_) => stale.future,
    );

    final current = guide.ensureCurrentProgram(lineup.channels.single.id);
    lineup.changeContentScope();

    expect(await current.timeout(const Duration(milliseconds: 500)), isNull);
    expect(lineup.diagnostics.entries, isEmpty);

    stale.complete(_schedule(lineup.channels.single));
    await _settle();
    guide.dispose();
    lineup.dispose();
  });

  test('artwork work stays bounded during rapid selection', () async {
    final lineup = _ArtworkLineup(_channels(1));
    final guide = GuideController(lineup: lineup);
    final futures = <Future<Uint8List?>>[];
    final requestCount =
        GuideController.maximumCachedArtworkEntries +
        GuideController.maximumConcurrentArtworkLoads +
        4;
    for (var index = 0; index < requestCount; index++) {
      final start = DateTime(2026, 8, 13, 12).add(Duration(hours: index));
      futures.add(
        guide.artworkFor(
          GuideProgram(
            channelId: 'channel-0',
            scheduled: ScheduledProgram(
              item: ChannelItem(
                id: 'art-$index',
                title: 'Artwork $index',
                duration: const Duration(hours: 1),
                poster: Uri.parse('/art/$index'),
              ),
              start: start,
              end: start.add(const Duration(hours: 1)),
              elapsed: Duration.zero,
              index: index,
              loop: 0,
            ),
          ),
        ),
      );
    }
    await _settle();

    expect(lineup.artworkLoads, GuideController.maximumConcurrentArtworkLoads);
    final evictedQueuedLoads =
        requestCount -
        GuideController.maximumCachedArtworkEntries -
        GuideController.maximumConcurrentArtworkLoads;
    expect(evictedQueuedLoads, greaterThan(0));
    expect(
      await Future.wait(
        futures
            .skip(GuideController.maximumConcurrentArtworkLoads)
            .take(evictedQueuedLoads),
      ),
      everyElement(isNull),
    );

    guide.dispose();
    lineup.completeArtwork();
    await _settle();
    expect(lineup.artworkLoads, GuideController.maximumConcurrentArtworkLoads);
    lineup.dispose();
  });

  test(
    'synchronous artwork failure settles null and advances queued work',
    () async {
      final lineup = _ArtworkLineup(_channels(1));
      addTearDown(lineup.dispose);
      final guide = GuideController(lineup: lineup);
      addTearDown(guide.dispose);
      final active = List.generate(
        GuideController.maximumConcurrentArtworkLoads,
        (_) => Completer<Uint8List?>(),
      );
      final paths = List.generate(
        active.length + 2,
        (index) => Uri.parse('/art/$index'),
      );
      final bytes = Uint8List.fromList([1, 2, 3]);
      lineup.artworkHandler = (path) {
        final index = paths.indexOf(path);
        if (index < active.length) return active[index].future;
        if (index == active.length) {
          throw StateError('Synchronous artwork failure');
        }
        return Future.value(bytes);
      };
      final results = [for (final path in paths) guide.artworkForPath(path)];
      expect(lineup.artworkPaths, paths.take(active.length).toList());

      active.first.complete(Uint8List(0));
      expect(
        await results[active.length].timeout(const Duration(seconds: 1)),
        isNull,
      );
      expect(await results.last.timeout(const Duration(seconds: 1)), bytes);
      expect(lineup.artworkPaths, paths);

      for (final pending in active.skip(1)) {
        pending.complete(Uint8List(0));
      }
      expect(
        await Future.wait(results.take(active.length))
            .timeout(const Duration(seconds: 1)),
        everyElement(isNotNull),
      );
    },
  );

  test('stale artwork is evicted so the same key can retry', () async {
    final lineup = _ArtworkLineup(_channels(1));
    addTearDown(lineup.dispose);
    final guide = GuideController(lineup: lineup);
    addTearDown(guide.dispose);
    final start = DateTime(2026, 8, 13, 12);
    final program = GuideProgram(
      channelId: lineup.channels.single.id,
      scheduled: ScheduledProgram(
        item: ChannelItem(
          id: 'art',
          title: 'Artwork',
          duration: const Duration(hours: 1),
          poster: Uri.parse('/art'),
        ),
        start: start,
        end: start.add(const Duration(hours: 1)),
        elapsed: Duration.zero,
        index: 0,
        loop: 0,
      ),
    );

    final stale = guide.artworkFor(program);
    lineup.changeContentScope();
    lineup.completeArtwork();
    expect(await stale, isNull);

    final retry = guide.artworkFor(program);
    await _settle();
    expect(lineup.artworkLoads, 2);
    lineup.completeArtwork();
    expect(await retry, isNotNull);
  });

  test('Guide artwork kinds use their distinct Plex paths', () async {
    final lineup = _ArtworkLineup(_channels(1));
    addTearDown(lineup.dispose);
    final guide = GuideController(lineup: lineup);
    addTearDown(guide.dispose);
    final start = DateTime(2026, 8, 13, 12);
    final program = GuideProgram(
      channelId: 'channel-0',
      scheduled: ScheduledProgram(
        item: ChannelItem(
          id: 'episode',
          title: 'Episode',
          duration: const Duration(hours: 1),
          showThumb: '/show-poster',
          poster: Uri.parse('/episode-thumb'),
          backdrop: Uri.parse('/backdrop'),
          clearLogo: Uri.parse('/clear-logo'),
        ),
        start: start,
        end: start.add(const Duration(hours: 1)),
        elapsed: Duration.zero,
        index: 0,
        loop: 0,
      ),
    );

    final loads = [
      guide.artworkFor(program),
      guide.artworkFor(program, GuideArtworkKind.backdrop),
      guide.artworkFor(program, GuideArtworkKind.clearLogo),
    ];
    await _settle();

    expect(lineup.artworkPaths, [
      Uri.parse('/show-poster'),
      Uri.parse('/backdrop'),
      Uri.parse('/clear-logo'),
    ]);
    lineup.completeArtwork();
    expect(await Future.wait(loads), everyElement(isNotNull));
  });

  test('generic artwork paths share the bounded Guide cache', () async {
    final lineup = _ArtworkLineup(_channels(1));
    addTearDown(lineup.dispose);
    final guide = GuideController(lineup: lineup);
    addTearDown(guide.dispose);
    final path = Uri.parse('/cast/avery');

    final first = guide.artworkForPath(path);
    final cached = guide.artworkForPath(path);
    await _settle();

    expect(identical(first, cached), isTrue);
    expect(lineup.artworkPaths, [path]);
    lineup.completeArtwork();
    expect(await first, isNotNull);
  });

  test(
    'sized artwork shares only an identical size in the bounded cache',
    () async {
      final lineup = _ArtworkLineup(_channels(1));
      addTearDown(lineup.dispose);
      final guide = GuideController(lineup: lineup);
      addTearDown(guide.dispose);
      final path = Uri.parse('/cast/avery');

      final first = guide.artworkForPath(path, width: 72, height: 72);
      final cached = guide.artworkForPath(path, width: 72, height: 72);
      final larger = guide.artworkForPath(path, width: 144, height: 144);
      final unsized = guide.artworkForPath(path);
      await _settle();

      expect(identical(first, cached), isTrue);
      expect(identical(first, larger), isFalse);
      expect(identical(first, unsized), isFalse);
      expect(lineup.artworkSizes, [
        (width: 72, height: 72),
        (width: 144, height: 144),
        (width: null, height: null),
      ]);
      lineup.completeArtwork();
      expect(
        await Future.wait([first, larger, unsized]),
        everyElement(isNotNull),
      );
    },
  );

  test('transcoded backdrops are keyed by size and never reuse portraits or originals', () async {
    final lineup = _ArtworkLineup(_channels(1));
    addTearDown(lineup.dispose);
    final guide = GuideController(lineup: lineup);
    addTearDown(guide.dispose);
    final start = DateTime.utc(2026);
    final backdrop = Uri.parse('/library/metadata/1/art/2');
    final program = GuideProgram(
      channelId: 'channel',
      scheduled: ScheduledProgram(
        item: ChannelItem(
          id: 'item',
          title: 'Fixture',
          duration: const Duration(hours: 1),
          backdrop: backdrop,
        ),
        start: start,
        end: start.add(const Duration(hours: 1)),
        elapsed: Duration.zero,
        index: 0,
        loop: 0,
      ),
    );

    final first = guide.backdropFor(program, width: 1344, height: 384);
    final cached = guide.backdropFor(program, width: 1344, height: 384);
    final larger = guide.backdropFor(program, width: 1920, height: 448);
    final original = guide.artworkFor(program, GuideArtworkKind.backdrop);
    final portraitSized = guide.artworkForPath(
      backdrop,
      width: 1344,
      height: 384,
    );
    await _settle();

    expect(identical(first, cached), isTrue);
    expect(identical(first, larger), isFalse);
    expect(identical(first, original), isFalse);
    expect(identical(first, portraitSized), isFalse);
    expect(lineup.programArtworkSizes, [
      (path: backdrop, width: 1344, height: 384),
      (path: backdrop, width: 1920, height: 448),
    ]);
    expect(lineup.artworkSizes, [
      (width: null, height: null),
      (width: 1344, height: 384),
    ]);
    lineup.completeArtwork();
    expect(
      await Future.wait([first, larger, original, portraitSized]),
      everyElement(isNotNull),
    );
  });

  test('production schedules use the persistent catalog worker', () async {
    final channel = Channel(
      id: 'library-channel',
      number: 1,
      name: 'Library',
      source: const LibrarySource(
        libraryId: 'library',
        libraryType: PlexLibraryType.movie,
      ),
      playbackMode: PlaybackMode.sequential,
      anchor: DateTime(2026, 8, 13),
      shuffleSeed: 1,
    );
    var workerCreations = 0;
    final lineup = _TestLineup(
      [channel],
      scheduleWorkerFactory: (media, playlists) {
        workerCreations++;
        return ScheduleWorker(media, playlists);
      },
      scenario: LineupScenario(
        availableMedia: List.unmodifiable(
          List.generate(
            2000,
            (index) => PlexMediaItem(
              id: 'item-$index',
              title: 'Item $index',
              type: 'movie',
              duration: const Duration(minutes: 30),
              libraryId: 'library',
              parts: [PlexMediaPart(path: '/library/parts/item-$index')],
            ),
          ),
        ),
        connection: PlexConnection(
          uri: Uri.parse('https://guide.example:32400'),
          local: true,
          relay: false,
        ),
      ),
    );
    addTearDown(lineup.dispose);

    final first = await lineup.loadScheduleFor(channel);
    expect(workerCreations, 1);
    final second = await lineup.loadScheduleFor(channel);

    expect(first.items, hasLength(2000));
    expect(second.items, hasLength(2000));
    expect(workerCreations, 1);
  });

  test(
    'Guide projects current manual media and omits unavailable records',
    () async {
      final channel = Channel(
        id: 'manual',
        number: 1,
        name: 'Manual',
        source: const ManualSource([
          ChannelItem(
            id: 'current',
            title: 'Stored title',
            duration: Duration(hours: 1),
          ),
          ChannelItem(
            id: 'missing',
            title: 'Missing',
            duration: Duration(hours: 1),
          ),
        ]),
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.utc(2026, 8, 13, 12),
        shuffleSeed: 1,
      );
      final lineup = _TestLineup(
        [channel],
        scenario: LineupScenario(
          connection: PlexConnection(
            uri: Uri.parse('https://guide.example:32400'),
            local: true,
            relay: false,
          ),
          availableMedia: [
            PlexMediaItem(
              id: 'current',
              title: 'Current title',
              type: 'movie',
              duration: const Duration(hours: 1),
              parts: [PlexMediaPart(path: '/current')],
            ),
          ],
        ),
      );
      final guide = GuideController(
        lineup: lineup,
        clock: () => DateTime.utc(2026, 8, 13, 12, 15),
      )..requestViewport(0, 1);
      addTearDown(lineup.dispose);
      addTearDown(guide.dispose);

      expect(await guide.ensureCurrentProgram(channel.id), isNotNull);

      expect(guide.row(channel.id).programs, isNotEmpty);
      expect(
        guide
            .row(channel.id)
            .programs
            .map((program) => program.scheduled.item.title),
        everyElement('Current title'),
      );
    },
  );

  test(
    'disposed lineup rejects schedule loads without creating a worker',
    () async {
      var workerCreations = 0;
      final lineup = _TestLineup(
        _channels(1),
        scheduleWorkerFactory: (media, playlists) {
          workerCreations++;
          return ScheduleWorker(media, playlists);
        },
      );
      lineup.dispose();

      await expectLater(
        lineup.loadScheduleFor(lineup.channels.single),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'Schedule worker is disposed',
          ),
        ),
      );
      expect(workerCreations, 0);
    },
  );

  test('disposing Guide prevents queued schedule work from starting', () async {
    final lineup = _TestLineup(_channels(10));
    addTearDown(lineup.dispose);
    final loads = <Completer<ScheduleIndex>>[];
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) {
        final completer = Completer<ScheduleIndex>();
        loads.add(completer);
        return completer.future;
      },
    );
    addTearDown(guide.dispose);
    guide.requestViewport(0, 5);
    expect(loads, hasLength(guide.maximumConcurrentLoads));

    guide.dispose();
    for (var index = 0; index < guide.maximumConcurrentLoads; index++) {
      loads[index].complete(_schedule(lineup.channels[index]));
    }
    await _settle();

    expect(loads, hasLength(guide.maximumConcurrentLoads));
    lineup.dispose();
  });

  test('synchronous loader failure releases schedule capacity', () async {
    final lineup = _TestLineup(_channels(2));
    final second = Completer<ScheduleIndex>();
    final started = <String>[];
    final guide = GuideController(
      lineup: lineup,
      maximumConcurrentLoads: 1,
      loadSchedule: (channel) {
        started.add(channel.id);
        if (channel.id == 'channel-0') {
          throw StateError('Synthetic synchronous failure');
        }
        return second.future;
      },
    );

    guide.requestViewport(0, 1);
    await _settle();

    expect(started, ['channel-0', 'channel-1']);
    expect(guide.row('channel-0').state, GuideLoadState.error);
    expect(guide.activeLoadCount, 1);

    second.complete(_schedule(lineup.channels[1]));
    await _settle();
    expect(guide.row('channel-1').state, GuideLoadState.ready);
    expect(guide.activeLoadCount, 0);

    guide.dispose();
    lineup.dispose();
  });

  test(
    'hung loader deadline releases capacity and owns a late failure',
    () async {
      final lineup = _TestLineup(_channels(2));
      final hung = Completer<ScheduleIndex>();
      final started = <String>[];
      final guide = GuideController(
        lineup: lineup,
        maximumConcurrentLoads: 1,
        scheduleLoadTimeout: Duration.zero,
        loadSchedule: (channel) {
          started.add(channel.id);
          return channel.id == 'channel-0'
              ? hung.future
              : Future.value(_schedule(channel));
        },
      );

      guide.requestViewport(0, 1);
      await _settle();

      expect(started, ['channel-0', 'channel-1']);
      expect(guide.row('channel-0').state, GuideLoadState.error);
      expect(guide.row('channel-0').error, isA<TimeoutException>());
      expect(guide.row('channel-1').state, GuideLoadState.ready);
      expect(guide.activeLoadCount, 0);

      hung.completeError(StateError('Late failure after timeout'));
      await _settle();
      expect(started, ['channel-0', 'channel-1']);
      expect(guide.row('channel-0').error, isA<TimeoutException>());
      expect(guide.row('channel-1').state, GuideLoadState.ready);
      expect(guide.activeLoadCount, 0);

      guide.dispose();
      lineup.dispose();
    },
  );

  test('disposal settles an active loader and owns its late failure', () async {
    final lineup = _TestLineup(_channels(2));
    final hung = Completer<ScheduleIndex>();
    final started = <String>[];
    final guide = GuideController(
      lineup: lineup,
      maximumConcurrentLoads: 1,
      loadSchedule: (channel) {
        started.add(channel.id);
        return hung.future;
      },
    );

    guide.requestViewport(0, 1);
    await _settle();
    expect(guide.activeLoadCount, 1);

    guide.dispose();
    await _settle();
    expect(guide.activeLoadCount, 0);
    expect(started, ['channel-0']);
    final retiredRow = guide.row('channel-0');

    hung.completeError(StateError('Late failure after disposal'));
    await _settle();
    expect(guide.activeLoadCount, 0);
    expect(started, ['channel-0']);
    expect(guide.row('channel-0'), same(retiredRow));

    lineup.dispose();
  });

  test('tuning runs before queued viewport prefetch', () async {
    final lineup = _TestLineup(_channels(10));
    final loads = <String, Completer<ScheduleIndex>>{};
    final started = <String>[];
    final guide = GuideController(
      lineup: lineup,
      maximumConcurrentLoads: 1,
      loadSchedule: (channel) {
        started.add(channel.id);
        return (loads[channel.id] = Completer<ScheduleIndex>()).future;
      },
      clock: () => DateTime(2026, 8, 13, 12),
    );
    guide.requestViewport(0, 1);
    expect(started, ['channel-0']);

    final tuning = guide.ensureCurrentProgram('channel-9');
    loads['channel-0']!.complete(_schedule(lineup.channels[0]));
    await _settle();

    expect(started, ['channel-0', 'channel-9']);
    loads['channel-9']!.complete(_schedule(lineup.channels[9]));
    expect(await tuning, isNotNull);

    guide.dispose();
    lineup.dispose();
  });

  test(
    'latest viewport prunes stale prefetch but preserves explicit demand',
    () async {
      final lineup = _TestLineup(_channels(12));
      final loads = <String, Completer<ScheduleIndex>>{};
      final started = <String>[];
      final guide = GuideController(
        lineup: lineup,
        maximumConcurrentLoads: 1,
        loadSchedule: (channel) {
          started.add(channel.id);
          return (loads[channel.id] = Completer<ScheduleIndex>()).future;
        },
      );
      guide.requestViewport(0, 1);
      expect(started, ['channel-0']);

      guide.requestChannels([lineup.channels[6]]);
      final focusedDemand = guide.ensureCurrentProgram('channel-5');
      guide.requestViewport(10, 1);

      for (final id in [
        'channel-0',
        'channel-5',
        'channel-6',
        'channel-10',
        'channel-11',
        'channel-9',
        'channel-8',
        'channel-7',
      ]) {
        expect(started.last, id);
        loads[id]!.complete(
          _schedule(lineup.channels.firstWhere((channel) => channel.id == id)),
        );
        await _settle();
      }

      expect(started, [
        'channel-0',
        'channel-5',
        'channel-6',
        'channel-10',
        'channel-11',
        'channel-9',
        'channel-8',
        'channel-7',
      ]);
      await focusedDemand;

      guide.dispose();
      lineup.dispose();
    },
  );

  for (final withTune in [false, true]) {
    test(
      'Guide replaces directory demand (committed tune: $withTune)',
      () async {
        final lineup = _TestLineup(_channels(12));
        final started = <String>[];
        final directoryLoad = Completer<ScheduleIndex>();
        final guide = GuideController(
          lineup: lineup,
          maximumConcurrentLoads: 1,
          loadSchedule: (channel) async {
            started.add(channel.id);
            if (channel.id == 'channel-0') return directoryLoad.future;
            return _schedule(channel);
          },
        );
        addTearDown(lineup.dispose);
        addTearDown(guide.dispose);

        guide.requestDirectoryRows(lineup.channels.take(3));
        final tune = withTune ? guide.ensureCurrentProgram('channel-2') : null;
        guide.requestViewport(10, 1);
        expect(started, ['channel-0']);

        directoryLoad.complete(_schedule(lineup.channels.first));
        await _settle();
        expect(started, [
          'channel-0',
          if (withTune) 'channel-2',
          'channel-10',
          'channel-11',
          'channel-9',
          'channel-8',
          'channel-7',
        ]);
        if (tune != null) expect(await tune, isNotNull);
      },
    );
  }

  test('clock transitions and Guide settings preserve logical focus', () async {
    var now = DateTime(2026, 8, 13, 12, 10);
    final channel = Channel(
      id: 'stable',
      number: 42,
      name: 'Clock',
      source: const ManualSource([
        ChannelItem(
          id: 'first',
          title: 'First',
          duration: Duration(minutes: 30),
        ),
        ChannelItem(
          id: 'second',
          title: 'Second',
          duration: Duration(minutes: 30),
        ),
      ]),
      playbackMode: PlaybackMode.sequential,
      anchor: DateTime(2026, 8, 13, 12),
      shuffleSeed: 1,
    );
    final lineup = _TestLineup([channel]);
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
      clock: () => now,
    );
    guide.requestViewport(0, 1);
    await _settle();
    expect(guide.currentProgram('stable')?.scheduled.item.id, 'first');

    now = DateTime(2026, 8, 13, 12, 40);
    expect(guide.currentProgram('stable')?.scheduled.item.id, 'second');
    lineup.setSettings(const LineupSettings(guideHours: 3));

    expect(guide.focusedChannelId, 'stable');
    expect(guide.guideHours, 3);

    guide.dispose();
    lineup.dispose();
  });

  test(
    'library filters include mixed sources without confusing channel number',
    () {
      final channels = _channels(2, nonContiguous: true);
      final mixed = Channel(
        id: 'mixed',
        number: 900,
        name: 'Mixed custom',
        source: MixedSource(
          sources: [
            channels[0].source,
            const LibrarySource(
              libraryId: 'library-1',
              libraryType: PlexLibraryType.movie,
            ),
          ],
          interleave: true,
        ),
        sourceLibraries: const {'library-1': 'Library 1'},
        playbackMode: PlaybackMode.sequential,
        anchor: DateTime.utc(2026),
        shuffleSeed: 1,
      );
      final lineup = _TestLineup([...channels, mixed]);
      final guide = GuideController(lineup: lineup);

      guide.setChannelFilter((
        group: ChannelFilterGroup.library,
        value: 'library-1',
      ));
      expect(guide.channelFilterKey, (
        group: ChannelFilterGroup.library,
        value: 'library-1',
      ));
      expect(guide.channels.map((channel) => channel.id), contains('mixed'));
      expect(guide.channels.map((channel) => channel.number), contains(900));

      guide.setChannelFilter(ChannelFilter.all);
      expect(guide.channelFilterKey, ChannelFilter.all);
      expect(guide.channels, hasLength(3));

      guide.setChannelFilter((
        group: ChannelFilterGroup.library,
        value: 'unavailable-library',
      ));
      expect(guide.channelFilterKey, ChannelFilter.all);
      expect(guide.channels, hasLength(3));

      guide.dispose();
      lineup.dispose();
    },
  );

  test('Guide geometry maps time and visible rows deterministically', () {
    final start = DateTime.utc(2026, 8, 13, 12);
    final rect = GuideGeometry.programRect(
      windowStart: start,
      windowEnd: start.add(const Duration(hours: 2)),
      programStart: start.add(const Duration(minutes: 30)),
      programEnd: start.add(const Duration(minutes: 60)),
      viewportWidth: 800,
    );
    expect(rect.left, 200);
    expect(rect.width, 200);

    final spanning = GuideGeometry.programRect(
      windowStart: start,
      windowEnd: start.add(const Duration(hours: 2)),
      programStart: start.subtract(const Duration(hours: 1)),
      programEnd: start.add(const Duration(hours: 3)),
      viewportWidth: 800,
    );
    expect(spanning, (left: 0.0, width: 800.0));

    final before = GuideGeometry.programRect(
      windowStart: start,
      windowEnd: start.add(const Duration(hours: 2)),
      programStart: start.subtract(const Duration(hours: 2)),
      programEnd: start.subtract(const Duration(hours: 1)),
      viewportWidth: 800,
    );
    expect(before, (left: 0.0, width: 0.0));

    final reversed = GuideGeometry.programRect(
      windowStart: start,
      windowEnd: start.add(const Duration(hours: 2)),
      programStart: start.add(const Duration(minutes: 90)),
      programEnd: start.add(const Duration(minutes: 30)),
      viewportWidth: 800,
    );
    expect(reversed, (left: 600.0, width: 0.0));

    final rows = GuideGeometry.visibleRows(
      scrollOffset: 245,
      viewportHeight: 401,
      rowHeight: 80,
      totalRows: 1000,
    );
    expect(rows, (first: 3, count: 5));
  });

  test('paging an empty Guide is a no-op', () {
    final lineup = _TestLineup(const []);
    final guide = GuideController(lineup: lineup);

    guide.page(-1, 5);
    guide.page(1, 5);

    expect(guide.focusedChannelId, isNull);
    guide.dispose();
    lineup.dispose();
  });

  test('left navigation cannot move focus before the earliest window', () {
    final now = DateTime(2026, 8, 13, 12);
    final lineup = _TestLineup(_channels(1));
    final guide = GuideController(lineup: lineup, clock: () => now);

    guide.moveHorizontal(-1);
    guide.moveHorizontal(-1);

    expect(guide.focusTime, guide.windowStart);
    guide.dispose();
    lineup.dispose();
  });

  test(
    'right navigation focuses the first program before moving time',
    () async {
      final now = DateTime(2026, 8, 13, 12);
      final lineup = _TestLineup(_channels(1));
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => _schedule(channel),
        clock: () => now,
      )..requestViewport(0, 1);
      await _settle();
      guide.moveHorizontal(-1);
      final windowStart = guide.windowStart;
      final focusTime = guide.focusTime;

      guide.moveHorizontal(1);

      expect(guide.focusedProgramId, guide.row('channel-0').programs.first.id);
      expect(guide.windowStart, windowStart);
      expect(guide.focusTime, focusTime);
      guide.dispose();
      lineup.dispose();
    },
  );

  test('window paging keeps focus on the nearest visible program', () async {
    final lineup = _TestLineup(_channels(1));
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
      clock: () => DateTime(2026, 8, 13, 12),
    )..requestViewport(0, 1);
    await _settle();

    guide.moveWindow(2);

    expect(guide.focusedProgram, isNotNull);
    expect(
      guide.focusedProgram!.scheduled.end.isAfter(guide.windowStart),
      isTrue,
    );
    expect(
      guide.focusedProgram!.scheduled.start.isBefore(guide.windowEnd),
      isTrue,
    );

    guide.dispose();
    lineup.dispose();
  });

  test('focus movement does not silently select a program', () async {
    final lineup = _TestLineup(_channels(2));
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) async => _schedule(channel),
      clock: () => DateTime(2026, 8, 13, 12),
    )..requestViewport(0, 2);
    await _settle();

    final firstFocus = guide.focusedProgram;
    expect(firstFocus, isNotNull);
    expect(guide.selectedProgram, isNull);

    guide.moveVertical(1);
    expect(guide.focusedChannelId, 'channel-1');
    expect(guide.focusedProgram?.scheduled.start, firstFocus!.scheduled.start);
    expect(guide.selectedProgram, isNull);

    expect(guide.selectFocusedProgram(), isNotNull);
    expect(guide.selectedProgramId, guide.focusedProgramId);

    guide.dispose();
    lineup.dispose();
  });

  test(
    'short programs are not silently truncated from the Guide window',
    () async {
      final anchor = DateTime(2026, 8, 13, 12);
      final items = List.generate(
        300,
        (index) => ChannelItem(
          id: 'short-$index',
          title: 'Short $index',
          duration: const Duration(minutes: 1),
        ),
      );
      final channel = Channel(
        id: 'shorts',
        number: 1,
        name: 'Short programs',
        source: ManualSource(items),
        playbackMode: PlaybackMode.sequential,
        anchor: anchor,
        shuffleSeed: 1,
      );
      final lineup = _TestLineup(
        [channel],
        scenario: LineupScenario(settings: const LineupSettings(guideHours: 4)),
      );
      final guide = GuideController(
        lineup: lineup,
        loadSchedule: (channel) async => buildSchedule(
          items,
          mode: channel.playbackMode,
          seed: channel.shuffleSeed,
        ),
        clock: () => anchor,
      )..requestViewport(0, 1);
      await _settle();

      expect(guide.row(channel.id).programs, hasLength(240));

      guide.dispose();
      lineup.dispose();
    },
  );

  test(
    'search preserves inspection through an empty result interval',
    () async {
      final lineup = _TestLineup(_channels(3));
      final guide = GuideController(
        lineup: lineup,
        clock: () => DateTime(2026, 8, 13, 12, 17),
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 3);
      await _settle();
      guide.moveVertical(2);
      final inspected = guide.focusedProgramId;

      guide.setSearchQuery('Custom 2');
      expect(guide.channels.single.id, 'channel-2');
      expect(guide.focusedProgramId, inspected);

      guide.setSearchQuery('no such channel');
      expect(guide.channels, isEmpty);
      expect(guide.focusedChannelId, isNull);

      guide.setSearchQuery('');
      expect(guide.focusedChannelId, 'channel-2');
      expect(guide.focusedProgramId, inspected);

      guide.dispose();
      lineup.dispose();
    },
  );

  test(
    'restored inspection can be replaced by a later filter session',
    () async {
      final lineup = _TestLineup(_channels(3));
      final guide = GuideController(
        lineup: lineup,
        clock: () => DateTime(2026, 8, 13, 12, 17),
        loadSchedule: (channel) async => _schedule(channel),
      )..requestViewport(0, 3);
      await _settle();
      guide.moveVertical(2);

      guide.setSearchQuery('Custom 0');
      guide.setSearchQuery('no such channel');
      guide.setSearchQuery('');
      expect(guide.focusedChannelId, 'channel-2');

      guide.moveVertical(-1);
      guide.setSearchQuery('Custom 0');
      guide.setSearchQuery('no such channel');
      guide.setSearchQuery('');
      expect(guide.focusedChannelId, 'channel-1');

      guide.setSearchQuery('Custom 1');
      guide.setSearchQuery('');
      guide.moveVertical(-1);
      guide.setSearchQuery('no such channel');
      guide.setSearchQuery('');
      expect(guide.focusedChannelId, 'channel-0');

      guide.dispose();
      lineup.dispose();
    },
  );

  test(
    'Guide hours report save failure after owner rollback and retry',
    () async {
      final store = _FailingStore();
      final lineup = _TestLineup(_channels(1), store: store);
      lineup.diagnostics.enabled = true;
      final guide = GuideController(lineup: lineup);

      expect(await guide.setGuideHours(2), isFalse);

      expect(lineup.settings.guideHours, 4);
      expect(guide.guideHours, 4);
      expect(lineup.diagnostics.entries, hasLength(1));
      expect(lineup.diagnostics.entries.single.message, 'State save failed');
      expect(lineup.diagnostics.entries.single.context, {
        'code': 'write-failed',
      });
      expect(store.saved, isNull);
      store.fail = false;
      expect(await guide.setGuideHours(2), isTrue);
      expect(store.saved!.settings.guideHours, 2);
      expect(lineup.settings.guideHours, 2);
      expect(guide.guideHours, 2);
      guide.dispose();
      lineup.dispose();
    },
  );

  test(
    'browsed window stays preserved even after its visible range elapses',
    () {
      var now = DateTime(2026, 8, 13, 12, 47);
      final lineup = _TestLineup(
        _channels(1),
        scenario: LineupScenario(settings: const LineupSettings(guideHours: 2)),
      );
      final guide = GuideController(lineup: lineup, clock: () => now);

      expect(guide.windowStart, DateTime(2026, 8, 13, 12, 30));
      guide.moveWindow(2);
      expect(guide.windowStart, DateTime(2026, 8, 13, 13, 30));
      now = DateTime(2026, 8, 13, 14);
      guide.refreshForPresentation();
      expect(guide.windowStart, DateTime(2026, 8, 13, 13, 30));

      now = DateTime(2026, 8, 13, 15, 31);
      guide.refreshForPresentation();
      expect(guide.windowStart, DateTime(2026, 8, 13, 13, 30));
      expect(guide.followingLive, isFalse);
      expect(guide.nowOffScreen, isTrue);
      guide.playToNow();
      expect(guide.followingLive, isTrue);
      expect(guide.windowStart, DateTime(2026, 8, 13, 15, 30));

      guide.dispose();
      lineup.dispose();
    },
  );

  test('retry is row-local and repeated activation is coalesced', () async {
    final lineup = _TestLineup(_channels(1));
    final retryLoad = Completer<ScheduleIndex>();
    var attempts = 0;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (channel) {
        attempts++;
        if (attempts == 1) return Future.error(StateError('offline'));
        return retryLoad.future;
      },
    )..requestViewport(0, 1);
    await _settle();
    expect(guide.row('channel-0').state, GuideLoadState.error);

    await guide.retry('channel-0');
    await guide.retry('channel-0');
    expect(attempts, 2);
    expect(guide.row('channel-0').state, GuideLoadState.retrying);

    retryLoad.complete(_schedule(lineup.channels.single));
    await _settle();
    expect(guide.row('channel-0').state, GuideLoadState.ready);

    guide.dispose();
    lineup.dispose();
  });

  test('current program waits for a successful retry', () async {
    final lineup = _TestLineup(_channels(2));
    final retryLoad = Completer<ScheduleIndex>();
    var attempts = 0;
    final guide = GuideController(
      lineup: lineup,
      maximumCachedRows: 1,
      loadSchedule: (channel) {
        if (channel.id == 'channel-1') {
          return Future.value(_schedule(channel));
        }
        attempts++;
        return attempts == 1
            ? Future.error(StateError('offline'))
            : retryLoad.future;
      },
    );
    expect(await guide.ensureCurrentProgram('channel-0'), isNull);

    await guide.retry('channel-0');
    lineup.setSettings(const LineupSettings(guideHours: 2));
    guide.requestChannels([lineup.channels.last]);
    await _settle();
    var completed = false;
    final current = guide
        .ensureCurrentProgram('channel-0')
        .whenComplete(() => completed = true);
    await _settle();

    expect(guide.row('channel-0').state, GuideLoadState.retrying);
    expect(completed, isFalse);

    retryLoad.complete(_schedule(lineup.channels.first));
    expect(await current, isNotNull);

    guide.dispose();
    lineup.dispose();
  });

  test('current program settles after retry failure', () async {
    final lineup = _TestLineup(_channels(1));
    final retryLoad = Completer<ScheduleIndex>();
    var attempts = 0;
    final guide = GuideController(
      lineup: lineup,
      loadSchedule: (_) {
        attempts++;
        return attempts == 1
            ? Future.error(StateError('offline'))
            : retryLoad.future;
      },
    );
    expect(await guide.ensureCurrentProgram('channel-0'), isNull);

    await guide.retry('channel-0');
    final current = expectLater(
      guide.ensureCurrentProgram('channel-0'),
      completion(isNull),
    );
    retryLoad.completeError(StateError('still offline'));

    await current;
    expect(guide.row('channel-0').state, GuideLoadState.error);

    guide.dispose();
    lineup.dispose();
  });

  test(
    'current program retry wait settles on removal, invalidation, and disposal',
    () async {
      for (final retirement in ['removal', 'invalidation', 'disposal']) {
        final lineup = _TestLineup(_channels(1));
        final retryLoad = Completer<ScheduleIndex>();
        var attempts = 0;
        final guide = GuideController(
          lineup: lineup,
          loadSchedule: (_) {
            attempts++;
            return attempts == 1
                ? Future.error(StateError('offline'))
                : retryLoad.future;
          },
        );
        expect(await guide.ensureCurrentProgram('channel-0'), isNull);

        await guide.retry('channel-0');
        final current = guide.ensureCurrentProgram('channel-0');
        if (retirement == 'disposal') {
          guide.dispose();
        } else if (retirement == 'invalidation') {
          lineup.changeContentScope();
        } else {
          lineup.setChannels(const []);
        }

        expect(
          await current.timeout(const Duration(milliseconds: 500)),
          isNull,
          reason: retirement,
        );

        retryLoad.completeError(StateError('obsolete failure'));
        await _settle();
        guide.retryFailedRows();
        expect(attempts, 2, reason: retirement);
        expect(guide.row('channel-0').state, isNot(GuideLoadState.error));
        if (retirement != 'disposal') guide.dispose();
        lineup.dispose();
      }
    },
  );
}

List<Channel> _channels(
  int count, {
  bool nonContiguous = false,
  String idPrefix = 'channel',
}) => List.generate(count, (index) {
  final items = List.generate(
    8,
    (program) => ChannelItem(
      id: '$idPrefix-$index-program-$program',
      title: 'Program $program',
      duration: Duration(minutes: 17 + program * 3),
      showTitle: program.isEven ? 'Series $index' : null,
    ),
  );
  return Channel(
    id: '$idPrefix-$index',
    number: nonContiguous ? index * 7 + 3 : index + 1,
    name: index == count - 1 ? 'Custom $index' : 'Channel $index',
    source: index == count - 1
        ? ManualSource(items)
        : LibrarySource(
            libraryId: 'library-${index % 3}',
            libraryType: PlexLibraryType.movie,
          ),
    playbackMode: PlaybackMode.sequential,
    anchor: DateTime(2026, 8, 13),
    shuffleSeed: index,
    builderKey: 'generated-$idPrefix-$index',
  );
});

ScheduleIndex _schedule(Channel channel) {
  final items = channel.source is ManualSource
      ? (channel.source as ManualSource).items
      : List.generate(
          8,
          (index) => ChannelItem(
            id: '${channel.id}-$index',
            title: 'Program $index',
            duration: Duration(minutes: 17 + index * 3),
          ),
        );
  return buildSchedule(
    items,
    mode: channel.playbackMode,
    seed: channel.shuffleSeed,
  );
}

Future<void> _settle() => Future<void>.delayed(Duration.zero);

class _TestLineup extends LineupController {
  _TestLineup(
    List<Channel> value, {
    LineupScenario? scenario,
    AppStore? store,
    super.scheduleWorkerFactory,
  }) : super(
         store: store ?? MemoryAppStore(clientId: 'test'),
         credentials: MemoryCredentialStore(),
         plex: PlexClient(
           clientIdentifier: 'lineup-desktop-test-abcdefghijklmnopqrst',
         ),
         scenario: (scenario ?? const LineupScenario()).withDefaults(
           LineupScenario(
             connection: PlexConnection(
               uri: Uri.parse('https://synthetic.invalid'),
               local: true,
               relay: false,
             ),
             availableMedia: [
               for (var index = 0; index < 3; index++)
                 PlexMediaItem(
                   id: 'library-$index-item',
                   title: 'Library $index item',
                   type: 'movie',
                   duration: const Duration(minutes: 30),
                   libraryId: 'library-$index',
                   parts: [PlexMediaPart(path: '/library-$index-item')],
                 ),
               for (final channel in value)
                 if (channel.source case ManualSource(:final items))
                   for (final item in items)
                     PlexMediaItem(
                       id: item.id,
                       title: item.title,
                       type: 'movie',
                       duration: item.duration,
                       parts: [PlexMediaPart(path: '/${item.id}')],
                     ),
             ],
             channels: value,
             stage: SetupStage.ready,
             settings: const LineupSettings(guideHours: 4),
           ),
         ),
       );

  int _testContentGeneration = 0;

  @override
  int get contentGeneration => _testContentGeneration;

  void changeContentScope() {
    _testContentGeneration++;
    notifyListeners();
  }

  void setChannels(List<Channel> value) {
    fixtureActor.replaceChannels(List.unmodifiable(value));
    notifyListeners();
  }

  void setSettings(LineupSettings value) {
    fixtureActor.publishSettings(value);
    notifyListeners();
  }
}

class _ArtworkLineup extends _TestLineup {
  _ArtworkLineup(super.value);

  final _artwork = <Completer<Uint8List?>>[];
  final artworkPaths = <Uri>[];
  final artworkSizes = <({int? width, int? height})>[];
  int artworkLoads = 0;
  Future<Uint8List?> Function(Uri path)? artworkHandler;

  @override
  Future<Uint8List?> artworkForPath(Uri path, {int? width, int? height}) {
    artworkLoads++;
    artworkPaths.add(path);
    artworkSizes.add((width: width, height: height));
    final handler = artworkHandler;
    if (handler != null) return handler(path);
    final completer = Completer<Uint8List?>();
    _artwork.add(completer);
    return completer.future;
  }

  final programArtworkSizes = <({Uri path, int width, int height})>[];

  @override
  Future<Uint8List?> programArtworkForPath(
    Uri path, {
    required int width,
    required int height,
  }) {
    programArtworkSizes.add((path: path, width: width, height: height));
    final completer = Completer<Uint8List?>();
    _artwork.add(completer);
    return completer.future;
  }

  void completeArtwork() {
    for (final completer in _artwork) {
      if (!completer.isCompleted) completer.complete(Uint8List(0));
    }
  }
}

class _FailingStore extends MemoryAppStore {
  _FailingStore() : super(clientId: 'test');

  bool fail = true;
  PersistedState? saved;
  @override
  Future<void> save(PersistedState state) async {
    if (fail) throw StateError('Synthetic save failure');
    saved = state;
    await super.save(state);
  }
}

class _CastLineup extends _TestLineup {
  _CastLineup(super.value);
  final requests = <String>[];
  final pending = <Completer<List<PlexCastMember>?>>[];
  @override
  Future<List<PlexCastMember>?> castForItem(
    String itemId, {
    Future<void>? cancelled,
  }) {
    requests.add(itemId);
    final completer = Completer<List<PlexCastMember>?>();
    pending.add(completer);
    return completer.future;
  }
}

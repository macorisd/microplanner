import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/continuous_rig.dart';
import 'support/fakes.dart';

void main() {
  test(
    'a long offline queue preserves each accepted edit and restores its latest projection',
    () async {
      final rig = Rig(
        snapshot('Board').upgraded().copyWith(
          tasks: List.generate(500, (n) => task('task-$n')),
        ),
      );
      await rig.start(online: false);
      final times = <int>[];
      for (var n = 0; n < 200; n++) {
        final clock = Stopwatch()..start();
        final command = rig.change(
          (s) => s.copyWith(
            tasks: [
              s.tasks.first.copyWith(name: 'Latest $n'),
              ...s.tasks.skip(1),
            ],
          ),
        );
        expect(await command.accepted, isTrue);
        times.add(clock.elapsedMicroseconds);
      }
      final journal = rig.journal;
      final cloud = rig.cloud;
      final bytes = utf8.encode(journal.value!).length;
      rig.queue.dispose();
      final restored = Rig(cloud, journal: journal);
      final clock = Stopwatch()..start();
      await restored.start(online: false);
      expect(restored.queue.projected.tasks.first.name, 'Latest 199');
      expect(restored.queue.operations, hasLength(200));
      final replay = clock.elapsedMicroseconds;
      times.sort();
      debugPrint(
        '500 tasks / 200 offline edits: acceptance median=${times[100] / 1000}ms, p95=${times[190] / 1000}ms, restore+projection=${replay / 1000}ms, journal=$bytes bytes. Memory journal excludes physical disk flush latency.',
      );
      restored.queue.dispose();
    },
  );
}

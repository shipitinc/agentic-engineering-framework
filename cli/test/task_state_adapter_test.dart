import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

/// Regression tests for the three task-state host adapters shipped in the brick
/// (`framework/templates/__brick__/scripts/aef/`).
///
/// These adapters had **zero** test coverage, which is how a lane-parking
/// deadlock shipped: `save-task-state.sh` had no representation for "parked on
/// a human", so every such task was written as either `- [~] **(in progress)**`
/// — which made `check-task-state.sh` block on a task the lane had no legal
/// remedy for, in a loop — or `- [ ]`, which made `load-task-state.sh` tell the
/// next session to go and finish it.
///
/// Both defects are pinned here as executable knowledge:
///
/// - `blocked` / `parked` survive the round-trip as their own marker and never
///   trip the stop guard, while `in_progress` still does.
/// - `cancelled` is never conflated with `pending`.
/// - `load-task-state.sh` buckets state by lane scope and never instructs a lane
///   to resume or re-dispatch a task that is not its own — the cross-repo
///   contamination that made a lane investigate another product.
/// - a legacy `task-state.md` written before the parked/cancelled sections
///   existed still parses.
///
/// POSIX `sh` + python3 adapters, so the suite is skipped on Windows.
const _parkedMarker =
    '- [!] Confirm the deploy window with engineering '
    '**(blocked — awaiting human)**';
const _cancelledMarker =
    '- [-] Prototype the metrics dashboard **(cancelled)**';
const _inProgressMarker =
    '- [~] Rewrite the parking shell adapters **(in progress)**';

void main() {
  group(
    'task-state shell adapters',
    () {
      late String scriptsDir;
      late Directory sandbox;

      setUpAll(() async {
        final root = await _resolveFrameworkRepoPath();
        scriptsDir = '$root/framework/templates/__brick__/scripts/aef';
        expect(
          File('$scriptsDir/save-task-state.sh').existsSync(),
          isTrue,
          reason: 'brick adapter missing at $scriptsDir',
        );
      });

      setUp(() {
        sandbox = Directory.systemTemp.createTempSync('aef_task_state_');
      });

      tearDown(() {
        if (sandbox.existsSync()) {
          sandbox.deleteSync(recursive: true);
        }
      });

      /// A fresh directory inside the sandbox, used as a state dir or a worktree.
      Directory dir(String name) {
        final created = Directory('${sandbox.path}/$name')..createSync();
        return created;
      }

      /// Writes [content] to `<stateDir>/task-state.md`.
      void writeState(Directory stateDir, String content) {
        File('${stateDir.path}/task-state.md').writeAsStringSync(content);
      }

      /// Feeds a `todo_write`-shaped payload to [script] on stdin.
      ///
      /// `Process.runSync` cannot carry stdin, so the payload is staged in a file
      /// and redirected by the invoking shell.
      ProcessResult runWithStdin(
        String script,
        String payload, {
        required Directory stateDir,
        required Directory cwd,
      }) {
        final input = File('${sandbox.path}/event.json')
          ..writeAsStringSync(payload);
        return Process.runSync(
          'sh',
          [
            '-c',
            'sh "\$1" < "\$2"',
            'aef-task-state-adapter',
            '$scriptsDir/$script',
            input.path,
          ],
          workingDirectory: cwd.path,
          environment: {
            'AEF_PROJECT_DIR': stateDir.path,
            'AEF_STATE_DIR': stateDir.path,
          },
        );
      }

      /// Runs an adapter with no stdin (check/load).
      ProcessResult runAdapter(
        String script, {
        required Directory stateDir,
        required Directory cwd,
      }) {
        return Process.runSync(
          'sh',
          ['$scriptsDir/$script'],
          workingDirectory: cwd.path,
          environment: {
            'AEF_PROJECT_DIR': stateDir.path,
            'AEF_STATE_DIR': stateDir.path,
          },
        );
      }

      /// A `todo_write` hook event carrying [todos].
      String todoEvent(List<Map<String, String>> todos) => jsonEncode({
        'tool_input': {
          'todos': [
            for (final todo in todos)
              {'content': todo['content'], 'status': todo['status']},
          ],
        },
      });

      /// Round-trips [todos] through `save-task-state.sh` and returns the state file.
      String saveState(List<Map<String, String>> todos) {
        final stateDir = dir('state');
        final result = runWithStdin(
          'save-task-state.sh',
          todoEvent(todos),
          stateDir: stateDir,
          cwd: stateDir,
        );
        expect(
          result.exitCode,
          0,
          reason: 'save-task-state.sh must always exit 0: ${result.stderr}',
        );
        return File('${stateDir.path}/task-state.md').readAsStringSync();
      }

      group('save-task-state.sh marker mapping', () {
        test(
          'every host status that means something different stays distinct',
          () {
            final state = saveState([
              {
                'content': 'Rewrite the parking shell adapters',
                'status': 'in_progress',
              },
              {'content': 'Write the adoption guide', 'status': 'pending'},
              {
                'content': 'Confirm the deploy window with engineering',
                'status': 'blocked',
              },
              {
                'content': 'Prototype the metrics dashboard',
                'status': 'cancelled',
              },
              {
                'content': 'Add the launch preflight script',
                'status': 'completed',
              },
            ]);

            expect(state, contains(_inProgressMarker));
            expect(state, contains('- [ ] Write the adoption guide'));
            expect(state, contains(_parkedMarker));
            expect(state, contains(_cancelledMarker));
            expect(state, contains('- [x] Add the launch preflight script'));
          },
        );

        test('a cancelled task is never written as indistinguishable pending', () {
          // The defect: `cancelled` fell into the `else` branch and was written as
          // `- [ ]`, inventing outstanding work no session can ever discharge.
          final state = saveState([
            {
              'content': 'Prototype the metrics dashboard',
              'status': 'cancelled',
            },
          ]);

          expect(state, contains(_cancelledMarker));
          expect(
            state,
            isNot(contains('- [ ] Prototype the metrics dashboard')),
          );
          expect(state, contains('# Cancelled Tasks'));
        });

        test(
          'blocked-like and cancelled-like spellings all map to the same marker',
          () {
            for (final status in [
              'blocked',
              'parked',
              'waiting_for_human',
              'blocked_on_human',
            ]) {
              final state = saveState([
                {
                  'content': 'Confirm the deploy window with engineering',
                  'status': status,
                },
              ]);
              expect(
                state,
                contains(_parkedMarker),
                reason: 'status "$status" must persist as parked',
              );
            }
            for (final status in ['cancelled', 'canceled', 'dropped']) {
              final state = saveState([
                {
                  'content': 'Prototype the metrics dashboard',
                  'status': status,
                },
              ]);
              expect(
                state,
                contains(_cancelledMarker),
                reason: 'status "$status" must persist as cancelled',
              );
            }
          },
        );

        test(
          'the parked section survives a round-trip and keeps sections apart',
          () {
            final state = saveState([
              {
                'content': 'Rewrite the parking shell adapters',
                'status': 'in_progress',
              },
              {
                'content': 'Confirm the deploy window with engineering',
                'status': 'blocked',
              },
            ]);

            expect(state, contains('# Pending Tasks'));
            expect(state, contains('# Parked Tasks'));
            expect(state, contains('# Completed Tasks'));
            // A parked item must not also appear as pending work.
            final pendingSection = state
                .split('# Pending Tasks')[1]
                .split('# Parked Tasks')[0];
            expect(pendingSection, isNot(contains('awaiting human')));
          },
        );

        test('an appended worktree map is preserved verbatim', () {
          final stateDir = dir('state');
          File(
            '${stateDir.path}/active-worktrees.md',
          ).writeAsStringSync('WT_MAP_START\nlaneA -> /tmp/laneA\n');
          runWithStdin(
            'save-task-state.sh',
            todoEvent([
              {
                'content': 'Rewrite the parking shell adapters',
                'status': 'in_progress',
              },
            ]),
            stateDir: stateDir,
            cwd: stateDir,
          );

          expect(
            File('${stateDir.path}/task-state.md').readAsStringSync(),
            contains('laneA -> /tmp/laneA'),
          );
        });
      });

      group('check-task-state.sh stop guard', () {
        test('a human-parked task does NOT trigger the guard', () {
          // The deadlock: a lane holding a human-parked item had no legal remedy,
          // because neither remedy is a lane action, so the guard re-prompted
          // forever.
          final stateDir = dir('state');
          runWithStdin(
            'save-task-state.sh',
            todoEvent([
              {
                'content': 'Confirm the deploy window with engineering',
                'status': 'blocked',
              },
            ]),
            stateDir: stateDir,
            cwd: stateDir,
          );

          final result = runAdapter(
            'check-task-state.sh',
            stateDir: stateDir,
            cwd: stateDir,
          );

          expect(result.exitCode, 0);
          expect(
            result.stdout.toString().trim(),
            isEmpty,
            reason: 'a parked task is a legal terminal state, not a block',
          );
          expect(result.stderr.toString().trim(), isEmpty);
        });

        test('an in_progress task DOES still trigger the guard', () {
          final stateDir = dir('state');
          runWithStdin(
            'save-task-state.sh',
            todoEvent([
              {
                'content': 'Rewrite the parking shell adapters',
                'status': 'in_progress',
              },
            ]),
            stateDir: stateDir,
            cwd: stateDir,
          );

          final result = runAdapter(
            'check-task-state.sh',
            stateDir: stateDir,
            cwd: stateDir,
          );

          expect(
            result.exitCode,
            0,
            reason: 'the adapter is advisory: always 0',
          );
          final event =
              jsonDecode(result.stdout.toString().trim())
                  as Map<String, dynamic>;
          expect(event['decision'], 'block');
          final reason = event['reason'] as String;
          expect(reason, contains('Rewrite the parking shell adapters'));
          expect(reason, contains('1.'));
          expect(reason, contains('2.'));
        });

        test('the guard names checkpoint-and-stop as a third legal remedy', () {
          // Without this remedy a lane that cannot finish an item has no legal
          // move, which is exactly how the loop was observed in production.
          final stateDir = dir('state');
          writeState(
            stateDir,
            '# Task State\n\n# Pending Tasks\n\n$_inProgressMarker\n',
          );

          final result = runAdapter(
            'check-task-state.sh',
            stateDir: stateDir,
            cwd: stateDir,
          );

          final reason =
              (jsonDecode(result.stdout.toString().trim())
                      as Map<String, dynamic>)['reason']
                  as String;
          expect(reason, contains('3.'));
          expect(reason, contains('report.md'));
          expect(reason, contains('RESULT:'));
          expect(reason, contains('do NOT edit the task list'));
        });

        test('a cancelled task does NOT trigger the guard', () {
          final stateDir = dir('state');
          writeState(
            stateDir,
            '# Task State\n\n# Cancelled Tasks\n\n$_cancelledMarker\n',
          );

          final result = runAdapter(
            'check-task-state.sh',
            stateDir: stateDir,
            cwd: stateDir,
          );

          expect(result.exitCode, 0);
          expect(result.stdout.toString().trim(), isEmpty);
        });
      });

      group('load-task-state.sh lane scoping', () {
        /// A Manager state file spanning two lanes in two worktrees, plus a parked
        /// and a cancelled item.
        Directory crossRepoState() {
          final stateDir = dir('state');
          writeState(stateDir, '''
# Task State

_Last updated: 2026-10-14 06:20:00_

# Pending Tasks

- [~] Rewrite the parking shell adapters (worktree ${dir('laneA').path}) **(in progress)**
- [~] PartnerHub CI lane (worktree ${dir('laneB').path}) **(in progress)**
- [ ] Write the adoption guide

# Parked Tasks

$_parkedMarker

# Cancelled Tasks

$_cancelledMarker

# Completed Tasks

- [x] Add the launch preflight script

WT_MAP_START
laneA -> ${dir('laneA').path}
laneB -> ${dir('laneB').path}
''');
          return stateDir;
        }

        String injectedContext(Directory stateDir, Directory laneDir) {
          final result = runAdapter(
            'load-task-state.sh',
            stateDir: stateDir,
            cwd: laneDir,
          );
          expect(result.exitCode, 0, reason: 'load must always exit 0');
          final payload =
              jsonDecode(result.stdout.toString().trim())
                  as Map<String, dynamic>;
          final output = payload['hookSpecificOutput'] as Map<String, dynamic>;
          expect(output['hookEventName'], 'SessionStart');
          return output['additionalContext'] as String;
        }

        test('never instructs a lane to resume or re-dispatch a task', () {
          // The cross-repo contamination: a TeamHub lane inherited the Manager
          // state file and was literally told to resume a PartnerHub lane.
          final context = injectedContext(crossRepoState(), dir('laneA'));

          expect(
            context,
            isNot(contains('resume that task first')),
            reason:
                'the legacy rule instructed every lane to resume any '
                'in-progress task, including other lanes and repositories',
          );
          expect(
            context,
            isNot(contains('re-dispatch it')),
            reason: 're-dispatching is a Manager-only action',
          );
          expect(
            context,
            isNot(contains('Review it and resume any in-progress work')),
          );
        });

        test('states explicitly that re-dispatching is Manager-only', () {
          final context = injectedContext(crossRepoState(), dir('laneA'));

          expect(context, contains('Manager-only action'));
          expect(context, contains('OUT OF SCOPE'));
          expect(context, contains('do not act'));
        });

        test('buckets a task into this lane only when it names this lane', () {
          final context = injectedContext(crossRepoState(), dir('laneA'));

          final mine = context.indexOf('Scoped to THIS lane');
          final outOfScope = context.indexOf('OUT OF SCOPE');
          final laneATask = context.indexOf(
            'Rewrite the parking shell adapters',
          );
          final laneBTask = context.indexOf('PartnerHub CI lane');
          final unassigned = context.indexOf('Write the adoption guide');

          expect(mine, greaterThan(-1));
          expect(outOfScope, greaterThan(mine));
          // laneA's own task sits in the in-scope bucket...
          expect(laneATask, greaterThan(mine));
          expect(laneATask, lessThan(outOfScope));
          // ...while the other lane, the unassigned item, the parked item and the
          // cancelled item are all labelled Manager-owned.
          expect(laneBTask, greaterThan(outOfScope));
          expect(unassigned, greaterThan(outOfScope));
          expect(context.indexOf('awaiting human'), greaterThan(outOfScope));
          expect(
            context.indexOf('Prototype the metrics dashboard'),
            greaterThan(outOfScope),
          );
        });

        test(
          'a state file naming no lane scopes everything to the Manager',
          () {
            // The real degradation path: an unannotated task list carries no
            // lane scope anywhere, so it must fall back to "do not act" rather
            // than "assume it is yours".
            final stateDir = dir('state');
            writeState(stateDir, '''
# Task State

# Pending Tasks

- [~] Rewrite the parking shell adapters **(in progress)**
- [ ] Write the adoption guide
''');

            final context = injectedContext(stateDir, dir('laneA'));

            expect(
              context,
              contains('No task in this file is scoped to your dispatch'),
            );
            expect(
              context.indexOf('Rewrite the parking shell adapters'),
              greaterThan(context.indexOf('OUT OF SCOPE')),
            );
            expect(
              context.indexOf('Write the adoption guide'),
              greaterThan(context.indexOf('OUT OF SCOPE')),
            );
          },
        );

        test(
          'AEF_LANE_WORKTREE overrides the cwd worktree as the scope signal',
          () {
            // The cwd worktree is the default scope signal precisely because
            // AEF_PROJECT_DIR names the Manager project and is inherited by
            // every lane, so it can never scope anything.
            final stateDir = crossRepoState();
            final result = Process.runSync(
              'sh',
              ['$scriptsDir/load-task-state.sh'],
              workingDirectory: dir('laneA').path,
              environment: {
                'AEF_STATE_DIR': stateDir.path,
                'AEF_LANE_WORKTREE': dir('laneB').path,
              },
            );

            expect(result.exitCode, 0);
            final payload =
                jsonDecode(result.stdout.toString().trim())
                    as Map<String, dynamic>;
            final context =
                (payload['hookSpecificOutput']
                        as Map<String, dynamic>)['additionalContext']
                    as String;
            expect(
              context.indexOf('PartnerHub CI lane'),
              lessThan(context.indexOf('OUT OF SCOPE')),
            );
            expect(
              context.indexOf('Rewrite the parking shell adapters'),
              greaterThan(context.indexOf('OUT OF SCOPE')),
            );
          },
        );

        test('the parked item is never described as the lane own work', () {
          final context = injectedContext(crossRepoState(), dir('laneA'));

          expect(context, contains('blocked - awaiting human'));
          expect(context, contains('legal terminal state'));
          expect(context, contains('do not try to unblock it'));
        });

        test('stays silent when nothing is in flight', () {
          final stateDir = dir('state');
          writeState(
            stateDir,
            '# Task State\n\n# Completed Tasks\n\n- [x] Add the launch preflight script\n',
          );

          final result = runAdapter(
            'load-task-state.sh',
            stateDir: stateDir,
            cwd: dir('laneA'),
          );

          expect(result.exitCode, 0);
          expect(result.stdout.toString().trim(), isEmpty);
        });
      });

      group('load-task-state.sh backward compatibility', () {
        // A legacy file written before the parked/cancelled sections existed.
        const legacy = '''
# Task State

_Last updated: 2026-10-09 06:20:00_

# Pending Tasks

- [~] Legacy lane still running **(in progress)**
- [ ] Legacy not started

# Completed Tasks

- [x] Legacy done
''';

        test('a legacy state file with no parked section still parses', () {
          final stateDir = dir('state');
          writeState(stateDir, legacy);

          final result = runAdapter(
            'load-task-state.sh',
            stateDir: stateDir,
            cwd: dir('laneA'),
          );

          expect(result.exitCode, 0, reason: 'load must always exit 0');
          final payload =
              jsonDecode(result.stdout.toString().trim())
                  as Map<String, dynamic>;
          final context =
              (payload['hookSpecificOutput']
                      as Map<String, dynamic>)['additionalContext']
                  as String;

          expect(context, contains('Legacy lane still running'));
          expect(context, contains('Legacy not started'));
          expect(context, contains('Legacy done'));
          expect(context, contains('Manager-only action'));
        });

        test('a legacy in_progress task still trips the guard', () {
          final stateDir = dir('state');
          writeState(stateDir, legacy);

          final result = runAdapter(
            'check-task-state.sh',
            stateDir: stateDir,
            cwd: stateDir,
          );

          final event =
              jsonDecode(result.stdout.toString().trim())
                  as Map<String, dynamic>;
          expect(event['decision'], 'block');
          expect(event['reason'], contains('Legacy lane still running'));
        });
      });
    },
    timeout: Timeout(Duration(minutes: 2)),
    skip: Platform.isWindows
        ? 'POSIX sh adapters with a python3 dependency'
        : null,
  );
}

/// Resolves the repository root of the checkout under test.
///
/// `FRAMEWORK_REPO_PATH` overrides the derivation, e.g. for CI; otherwise the
/// root is derived from this checkout's own package resolution so the suite
/// binds to the lane worktree when it runs in a lane.
Future<String> _resolveFrameworkRepoPath() async {
  final override = Platform.environment['FRAMEWORK_REPO_PATH'];
  if (override != null && override.isNotEmpty) {
    return override;
  }
  final libraryUri = await Isolate.resolvePackageUri(
    Uri.parse('package:framework_cli/framework_cli.dart'),
  );
  if (libraryUri == null || !libraryUri.isScheme('file')) {
    throw StateError(
      'framework_cli resolved to $libraryUri, not a file in this checkout; '
      'set FRAMEWORK_REPO_PATH to the repository root.',
    );
  }
  // <repo>/cli/lib/framework_cli.dart → <repo>
  return File.fromUri(libraryUri).parent.parent.parent.path;
}

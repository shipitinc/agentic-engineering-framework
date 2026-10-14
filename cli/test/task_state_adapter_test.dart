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
/// - an `in_progress` item whose own text declares a human gate is persisted as
///   parked, because the canonical `todo_write` vocabulary has no "parked"
///   status at all.
/// - the stop guard blocks only on tasks scoped to the current lane, escalates
///   with materially different text, and finally yields — the loop of
///   GitHub issue #7, which a lane had no legal remedy for.
/// - `load-task-state.sh` buckets state by lane scope and never instructs a lane
///   to resume or re-dispatch a task that is not its own — the cross-repo
///   contamination that made a lane investigate another product.
/// - scope matching is path-component boundary based, so `…/wt/parking` never
///   captures the sibling worktree `…/wt/parking-2`.
/// - path normalisation is pinned on *both* path forms, not on host behaviour.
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
        final created = Directory('${sandbox.path}/$name')
          ..createSync(recursive: true);
        return created;
      }

      /// Writes [content] to `<stateDir>/task-state.md`.
      void writeState(Directory stateDir, String content) {
        File('${stateDir.path}/task-state.md').writeAsStringSync(content);
      }

      Map<String, String> guardEnv() => {
        'AEF_GUARD_STATE_DIR': '${sandbox.path}/guard',
      };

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
            ...guardEnv(),
          },
        );
      }

      /// Runs an adapter with no stdin (check/load).
      ///
      /// [laneDir] pins the lane scope signal. The repetition ledger is always
      /// redirected into the sandbox so guard escalation is hermetic and can
      /// never be influenced by a developer's real `${TMPDIR}`.
      ProcessResult runAdapter(
        String script, {
        required Directory stateDir,
        required Directory cwd,
        String? laneWorktree,
        Map<String, String>? extraEnv,
      }) {
        return Process.runSync(
          'sh',
          ['$scriptsDir/$script'],
          workingDirectory: cwd.path,
          environment: {
            'AEF_PROJECT_DIR': stateDir.path,
            'AEF_STATE_DIR': stateDir.path,
            if (laneWorktree != null) 'AEF_LANE_WORKTREE': laneWorktree,
            ...guardEnv(),
            ...?extraEnv,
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
          // Non-toothless: the guard must keep its protective value over genuine
          // mid-flight work. A task only counts as this lane's mid-flight work
          // when it names the lane (worktree path or AEF_TASK_ID) — that is the
          // documented convention the Manager annotates task lines with.
          final stateDir = dir('state');
          final laneDir = dir('lane');
          runWithStdin(
            'save-task-state.sh',
            todoEvent([
              {
                'content':
                    'Rewrite the parking shell adapters '
                    '(worktree ${laneDir.path})',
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
            laneWorktree: laneDir.path,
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
          final laneDir = dir('lane');
          writeState(
            stateDir,
            '# Task State\n\n# Pending Tasks\n\n'
            '- [~] Rewrite the parking shell adapters '
            '(worktree ${laneDir.path}) **(in progress)**\n',
          );

          final result = runAdapter(
            'check-task-state.sh',
            stateDir: stateDir,
            cwd: stateDir,
            laneWorktree: laneDir.path,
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

        test(
          'an in_progress task belonging to the Manager does NOT block this lane',
          () {
            // The reported loop: the guard fired on the orchestrator session-level
            // todo list that every lane inherited, and no lane-legal action could
            // change the predicate the guard reads.
            final stateDir = dir('state');
            final laneDir = dir('lane');
            writeState(stateDir, '''
# Task State

# Pending Tasks

- [~] Await Human Decision HD-42 before proceeding **(in progress)**
- [~] PartnerHub CI lane **(in progress)**
''');

            final result = runAdapter(
              'check-task-state.sh',
              stateDir: stateDir,
              cwd: stateDir,
              laneWorktree: laneDir.path,
            );

            expect(result.exitCode, 0);
            expect(
              result.stdout.toString().trim(),
              isEmpty,
              reason:
                  'an item naming no lane of this lane is the Manager own; '
                  'blocking on it is the deadlock, not protection',
            );
            expect(result.stderr.toString().trim(), isEmpty);
          },
        );

        test('the guard escalates with changing text and then stops blocking', () {
          // The convergence property: a lane that is scoped to a genuinely
          // in-flight task but cannot finish it has no legal state mutation, so
          // convergence cannot depend on the lane acting. Each repeat must
          // therefore change the request, and the guard must eventually yield.
          final stateDir = dir('state');
          final laneDir = dir('lane');
          writeState(
            stateDir,
            '# Task State\n\n# Pending Tasks\n\n'
            '- [~] Rewrite the parking shell adapters '
            '(worktree ${laneDir.path}) **(in progress)**\n',
          );

          final emissions = <String>[];
          final decisions = <String?>[];
          for (var i = 0; i < 5; i++) {
            final result = runAdapter(
              'check-task-state.sh',
              stateDir: stateDir,
              cwd: stateDir,
              laneWorktree: laneDir.path,
            );
            expect(result.exitCode, 0, reason: 'always exit 0');
            final raw = result.stdout.toString().trim();
            if (raw.isEmpty) {
              decisions.add(null);
              continue;
            }
            final event = jsonDecode(raw) as Map<String, dynamic>;
            decisions.add(event['decision'] as String?);
            emissions.add(raw);
          }

          expect(
            decisions.take(3).toList(),
            everyElement('block'),
            reason:
                'genuine mid-flight work is re-asserted at full strength for '
                'the whole escalation window',
          );
          expect(
            decisions.skip(3),
            everyElement(isNot('block')),
            reason: 'the guard must eventually yield so the lane can stop',
          );
          expect(
            emissions.toSet().length,
            emissions.length,
            reason:
                'no two consecutive emissions may be byte-identical — that '
                'invariant is what the GitHub issue #7 loop consisted of',
          );
        });

        test('reconciling the task list re-arms the guard at full strength', () {
          // Yielding must be per-state, not permanent: real progress resets the
          // escalation count, so a genuinely lost task can never be waved
          // through.
          final stateDir = dir('state');
          final laneDir = dir('lane');
          final task =
              '- [~] Rewrite the parking shell adapters '
              '(worktree ${laneDir.path}) **(in progress)**';

          for (var i = 0; i < 4; i++) {
            runAdapter(
              'check-task-state.sh',
              stateDir: stateDir,
              cwd: stateDir,
              laneWorktree: laneDir.path,
            );
          }
          writeState(
            stateDir,
            '# Task State\n\n# Pending Tasks\n\n'
            '- [~] Second task (worktree ${laneDir.path}) **(in progress)**\n',
          );

          final result = runAdapter(
            'check-task-state.sh',
            stateDir: stateDir,
            cwd: stateDir,
            laneWorktree: laneDir.path,
          );
          final event =
              jsonDecode(result.stdout.toString().trim())
                  as Map<String, dynamic>;

          expect(
            event['decision'],
            'block',
            reason:
                'a changed in-progress set is new work and must block again '
                '(the previous task line was "$task")',
          );
        });

        test(
          'a task whose text declares a human gate is saved as parked, not in progress',
          () {
            // The canonical todo_write vocabulary is pending | in_progress |
            // completed. There is no `blocked`, so a human-gated item can only
            // be reported as in_progress — which trips the guard forever. The
            // task content is therefore also honoured.
            const gated = [
              'Await Human Decision HD-42 before proceeding',
              'Blocked on a human for the pricing call',
              'Waiting for human QA to sign off',
              'Needs the human decision recorded in [blocked]',
            ];
            final state = saveState([
              for (final content in gated)
                {'content': content, 'status': 'in_progress'},
            ]);

            for (final content in gated) {
              expect(
                state,
                contains('- [!] $content **(blocked — awaiting human)**'),
                reason:
                    '"$content" declares a human gate and must persist parked',
              );
              expect(
                state,
                isNot(contains('- [~] $content')),
                reason: '"$content" must never persist as in-progress work',
              );
            }
          },
        );

        test('an ordinary in_progress task is never misfiled as parked', () {
          // The marker convention is deliberately narrow: a false positive would
          // silently hide real work from the guard. Note "parking" is a task
          // noun here, not a parking signal.
          final state = saveState([
            {
              'content': 'Rewrite the parking shell adapters',
              'status': 'in_progress',
            },
            {
              'content': 'Fix lane-parking deadlock for GH-7',
              'status': 'in_progress',
            },
          ]);

          expect(state, contains(_inProgressMarker));
          expect(state, contains('- [~] Fix lane-parking deadlock for GH-7'));
          expect(state, isNot(contains('**(blocked — awaiting human)**')));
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
        String legacy(String lanePath) =>
            '''
# Task State

_Last updated: 2026-10-09 06:20:00_

# Pending Tasks

- [~] Legacy lane still running (worktree $lanePath) **(in progress)**
- [ ] Legacy not started

# Completed Tasks

- [x] Legacy done
''';

        test('a legacy state file with no parked section still parses', () {
          final stateDir = dir('state');
          final laneDir = dir('lane');
          writeState(stateDir, legacy(laneDir.path));

          final result = runAdapter(
            'load-task-state.sh',
            stateDir: stateDir,
            cwd: laneDir,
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
          final laneDir = dir('lane');
          writeState(stateDir, legacy(laneDir.path));

          final result = runAdapter(
            'check-task-state.sh',
            stateDir: stateDir,
            cwd: stateDir,
            laneWorktree: laneDir.path,
          );

          final event =
              jsonDecode(result.stdout.toString().trim())
                  as Map<String, dynamic>;
          expect(event['decision'], 'block');
          expect(event['reason'], contains('Legacy lane still running'));
        });
      });

      group('lane scope is matched on path-component boundaries', () {
        /// A worktree whose name is a strict prefix-extension of [name]'s.
        ///
        /// `.../wt/parking` is a raw substring of `.../wt/parking-2`, of
        /// `.../wt/parking2` and of the prose `lane-parking`. Substring
        /// matching therefore classified three *other* lanes' tasks as this
        /// lane's own and pulled them out of the "Manager-owned, do not act"
        /// bucket — the exact contamination class the bucketing exists to
        /// prevent, reintroduced through the bucketing itself.
        test(
          'a sibling worktree that shares this lane prefix is not in scope',
          () {
            final mine = dir('wt/parking');
            final dashSibling = dir('wt/parking-2');
            final gluedSibling = dir('wt/parking2');
            final underscoreSibling = dir('wt/parking_old');
            final nested = dir('wt/parking/nested');
            final stateDir = dir('state');
            writeState(stateDir, '''
# Task State

# Pending Tasks

- [~] This lane (worktree ${mine.path}) **(in progress)**
- [~] Dash sibling (worktree ${dashSibling.path}) **(in progress)**
- [~] Glued sibling (worktree ${gluedSibling.path}) **(in progress)**
- [~] Underscore sibling (worktree ${underscoreSibling.path}) **(in progress)**
- [~] Nested below me (worktree ${nested.path}) **(in progress)**
- [~] Fix lane-parking deadlock for GH-7 **(in progress)**
- [~] An unassigned Manager task **(in progress)**
''');

            final context =
                (jsonDecode(
                          runAdapter(
                            'load-task-state.sh',
                            stateDir: stateDir,
                            cwd: mine,
                            laneWorktree: mine.path,
                          ).stdout.toString().trim(),
                        )['hookSpecificOutput']
                        as Map<String, dynamic>)['additionalContext']
                    as String;

            final scoped = context.indexOf('Scoped to THIS lane');
            final outOfScope = context.indexOf('OUT OF SCOPE');
            final inScopeBlock = context.substring(scoped, outOfScope);
            final outOfScopeBlock = context.substring(
              outOfScope,
              context.indexOf('Manager worktree map'),
            );

            // Exactly this lane, and a worktree genuinely nested beneath it.
            expect(inScopeBlock, contains('This lane (worktree ${mine.path})'));
            expect(
              inScopeBlock,
              contains('Nested below me (worktree ${nested.path})'),
              reason: 'a path component prefix is still inside this lane',
            );
            for (final label in [
              'Dash sibling',
              'Glued sibling',
              'Underscore sibling',
              'Fix lane-parking deadlock for GH-7',
              'An unassigned Manager task',
            ]) {
              expect(
                inScopeBlock,
                isNot(contains(label)),
                reason: '"$label" must not be claimed as this lane own work',
              );
              expect(
                outOfScopeBlock,
                contains(label),
                reason: '"$label" must stay in the do-not-act bucket',
              );
            }
          },
        );

        test('the stop guard blocks only on the lane own in-flight work', () {
          final mine = dir('wt/parking');
          final sibling = dir('wt/parking-2');
          final stateDir = dir('state');
          writeState(stateDir, '''
# Task State

# Pending Tasks

- [~] This lane (worktree ${mine.path}) **(in progress)**
- [~] Sibling lane (worktree ${sibling.path}) **(in progress)**
''');

          final event =
              jsonDecode(
                    runAdapter(
                      'check-task-state.sh',
                      stateDir: stateDir,
                      cwd: mine,
                      laneWorktree: mine.path,
                    ).stdout.toString().trim(),
                  )
                  as Map<String, dynamic>;

          expect(event['decision'], 'block');
          expect(
            event['reason'],
            contains('This lane (worktree ${mine.path})'),
          );
          expect(
            event['reason'],
            isNot(contains('Sibling lane (worktree ${sibling.path})')),
            reason: 'a sibling lane in-flight task is not this lane block',
          );
        });
      });

      group('path normalisation is exercised on both path forms', () {
        // `git rev-parse --show-toplevel` resolves symlinks (/var -> /private/var
        // on macOS) while a path recorded by the Manager may not be. Both
        // adapters normalise through realpath so the two forms compare equal.
        //
        // The symlink is created *by the test*, so this exercises the
        // normalisation on every platform rather than inheriting whatever the
        // host happens to do — which is what previously left the realpath call
        // unpinned: the suite stayed green with the line deleted, and the scope
        // test passed on macOS and Linux by different mechanisms, so CI pinned
        // neither.
        //
        // The worktree is reached through a symlink whose own name differs from
        // the real directory name. That matters: with a same-named alias the
        // basename fallback term would match on its own and the test would pass
        // with the realpath call deleted, pinning nothing.
        late Directory realRoot;
        late String resolvedRoot;
        late String aliasPath;

        setUp(() {
          realRoot = dir('realroot/var/wt/parking');
          // The canonical spelling, symlinks resolved. The task text uses this
          // rather than the path Dart happens to hold, so the test does not
          // inherit the host's own /var -> /private/var indirection.
          resolvedRoot = realRoot.resolveSymbolicLinksSync();
          final aliasParent = dir('aliasroot');
          // `<sandbox>/aliasroot/lane-parking-link` -> `<sandbox>/realroot/var/wt/parking`
          Link(
            '${aliasParent.path}/lane-parking-link',
          ).createSync(realRoot.path);
          aliasPath = '${aliasParent.path}/lane-parking-link';
        });

        test(
          'a resolved path matches an unresolved alias of the same worktree',
          () {
            final stateDir = dir('state');
            writeState(stateDir, '''
# Task State

# Pending Tasks

- [~] Resolved elsewhere by the Manager (worktree $resolvedRoot) **(in progress)**
''');

            final context =
                (jsonDecode(
                          runAdapter(
                            'load-task-state.sh',
                            stateDir: stateDir,
                            cwd: realRoot,
                            laneWorktree: aliasPath,
                          ).stdout.toString().trim(),
                        )['hookSpecificOutput']
                        as Map<String, dynamic>)['additionalContext']
                    as String;

            expect(
              context.indexOf('Resolved elsewhere by the Manager'),
              lessThan(context.indexOf('OUT OF SCOPE')),
              reason:
                  'only realpath normalisation can equate an aliased lane path '
                  'with the resolved path recorded by the Manager — the alias '
                  'name and the real basename differ, so no other term can match',
            );
          },
        );

        test(
          'an unresolved spelling of this lane still matches through the basename term',
          () {
            // The mirror image of the case above, and the one macOS actually
            // hits: the lane side is already canonical (getcwd returns
            // /private/var/...) while the Manager recorded the unresolved
            // spelling (/var/...). realpath of the lane path cannot help — it
            // only rewrites the side it is given — so this is carried by the
            // worktree basename term, which is why both terms exist.
            final aliasParent = dir('aliasroot');
            Link(
              '${aliasParent.path}/var',
            ).createSync(Directory(realRoot.path).parent.parent.path);
            final stateDir = dir('state');
            writeState(stateDir, '''
# Task State

# Pending Tasks

- [~] Recorded under the alias by the Manager (worktree ${aliasParent.path}/var/wt/parking) **(in progress)**
''');

            final context =
                (jsonDecode(
                          runAdapter(
                            'load-task-state.sh',
                            stateDir: stateDir,
                            cwd: realRoot,
                            laneWorktree: realRoot.path,
                          ).stdout.toString().trim(),
                        )['hookSpecificOutput']
                        as Map<String, dynamic>)['additionalContext']
                    as String;

            expect(
              context.indexOf('Recorded under the alias by the Manager'),
              lessThan(context.indexOf('OUT OF SCOPE')),
              reason:
                  'the worktree basename term must bridge a canonical lane '
                  'path and an unresolved path recorded by the Manager',
            );
          },
        );

        test('the stop guard normalises the same way load does', () {
          final stateDir = dir('state');
          writeState(stateDir, '''
# Task State

# Pending Tasks

- [~] Resolved elsewhere by the Manager (worktree $resolvedRoot) **(in progress)**
''');

          final event =
              jsonDecode(
                    runAdapter(
                      'check-task-state.sh',
                      stateDir: stateDir,
                      cwd: realRoot,
                      laneWorktree: aliasPath,
                    ).stdout.toString().trim(),
                  )
                  as Map<String, dynamic>;

          expect(event['decision'], 'block');
          expect(
            event['reason'],
            contains('Resolved elsewhere by the Manager'),
          );
        });

        test('a genuinely different worktree is still excluded', () {
          final stateDir = dir('state');
          final other = dir('realroot/var/wt/parking-2');
          writeState(stateDir, '''
# Task State

# Pending Tasks

- [~] A different worktree (worktree ${other.path}) **(in progress)**
''');

          final context =
              (jsonDecode(
                        runAdapter(
                          'load-task-state.sh',
                          stateDir: stateDir,
                          cwd: realRoot,
                          laneWorktree: realRoot.path,
                        ).stdout.toString().trim(),
                      )['hookSpecificOutput']
                      as Map<String, dynamic>)['additionalContext']
                  as String;

          expect(
            context.indexOf('A different worktree'),
            greaterThan(context.indexOf('OUT OF SCOPE')),
            reason: 'normalisation must not widen scope, only align path forms',
          );
        });

        test('check and load classify the same task identically', () {
          // The scope rule is duplicated into both adapters because they must
          // stand alone as hook entry points. A divergence between them means a
          // task is "mine" to one and "not mine" to the other, so it is pinned.
          final mine = dir('wt/parking');
          final sibling = dir('wt/parking-2');
          final stateDir = dir('state');
          writeState(stateDir, '''
# Task State

# Pending Tasks

- [~] This lane (worktree ${mine.path}) **(in progress)**
- [~] Sibling lane (worktree ${sibling.path}) **(in progress)**
- [~] Manager task **(in progress)**
''');

          final context =
              (jsonDecode(
                        runAdapter(
                          'load-task-state.sh',
                          stateDir: stateDir,
                          cwd: mine,
                          laneWorktree: mine.path,
                        ).stdout.toString().trim(),
                      )['hookSpecificOutput']
                      as Map<String, dynamic>)['additionalContext']
                  as String;

          final event =
              jsonDecode(
                    runAdapter(
                      'check-task-state.sh',
                      stateDir: stateDir,
                      cwd: mine,
                      laneWorktree: mine.path,
                    ).stdout.toString().trim(),
                  )
                  as Map<String, dynamic>;
          final reason = event['reason'] as String;

          for (final label in ['This lane (worktree ${mine.path})']) {
            expect(
              reason,
              contains(label),
              reason: 'check must block on what load calls in scope',
            );
            expect(
              context.indexOf(label),
              lessThan(context.indexOf('OUT OF SCOPE')),
            );
          }
          for (final label in [
            'Sibling lane (worktree ${sibling.path})',
            'Manager task',
          ]) {
            expect(
              reason,
              isNot(contains('- $label')),
              reason: 'check must ignore what load calls out of scope',
            );
            expect(
              context.indexOf(label),
              greaterThan(context.indexOf('OUT OF SCOPE')),
            );
          }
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

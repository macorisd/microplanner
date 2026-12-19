# App-wide queued actions: inventory and dependency analysis

Status: implemented and locally verified; baseline evidence below is historical.
Inspected baseline: main `14baeeb`, published
0.16.0, on 2026-12-19. Related [0.17.0 plan](plan-20261219T175038638Z-version0.17.0.md).

The requested capability is continuous work on related local records while earlier
writes synchronize. Removing disabled buttons cannot implement it safely. This
inventory covers persistent action families, equivalent UI paths, draft-only
actions and external/account boundaries. Dependency rules cover arbitrary chains;
the trace catalogue is supplemented by generated state-machine tests rather than
a claim to enumerate infinitely many sequences.

## 1. Evidence and present limitations

| Source | Observed behavior and implication |
| --- | --- |
| [Outbox](../../lib/core/data/workspace_outbox.dart) | Durable per-owner queue and exact request replay. `_conflictsPending` rejects overlapping tasks/weekly rows and entire affected days. Failed operations disappear from projection without explicit successor dependencies. |
| [Controller](../../lib/core/data/workspace_controller.dart) | Mutations use projected data, but `snapshot` projects only new tasks/boards and board order. Existing edits/deletions have no uniform working view. Offline disables writes. Refresh waits for the writer to drain. |
| [Delta](../../lib/core/data/workspace_delta.dart) | Field conflict protection and relationship validation must remain. Raw positions/full-row deltas do not express every causal/order dependency. |
| [Submission guard](../../lib/core/widgets/pending_action.dart) | Infers its operation by comparing the global queue before/after a callback. Replace this with a direct acceptance receipt; retain duplicate gesture/route guards. |
| [Task provider](../../lib/features/tasks/providers/tasks_provider.dart), [card](../../lib/features/tasks/presentation/widgets/task_card.dart), [transitions](../../lib/features/tasks/providers/task_transitions.dart) | Provider/card reject unresolved-task interaction. Animation can retain older task data and currently observes global synchronization as well as an operation. |
| [Board provider](../../lib/features/boards/providers/boards_provider.dart), [actions](../../lib/features/tasks/presentation/widgets/board_actions.dart), [sidebar](../../lib/features/tasks/presentation/widgets/sidebar.dart) | Pending saves block Edit/Delete; saves/reorders lock all board dragging. Selection after creation awaits the cloud. |
| [Board editor](../../lib/features/tasks/presentation/widgets/board_editor_dialog.dart), [account pages](../../lib/features/tasks/presentation/widgets/account_pages.dart) | Parent drafts atomically contain category/default-list changes and assignment clearing. Nested edits must remain drafts until the parent Save. |
| [Weekly actions](../../lib/features/weekly_plan/data/weekly_actions.dart), [weekly screen](../../lib/features/weekly_plan/presentation/weekly_plan_screen.dart) | Task/content/day locks affect creation, edits, moves, copies, completion, conversion and drag targets, including unrelated rows in the same day. |
| [Task picker](../../lib/features/weekly_plan/presentation/weekly_source_picker.dart), [planned forms](../../lib/features/weekly_plan/presentation/weekly_dialogs.dart), [settings](../../lib/features/weekly_plan/presentation/weekly_settings_page.dart) | Pending tasks cannot be picked; planned editors and settings add pending guards. Plan task must remain separate from the unsaved task draft. |
| [Recovery](../../lib/features/tasks/presentation/widgets/failed_actions_dialog.dart) | Single task/named drafts can be edited; compound/weekly recovery mainly exposes details/retry. Dependency groups need editable recovery across every domain. |
| [Storage](../../lib/core/data/workspace_storage.dart) | Encrypted journals serialize writes, but cache/journal are separate records and writes do not explicitly flush Hive. Restore rejects over 13,300 operations; acceptance has no matching capacity check. |
| Installed Hive 2.2.3 VM storage/box source | `writeFrames` writes bytes; `flush` is separate. Explicitly flush durable acceptance and recover a complete authoritative envelope; do not assume multiple keys form an atomic transaction. No cryptographic changes are proposed. |
| [Notifications](../../lib/core/notifications/notification_controller.dart), [background](../../lib/core/notifications/background_sync.dart) | Device saves have a busy guard and OS side effects. Reminders use confirmed data and suppress pending changes. Background work must never flush the foreground queue. |
| [Repository](../../server/src/repository.ts), [API](../../server/src/application.ts) | Global workspace revision, atomic receipts, validation and account isolation. Imports generate destination IDs on the server: provisional editing requires an explicit stable identity map. |
| [Authentication](../../lib/features/auth/data/auth_service.dart) | Sign-out and verified account-deletion boundaries require generation fencing and secure cleanup independently of ordinary entity queues. |

Baseline outbox/delta suites: 19 tests pass. Some explicitly assert current locks;
replace those expectations while preserving their safety coverage. This analysis
has not changed implementation, production data or installed applications.

## 2. Complete action-family catalogue

**W** synchronized command; **L** local durable command; **D** uncommitted draft or
read-only interaction; **E** external/account prerequisite; **S** derived effect.
A parent Save may atomically contain several W changes. W/L actions receive their
own acceptance receipt and latest local view.

### Board tasks

| ID | Action / equivalent entry paths | References and consequences |
| --- | --- | --- |
| T01 | W Create task, initially completed task, recovered creation | Working board/category IDs; allocate task ID once; creation/completion effects ordered. |
| T02 | W Edit name/description, including expanded Description save | Explicit dirty fields against the draft's working revision; reopening sees latest accepted edits. |
| T03 | W Assign/clear Subject | Board-local subject existence; removal/replacement participates in referential dependencies. |
| T04 | W Assign/clear Task type | Board-local type identity; No type remains valid. |
| T05 | W Edit deadline/time | One timestamp; column and reminder consequences are derived. |
| T06 | W Change priority | Required Low/Medium/High; linked planner content resolves canonical value. |
| T07 | W Change reminder override/inheritance | Preserve null inheritance versus explicit disabled/advance value. |
| T08 | W Set completed/incomplete from checkbox or full editor | Desired boolean, not server-side toggle. Completion may affect planned days; reopening never clears their history. |
| T09 | W Delete from card or recovery | Fixed task identity; atomic planned-group detachment retaining visible content/color. |
| T10 | W Delete completed tasks | Freeze selection/count/IDs; revalidate completion/destructive scope without silently adding new targets. |

### Boards and board-local categories

| ID | Action / equivalent entry paths | References and consequences |
| --- | --- | --- |
| B01 | W Create board from sidebar/New Board/recovery | Allocate board/default-type IDs and position; usable immediately after durable local acceptance. |
| B02 | W Edit board name/icon/color from heading/sidebar/recovery | Field patches; linked default colors follow board, explicit text overrides remain. |
| B03 | W Reorder boards with mouse/touch | Moved ID and stable neighbors; repeated reorders use latest working order. |
| B04 | W Delete board from heading/sidebar | Confirm cascade; preserve final board; remove children and detach appearances atomically. |
| C01 | W Add Subject through Edit Board or legacy Subject view | Unique ID/board reference; selectable by a subsequent task before cloud confirmation. |
| C02 | W Rename/recolor Subject | Parent draft remains D until Save; direct Subject editor is one W command. |
| C03 | W Reorder Subjects | Stable IDs/order; task selectors use accepted order. |
| C04 | W Remove Subject | Clear affected references within confirmed scope; preserve tasks. |
| C05 | W Add Task type | Stable ID, board reference and limits. |
| C06 | W Rename/change type icon | Same type identity and parent board. |
| C07 | W Reorder Task types | Preserve assignments and stable identities. |
| C08 | W Remove Task type | Clear references, preserve tasks, revalidate confirmation. |
| C09 | W Apply default list to board | Capture list content; independent copy; preserve only unambiguous matches and confirmed clearing. |
| C10 | W Save mixed board identity/categories/assignments | One indivisible bundle; later actions can reference all newly accepted child IDs. |

### Default lists

| ID | Action | References and consequences |
| --- | --- | --- |
| L01 | W Create default list | Allocate list ID; nested editing remains D until Save. |
| L02 | W Rename default list | Merge unrelated fields, protect real same-field remote conflicts. |
| L03 | W Save added/edited/removed/reordered entries | Entries lack persistent IDs: treat types array as one versioned aggregate; no cross-device index identity guesses. |
| L04 | W Delete default list | Previously copied board types unchanged. |
| L05 | W Apply list while its edit is pending | Capture latest accepted list content; later edits/deletion cannot alter the copied board types. |

### Weekly planner

| ID | Action / equivalent entry paths | References and consequences |
| --- | --- | --- |
| W01 | W Create independent item via +/blank day/recovery | Allocate content/placement IDs; null priority, black default; append to working day. |
| W02 | W Edit independent name/description/priority/color | Shared group content; completion/day remain per placement; selected priority can clear. |
| W03 | W Edit linked name/description/priority/color | Canonical task fields and shared group color have different authorities; atomic save, required board priority. |
| W04 | W Set one placement completed/incomplete | Only that appearance; ordered board-completion propagation is a separate domain effect. |
| W05 | W Add existing task to day | Working task ID, even if pending; reuse shared content; configured initial completion. |
| W06 | W Plan task from full task editor | Separate schedule command; preserve unsaved task fields; locally created pending task is selectable. |
| W07 | W Reorder/move inside/across days/weeks, keyboard or Move to date | Placement ID and semantic destination; same operation across routes, no whole-day lock. |
| W08 | W Linked Copy | New placement, same shared content; independent date/order/completion. |
| W09 | W Independent Copy | Capture visible content, nullable priority/color and initial completion; new IDs, unaffected by later source edits/removal. |
| W10 | W Remove one appearance | Confirm; remove shared content only when unused; never delete board task/other appearances. |
| W11 | W Add to board | Allocate task once; atomically convert group; day at 23:55, Low only for missing priority, Completed initially false. |
| W12 | W Unlink from board | Whole group retains visible fields/color/priority and individual states/order; task remains. |
| W13 | W Full task editor from planned editor | Atomically save task and carried planned draft fields; nested Cancel preserves parent draft. |
| W14 | S Source task/board/bulk deletion detaches appearances | Part of source transaction, never a delayed follow-up request; preserve group/day history. |

### Preferences, recovery, local actions and account boundaries

| ID | Action | Class and rule |
| --- | --- | --- |
| S01 | Weekly Planner account settings/propagation | W; field-level ordered settings, no rewriting existing recorded days. |
| S02 | Account notification defaults | W; latest projection/sequencing and inheritance rules. |
| S03 | Device notification enable/background/quiet times/privacy | L/S/E; serialize local persistence, expose latest setting, fence obsolete OS reconciliation. |
| S04 | Board/column/week/focus/scroll/history | L/D; per-owner/device, independent of cloud; no delayed old creation selecting a board later. |
| R01 | Retry definite failure | W/L receipt; retain intent/identity and safe order; no obsolete payload treated as a fresh decision. |
| R02 | Edit/review failed command/dependency group | D then W; editable task/board/category/list/planner/bulk recovery with latest draft. |
| R03 | Discard failed draft/group | L; show descendant impact; never silently discard children or send impossible references. |
| R04 | Repair unreadable/unwritable queue | L; preserve bytes, no unsafe transmit or saved claim while durability is unavailable. |
| R05 | Refresh/resume/reconnect/manual Retry connection | Read/reconcile; retain overlays; do not wait for queue drain, consume actions or duplicate sends. |
| I01 | Accept legacy import | W; atomic receipt and stable destination ID map for new imports, allowing provisional follow-up work. |
| I02 | Dismiss import offer | L; preserve source/account isolation; independent of ordinary queue. |
| I03 | Recover dispatched old import | E/reconcile; immutable exact request. Old accepted imports lack a map: reconcile before inventing correspondence; unrelated work remains available. |
| A01 | Sign in/authentication renewal | E; provider/MFA and valid-account checks remain; no credentials in commands. |
| A02 | Sign out/switch account | E/L; stop new sends, preserve same-owner journal, fence late callbacks and restore correct owner only. |
| A03 | Expiry/revocation/remote account deletion | E; preserve drafts securely, request legitimate authentication, no wrong-account replay or account resurrection. |
| A04 | Verify/commit permanent account deletion | E; explicit confirmation, fresh identity and server outcome remain mandatory; stop accepting for closing account. |
| A05 | Resume verified cleanup | E/L; erase old/new journals/cache/reminders/legacy attribution; prevent late writes recreating them. |
| U01 | Forms, Cancel/Back/Escape, expanded Description/nested pickers | D; retain route/draft/duplicate-submit guards; opening reads latest working revision. |
| U02 | Search/filter/select task/board/icon/color/category/date/time | D until accepted; pending valid records remain selectable. |
| U03 | OS permission/exact-alarm/system settings | E; one prompt without freezing unrelated settings/workspace actions. |
| U04 | Sample notification/notification activation and target navigation | E/L; OS outcome and target validity, no workspace-save barrier. |
| U05 | Startup/cache restore/seen timestamp/lifecycle/Windows close | L/read; replay durable commands once; preserve owner and view. |
| N01 | Deadline crossing and task presentation | S; clock/animation must not disable editing or replace newest logical data. |
| N02 | Foreground reminder rescheduling/cancellation | S; confirmed data and suppression of relevant unresolved work. |
| N03 | Background reminder cloud reads | S; never send foreground commands or overwrite its journal/drafts/cache. |
| N04 | Data-format/color migrations/retired preferences | L/W internal; explicit versioned migration boundary, no untracked competing writer. |

## 3. Resource and dependency model

Resources: board identity; account board order; board-local category identity/order;
task identity/fields; default-list identity/types aggregate; shared weekly content
and authority generation; placement identity/completion/day; day order; account
preference fields; device preferences; owner/session generation; import ID map;
durable local journal/checkpoint. Each command records stable IDs, action kind,
base working revision, relevant expected values, dirty fields, order/neighbors,
created/removed IDs, captured copies and declared reads/writes. Atomic saves remain
atomic. Allocate IDs once and preserve them across retries.

| Relation | Example | Scheduling/failure rule |
| --- | --- | --- |
| Independent | Edit A / edit unrelated B | Accept both locally immediately; definite A failure cannot block B. |
| Disjoint fields | Rename existing A / change A description | Preserve local order and untouched fields; irrelevant failed rename is not an existence dependency. |
| Same-field chain | A name X -> Y -> Z | Retain own-action lineage; Z is an explicit later local intent, not permission to overwrite an unrelated remote value. |
| Hard reference | Create board -> create type -> assign task | All usable locally; cloud application waits for indispensable producers; rejected producers retain descendants for repair. |
| Captured value | Independent Copy / apply default list | Freeze accepted source content, not a live link to future source changes. |
| Authority | Linked edit -> unlink -> independent edit -> re-add | Bind each command to the authority at its acceptance, not the taskId current when sending. |
| Order | Reorder -> move -> insert copy after a moved row | Stable IDs/neighbors, no stale indexes or whole-day lock. |
| Domain effect | Task completion -> planned days; category removal -> references | Evaluate atomically in declared order, preserving completion history and destructive scope. |
| Global invariant | Final board, unique names, count/size limits | Validate latest working state and authoritative execution; validity is not a reason to lock all unrelated controls. |
| External boundary | Authentication/OS permission/account erasure | Explain actual prerequisite; ordinary queue latency must not be used as a substitute reason. |

A single foreground writer per owner/device remains appropriate for the global workspace
revision: this is not unsafe parallel PUTs of competing whole snapshots. Interaction
and local acceptance continue while it runs. A definitively blocked branch can be
skipped for a valid independent command; an unknown dispatched outcome first needs
exact receipt reconciliation before that writer changes its authoritative base.
Local work continues in either case. Backoff is bounded and interruptible. The
server revision/receipt transaction arbitrates concurrent devices; local queues
do not pretend to impose one global user-action order across devices.

Compile each request from the confirmed base plus that command's eligible effects,
never from the entire visible working state. Otherwise sending an independent B
could accidentally transmit failed A or unsent C in its whole-workspace payload.
Confirmed revisions and local storage sequence numbers are monotonic: stale refresh,
acknowledgement or delayed cache writes cannot rewind either one. Acceptance and
acknowledgement persistence use the same per-owner sequencer/checkpoint protocol.

Skipped commands never pass their dependent consumers; resumption revalidates the
graph and current authoritative preconditions. A recorded dispatched request keeps
its exact ID/body for uncertain replay. Definite non-commit permits safe recompile;
reviewed changes of meaning get an explicit replacement request identity. Do not
mistake own pending predecessors for remote conflicts or silently force the latter.

No blanket coalescing, toggle cancellation or create/delete optimization in this
version. Intermediate effects matter: complete then reopen must retain planned-day
completion. Future optimizations need observational equivalence, including copied
values, identity, reminders, daily history and recoverable drafts.

## 4. Local state, acceptance and presentation

Separate authoritative confirmed state, ordered local working state (including
unresolved draft overlays), and cosmetic animation. Editors/selectors/searches,
lists/counters/confirmations and later commands read the same working revision.
A card visually retained in origin still edits the newest logical task. Old visual
frames must never become the next save's stale source or overwrite new user data.

Return a direct acceptance receipt containing command/group ID, owner generation,
local revision, durable-acceptance future and later cloud-resolution state. Stop
inferring success by finding the first new operation in a shared queue. Duplicate
click/Enter/route guards remain scoped to one submission/draft revision; deliberate
later toggles and reopened editors are distinct intents.

Use a versioned per-owner authoritative envelope containing confirmed checkpoint,
ordered commands, exact dispatched requests/receipts, dependency/authority metadata
and local resolution state. Serialize to one envelope record and explicitly flush
before reporting acceptance. Store ordinary queued work as compact semantic
intents, not a full workspace snapshot for every waiting action. Retain the exact
dispatched payload while its outcome is uncertain; preserve original legacy
requests through migration. Recover the previous complete envelope or the new
complete envelope; retain a verified previous checkpoint and original migration
bytes. Derived caches/reminder guards are not independent sources of truth. Test
truncation, write/flush failure and process death; never infer atomicity from
multiple Hive keys. Preserve existing protected encryption/key storage.

Expose candidate working state immediately to rapid subsequent actions; close the
form after its own durable local boundary. A disk failure cannot label unpersisted
successors saved. Preserve drafts and stop unsafe sends until repaired. Capacity
checks agree at acceptance/restore by count and encoded size; an accepted journal
must not later exceed a restore-only limit. Local persistence is necessary; network
latency must not be the form's acceptance boundary.

User decisions, 2026-12-19:

- Keep current task animation phases/effects/timings. The origin second and
  destination hold/fade are fully interactive. Preserve current visual completion
  conditions rather than silently changing the requested animation. New actions
  retarget from current progress; stale timer/receipt generations cannot win.
- After a definite rejection, keep the latest local version visibly unresolved
  and editable. Its dependency closure remains a repairable draft graph. Draft
  overlays may contain a validation conflict; only a validated sendable projection
  goes to the API. Never imply that local durability is cloud confirmation.
- Allow offline work on an available account-scoped cache with operational durable
  storage, retaining authentication/owner/deletion protections.
- Synchronize workspace commands automatically while foreground/resumed. If
  closed, retain them and resume on next open. Background reminder jobs remain
  read-only; adding a closed-app workspace writer was explicitly declined for
  this version (Q05).
- Confirmed user deletion hides the record after durable local acceptance. Retain
  recovery data and ordinary confirmations; no additional Undo feature is implied.

Recovery must edit/repair/retry/discard dependency groups across tasks, boards,
categories, lists and planner actions. A repaired creation can retain its entity
IDs for descendants while getting a fresh network-operation ID when meaning
changes. Discard explicitly explains dependent impact. Old errors/receipts cannot
overwrite a newer edit or resurrect a locally deleted view. The normal animation
style remains; the old semantic rollback-on-failure is superseded by the user's
choice to keep the latest local data.

Ordinary editing of a failed record must support repairing its newest unresolved
bundle, not save just the newly corrected field while silently leaving its older
unsaved fields behind. An explicit valid successor may resolve an obsolete failed
field intent, retaining its history without resending obsolete values. This is
not blanket coalescing of domain events. Atomic bundle and descendant impacts
must be considered before marking any earlier action superseded/resolved.

### Lifecycle and error protocol

Normal lifecycle: draft -> candidate -> persisting -> locally accepted -> ready or
awaiting a producer -> exact request persisted -> in flight -> cloud committed ->
acknowledgement checkpoint durable -> synchronized. Separate branches represent
unknown outcome/waiting connection, rejected/needs review, dependent/needs producer,
owner suspended, storage repair and verified account cleanup.

Classify errors with stable category, retry disposition, known/non-known commit
status, affected command/group and safe field/reference details when available.
Extend the API error adapter where needed, including Retry-After; do not infer all
4xx are permanent or all failed responses mean no commit. Keep tokens, credentials,
raw database internals and personal payloads out of public errors/diagnostics.
Attempt counters/backoff reset only on a real recovery event, not every repaint.

Never expose Discard as cancellation of an uncertain dispatched mutation. It may
already have committed. Retain the immutable request until reconciliation; further
edits/deletion can be accepted as subsequent intents. A confirmed failure can be
reviewed/discarded with descendant impact; an unknown outcome is a different state.

## 5. Mandatory sequence catalogue

Run each trace with delayed first send and fast local successors. Add definitive
failure, ambiguous outcome and restart variants where relevant. These cover every
dependency relation above; longer generated chains exercise their combinations.

| Trace | Sequence | Required outcome |
| --- | --- | --- |
| X01 | Edit -> reopen -> edit again while PUT waits | New form has latest local edit; both acknowledgements/restart preserve final fields. |
| X02 | Rename -> description -> priority -> deadline/reminder | Dirty fields compose; unchanged form fields never restore old values. |
| X03 | Complete -> reopen task immediately | Task reopens; already completed planned days stay complete; first event not canceled. |
| X04 | Complete -> edit/delete during origin and destination animation | Usable in both phases, effects preserved; latest logical state wins over old timers. |
| X05 | Create task -> edit -> schedule -> complete -> delete | Stable IDs, no duplicate creation/dangling links/resurrection; preserve detached plan history. |
| X06 | Create board -> edit -> add category/type -> assigned task | New records immediately selectable; required producer order respected in cloud. |
| X07 | Edit categories -> reorder boards twice -> edit another board | Accepted order never reverts; no global drag or unrelated board lock. |
| X08 | Create board/task -> delete board while create uncertain | Hide local deletion; reconcile exact create receipt first, no guessed cancellation/orphans. |
| X09 | Remove subject/type -> task with remaining category | Atomic clearing; removed category cannot be reselected from a stale draft. |
| X10 | Apply type list -> assign new type -> change source list | Independent captured copy; correct local IDs/assignment counts. |
| X11 | Edit/delete boards at final-board/name/25-item boundaries | Reject logically invalid state, not valid actions while another request waits. |
| X12 | Repeated day reorder/move -> copy -> move copy to another week | Semantic order preserved; no whole-day lock or stale position overwrite. |
| X13 | Edit one shared appearance -> sibling edit -> complete one | Shared content converges, per-day completion independent. |
| X14 | Linked copy -> independent copy -> source edit/delete | Linked behavior retained; independent captured copy unchanged. |
| X15 | Add to board -> edit task -> schedule -> unlink -> independent edit | One task per conversion; correct authority and individual states after every step. |
| X16 | Unlink -> Add to another board -> late old-task receipt | Old task remains; late callback cannot redirect new group edits to old authority. |
| X17 | Source/board/bulk deletion after pending task/planner edits | Atomic detach preserving appropriate content/color, appearances/order/history. |
| X18 | Propagation off -> complete -> on -> complete another | Ordered setting effects; preserve current authoritative preference-rebase behavior. |
| X19 | Open task draft -> Plan task -> cancel full editor | Placement persists; other unsaved fields remain unsaved, including pending new task. |
| X20 | Nested Edit board task save/cancel behind previous save | Consistent newest draft; atomic carried changes, intact draft on Cancel. |
| X21 | Bulk confirmation -> another device reopens/adds/edits target | No silent destructive-scope expansion; safe original intent or explicit review. |
| X22 | Import -> edit imported task/category -> plan/reorder before response | Durable stable map; same references after server apply/retry/restart. |
| X23 | Repeated weekly/cloud/device preferences with slow OS work | Usable controls/latest state; local/cloud/OS generations cannot overwrite each other. |
| X24 | A fails -> independent B -> dependent C -> repair A | B succeeds; C retained with a reason; repair resumes without duplicates. |
| X25 | A fails -> later same-field edit on existing task | Distinguish own predecessor from remote competing value; preserve last draft. |
| X26 | Old failed draft Retry/Discard while newer edits exist | No obsolete resend or silently lost descendants; review actual current impact. |
| X27 | Timeout after commit -> edit again -> refresh -> restart/reconnect | Exact replay, confirmed result folded once, later local draft stays visible. |
| X28 | Kill before/after flush, dispatch, server commit or local ack | Recover every durably accepted command, no false confirmation or duplicate effect. |
| X29 | Sign out/switch while storing/sending/acknowledging | No cross-account exposure/sending; original owner retains unresolved journal. |
| X30 | Account erased while queue/OS work exists | Stop commands, no resurrection, verified cleanup and generation fencing. |
| X31 | Offline actions -> session expires -> authenticate same/other account | Preserve local work; enforce legitimate session/owner rules, no wrong-account replay. |
| X32 | Old journal/full request/legacy import migration | Keep original bytes/exact receipts; never invent import ID correspondence. |
| X33 | Deadline crosses during edits/moves/fades | Clock changes cannot replace user data or disable commands. |
| X34 | Reminder deadline/completion/deletion changes during registration | Suppress obsolete alerts and deduplicate eventual schedules; background never writes queue. |
| X35 | Capacity/storage damage/malformed data/oversized workspace | Recoverable status, retained data, consistent bounds, no false success/silent dropping. |

## 6. Failure taxonomy

| Class | Required handling |
| --- | --- |
| Invalid input or stale nonexistent target | Preserve form/draft with standard validation; explain actual cause, no fake waiting state. |
| Local write/flush/corruption/key unavailable | Preserve bytes/drafts; no unsafe sends or saved claim; scoped repair. |
| Definite domain/limit/name/reference rejection | Keep newest local version and causal branch; continue valid independent work; editable group review. |
| Revision conflict, unrelated fields | Rebase declared patches, preserve external untouched fields, validate complete result. |
| Overlapping external field/authority/destructive scope | No silent last-writer-wins; retain local draft and remote state for review. |
| Timeout/disconnect/5xx/invalid response/death after dispatch | Outcome may be unknown; exact receipt retry, no new ID or invented failure/success. |
| Rate limit/transient unavailability | Delayed backoff, no busy loop/UI freeze; respect retry guidance and retain commands. |
| Unsupported format/protocol | Preserve journal/drafts, update-required status; no destructive conversion of unknown records. |
| Authentication/owner/account deletion | Fence callbacks/sending; retain or erase only under verified existing owner rules. |
| Indispensable producer rejected | Actionable dependency reason, not a generic whole-workspace lock. |
| Local cache/reminder failure after cloud commit | Repair side effect; never turn a committed mutation into a new resend or false cloud failure. |
| Repeated conflicts/starvation/saturation | Bounded attempts and attention status; preserve newer local work, avoid infinite retry. |

## 7. Verification and limits of assurance

1. Pure reducer/dependency tests for dirty fields, authority changes, orders and
   domain effects. A command changes only declared data and composes deterministically.
2. X01-X35 plus pairwise combinations of dependency classes and longer seeded
   model-generated sequences. After every step: coherent references, validated
   sendable invariants, owner partition, draft retention and at-most-once effects.
   Failures report reproducible seeds and minimal traces.
3. Inject acceptance/envelope/flush/request/dispatch/commit/ack/cache failures,
   offline/429/401/4xx/5xx, delayed/duplicate/stale responses and two-device races.
4. Widget/interaction tests with a deliberately unresolved network gate: same task,
   board/day, nested and recovery flows, keyboard/Back and drag. Preserve rounded
   style, icons, label validation, Description frame and balanced fixed footer.
5. API receipt/import-map/migration tests use isolated accounts. Never inject races
   or network faults against personal production data.
6. Measure long-queue replay/acceptance responsiveness and storage costs; record
   concrete budgets from baseline measurement. No unbounded queue traversal or
   rewrite on every animation frame/hover.
7. Normal Windows and physical Redmi verification, both animation phases, restart,
   sign-in/data preservation and capture cleanup. Fake network delays belong in
   tests, not global throttling of the user's connection or erasing installations.

Safety is specified through invariants and failure tests; no finite suite proves
all hardware/OS/distributed failures impossible. Report tested boundaries and any
concrete remaining limitation honestly.

## 8. Implementation coverage, 2026-12-20

The final full Flutter run passes 736 tests. API build and 38 isolated API tests
pass; 52 release safeguards pass. The plan records installed-device evidence and
specific native-controller limits. Test links below cover the trace contracts
jointly; they do not claim every possible interleaving or physical power failure.

| Traces | Evidence |
| --- | --- |
| X01-X03 | [Continuous outbox](../../test/continuous_workspace_test.dart), [durable forms](../../test/durable_workspace_test.dart), [mixed model](../../test/continuous_model_test.dart): successive dirty fields, completion/reopen history and durable form closure. |
| X04 | [Arrival actions](../../test/arrival_actions_test.dart), [chained transitions](../../test/chained_task_transitions_test.dart), [standalone effects](../../test/standalone_task_animation_test.dart): editable phases, all column pairs, retarget carry and 200 source interruptions. |
| X05-X06 | [Whole-domain chain](../../test/continuous_domain_sequences_test.dart): twenty deliberate commands behind the first request, including board/categories/task/plan and deletion. |
| X07 | [Board reordering](../../test/board_reorder_sync_test.dart), [sidebar](../../test/sidebar_customization_test.dart): pending category saves, repeated reorders and independent board navigation/editing. |
| X08 | Continuous outbox: uncertain board creation, pending child and cascade deletion; reconcile the exact creation request before continuing. |
| X09-X10 | Whole-domain chain, [type replacement](../../test/type_list_replacement_test.dart), sidebar and continuous outbox: reference clearing, captured default-list values, independent assignment after source failure and later source repair. |
| X11 | Continuous outbox, [named validation](../../test/named_forms_test.dart), API tests: last-board replacement, names and category limits; an invalid older overlay does not block independent edits. |
| X12-X14 | Mixed model seeds 1700-1702, continuous outbox and [weekly interface](../../test/weekly_interface_test.dart): linked/independent copies, ordering fences, remote insertions, overlapping remote movers and independent daily completion. |
| X15-X17 | Whole-domain chain and weekly interface: conversion, unlink/relink authority, late old-task edits and source/board deletion with retained content and daily history. |
| X18 | Mixed model and continuous outbox: ordered propagation preferences and preserved completion effects after reopening. |
| X19-X20 | Weekly interface and durable forms: Plan task remains separate from the task draft, nested editor save/cancel and pending task selection. |
| X21 | [Completed actions](../../test/completed_actions_test.dart): frozen IDs/board, changed confirmation, remote reopened/new tasks and no widened deletion scope. |
| X22 | Continuous outbox and [API](../../server/test/api.test.ts): stable-ID import, dependent edits, rejected-import group repair, legacy subjects and mixed daily history, exact source/operation receipts. |
| X23 | [Notifications](../../test/notifications_test.dart), weekly settings/interface, continuous outbox: local choices while OS scheduling waits, latest generation wins, healthy queued preference receipts retained. |
| X24-X26 | Continuous outbox, mixed model, [recovery dialog](../../test/workspace_recovery_dialog_test.dart): independent sends, blocked descendants, latest-bundle repair, explicit conflicts and failed discard restoration. |
| X27-X28 | [Outbox faults](../../test/workspace_outbox_test.dart), continuous outbox, durable forms and [storage](../../test/storage_test.dart): immutable uncertain replay, covering writes, acknowledgement flush faults, restart, unreadable bytes preserved. Physical Android process restart also checked. |
| X29-X31 | Durable forms, [account deletion](../../test/account_deletion_test.dart), storage, notifications and [cloud state](../../test/cloud_state_test.dart): owner/session/deletion fences, same-owner restoration, no wrong-account replay and isolated cleanup. |
| X32 | Outbox faults, storage and API: old journal/request compatibility, unchanged receipt bodies and import marker protections. |
| X33 | [Transitions](../../test/task_transitions_test.dart), chained transitions, durable startup and [motion](../../test/motion_test.dart): deadline crossing, confirmed baseline and newest working targets. |
| X34 | Notifications, [background reminders](../../test/background_sync_test.dart) and account deletion: confirmed-only scheduling, unresolved suppression, account fences and read-only headless work. |
| X35 | Outbox faults, continuous outbox, storage, named validation and API: local flush/read failure, malformed journals, explicit recovery, capacity checks and strict send validation. |

An additional user-reported race is covered explicitly in every shared-data
family: the second send waits while a third command depends on it and a fourth
edit arrives. A healthy causal wait must not enter automatic failure repair or
return false to the third caller. The pre-fix test reproduced that false result;
the corrected queue retains all four requests and receipts. An eight-drop widget
trace and twelve rapid drags on the physical Redmi pass as well.

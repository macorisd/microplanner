# Weekly views: state, routes and verification design

Companion to [the 0.18.0 plan](plan-20261220T172035333Z-version0.18.0.md).
Design and verification companion. The user approved the complete plan on
2026-12-21 after the purple refinement. User answers take precedence over the
original proposed defaults. Implementation evidence is recorded in the plan.

## Independent state dimensions

| State | Identity/lifetime | Constraint |
| --- | --- | --- |
| Content destination | Account + device; Board or Weekly Plan | Preserve last board/column even while Weekly Plan is selected. Profile/Settings retain the prior content destination; a legitimate reminder target takes precedence. |
| Weekly base display | Plan, Deadlines; Windows also Plan and Deadline View (Q01) | Windows never flips or accepts day-header drags (Q09). |
| Individual exceptions | Android only, specific ISO calendar date (Q02/Q09) | Derived face must never mutate task/placement content; Windows never reads/writes exceptions. |
| Temporary Plan reveal | Android overview, active planned-item drag only (Q07/Q09) | Reveal Plan across visited weeks; restore previous faces except the accepted landing date. Never persist temporary faces. |
| Viewed week/date | Existing local history | Controlled by opening-week preference independently of view selection. |
| Expanded day | Local navigation/focus | Always Plan above Deadlines; do not make entry face change section order. |
| Scroll | Account + section + face + date/week | Restore only after layout measurement, clamp to current extent; never overwrite newer user scroll after delayed reads. |
| Active drag | Typed, transient, one pointer/source | Not restored after pause, process death, owner change or route exit. |
| Flip phase | Transient visual progress | Logical destination and gesture eligibility are explicit; no invisible back-face hit testing. |
| Tasks/placements | Durable account workspace/outbox | Read latest accepted working state; cloud acknowledgment is not the edit gate. |

Android single-view composition has one base face and an explicit map of overrides.
It must not be encoded as seven independently mutable booleans plus an unrelated
global boolean that can disagree with them. Use a single state owner shared by
the app-bar control and weekly content. The app-bar button currently lives above
WeeklyPlanScreen on Android; duplicating its state in both widgets would create
the exact inconsistent-label/drop-target bug this change must avoid.

## Deadline projection contract

Build board/task indexes and group tasks by the local calendar key of the saved
deadline instant. Deadline ordering ignores completion: time ascending, priority
descending, creation oldest first, then stable ID (Q03). The separate completed
deadline filter initially shows completed tasks (Q05). Neither board-column nor
source-picker sorting changes.
Do not use the board's cosmetic transition-retained source column as canonical
completion or membership. The same task may legitimately appear as one deadline
and several planned rows; each row's ID/type and completion meaning remain clear.

Keep derivation bounded: reuse immutable indexed projections when the relevant
task/board revision and timezone/date boundary are unchanged. Week paging should
read day buckets rather than re-scan all tasks in every day build. Do not copy all
task contents into new weekly entities. Recompute on accepted edits, relevant
remote refresh, account change and timezone changes/resume. Day-boundary logic
must use calendar construction, not add 24-hour durations across DST.

The requested calendar range remains 1900-01-01 through 2999-12-31. A legacy
deadline outside it remains preserved and editable under existing picker rules;
do not fabricate an in-range row or alter it on an unrelated task edit.

## Drag capability table

`P`: planned appearance; `T`: canonical deadline task; `D`: whole day.
Every cell below must be exercised at least once by a behavioral test or an
equivalent parameterized trace. An invalid target must not highlight or run a
handler, even if an ID happens to match a record of another kind.

| Target | P | T | D |
| --- | --- | --- | --- |
| Plan list insertion / blank Plan body | Move/reorder | Reject | Reject |
| Deadline-only day face | Temporarily flips to Plan at pickup; accept only after flip (Q07) | Reject | Reject |
| Plan day tabs while expanded | Move appearance | Reject | Reject |
| Week edge dwell overlay | Navigate repeatedly | Absent | Absent |
| Today hover/dwell target | Navigate to current week | Inactive | Inactive |
| Week date range | Open Move to date on release | Inactive | Inactive |
| View selection button | Inactive while held | Inactive while held | Android overview only: opposite day face on release |
| Complete action | Daily appearance completion | Toggle canonical completion in either direction (Q04) | Absent |
| Delete action | One-appearance confirmation | Absent | Absent |
| Copy action | Linked/independent chooser | Absent | Absent |
| Add/Unlink action | Existing conversion/group unlink | Absent | Absent |
| Other days/header/+ | No accidental editor | No accidental editor | No reorder or additional target |
| Outside valid region / canceled pointer | Restore source visibility | Restore source visibility | Restore source card |

For planned-item dragging, original-source hiding must still work when paging
away and back, while faces flip, and while the action tray resizes. Temporarily
expose Plan for any Android overview week navigated during the hold. Windows has
no temporary flips and retains its selected layout. Expanded days retain both
sections on both platforms. A successful accepted Android day
landing sets only that date's permanent face to Plan; all other temporary faces
restore on release. No-op landing in its valid source position still counts;
invalid drop/storage rejection does not. Move to date's accepted destination also
keeps Plan on Android, even in a different week (Q10).
Action drops, picker opening and cancellation restore temporary faces before
the modal; no pending modal holds an invisible drag session open.
For a deadline task, moving the pointer across days never changes the deadline.
For a day drag, using a long press must not also invoke expansion on pointer-up.

## Entry, exit and restoration events to resolve

The following are distinct events; do not handle all through widget disposal.

1. Selecting Weekly Plan from a board: apply entry preferences and that device's
   remembered view; clear nonpersistent overrides from the previous visit.
2. Opening/closing a task, planned-item editor, date picker, board picker or
   expanded description: preserve current visit state and scroll.
3. Expanding/collapsing a day: preserve the overview faces and global selection;
   the expanded presentation always has two sections.
4. Navigating week/Today/date picker: retain the visit's individual-day policy.
5. Selecting a global face: all applicable day faces become that target and old
   exception storage is invalidated so reentry cannot resurrect it.
6. Opening Profile/Settings: leave the Weekly Plan visit, clearing nonpersistent
   Android exceptions. Keep last content destination separate so process restart
   never unexpectedly restores Settings. Modal editors are not a visit exit.
7. Process pause/close/restart: flush relevant lightweight preferences; reconstruct
   page/view from the legitimate account without a flash of the wrong board.
8. A reminder deep link: explicit current navigation intent should take precedence
   over restored history while preserving an unsaved draft and owner isolation.
9. Sign-out/account switch: cancel drag/animation/read callbacks and isolate saved
   view state. Ordinary sign-out keeps local work; verified account erasure removes
   the new local records together with existing account-specific histories.
10. Changing remember options: turning off Remember last selected view also turns
    off/disables Remember flipped days and clears persisted exceptions (Q11).
    Reentry uses Plan, including Windows; startup still restores Weekly Plan if
    it was the last content destination. Actual date/week preferences are separate.

## Race and failure inventory

| Sequence | Required observable outcome |
| --- | --- |
| Hold a healthy cloud request; complete, reopen, edit again | Each locally accepted command stays valid; no false failed-action notice. |
| Complete a task with several planned days, then reopen it | Optional completing propagation occurs once; completed daily work never reopens. |
| Complete in Deadlines while a linked daily editor is open | Latest working revision and explicit editor changes reconcile under normal conflict rules; unrelated fields are not overwritten. |
| Save deadline, then edit name before its first send resolves | New day and latest name coexist; no duplicate or stale row. |
| Move a task's deadline to a different week from Edit Task | Source projection removes it; new week contains exactly one row. Returning editor keeps navigation stable. |
| Delete source task or board while row/day is held | No stale drop command, no dangling deadline; retained planned content follows existing detachment policy. |
| Remote refresh changes board icon/color | Deadline capsule updates consistently; planned overrides and priorities remain unchanged. |
| Toggle view while task mutation is queued/offline | Presentation changes freely and never cancel, coalesce or rewrite task commands. |
| Flip during active pager settling or immediately press Today | Latest destination/week wins; no backside hit target or mismatched date. |
| Resize during drag-tray expansion | Measured source anchor and valid regions remain coherent; lower pane is never covered. |
| Definite rejection of canonical completion | Retain latest local draft with recovery status; do not roll back later edits. |
| Request times out after server commit | Reconcile the original receipt; no duplicate canonical completion/propagation. |
| Local storage cannot accept a task command | No successful-task claim or lost source; presentation navigation remains possible. |
| Delayed view read returns after a global choice | Ignore stale restoration, preserving the user's newer choice. |
| Older client saves task/settings after new view settings exist | New flags survive omitted legacy fields; old pending payload and receipt remain exact. |
| Invalid/corrupt local view object | Fall back safely without overwriting unrelated valid board/week history. |

## Proposed implementation boundaries

- A weekly view state/controller owns selected display, exceptions and current
  visit lifecycle. A local navigation/view store owns serialized account/device
  state. They expose restoration status so startup does not paint a transient board.
- A deadline projection/comparator module owns canonical task grouping and stable
  sorting. The approved policy determines which comparator is shared with boards.
- Day content widgets present Plan/Deadlines without owning backend semantics.
  A flip wrapper manages front/back rendering and input eligibility.
- Typed drag payloads and a capability/target resolver replace string-only
  interpretation at the relevant Weekly Plan boundaries.
- One measured action tray handles 4/1 actions and reserves its layout space;
  it does not paint over the lower half. The eighth grid slot retains its role.
- Canonical editing/completion delegates to existing task/provider/workspace
  submission and recovery paths. No second queue or network-only action path.
- Extend WeeklyPreferences and server validation/migration only for accepted
  account settings. The current server preference object is strict; deploy a
  compatible server extension before normal clients emit new fields. Legacy
  payload omission needs explicit merge/normalization coverage, without rewriting
  uncertain receipts or upgrading a journal destructively.

## Proposed design evidence

[Phone perimeter SVG](weekly-views-layout-0.18.0.svg) shows the mixed grid, expanded
resting day, and equally reduced expanded panes with a reserved action strip.
The viewport dimensions are a design reference, not a claim of device verification.
The [Windows perimeter SVG](weekly-views-windows-layout-0.18.0.svg) covers the
dual layout. Its shared accents are green per Q12. Q01 selects a single
three-option control labeled Plan View / Plan and Deadline View / Deadline View;
the long active label uses a compact dropdown instead of cramming three labels
into a fixed-width segmented control. Android mixed toolbar accents follow
the global selection; local date exceptions never recolor user board capsules.

The user's color refinement replaces the earlier reddish Deadline accent with
purple throughout. [Purple control states](weekly-views-purple-states-0.18.0.svg)
defines light available targets versus solid hovered/dwell and pressed controls.
Read the exact token/contrast table in B03. Preserve green shared controls in dual
presentations, board capsule colors and all drag eligibility/timing rules.

The approved design is implemented in 0.18.0. See the plan's delivery evidence for
automated coverage, installed-device checks, production API deployment and the
specific Windows controller limitation. The SVGs remain design references rather
than screenshots of the installed app.

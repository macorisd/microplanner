# Visual design

Applies to visible UI on Windows and Android. Source: user-approved plans
[0.3.0](../plans/plan-20261025T115132337Z-version0.3.0.md),
[0.4.0](../plans/plan-20261025T191235062Z-version0.4.0.md),
[0.5.0](../plans/plan-20261027T085951733Z-version0.5.0.md),
[0.10.0](../plans/plan-20261030T185610007Z-version0.10.0.md), and subsequent explicit
user refinements (initial consolidation 2026-11-02; audited against
[PR #13](https://github.com/macorisd/microplanner/pull/13) through
[PR #19](https://github.com/macorisd/microplanner/pull/19) on 2026-11-05).

## Palette and components

- Keep the existing colors. Material 3/Material You informs shapes, controls and
  motion; system wallpaper colors must not replace the approved palette.
- Reuse [AppColors](../../lib/core/theme/app_colors.dart) and
  [AppTheme](../../lib/core/theme/app_theme.dart). Reference colors: background
  `#F5F5F7`, cards `#FFFFFF`, primary `#6FA89F`; Completed `#8DD4A0`, Late
  `#F5D68A`, Upcoming `#8BB8E8`. Do not invent a parallel theme for a new screen.
- The signed-out and post-sign-out authentication screen uses the original
  microplanner app artwork in place of a generic calendar icon. Its tagline is
  exactly "A minimalist space for everything you need to do.", matching the
  README banner SVG. Keep "to do." together when the tagline wraps so narrow
  Android screens do not leave a lone second-line word. Source: explicit user
  refinements, 2026-11-10.
- Use the shared spacing scale (4/8/16/24/32 logical pixels) and radius tokens
  (8/12/16/20/24). Match neighboring controls in size, alignment and emphasis.
  Keep the soft, minimal, rounded style and readable contrast in every state.
- Preserve visual quality after every UI change: review contrast, alignment,
  spacing, proportions and visual balance in the complete component and its
  relevant states. A technically working control is not sufficient. Avoid
  overlapping indicators that obscure content or make a small control look busy.
  Source: explicit user correction and screenshot, 2026-12-13.
- New settings, account views and controls must follow the same visual language
  as the existing task forms/sidebar. A new feature is not a separate redesign.
- Treat repeated visual structures across microplanner as shared design contracts,
  including components beyond forms. Before adding or changing one, compare its
  accepted equivalents and reuse the same components, geometry, typography,
  spacing and interaction states. Keep these product-specific rules here, never
  in the generic development skill. Propose a broader reusable rule when repeated
  local preferences clearly suggest one and the user has not already confirmed
  that scope. Source: explicit consistency and scope clarification, 2026-12-17.
- Cancel actions are red consistently. Destructive actions and confirmations must
  remain distinguishable; subdued controls must still be readable.
- Use Subject's rounded downward chevron for selectors throughout the app;
  direction disclosures rotate the same shape. Deadline and Time use its same
  secondary text color, and both show a trailing chevron on Windows and Android.
  Source: user refinement, 2026-11-04.

## Forms and cards

- Every form uses the task form's leading icon treatment beside its title: a
  coherent action/entity icon in the shared 40-pixel pale rounded container,
  with the same title alignment and spacing. Reuse existing headings rather
  than creating a different header for planned items, named editors, selectors
  or confirmations. Nested views retain their functional Back control instead
  of adding a competing leading badge. Preserve footer margins and phone fit.
  Source: explicit all-form icon consistency decision, 2026-12-17.
- Field validation consistently replaces the field's label with its red warning,
  as in Name in New planned item. Restore the ordinary label when corrected;
  preserve the original accessible field name, the complete error and stable
  input geometry. Do not reserve or display a separate warning row beneath
  names, descriptions, manual dates/times or reminder values. Long messages
  remain available through the field tooltip and accessibility without pushing
  adjacent controls or obscuring them. Use explicit ordinary gaps after removing
  old supporting-message space, and keep adjacent icons aligned to the input.
  General save/connection errors are separate from field validation and retain
  their existing recoverable notices. Source: explicit global validation
  consistency decision, 2026-12-17; supersedes below-field validation rows.

Shared implementation references for repeated form structures:

| Structure | Reuse / accepted reference |
| --- | --- |
| White action strip and action geometry | [FormFooter / FormActions](../../lib/core/widgets/form_actions.dart), as used by New Task. |
| Leading title icon and header | [FormIcon / FormHeading](../../lib/core/widgets/form_heading.dart), used by task, named and planned-item editors. |
| Section headings | [FormSectionTitle](../../lib/core/widgets/form_section_title.dart), matching Text color. |
| Rounded frame, scrolling body, fixed footer | [EditorPanel](../../lib/features/tasks/presentation/widgets/editor_panel.dart), with full content/footer measurement keys for nested views. |
| Expanded Description | [expandDescription](../../lib/features/tasks/presentation/widgets/expanded_description.dart), using the complete source geometry. |
| Completion and priority controls | [TaskFormCompletion](../../lib/features/tasks/presentation/widgets/task_completion.dart) and [TaskPrioritySelector](../../lib/features/tasks/presentation/widgets/task_priority_selector.dart). |

- Task-form space improvements must preserve the existing rounded dialog frame,
  field shapes, typography, palette, icons and control states. The user rejected
  the installed full-screen option C on 2026-12-14; its earlier selection is
  superseded. Improve spacing and placement within the existing visual language.
  Completed must reuse the task cards' completion control appearance rather than
  introduce a generic checkbox/list-tile style. Preview the replacement as a
  simple dimensioned SVG showing each block's precise perimeter at the phone's
  proportions for user approval before another implementation or installation;
  do not generate a raster redesign. Source: user's preview-format clarification,
  2026-12-14.
  The replacement keeps this order: Task name, Description, a shared row for
  Completed and Plan task, Subject, Task type, a shared row for Deadline and
  Time, Reminder, then Priority. Preserve the priority exclamation marks
  (`!`, `!!`, `!!!`); modest size and spacing changes are allowed. Completed
  belongs in both New Task and Edit Task, initially unchecked for a new task.
  The selected option C established the field order, not a new visual style.
  Source: explicit user clarification, 2026-12-14.
  The dimensioned SVG was approved that day: retain the dialog's 20-pixel outer
  radius, 12-pixel field radii and 16-pixel mobile side insets. Keep normal input
  typography and the fixed footer; recover space with paired controls, compact
  gaps and reduced vertical padding inside the original priority cards. Tall
  phones must show the entire form with the keyboard closed; smaller screens,
  enlarged text and an open keyboard may scroll.
  Name and Description validation errors replace their floating field labels
  in readable red while invalid; restore the normal label when corrected.
  Keep the label floating while an error is present, preserve the field's
  accessible name and full error, and retain the error border without changing
  field height. Keep pristine creation fields free of errors. General save,
  storage and connection failures use a dismissible rounded floating notice
  above the form, with full messages and the appropriate retry, refresh or
  review action while preserving the draft. Remove the task-form footer's
  reserved message area. Date, time and custom-reminder errors remain inside
  their own selectors, now using the same red-label convention. This replaces
  the earlier shared footer-error design;
  the user approved this proposal on 2026-12-14. Use consistent 8-pixel
  gaps between input surfaces and neighboring rows, including Name/Description
  and both sides of the Completed row. The form's completion mark is 28 pixels
  with a 16-pixel label, preserving the card mark's shape/colors/check; keep board
  cards at their existing size. Align the mark's left edge with the outer left
  edges of the fields above and below, without extra horizontal inset.
  Source: explicit user refinements during installed review, 2026-12-14.
  Plan task has a visible light-green rounded container and darkens while
  pressed. Use the existing primary-container colors with readable text/icon
  contrast and preserve its row alignment and touch target. Source: explicit
  follow-up on PR #28, 2026-12-14.
  Keep Plan task in the form throughout dismissal, including Cancel, the close
  control and the outside barrier. Disabling interactions must not remove it or
  give it a separate exit transition; it leaves with the rest of the form.
  Source: explicit Edit Task dismissal correction, 2026-12-16.
- Form action standardization, user decision 2026-11-06, applies on Windows and
  Android and to future forms. Creation forms use "Cancel" and "Create X";
  editing forms use "Cancel" and "Save changes"; deletion confirmations use
  "Cancel" and "Delete". All form buttons use rounded rectangles with radius 12,
  replacing the previously approved capsules, including date/time actions.
  Keep destructive actions
  distinguishable and retain the existing red Cancel text.
- These forms always have a white footer outside the scrolling content, including
  short forms and small screens. Windows uses balanced footer padding of 12
  (8 in compact windows); Android uses 16 consistently, matching Edit Board.
  The top, bottom and right margins around the action surfaces must be equal;
  keep actions right-aligned. Do not reduce only the top padding for compact
  content, planned items, copy/board selectors, or date/time pickers. Increase
  footer and dialog height when needed. Measure the complete visible action strip
  and button surfaces, not merely padding inside an invisible touch box.
  Do not add a trailing body spacer that duplicates the footer's top margin;
  required validation content remains part of its field rather than extra padding.
  Keep actions visible above the keyboard. Cancel's
  pressed/hover/focus surface must match the proceed button's rounded shape,
  height and vertical alignment; without a proceed action, use a standard-sized
  rounded button. Keep Cancel compact, with less horizontal padding than the
  proceed action and a consistent 8-pixel gap between button surfaces. Standard
  visual minimum height is 40 logical pixels, growing with enlarged text; touch
  controls retain at least a 48-pixel target. Apply coherent spacing across the
  app and prioritize balanced, aligned layouts over preserving an old footer
  height. Source: user explicitly replaced capsules and required equal visible
  bottom/right margins on 2026-11-06; explicitly required top/bottom/right equality
  in every form on 2026-12-17, using New Task as the visual reference.
- Form section/field-group headings use the same dark, bold title style as
  Text color: the shared title-medium typography, primary text color and weight
  600. Apply it consistently to Priority, Color, Board color/icon, Icon, Subjects,
  Task types, and the Deadline/Time selector headings. Preserve the separate
  hierarchy for dialog titles, input floating labels, values, help and errors.
  Keep the shared 8-pixel gaps between ordinary field surfaces and avoid local
  spacer exceptions. Source: explicit all-form title/spacing audit, 2026-12-17.
- Applying these conventions must not introduce scrolling on the Redmi where
  the form previously fit with the keyboard closed. Let the rounded dialog grow
  within the available safe area before accepting a new scroll requirement;
  preserve readable text, controls, footer and content. Smaller screens, enlarged
  text, keyboard and intrinsically long content may still scroll. Verify the
  whole component and its variants whenever an element is added or changed.
  Source: explicit consistency/fit requirement, 2026-12-17.
- Use each platform's shared footer margins in every form and picker. Android's
  Edit Board is the approved reference; remove the Edit Task-only exception and
  inconsistent picker margins. Source: user consistency correction, 2026-11-06.
- Judge spacing across the complete form, from the final visible control to the
  action surfaces, including reserved validation/save-error rows and nested
  padding. Do not stack blank status rows, spacers or expanded areas into a large
  empty band. Keep a modest separation, typically no more than 48 logical pixels
  at normal text size including one necessary message slot; enlarged text may
  grow as needed. Reserve only the message space actually needed and keep errors
  readable without resizing the form or moving its controls. Review healthy and
  error states across all affected forms and both platforms; checking a footer's
  padding or a few representative screenshots alone is insufficient. Source:
  user screenshot review and requested general lesson, 2026-11-06.
- Preserve all current date/time picker modes and expanded description. Date/time
  actions use the shared shape, compact Cancel and balanced margins, matching
  Apply's height/alignment when present. Manual entry also follows the compact
  content-to-action spacing rule above, with only necessary validation space.
  Preserve calendar/dial geometry, footer placement, acceptance and behavior.
  Expanded description stays unchanged. Reduce
  the excess footer margin in Choose an icon. Apply a default list gets a standard
  right-aligned Cancel button in its footer instead of a full-width list option.
  Source: user exceptions, 2026-11-06.
- Recovery drafts follow their original create/edit operation and use the same
  labels, rounded actions and fixed footer as the corresponding form. Save list
  changes uses "Cancel" / "Save changes"; discarding a saved draft uses "Cancel"
  / red "Discard"; importing local data uses "Cancel" / "Import". Actions needing
  attention retains per-operation "Review draft", "Retry" and "Discard" buttons
  beside each operation, with "Close" in the fixed footer and local-storage repair
  only when relevant. Limit messages use a single right-aligned "OK" button.
  All these dialogs share the balanced fixed-footer margins. Source: user approved
  the exceptional-dialog proposal, 2026-11-06.
- Task creation and editing forms place Task type immediately after Subject and
  before Deadline and Time on Windows and Android. Source: user refinement,
  2026-11-05.
  Reminder follows Deadline/Time, using the shared selector and duration editor.
  Notifications is a sibling Settings page with the existing account-panel style,
  readable status, device scope and accessible controls. Source: approved 0.12.0
  plan, 2026-11-13. Preserve every existing form/focus/footer convention.
- Android notifications identify microplanner in the small icon beside the app
  name. Preserve the original logo's rounded, overlapping three-panel geometry
  in a monochrome alpha mask, using transparent seams to distinguish panels.
  Do not add a large logo beside the notification body. Use native scalable
  resources supported by the app's minimum Android version and let the system
  control tint and presentation; launcher/adaptive artwork is not the small
  notification icon. Source: user clarification, 2026-11-13.
- A task card shows exactly one completion checkbox. On Windows, its hover,
  focus and pressed feedback must be centered on and confined to the visible
  24-pixel checkbox rather than the larger transparent interaction target.
  On Android, the invisible target may remain larger to preserve the required
  touch area. Source: user screenshot refinement, 2026-11-09.
- Validation and save-error messages must not change form/dialog height or move
  its controls. Field validation uses stable floating labels; separate general
  status areas preserve complete messages through scrolling and accessibility.
  Source: user correction, 2026-11-04.
- Board forms keep compact vertical spacing: use the ordinary field gap after
  Name, no divider between Subjects and Task types, and a compact stable general
  save-error slot in Edit Board's scrolling content. New Board keeps save failures
  accessible without reserving a second status area.
  Source: user spacing review, 2026-11-04.
- Align adjacent icons and punctuation with the text input's filled surface.
  Date/time mode switches, Cancel and
  Apply share a vertically centered footer row aligned to the right edge; wrap
  only when space requires it.
  Source: user screenshot review, 2026-11-04.
- Edit Board keeps Cancel and Save changes in a white footer outside its
  scrolling content, visible at every scroll position and above the keyboard.
  Center the buttons vertically with the balanced shared footer padding; keep the
  stable save-error row in the scrolling content and reveal it when an error occurs.
  Subject forms use the ordinary 8-pixel gap between Name and Color, without
  a reserved validation row. Source: user refinements, 2026-11-05/2026-12-17.
- Expanded description is a dialog with the **same size and shape** as its task
  form, a back button, the noneditable task title and description field. Keep
  unsaved content. Its expand control is compact, uses matching colors and aligns
  with adjacent fields such as Subject; it is not an oversized separate action.
  This also applies to New planned item and both Edit planned item variants.
  Measure the complete source frame, including body padding and fixed footer;
  preserve its normal size after hiding the keyboard and clamp both views to
  the same available safe area. Source: explicit planned-item correction,
  2026-12-17.
- Description scrollbars must remain clear of the entered text and its selection,
  including in the expanded editor; reserve space instead of painting the thumb
  over text. Source: [PR #14](https://github.com/macorisd/microplanner/pull/14).
- Keep task cards compact on Windows and Android. Android uses an 8 logical-pixel
  inset between the column's inner edge and its cards, plus an 8-pixel vertical
  gap between cards. Windows uses 9 pixels for both outer margins and 14 pixels
  of padding inside each card around the title, date and priority controls;
  Android keeps 12 pixels of content padding. Keep bottom spacing comparable to
  side spacing, no blank subject row and no extra title/date gap when Subject is
  absent. Render exactly one visible completion checkbox per card; any larger
  interaction target must not paint a second checkbox. Align the checkbox with
  the date's left edge. Priority has breathing room after the title and aligns
  vertically with the delete icon. Source: user preference, screenshot correction
  and Windows-only refinements, 2026-11-07.
- Subject chips hug their text, including on Windows. Show the subject color in
  the task form selector. Hover/focus effects must not create oversized checkbox
  circles or leave highlights on multiple sidebar boards.
- Android column headers keep their colors even when empty; Windows empty
  headers remain gray. Adding header actions must not make Completed taller.
  Use **Completed** consistently on both platforms.
- Loading/sync notices float above content as rounded cards without shifting the
  board. Reuse the animated logo rather than a generic spinner; do not also show
  a spinner next to Refresh. Initial synchronization belongs to startup instead.
- While a newly accepted task is pending synchronization, its card and transition
  keep showing the selected subject, task type, deadline, time and priority.
  Synchronization feedback must not replace or hide task metadata.

## Weekly planning rows

- Independent planned items may have no priority. New items start without a
  selected card; selecting the active priority clears it. Board-backed items
  retain a required canonical task priority and cannot clear it. A null priority
  paints no right-side exclamation badge, including drag feedback. Unlinking
  preserves the last canonical priority before independent editing can clear it.
  Source: approved 0.16.0 plan and explicit user request, 2026-12-17.
- On Windows, planned-item Text color puts a vertical Default color control
  left of the 3x7 palette under their single shared heading. Its resolved swatch
  is 40x40, matching the palette circles, above a readable centered wrapping
  label; both columns share the grid's height within the existing form width. Preserve selected outlines and black-last
  linked palettes. Stack on narrow windows; Android keeps its existing layout.
  Source: approved 0.16.0 plan Q03 and swatch-size refinement, 2026-12-17.
Source: explicit user requirements on 2026-12-11, captured in the
[0.14.0 plan](../plans/plan-20261211T154622028Z-version0.14.0.md), refined by the
user's eight survey answers and full-plan implementation approval that day.

- Add from board and Add to board share the rounded board-list presentation,
  preserving board icons, colors and saved order. Add from board then shows the
  selected board above its tasks, with a back control, deadline and priority
  metadata, and the existing planned dates. Keep search and Cancel outside the
  scrolling list; grow short lists naturally instead of reserving an empty band
  above Cancel. Task search is always visible; board search depends on actual
  unfiltered list overflow, including viewport and text-size changes. A header
  may scroll when space is severely constrained, preserving search and Cancel.
  Source: explicit picker refinement and confirmed ordering, 2026-12-16.

- Android shows days in a two-column portrait grid. Wide Windows uses seven
  day columns and adapts to a grid when narrow. Both support expanding a day.
- Plan day headers use pastel green; Deadline headers use pastel purple.
  This also applies to today and expanded days. Do not offer highlighted-day
  customization. Keep today's weekday/icon/border marker. Source: PR #27,
  2026-12-11, superseded by explicit PR #35 header-color refinements on 2026-12-21.
- Keep weekly day headers compact to leave more room for their items. Reduce
  their normal height while allowing labels to grow with enlarged text; retain
  the day, date, today marker and Add action. Source: PR #27 follow-up, 2026-12-11.
- Empty days have blank bodies, without an Add item button or placeholder text.
  Keep creation available through the header's + control. It directly opens
  New planned item, with Name focused, rather than an intermediate menu. The
  week selector reserves
  fixed slots for both navigation arrows and centers the date between them;
  different date-range lengths must not move either arrow. Source: explicit
  PR #27 follow-up, 2026-12-11.
- Weekly items use compact line-height rows rather than a 48-pixel minimum.
  Keep padding small, allow enlarged text to grow within the two-line limit, and
  make each row's touch area match its visible bounds without overlapping its
  neighbors. Compare filled days against Weeklo on the physical phone. A dragged
  item keeps its exact source width and text layout; hide its source completely
  while preserving its space, including after navigating away and back.
  Highlighting a destination day must not change its content bounds.
  Source: explicit PR #27 density and drag correction, 2026-12-11.
  Paint the insertion line above stationary item surfaces so it stays visible
  across the target row; only the floating dragged item may cover it.
  Source: explicit user screenshot correction, 2026-12-13.
- Match the first item's visible top inset below the day header to its left inset.
  Weekly titles occupy at most two lines, with an ellipsis at the end of the
  second, including expanded days and drag feedback. Preserve complete names in
  data, accessibility labels and editors. Source: PR #27 refinement, 2026-12-11.
- Weekly titles animate completion and its reversal using the board title's
  left-to-right strike drawing and timing. Preserve the two-line ellipsis and row
  geometry, honor reduced motion, and do not replay completed titles on initial
  display. When a priority is set, keep its exclamation marks at the right for both
  complete and incomplete appearances; completion must not replace them with a
  tick. If completed items are hidden, let the strike finish before removing a newly completed row.
  Source: explicit PR #30 refinement, 2026-12-15.
  Weekly strike lines use the board cards' subdued gray rather than black or
  the item's chosen text color, including while drawing and reversing. Source:
  explicit PR #31 refinement, 2026-12-15.
- Today appears to the right of the selector when viewing a past week and to its
  left when viewing a future week. Hide it in the current week and center the
  selector in the available toolbar. Preserve the selector's width in all three
  states and keep its arrows fixed relative to it regardless of date-text length.
  Today shares its row on both platforms; desktop title/refresh may use another
  row when necessary. Source: explicit PR #27 refinement, 2026-12-11.
- From item pickup, the available Today button uses exactly the lateral arrows'
  primary background at 60% opacity, white content and 12-pixel rounded corners.
  Hovering uses the same immediate solid-primary feedback and 450 ms dwell as
  those arrows, retaining the held item on return. Do not add a separate button
  color animation or hover overlay. All Today returns, clicked or dragged, slide
  directly to the current week even from distant weeks, with the usual brief
  transition and reduced-motion behavior (explicit correction, 2026-12-13).
  The displayed week-date range is also a highlighted drop target while holding
  an item, with consistent rounded navigation-target styling. Releasing there
  opens the existing date picker titled "Move to date". Preserve selector width,
  fixed arrow slots and the ordinary toolbar layout. Source: explicit user
  refinement, 2026-12-15.
- Week navigation is a continuous horizontal pager. On Android the current and
  destination weeks follow the finger together: reveal the destination's day
  panels during the gesture, with no replacement, fade or reset at release.
  Reversing direction and settling must remain continuous. This supersedes the
  earlier instruction to hide neighboring-week previews. Keep row dragging,
  drawer gestures and reduced motion working. Android's Today action
  always shares a row with the week selector; Refresh belongs in the app bar.
  Source: explicit correction of PR #27, 2026-12-11.
- Arrow navigation, swipe settling and dragging across a week edge use the same
  brief week transition. Holding a dragged item over either lateral arrow keeps
  advancing weeks after each transition without releasing or re-entering it.
  Stop when the item leaves the arrow, the drag ends or the date limit is reached.
  Source: explicit PR #27 motion correction, 2026-12-11.
- As soon as an item is picked up, show four rounded drop zones in order,
  including while the pointer remains at its pickup position:
  Mark as completed / Mark as incomplete, Delete, Copy, Add to board / Unlink from board.
  Give completion a readable green distinct from Copy's primary color; preserve
  the established completion-control style and distinguish deletion in red.
  This action order supersedes the earlier one (user refinement after PR #30,
  2026-12-15); Edit task belongs inside Edit planned item for board-backed items.
  Move to date is reached through
  the week-date range. Source: explicit user request, 2026-12-15. Use a 2x2
  layout in the eighth slot of the two-column week grid; use a bottom strip when
  no usable eighth slot exists, including seven-column Windows and expanded days.
  Reveal the relevant action name while hovering and act only on a valid release.
  Use the same floating dark-gray label with white text above the hovered zone
  in every layout, including expanded days and the single Deadline action.
  Do not put an action name inside its button or shift the icon on hover. Keep
  the label clear of the screen edges, ignore pointer input and remove it when
  leaving, canceling or completing the drag. Source: explicit expanded-action
  label consistency request, 2026-12-22.
  Showing targets must not resize overview-grid days or shift the retained source
  gap. The accepted 0.18.0 dual/expanded layout instead reserves a bottom tray,
  reducing both sections equally rather than covering lower content.
  Hide the zones while the held item is over either week-navigation edge arrow,
  including repeated navigation, and show them again as soon as it leaves the
  arrow. This supersedes displaying a stationary grid during edge navigation.
  Today's rounded perimeter must paint continuously above its header,
  including both upper corners, on Windows and Android.
  Copy item and Choose a board use a compact content-to-Cancel gap while retaining
  normal footer bottom/right padding. Source: PR #27 follow-up, Q09 and the user's
  immediate-pickup/static-background correction, 2026-12-13.

- A board-backed weekly row shows the board's icon immediately left of its
  title. Both default to the board color. The user can customize the title's
  color; the icon always retains the board color.
- A standalone weekly row has no board icon and defaults to black text. Its
  text color can also be customized. Weekly text-color choice does not change
  the approved board/subject preset palette or unrelated board card styling.
- New planned item and Edit planned item keep the shared rounded dialog and fixed
  footer. Their fields follow Name, Description, Completed, Text color, Priority.
  Show the planned date below the heading without an additional explanatory
  message about linked appearances. Source: explicit refinement, 2026-12-17.
  Completed uses the board task form's completion mark, size and left alignment.
  Text color is an inline swatch palette matching Edit Board's swatch geometry,
  spacing and preset order; do not open a separate color picker. Name remains
  black regardless of the planned row color. Preserve legacy saved colors until
  the user deliberately changes them; do not offer custom RGB or hex input.
  Default color is always visible outside the palette: black for standalone
  items and inherited board color for linked items. Keep a 3-by-7 grid at normal
  phone and desktop widths, using Edit Board's 328-pixel palette width; narrower
  windows may wrap. Standalone forms keep the
  21 presets, with black available as Default color. For board-backed items,
  exclude the board's default color from the grid and append black last, keeping
  21 choices for a preset-colored board. Preserve the remaining presets if a
  legacy board color is outside the palette. The default swatch
  must remain unobscured; use the chip's background and outline rather than a
  checkmark over it to indicate selection. Label it "Default color (from board)"
  for linked items and "Default color" for standalone items. Omit the separate
  Your planned item preview. Source: Q02/Q04 clarifications, 2026-12-16,
  preserving the label and contrast refinements from 2026-12-13.
  New planned item adds a full-width Add existing task from board button above
  Name, using the existing Plan task light-green surface and pressed feedback.
  Leave 12 pixels between this button and Name. The shared symmetric footer and
  ordinary content spacing replace the earlier creation-only footer gap.
  Source: installed-review refinements, 2026-12-16/17.
  Standalone editing omits that button. Board-backed editing instead places a
  full-width Edit board task button there, with an edit pencil and the board's
  sidebar text/background colors and the same 12-pixel gap above Name. Show
  Description in all three forms. Source: explicit follow-up, 2026-12-17.
  Priority matches the board task form's three selectable exclamation/label
  cards in every planned-item form, including linked items, and is labeled
  Priority. This replaces Q03's informational single-card layout following the
  user's explicit reversal during installed review, 2026-12-16.
  Source: explicit planned-item form refinement, 2026-12-16; replaces the separate
  weekly color picker. Q02/Q04 supersede the initially requested conditional
  default-color control; the subsequent installed-review correction replaces the
  board default's duplicate grid swatch with black.
- Take Weeklo's lightweight, readable weekly-planning interaction as a reference
  while retaining microplanner's shared colors, components and form conventions.
  Do not treat Weeklo's other settings, rich text or visual effects as approved
  additions. The plan retains question history and remaining proposals.

## Plan and Deadline views

Accepted requirements from the user's 2026-12-20 request and Q01-Q12 in the
[0.18.0 plan](../plans/plan-20261220T172035333Z-version0.18.0.md).
The user approved that complete plan on 2026-12-21, after the purple refinement.
The user's review refinement replaces the earlier reddish Deadline
accent with purple to avoid suggesting an error; this also applies to lighter
navigable targets, hover/dwell and pressed states, not only the main control.

- Android's overview has a green Plan View / purple Deadline View button
  immediately left of Refresh. Switching the global view flips the displayed
  day's cards; individual dates already showing the destination stay there.
  Global selection clears individual exceptions.
  On Android, Plan View and Deadline View share one fixed width measured for the
  longer label at the current text scale; toggling must not resize the control. Reserve
  the day-drag destination labels within that same width (review, 2026-12-22).
  Windows keeps its original content-based selector width; do not reserve the
  longest label's width there (explicit platform clarification, 2026-12-22).
  The ordinary view selector has a pale rounded fill without an outline. Only
  valid drag-destination feedback adds an animated perimeter (2026-12-22).
- Both faces share the compact Deadline header's height and typography: a
  32-pixel normal header, 13-pixel semibold text, growing with enlarged text.
  Day/month text is always secondary gray; the weekday retains its ordinary or
  today accent. Plan headers use the shared pastel-green primaryLight surface
  (#E4EFED); Deadline headers use pastel purple (#EFEAF5). Apply the same
  structure in overview, dual and expanded
  layouts, preserving + only in Plan and the header's tap/hold behavior.
  Source: explicit installed-review refinement, 2026-12-21.
- Purple replaces the usual green accents within Deadline presentation,
  including range, Today and relevant current-day markers. Keep board colors,
  completion green, deletion red and priority colors. Mixed Android weeks use
  the global view's shared toolbar accent. Dual presentations use green shared
  controls and green/purple accents within the corresponding sections.
  The approved purple family is #756095 base, #EFEAF5 pale surface, #ACA0BF
  available target, #362947 text on that light target, and #5F4B7A pressed.
  Active solid targets use white content on the base purple. Keep the existing
  target rounding, borders, immediate hover and navigation timing; dark text on
  a light target preserves contrast. These scoped Deadline colors do not change
  the preset palette, green Plan targets, semantic errors or board identity colors.
- Deadline rows put title and board icon inside a compact rounded capsule using
  the board sidebar's exact foreground and pale background colors. Preserve
  two-line ellipsis, compact spacing, gray animated strike and priority marks.
  Expanded Deadline rows show time to the right, followed by priority.
- Android permits day-header hold/drag, excluding +, to the view button alone.
  Its destination label is Day's Deadlines or Day's Plan according to the held
  date's current face, using the corresponding lighter navigable accent.
  Normal header taps still expand; dragging never expands or activates +.
- During an Android planned-item drag, temporarily flip single-face days to
  Plan, including weeks visited while held. Accept drops only once Plan is
  visibly ready. On release restore every temporary face except the successfully
  accepted destination date, which keeps Plan. Preserve source gap and hitboxes;
  temporary faces must not be persisted as global or date preferences.
- Windows has one selector, ordered Plan and Deadline View / Plan View /
  Deadline View (explicit menu-order refinement, 2026-12-22),
  immediately left of Refresh. Initially select Plan and Deadline View, with
  Plan above Deadlines. **No flipping, header dragging or individual-date
  exceptions exist on Windows**, including single-view layouts (Q09).
- An expanded day always shows equal-height Plan/Deadline sections, in that
  order, regardless of entry face or platform. Dual layouts retain both halves
  during dragging. Reserve action space beneath them and reduce both equally;
  never cover the lower list with an action overlay. Deadline dragging uses
  one centered completion cell, the same size as a cell in that layout's normal
  action area; do not stretch it to fill the area. Plan retains its four actions.
- Expanded days use one rounded card with a single neutral date heading.
  Plan and Deadlines are flat interior sections, not nested cards: full-width
  pastel green/purple header bands, no inner rounding or perimeter, equal heights
  and a thin horizontal separator rather than a blank gap. Align the date,
  section labels and list insets. Do not repeat the date inside either section.
  Keep today's continuous outer perimeter. Source: explicit rejection of nested
  cards during the 2026-12-22 review.
  Compact day tabs keep fixed slots in two stable rows (four then three in the
  configured week order); selection must never move Friday into the first row
  of a Monday-start week. Wide layouts may show all seven in one row.
  The visible vertical gap between tab rows matches the horizontal gap between
  adjacent tabs. Remove extra transparent vertical chip padding, keep the
  existing shapes and let the shared day card use the recovered height equally
  across Plan and Deadlines. Source: explicit spacing refinement, 2026-12-22.
  Keep the right-hand forward arrow beside the day tabs to show the selected
  weekday in the following week, alongside the existing Back to week control.
  Source: explicit navigation restoration request, 2026-12-22.
  Expanded deadline time and priority occupy separate fixed-width columns,
  measured for the current text scale; priority width never moves the time.
  Source: explicit expanded-day review, 2026-12-22.
- Valid navigation/drop controls use a smooth, periodic outline pulse for the
  entire time an item or day is held; it must remain noticeable throughout the
  drag, not stop after an introductory animation. Never translate or scale
  targets, change hitboxes, delay immediate hover feedback or alter dwell timing.
  Use the destination's green/purple accent; reduced motion uses a static outline.
  Apply only to targets allowed for the held drag kind, including the opposite
  day-face control. This augments, rather than replaces, the existing target
  colors. Source: explicit drag-target animation request, 2026-12-22.
  Each valid surface paints a single animated perimeter using its actual shape,
  including the view button and expanded-day chips. Do not outline their larger
  touch/spacing bounds, layer a second gray/default border underneath, or add an
  inset white ring. Keep the underlying fill, hitbox and layout fixed throughout
  the pulse. Source: explicit pulse-alignment correction, 2026-12-22.
  Both day-face targets, purple Day's Deadlines and green Day's Plan, blend
  their outline toward white at the pulse peak, then smoothly return to their
  own accent, including while hovered. Other targets retain their existing
  accent/opacity pulse; do not extend this transition to navigation or actions.
  Keep the same single perimeter, timing, stationary fill and reduced-motion
  behavior.
  Source: explicit replacement of the rejected global darkening and extension
  to the reverse day-face target, 2026-12-22.
- Deadline sections have no + or blank-body creation. Plan keeps both routes,
  including inside an expanded day opened from Deadline View.
- Honor reduced motion, precise input bounds and stable source geometry through
  flips, repeated navigation, cancellation and pending saves. Visual phases must
  not supply stale data to editing or completion actions.

## Platform appearance and motion

- Windows New Task appears/disappears without a floating-action-button navigation
  transition when switching between a board and Weekly Plan. Keep normal press
  feedback and unrelated content transitions. Task-card subjects use the full
  row while Delete is hidden; compress only while that action is visible on hover.
  Preserve chip proportions, card height and action hitboxes. Source: approved
  0.16.0 plan, 2026-12-17.
- Android uses portrait orientation only, including startup, editors and pickers;
  rotating the phone must not switch microplanner to landscape. Source: explicit
  user preference, 2026-11-04.
- Android launcher artwork extends the original logo colors to a square; let the
  launcher apply its own mask. No added white border or baked-in extra curvature.
  Sidebar logo keeps the Windows artwork's proportions and curvature. Android
  status/navigation bars follow the current app background, with legible icons.
- Android carousel pages remain flat and layered in depth, without tilted faces:
  Completed | Late | Upcoming. Only predecessors remain behind the active page;
  do not suggest another page beyond Completed. Align the manual selector's left
  edge with the settled column. Preserve current colors and scroll position.
- Motion should be smooth, light and meaningful. Respect reduced motion, avoid
  idle tickers and broad rebuilds, and measure performance-sensitive work rather
  than claiming smoothness from an automated widget test alone.
- Expanding/collapsing sidebar Boards uses a brief coordinated size, fade and
  slight vertical slide, with the disclosure rotating in sync. Reverse smoothly
  on repeated input; collapsed controls must not receive input or keep animating.
- During a board's creation or save, a small neutral light travels around its
  rounded sidebar row and open heading until synchronization resolves. Keep a
  soft luminous tail and visible contrast, without sweeping bands or shading
  across the interior. Preserve board colors and content; omit task-style color
  washes and destination holds. Reduced motion keeps the light stationary.
  On Windows and Android, draw the moving light over the card's perimeter using
  the complete surface bounds, aligned evenly at the top and bottom, including
  display scaling. Android shares the approved Windows placement.
  Source: user requested a different, minimal but noticeable approach after
  rejecting the interior sheen, 2026-11-05.
- Windows keeps the animated startup logo. Android starts with a centered static
  logo and a smooth reveal toward the saved column's logo color. Do not restore
  the Android shuffling startup animation that visibly froze during initialization.

Task transition timings and failure behavior are in
[Interaction and data](interaction-and-data.md); verify real layouts using
[Verification](verification.md).

The [0.11.0 plan](../plans/plan-20261102T143728008Z-version0.11.0.md) extends this
language to account and customization views: reuse the task form's 480-pixel
maximum width, responsive padding and rounded surface. Keep the profile photo
round even in a stretched column. Customization rows must fit narrow screens,
retain readable names and expose reorder/edit/remove actions without crowding.

User refinement, 2026-11-03: sidebar board rows follow the column headers:
use the exact chosen color for labels, icons and actions, with a very pale tint
of it as the background. Selection and hover add an outline without changing
row dimensions. On Windows, names use the full available width until hover or
keyboard focus reveals actions; reserve row height, not hidden action width.
Android shows compact Edit/Delete glyphs aligned right with usable touch targets.
These controls are for boards; task cards still edit on tap/click without an edit
button. Dragged rows keep their own opaque rounded surface; no detached background
ink, white rectangles or tooltips. This supersedes the earlier exact-color fill
and white/black label contrast choice.


Further user refinement, 2026-11-03: every sidebar board name is bold, including
unselected boards. The open board title shows its saved icon and exact color on
both platforms, on a matching rounded very pale surface like its sidebar row;
keep the task area on the original neutral background without a board-color wash.
On Android, group board Edit/Delete glyphs more closely and
place Delete slightly nearer the right edge, with separate usable touch targets.

Navigation refinement, 2026-11-04: Boards has a leading dashboard icon aligned
with Weekly Plan's icon and label, retaining its collapse and add controls on the
right. Clicking/tapping the open board title opens Edit Board. Hover or keyboard
focus expands its tinted title surface slightly to the right to reveal Delete;
use the same confirmation and last-board protection as the sidebar. Preserve
the title's left edge and height, truncate long titles within the available width,
and respect reduced motion.


Palette refinement, 2026-11-03: board/subject selectors contain exactly 21 distinct
colors. Retire bright yellow #FFF176 and light grays #B0BEC5/#CFD8DC; add ochre
#AD7C32, raspberry #A86178, pine #568578 and slate blue #687F9C. Existing uses of
the retired colors are replaced with ochre, slate blue and pine respectively,
through normal account-scoped synchronization (user explicitly chose replacement).
Keep all other saved colors and column header colors. New tones need readable
contrast on their matching pale surfaces. In Android's app bar, the visible gap
from the left edge to the menu glyph matches the gap from that glyph to the
rounded board title surface.


Palette order refinement, 2026-11-03: arrange the same 21 board/subject presets
as a continuous rainbow from reds through orange/yellow, green, blue, violet and
pink, with muted brown/blue-gray neutrals last. Selectors use consistent 40-pixel
circles and 8-pixel gaps, wrapping naturally
to the available width. The Windows Edit Board refinement below constrains its
color section to seven columns; other color selectors retain natural wrapping.
The Windows board title uses the compact Android text/icon/surface proportions.
Reordering presets never changes saved colors or assignments.


Icon controls, 2026-11-03: board forms show a "Board icon" heading above an
icon-only selector tinted with the current board color. Type editors show an
"Icon" heading like the subject editor's "Color" heading, with the selected icon
as its compact button. Use matching rounded surfaces and accessible tooltips.
Windows subject/type rows center 20-pixel markers vertically with names and use
an 8-pixel gap, matching Android's compact separation.
Subject/type list Remove glyphs use 18 pixels on both platforms, centered with
the row and adjacent drag handle; preserve the existing button hit area.
Source: user refinement, 2026-11-05.
Newly created boards default to the final blue-gray preset (#90A4AE), preserving
all existing board colors and legacy deserialization defaults.

Desktop layout refinement, 2026-12-17: Edit Board places Board icon on the left
and Board color on the right (three rows of seven 40-pixel swatches) within the
normal form width. The Windows board icon sits centered in a light-gray rounded
panel aligned with the color grid's top and bottom. Keep the original compact
button with its colored border and pastel fill inside; only that inner button
opens the icon picker. The gray container is passive. Keep both headings aligned, including wrapped labels. Narrow
Windows layouts stack the sections and retain the centered gray selector.
Source: user refinement, 2026-11-05. Task type forms place Icon left and Name right on Windows and
Android, aligned with the input surface. On
Android the icon button is square, with both sides matching the Name surface's
full height, including enlarged text. Stack
only when the available width cannot fit both controls. This supersedes Android's
previous vertical layout. Source: user refinement, 2026-11-05.
The desktop Choose an icon grid uses eight compact cells per row (five on
unusually narrow dialogs); Android retains five. Hidden desktop board actions
must not shorten names; revealing them truncates names without changing row height.

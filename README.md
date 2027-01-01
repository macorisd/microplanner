<p align="center">
  <img src="docs/banner.svg" alt="microplanner: a minimalist space for everything you need to do" width="100%">
</p>

microplanner is a small planner for Windows and Android. Keep tasks in separate
boards, organize them by subject, and see what is upcoming, late or completed.
Sign in with Google to keep your work in sync between your computer and phone.

Plan what you want to do each day in Weekly Plan, with linked board tasks or
simple independent items. Drag items to reorder them or move them between days
and weeks. Linked appearances share their content, while completion records each
day's work independently. Duplicate without linking to make an independent copy.
Planning never changes a deadline.
Settings > Weekly Planner controls the first weekday, completed
items, ISO week numbers, completion from board tasks and which week opens.

The interface stays simple, with soft colors and small animations. Each Google
account has its own workspace. Keep creating, editing, planning and organizing
while earlier changes synchronize, including further changes to the same item.
With a saved account copy and a valid session, you can work offline too. Changes
are stored on the device and sent when the connection returns while microplanner
is open, or when you next open it. Actions needing attention keep your latest
local work for review; unrelated changes can continue syncing.

## Install

### Android

<!-- android-download:start -->
[Download Android APK (0.18.1)](https://github.com/macorisd/microplanner/releases/download/v0.18.1/microplanner-0.18.1-android.apk)

[Release notes](https://github.com/macorisd/microplanner/releases/tag/v0.18.1)
<!-- android-download:end -->

1. Open [GitHub Releases](https://github.com/macorisd/microplanner/releases)
   and choose the newest version with an APK attached. Versions before 1.0 are
   published as prereleases.
2. Download `microplanner-<version>-android.apk` and open it on your phone.
   If Android asks, allow your browser or file manager to install this APK.
3. Open microplanner and sign in with Google. No USB connection is needed.

To update, install the newer APK over the existing app. Keep the existing app
installed so its local data and session remain available. The adjacent
`.apk.sha256` file lets you verify the download if needed.

### Windows

A ready-to-download Windows bundle is not published yet. You can build the app
from source with **Git** and **Flutter 3.38.6**, including its Windows desktop
build tools:

```powershell
git clone https://github.com/macorisd/microplanner.git
cd microplanner
flutter pub get
flutter build windows --release
```

Open `build/windows/x64/runner/Release/microplanner.exe` and sign in with Google.
You can copy the complete `Release` folder to another location and create a
shortcut there; keep the executable, DLLs and `data` folder together. To update,
close the app before replacing that complete bundle.

Both platforms use the hosted service by default. Google sign-in availability
follows the current OAuth project's access settings.

## Task reminders

Open Profile > Settings > Notifications and enable reminders on each device you
want to notify you. The account default is 24 hours before a deadline, with an
optional second reminder at the deadline. Each task can inherit that default,
use a custom advance time or disable reminders. Quiet hours and hiding task
details apply only to the current account on this device. Sound, vibration and
Do Not Disturb follow system settings; use Send test notification to check setup.

Android asks for notification permission and guides you to **Alarms & reminders**
access for alerts at the selected time. Without precise access, Android can delay
an alarm by up to an hour, or longer under battery restrictions; a short deadline
can pass before delivery. Removing the app from recents does not require it to
stay running. Force stop still prevents alarms until the app is opened again.
Windows registers microplanner in the Start
Menu for notification activation and keeps the same normal executable/bundle.

Reminders are scheduled locally and can run with the app closed. **Background
sync**, enabled with device notifications, checks cloud task changes about every
30 minutes and cancels or updates reminders without opening the app. Android
requires a connection and avoids checks with low battery; Windows uses a brief
per-user scheduled task, including after sign-in, without waking the computer or
leaving a process running. Switch it off independently in Notifications, where
you can see the last successful reminder sync. Checks never submit pending edits.

Changes on another device take effect after the next successful check; the system
may delay it, and offline devices can still show outdated reminders. Power-off,
Android Force stop/battery restrictions, denied permissions and
OS delivery limits can prevent a reminder. Reopen microplanner to refresh tasks
and scheduling coverage. The nearest 200 events are scheduled within the current
sign-in session; the settings page reports partial coverage. No repeated overdue
alerts are sent. Quiet hours never defer a reminder past its task's deadline.
After changing the device clock or time zone, reopen microplanner so quiet hours
and future reminder times are recalculated in the new local time zone.

## Version history

The table describes changes when each version was introduced. Features may have
been refined by later versions. The unreleased row is available from source;
Android downloads appear in Releases after publication.

<!-- release-history:start -->
| Version | Changes |
| --- | --- |
| 0.18.3 (unreleased) | <ul><li>Change the week with Alt+Left and Alt+Right, matching the previous and next week controls.</li></ul> |
| 0.18.2 (unreleased) | <ul><li>Keep the expanded weekday when Today returns from another week.</li></ul> |
| [0.18.1](https://github.com/macorisd/microplanner/releases/tag/v0.18.1) | <ul><li>Keep expanded-day tabs in stable rows with matching horizontal and vertical gaps.</li><li>Group Plan and Deadlines under one shared date with compact, equally sized sections.</li><li>Align expanded deadline times and priorities in fixed columns.</li><li>Show the same gray action labels above drop zones in weekly and expanded-day layouts.</li><li>Restore the expanded-day forward arrow to the same weekday in the next week.</li><li>Highlight valid drag destinations with continuous stationary pulses aligned to each surface, with a white pulse peak for both day-face targets.</li><li>Keep weekly view controls borderless, with equal widths on Android and content-based widths on Windows.</li><li>List the Windows views as Plan and Deadline View, Plan View, then Deadline View.</li></ul> |
| [0.18.0](https://github.com/macorisd/microplanner/releases/tag/v0.18.0) | <ul><li>Show board-task deadlines alongside the weekly plan, with purple accents, board-colored task capsules and chronological ordering independent of completion.</li><li>Flip the Android week or individual dates between Plan and Deadline views; reveal Plan temporarily while dragging planned items.</li><li>Choose Plan View, Plan and Deadline View or Deadline View on Windows.</li><li>Expand any day into equal Plan and Deadline sections, with deadline times and action space below both lists.</li><li>Complete or reopen real board tasks through the deadline drag action without changing their dates or reopening recorded daily work.</li><li>Remember the last board or weekly view on each device, with optional remembered flipped dates and a separate completed-deadline visibility setting.</li><li>Use matching compact day headers with gray dates, pastel green for Plan and pastel purple for Deadlines.</li></ul> |
| [0.17.0](https://github.com/macorisd/microplanner/releases/tag/v0.17.0) | <ul><li>Keep working across tasks, boards, categories, default lists, weekly plans and settings while earlier changes synchronize.</li><li>Create and edit offline on a saved account copy, then synchronize automatically while the app is open or when reopened.</li><li>Keep the latest local work after a failed save, with dependency-aware review, repair, retry and discard.</li><li>Interact throughout task animations, preserving their style and smoothly carrying progress into subsequent actions.</li><li>Prevent false failures when rapidly completing and reopening a planned appearance while earlier saves wait.</li></ul> |
| [0.16.0](https://github.com/macorisd/microplanner/releases/tag/v0.16.0) | <ul><li>Allow independent planned items to have no priority, with new items starting unselected and selected priorities toggling off.</li><li>Keep board-task priorities required and synchronized; retain their priority when unlinking.</li><li>Remove the default planned-item priority setting and use Low when adding an unprioritized item to a board.</li><li>Remove the Windows New Task navigation animation.</li><li>Place Board icon before Board color and Default color beside the planned-item palette on Windows, with matching swatch sizes.</li><li>Let subject chips use all available card width until the delete action appears on hover.</li><li>Remove the linked-appearance explanation below the planned date.</li></ul> |
| [0.15.2](https://github.com/macorisd/microplanner/releases/tag/v0.15.2) | <ul><li>Open New planned item from a day's + or blank space and add existing board tasks from the form.</li><li>Match planned-item fields, completion and priority controls to task forms, with a compact inline palette and Default color always visible.</li><li>Offer black text for linked items without repeating the board's default color in the grid.</li><li>Edit a linked item's priority in the plan and keep its board task synchronized; open the full task editor from a button using the board's colors.</li><li>Use consistent white action strips, balanced margins and dark, bold section headings across forms and pickers.</li><li>Keep expanded planned-item descriptions the same size as their source form, including after closing the keyboard.</li><li>Use consistent leading title icons and red-label validation across forms without separate warning rows.</li></ul> |
| [0.15.1](https://github.com/macorisd/microplanner/releases/tag/v0.15.1) | <ul><li>Prefill Add to board with the planned day at 23:55.</li><li>Unlink a whole planned group while keeping its board task, and open Edit task from the planned-item editor.</li><li>Order drag actions as complete, delete, copy and add/unlink board.</li></ul> |
| [0.15.0](https://github.com/macorisd/microplanner/releases/tag/v0.15.0) | <ul><li>Complete each planned day's work independently, with configurable completion from board tasks.</li><li>Drag to complete, copy, edit or delete; drop on the week dates to move to a date.</li></ul> |
| [0.14.1](https://github.com/macorisd/microplanner/releases/tag/v0.14.1) | <ul><li>Fit task forms on tall phones while preserving rounded fields and priority icons.</li><li>Use a larger aligned Completed control, earlier Plan task, and consistent field spacing with compact validation labels and floating save-error notices.</li></ul> |
| [0.14.0](https://github.com/macorisd/microplanner/releases/tag/v0.14.0) | <ul><li>Plan weeks with linked board tasks, standalone items, duplication and drag-and-drop scheduling.</li><li>Configure your weekly view in Settings > Weekly Planner.</li></ul> |
| [0.13.0](https://github.com/macorisd/microplanner/releases/tag/v0.13.0) | Permanently delete your microplanner account from Settings > Account. |
| [0.12.0](https://github.com/macorisd/microplanner/releases/tag/v0.12.0) | <ul><li>Receive Android and Windows task deadline reminders, with timing, quiet hours, privacy and device controls in Settings > Notifications.</li><li>Keep reminders up to date with lightweight background sync on Android and Windows.</li></ul> |
| [0.11.8](https://github.com/macorisd/microplanner/releases/tag/v0.11.8) | <ul><li>Use the microplanner app artwork and README tagline on the sign-in screen.</li></ul> |
| [0.11.7](https://github.com/macorisd/microplanner/releases/tag/v0.11.7) | <ul><li>Align the Windows completion checkbox hover feedback with the checkbox itself.</li><li>Reveal a newly created task with a fast scroll toward the center of its column, respecting scroll limits on Windows and Android.</li></ul> |
| [0.11.6](https://github.com/macorisd/microplanner/releases/tag/v0.11.6) | <ul><li>Use compact task-card spacing on Windows while preserving Android's layout.</li><li>Show only one completion checkbox on each task card.</li></ul> |
| [0.11.5](https://github.com/macorisd/microplanner/releases/tag/v0.11.5) | <ul><li>Keep the selected task type visible while a newly created task is synchronizing.</li><li>Use the Board's configured Subject order in Create Task and Edit Task.</li><li>Prevent another sidebar board reorder until the previous reorder finishes synchronizing.</li></ul> |
| [0.11.4](https://github.com/macorisd/microplanner/releases/tag/v0.11.4) | <ul><li>Standardize rounded form actions with balanced fixed footers on Windows and Android, including small screens and keyboards.</li><li>Use consistent Create, Save changes and Delete labels, including Delete Completed tasks.</li><li>Keep Cancel compact and aligned with the proceed action, with equal visible bottom and right margins throughout forms and date/time pickers.</li><li>Use consistent footer margins throughout Windows and Android forms, with Android matching Edit Board.</li><li>Reduce icon-picker footer spacing and give default-list selection a right-aligned Cancel button.</li><li>Remove excessive blank space before form actions, including task editors and manual date/time entry; keep validation stable.</li><li>Remove in-app sign-in cancellation and retain retry after failure.</li><li>Apply the same action conventions to saved drafts, confirmations and limit messages.</li><li>Keep dropped boards in their new order throughout synchronization.</li><li>Disable sidebar board reordering while board changes are syncing.</li></ul> |
| [0.11.3](https://github.com/macorisd/microplanner/releases/tag/v0.11.3) | <ul><li>Place Task type after Subject and before Deadline in task creation and editing forms.</li><li>Focus Name in creation forms and show required-name feedback after leaving or clearing the field.</li><li>Prevent duplicate board, subject and task type names.</li><li>Keep subject spacing compact and square task type icons aligned beside names at matching heights on Android.</li><li>Keep Edit Board actions centered in a compact fixed footer.</li><li>Use smaller, aligned remove icons in subject and task type lists.</li><li>Center the original pastel Windows board icon button in a passive gray panel aligned with the color palette.</li><li>Animate sidebar Boards expansion and collapse.</li><li>Show a soft travelling edge light during board saves, tracing the same card perimeter on Windows and Android; pending edit/delete clicks do nothing while names still open boards.</li><li>Enlarge category reorder handles; on Android drag handles immediately and hold names to reorder, without edit tooltips.</li></ul> |
| [0.11.2](https://github.com/macorisd/microplanner/releases/tag/v0.11.2) | <ul><li>Use consistent rounded selector arrows, including the time field on Android.</li><li>Align the Boards and Weekly Plan navigation icons.</li><li>Open Edit Board from the board title and reveal its delete action on hover or keyboard focus.</li><li>Keep New Board and Edit Board compact with tighter spacing and stable validation.</li></ul> |
| [0.11.1](https://github.com/macorisd/microplanner/releases/tag/v0.11.1) | <ul><li>Use Enter to save enabled forms throughout the app.</li><li>Accept a date by choosing its day and a time by choosing its minutes, without OK, with visible clock needle movement.</li><li>Keep forms steady when validation or save errors appear, with aligned category and picker controls.</li><li>Use a wider date range with automatic separators and validation after the complete year.</li><li>Keep Android in portrait orientation.</li></ul> |
| [0.11.0](https://github.com/macorisd/microplanner/releases/tag/v0.11.0) | <ul><li>Navigate with a refreshed sidebar and a Weekly Plan preview.</li><li>Customize board icons, 21 shared colors in rainbow order, subjects and task types, with matching board titles on a neutral canvas.</li><li>Manage reusable task type lists in Settings.</li><li>View your account and sign out from Profile.</li><li>Keep account and customization views consistent with task forms, including Back navigation, focus and save safeguards.</li><li>Keep dragged rows inside their lists and sidebar rows steady on hover, with colored labels, pale backgrounds and direct Android board actions.</li></ul> |
| [0.10.3](https://github.com/macorisd/microplanner/releases/tag/v0.10.3) | <ul><li>Save from the expanded description with Ctrl+Enter.</li><li>Keep description scrollbars clear of text.</li><li>Confirm date and time with Enter, and show Cancel in red in the time picker.</li><li>Show task creation, deletion and same-column edits while they synchronize.</li></ul> |
| [0.10.2](https://github.com/macorisd/microplanner/releases/tag/v0.10.2) | <ul><li>Hold the destination color for 1.5 seconds, then fade it out over one second.</li><li>Use a black completion strike at the source and keep its destination appearance consistent through the end of the animation.</li><li>Allow task actions immediately on arrival, with smooth chained moves and deletion.</li><li>Count the minimum 2.5-second creation/deletion animation from the original action, awaiting cloud confirmation when needed.</li><li>Refresh the banner tagline to describe a minimalist space.</li></ul> |
| [0.10.1](https://github.com/macorisd/microplanner/releases/tag/v0.10.1) | <ul><li>Update README download and version links automatically after verified Android publication.</li></ul> |
| [0.10.0](https://github.com/macorisd/microplanner/releases/tag/v0.10.0) | <ul><li>Edit Windows tasks by clicking their cards.</li><li>Expand descriptions in matching dialogs with the task title and Back navigation.</li><li>Save with Enter after date/time selection; limit board names to 50 characters.</li><li>Refresh the project guide and release history.</li></ul> |
| [0.9.0](https://github.com/macorisd/microplanner/tree/v0.9.0) | <ul><li>Save actions in the background and recover pending work after reopening.</li><li>Animate task moves and deletion, with confirmed synchronization and rollback on failure.</li></ul> |
| [0.8.0](https://github.com/macorisd/microplanner/tree/v0.8.0) | <ul><li>Let Android apply its own launcher icon shape.</li><li>Use Completed consistently; reveal the Windows clear action on hover.</li><li>Save descriptions with Ctrl+Enter on Windows and open editing without selecting text.</li></ul> |
| [0.7.0](https://github.com/macorisd/microplanner/tree/v0.7.0) | <ul><li>Synchronize behind an icon-only startup screen.</li><li>Remember the last column of each Android board and zoom into its logo color.</li><li>Use the animated logo in cloud progress notices.</li></ul> |
| [0.6.0](https://github.com/macorisd/microplanner/tree/v0.6.0) | <ul><li>Remember the last board per account and device.</li><li>Clear completed tasks from the current board with confirmation.</li><li>Improve priority spacing and prevent unwanted keyboard reopening.</li></ul> |
| [0.5.2](https://github.com/macorisd/microplanner/tree/v0.5.2) | <ul><li>Prevent repeated submissions and disable saving unchanged forms.</li><li>Validate text lengths and edge cases throughout the app.</li><li>Keep Windows completion hover feedback compact.</li></ul> |
| [0.5.1](https://github.com/macorisd/microplanner/tree/v0.5.1) | <ul><li>Show subject colors in task forms.</li><li>Keep accepted button actions from being lost during synchronization.</li></ul> |
| [0.5.0](https://github.com/macorisd/microplanner/tree/v0.5.0) | <ul><li>Navigate Android columns using a layered carousel and three-icon selector.</li><li>Open the sidebar with a left-edge drag and edit tasks by tapping them.</li><li>Remove the redundant refresh spinner.</li></ul> |
| [0.4.0](https://github.com/macorisd/microplanner/tree/v0.4.0) | <ul><li>Set the Windows minimum size to half the monitor dimensions.</li><li>Keep Android column colors visible when empty.</li><li>Refine Material 3 styling, responsive layouts and rendering; fix sidebar hover trails.</li></ul> |
| [0.3.0](https://github.com/macorisd/microplanner/tree/v0.3.0) | <ul><li>Show cloud progress in a floating card without moving content.</li><li>Add coordinated interface animations and reduced-motion support.</li></ul> |
| [0.2.7](https://github.com/macorisd/microplanner/tree/v0.2.7) | <ul><li>Show the Google profile photo in the sidebar.</li></ul> |
| [0.2.6](https://github.com/macorisd/microplanner/tree/v0.2.6) | <ul><li>Compact Android task controls and match system bars to the app background.</li></ul> |
| [0.2.5](https://github.com/macorisd/microplanner/tree/v0.2.5) | <ul><li>Tighten Android layouts and fit subject badges to their text.</li></ul> |
| [0.2.4](https://github.com/macorisd/microplanner/tree/v0.2.4) | <ul><li>Make Android task and sidebar controls usable without hover.</li></ul> |
| [0.2.3](https://github.com/macorisd/microplanner/tree/v0.2.3) | <ul><li>Fix recovery and verification of draft APK releases.</li></ul> |
| [0.2.2](https://github.com/macorisd/microplanner/tree/v0.2.2) | <ul><li>Support the Android SDK 37 certificate verification output.</li></ul> |
| [0.2.1](https://github.com/macorisd/microplanner/tree/v0.2.1) | <ul><li>Verify APK certificates independently of signer labels.</li></ul> |
| [0.2.0](https://github.com/macorisd/microplanner/tree/v0.2.0) | <ul><li>Host the cloud API on Vercel.</li><li>Publish signed Android APKs as GitHub prereleases.</li><li>Use the app artwork for the Android icon.</li></ul> |
| [0.1.0](https://github.com/macorisd/microplanner/tree/v0.1.0) | <ul><li>Sign in with Google on Windows and Android.</li><li>Store private per-account data in MongoDB and import existing local data with confirmation.</li><li>Read the last saved copy while offline.</li></ul> |
| 0.0.1 (initial) | <ul><li>Create local boards, subjects and tasks with deadlines and priorities.</li></ul> |
<!-- release-history:end -->

<details>
<summary><strong>Run your own microplanner: developer setup</strong></summary>

Use Flutter 3.38.6 / Dart 3.10.7, Node.js 24, a MongoDB replica set (Atlas works),
and a Google OAuth project with Desktop, Web and Android clients.

1. Copy `server.env.example` to the ignored `server.env` and configure MongoDB
   and your Google credentials. Keep server secrets out of the app and Git.
2. In `server/`, run `npm ci` and `npm run dev`.
3. From the repository root, run `flutter pub get`, then:

   ```powershell
   flutter run -d windows --dart-define=API_BASE_URL=http://127.0.0.1:3000
   ```

Override the public OAuth IDs for your project. For Android, register
`com.microplanner.microplanner` with your build certificate's SHA-1 and use
`--dart-define=GOOGLE_WEB_CLIENT_ID=...`. The Windows ID also has a
`GOOGLE_WINDOWS_CLIENT_ID` Dart define. Set the matching IDs on the API.

For an Android emulator, the local API address is `http://10.0.2.2:3000`.
For a physical device over USB, use `adb reverse tcp:3000 tcp:3000` and
`http://127.0.0.1:3000` with a debug build. Release APKs require HTTPS and a
persistent signing key.

Run `flutter analyze` and `flutter test`; in `server/`, run `npm run build`
and `npm test`. See [development setup](docs/development.md) for local connection
and authentication details, and [hosting and releases](docs/cloud-and-releases.md)
for Vercel deployment, signing and APK publication.

</details>

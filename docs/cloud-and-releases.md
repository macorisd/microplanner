# Cloud hosting and Android releases

## Install and update Android

Open [Releases](https://github.com/macorisd/microplanner/releases), choose a
prerelease and download `microplanner-<version>-android.apk`. Allow installation
from your browser/file manager if Android requests it. Sign in with Google;
Windows and Android use the hosted API without the laptop API or USB.
The configured Google project's consent/testing restrictions still apply.

The adjacent `.apk.sha256` file contains the APK's SHA-256 checksum. On Windows,
run `Get-FileHash .\microplanner-0.2.0-android.apk -Algorithm SHA256` and compare it
with that file. Updates are manual downloads, with the same signing certificate
and a higher Android build number. There is no in-app updater.

The old USB test app used a debug certificate and cannot be updated in place
with the new release certificate. Before replacing it, refresh and confirm each
account's data on another device. Import any wanted local-only data and back up
anything still local. Only then deliberately uninstall the development app,
install the release APK and sign in again. Uninstalling deletes that installation's
cache and legacy Hive boxes; cloud data remain in Atlas. Never silently uninstall
an app to work around a signing mismatch.

## Vercel deployment

For 0.18.0, deploy the additive weekly-display preference extension before
updating clients. Workspace schema remains 5; deadline rows are derived from
existing board tasks and create no new stored entities. Older exact payloads
that omit the new flags preserve their saved values. Disabling remembered views
also disables remembered flipped dates. Actual views, exceptions and last content
destination remain account/device-local. Keep the project's Vercel bot comments
disabled; deployments, status checks and other GitHub email preferences stay as
configured. Preserve existing receipts, import behavior and daily completion.

For 0.17.0, deploy the compatible import extension before updating clients.
Workspace schema remains 5. New imports preallocate destination IDs and persist
them with their dependent local commands. The client sends a validated full
workspace with `preparedImport: true` to the existing import endpoint; its source
marker and operation receipt commit atomically. Legacy imports and exact recorded
request bodies retain their original protocol. A source already imported under a
different operation cannot acknowledge a new destination map. No background job
submits the foreground action journal. The encrypted owner-scoped journal holds
the confirmed checkpoint and pending/rejected commands; preserve it on updates.

For 0.16.0, deploy the optional-priority API before updating clients. Updated
clients advertise `X-Workspace-Schema: 5`; their first weekly write commits
schema 5. Only independent planned content accepts `priorityIndex: null`.
Existing explicit priorities, linked task priorities and daily completion are
preserved. Earlier clients receive `client_upgrade_required` after upgrade,
including attempted downgrade writes and imports. Exact accepted requests remain
idempotent for supported clients. The retired default-priority preference stays
on the wire solely for earlier caches and queued requests; it no longer affects
creation. Keep this compatible API after an account upgrades.

For 0.15.0, deploy the individual daily-completion API before updating clients.
Android CI and signed publication use Gradle dependency caching and
`scripts/build_android_ci.py` for bounded download retries. Only explicit transient
HTTP/download errors retry (30, 60 and 120 seconds); compiler, configuration,
signing and unknown failures retain their failing exit status immediately.

Updated clients advertise X-Workspace-Schema: 4. Legacy weekly data are projected
with each appearance's former visible completion; the first updated write commits
schema 4. Older clients receive client_upgrade_required after that upgrade rather
than flattening daily states. Keep this compatible API afterward. Exact accepted
legacy request receipts remain idempotent. Imports retain individual history;
task completion propagation occurs atomically only on actual task-state changes.
Completing a board task obeys Complete linked plan items; reopening it always
preserves each planned day's recorded state. The retired reopening preference is
accepted only for earlier queued payloads, then removed and never honored.

For 0.14.0, deploy the compatible weekly-planning API before saving planner data
from updated clients. The first planner write upgrades the account to workspace
schema 3. New clients advertise X-Workspace-Schema: 3. Earlier clients receive
their schema-2 task/customization view, but unsafe downgrade writes return
client_upgrade_required instead of erasing planner data. Update both normal
installations before enabling the planner for device verification. Keep this
API or a newer compatible version after an account upgrades; rolling back to an
API that predates weekly planning is not supported. Placement changes do not
change task deadlines or create extra reminders. Account erasure covers the
weekly content, placements, synchronized preferences and local view state too.

For 0.13.0, deploy the account deletion API before enabling the action. Atlas
showed Backups OFF and no restorable snapshots for the microplanner cluster
on 2026-11-18. Recheck Atlas and any operator-managed exports before enabling
account deletion in another deployment. If backups are introduced, reconcile
their retention and restoration with the permanent-erasure commitment before
allowing deletions or restoring a copy. Never put a snapshot containing deleted
accounts back into service.

Set the sensitive Production variable `ACCOUNT_DELETION_KEY` to 32 independent
random bytes encoded as 64 lowercase hexadecimal characters. The API leaves
deletion unavailable without this variable. Keep the value stable across
deployments because devices use its read-only proofs to recognise deletion
after their sessions have been revoked. A key rotation invalidates old proofs
until still-active accounts reconnect and receive a fresh one. Keep account
status and deletion credentials out of logs and request URLs.

For 0.12.0, deploy the additive notification API before updating clients. It
preserves reminder overrides and account defaults when earlier clients omit
those fields. An explicit task `reminderMinutes: null` restores inheritance.
Keep this compatibility API or a newer one after notification preferences have
been saved; rolling back to an older API can reject or lose those preferences.

For 0.11.0, deploy the updated API before installing the updated clients. The
first successful save upgrades that account's workspace to support board colors,
icons and custom task types. Earlier clients can still read the workspace, but
must update before writing after this upgrade. Keep this API version or a newer
one in production after any account has upgraded; an API rollback to a version
that predates this format is not supported.

Project: <https://vercel.com/macoris-projects/microplanner-api>.
Production API: <https://microplanner-api.vercel.app>.
Use Root Directory `server`, Fastify, Node.js `24.x`, production branch `main`,
and automatic build/install/output settings. `src/index.ts` imports Fastify and
starts the server; `application.ts` contains the testable app factory.

Keep these variables in Vercel **Production only**:

| Variable | Contents |
|---|---|
| `MONGODB_URI` | Private Atlas connection string |
| `MONGODB_DB` | `microplanner` |
| `GOOGLE_WINDOWS_CLIENT_SECRET` | Existing Desktop OAuth client secret |

Public Google client IDs already have matching defaults in the API/app. Use
Standard Protection so the production domain is public and preview URLs remain
protected. Previews receive no production database credentials and cannot serve
account data. Never embed a protection-bypass token or server secret in the app.

Merges to `main` deploy automatically. To test a feature deliberately on the
production domain, promote its preview; Vercel rebuilds it with Production
variables. Redeploy after changing variables. Check `/health/live` (200 process),
`/health/ready` (200 authenticated DB ping), and `/workspace` without a session
(401). The root URL is not a health endpoint. On a bad release, use Vercel's
Instant Rollback to a previously working production build, inspect sanitized
logs, fix the source and redeploy. Rollback does not restore or erase MongoDB data.

Connections are reused per warm instance, with a maximum pool of five. Failed
initialization can retry. Hosted rate limits use hashed per-IP MongoDB counters
shared across instances: 300 requests/minute and 20 authentication attempts/minute.
The Vercel-supplied forwarding header is trusted only on Vercel. Personal responses
use `no-store`; raw database errors, request bodies and credentials are not logged.
Serialized workspaces, including merged imports, are capped at 4,000,000 UTF-8
bytes. Oversized writes roll back with HTTP 413, leaving headroom under Vercel's
4.5 MB payload limit.

Vercel Hobby permits personal, non-commercial use within free quotas. Exceeding
quotas can pause service; cold starts and service outages remain possible. Atlas
retains the existing restricted database user. The `0.0.0.0/0` entry permits
dynamic outbound IPs, still requiring authenticated TLS and private credentials.
No Marketplace replacement database or broader database role is required.

## Persistent Android signing

The release package remains `com.microplanner.microplanner`. Its certificate SHA-1:

```text
7D:77:B7:08:82:10:02:AD:DF:FA:CE:4D:26:E3:2E:F4:AB:6E:C4:EE
```

Register this package/certificate as a separate Android client in the existing
Google project, preserving the debug client. Android still uses the Web client ID
as `serverClientId`; the new Android client ID is not inserted into the app.

Local signing files live under `%USERPROFILE%\.microplanner\signing`, with a
protected local backup under `%USERPROFILE%\Documents\microplanner-signing-backup`.
Keep a further encrypted backup on another device or in a password manager.
Losing the signing identity prevents compatible updates to installed release APKs.
Do not regenerate the key between versions.

For local builds, the ignored `android/key.properties` contains `storeFile`
(absolute path with forward slashes), `storePassword`, `keyAlias`, and
`keyPassword`. Alternatively use `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`,
`ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD`. Release builds fail if these
are missing; debug builds do not require a release key.

Actions repository secrets use `ANDROID_KEYSTORE_BASE64` (base64 keystore),
`ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD`.
Store them directly as encrypted secrets. Never paste private values into chat,
PRs, release notes, logs or tracked files. Public fingerprints may be recorded.

## Publication sequence and recovery

1. A versioned same-repository PR merges into `main`. `Release version on merge`
   uses `pull_request` with activity `closed`, verifies the actual merge and creates
   an immutable annotated version tag at that merge commit. It executes only its
   embedded Python; it never checks out or executes PR code. Do not restore the
   former `pull_request_target` trigger: GitHub's default public-repository event
   policy blocks it. Keep that policy enabled.
2. `Publish Android APK` uses `workflow_run` on successful completion. This also
   works for the first implementation merge: the new workflow is then on `main`.
   It does not depend on a tag push from `GITHUB_TOKEN` triggering another workflow.
3. A read-only resolver verifies the originating workflow, associated merged PR,
   tag and main ancestry. Accept the merge SHA from a merged `pull_request` run or
   the source head from a historical `pull_request_target` run, while verifying
   the same-repository PR and exact tagged merge. The build checks out that SHA.
4. API, Flutter and release-safeguard tests pass before the key is restored. A
   pinned Flutter SDK builds the APK. Package/version/certificate/checksum are
   verified, and the temporary key is removed.
5. A separate write-permission job uploads APK/checksum to a draft, verifies both,
   then publishes a prerelease. Partial uploads remain drafts. Existing tags and
   different assets are never overwritten. An already published version is
   checksum-verified and skipped without rebuilding.
6. After a verified public APK exists, a separate job links its history row and
   Android download in README on current `main`. It uses the workflow token and
   a regular documentation commit, preserving concurrent edits and immutable
   release tags. Repeated runs do not create duplicate commits; retrying an older
   release never downgrades the latest download. The job also runs when an
   existing published APK was verified and the build was skipped.

Keep one history row per new version, initially marked `(unreleased)`, inside
the README's `release-history` markers. Keep the `android-download` markers in
place; their contents are maintained by publication. Publication validates these
regions before building. If only README publication fails, rerun the failed job
or dispatch the same tag: the published APK remains intact and need not rebuild.
The documentation commit uses `GITHUB_TOKEN`, so it does not trigger another
Actions push run. Branch protection is respected; a rejected write fails clearly
without changing protection or replacing the APK.

This runs for versioned merges, not every feature commit. PR checks use no
release secrets. A tag identifies source; a Release provides notes and downloads;
APK/checksum are assets. Actions artifacts are temporary hand-offs. Packages is
not needed for APK downloads. Public API URLs/client IDs are app configuration;
database and OAuth secrets stay on the server.

Rerun a failed publication. Alternatively, on `main`, run **Publish Android APK →
Run workflow** with an existing verified annotated tag. Never move a published
tag or replace its APK; publish a new version when the binary must change.
Keep `pubspec.yaml`, its increasing Android build number, and the server's
package/lockfile versions synchronized. Features are minor and fixes patch before
the explicit 1.0.0 maturity decision.

## Verification and icon generation

Run Flutter analysis/tests and Windows/Android release builds. In `server`, run
`npm run build` and `npm test`. Release safeguard tests run with
`python -m unittest discover -s scripts -p 'test_*.py'`. API tests use an isolated
replica set, including shared-instance limits, startup retry and oversized-import
rollback. Real Google login is additionally checked on Windows and Android.

Regenerate Android launcher PNGs/adaptive resources with Python/Pillow:
`python scripts/generate_android_icons.py`. They reuse
`assets/images/microplanner_logo.png`, matching Windows's existing ICO artwork,
with transparency and no added white background or decorative border. Android
may apply its launcher mask. Windows's icon remains unchanged.

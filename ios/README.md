# Ledger for iOS

A native SwiftUI client for a Ledger server. It looks like the web app (the
paper statement: Hanken Grotesk and Atkinson Hyperlegible, the same palette,
light and dark) and behaves like an iPhone app: navigation stacks, swipe to
approve or deny, native search, sheets, haptics, MapKit.

All data stays on your server. The app reads and writes through `/api/v1`, so
your existing history is there the moment you sign in, and the web app keeps
working alongside it.

## Requirements

- Xcode 26 or later, iOS 26 or later
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
  `project.yml` is the source; `Ledger.xcodeproj` is generated and not committed.
- A Ledger server running a build that includes `/api/v1` and `/auth/app`
  (1.0.0 onward). Its migrations run on boot.

## Run in the simulator

```bash
cd ios && xcodegen && open Ledger.xcodeproj
```

Pick an iPhone simulator and run. To try it against a local server, start the
web app with `DEV_MODE=true` (it signs every visitor in as the dev user) and
enter `http://localhost:5173` as the server.

## UI tests

`LedgerUITests` taps through the app in the simulator: income add/edit/remove;
a weekly charge created, paused, resumed, ended, started again and deleted; a
bucket created (only-me), topped up and archived; screens served from the
offline store with the network cut; Safe to Spend behind Face ID, refused
without a match and revealed with one. They run against the server the
simulator is signed in to (use a dev server), name everything "UITest …", and
clean up after themselves and after any run that was interrupted.

```bash
scripts/ui-tests.sh            # or: scripts/ui-tests.sh "iPhone 17 Pro"
```

The script enrols Face ID in the simulator and sends a matching face only
while the test that needs one runs. `--widget` also adds the Safe to Spend
widget to the simulator's home screen through SpringBoard.

To compare a screen with the web, `scripts/tour.sh <dir> <name> "-LedgerTab 1" 6`
saves pictures of it top to bottom (`TAP="label prefix"` taps a button first).

## Managing settings from the phone

Settings that change who's in charge or what reaches the ledger (roles and
approval rules, the AI model, bank connections, API tokens, deleting the
workspace) need the `admin` scope. Only the app's own sign-in grants it;
Settings → API on the web never can, so a token given to an assistant can't
mint a stronger one. A phone signed in before this build is asked to sign in
again the first time it opens one of those screens.

The PDF statement reader is the web's (`src/lib/domain/reconcile/parse-pdf.ts`),
bundled into `Ledger/Resources/statement-reader.js`. Rebuild it after changing
the parser: `scripts/statement-reader/build.sh`.

Making or reading an invite code and reading the security log need `admin` too,
and overturning a denial needs `approve`, like approving does.

## What stays on the phone

- The token is in the Keychain, readable only while the phone is unlocked and
  never backed up or moved to another phone.
- Every request goes through `Networking/Net.swift`: no response cache, no
  cookies, and redirects are followed only on the same server (or from http to
  https), so the token can't be sent anywhere else.
- What you last saw is kept for offline use, encrypted while the phone is locked,
  left out of backups and deleted on sign-out.
- The app switcher shows a blank page instead of the app.
- Signing out without a connection can't cancel the token on the server. The app
  says so, and where to revoke it.

## Widget and App Group

The widget and the app share an App Group (`group.<bundle id>`) for the server
address and the last figure, and a Keychain access group
(`<team prefix><bundle id>.shared`) for the token. With automatic signing,
`scripts/testflight.sh` registers both the first time it runs
(`-allowProvisioningUpdates`). If your bundle ID differs, both follow
`LEDGER_BUNDLE_ID`.

## Signing in

1. The app asks for your server's address and checks `/healthz`.
2. It opens `<server>/auth/app` in the system sign-in sheet, so Pocket ID and
   your passkeys work exactly as on the web.
3. You choose a workspace and confirm. The page hands the app a one-time code
   (two minutes, single use).
4. The app trades the code and its PKCE verifier for an API token with read,
   log, approve and admin scopes, and keeps it in the Keychain (this device only).

The token appears under **Settings → API** on the web as "Ledger for iOS · <device>"
and can be revoked there. Signing out in the app revokes it too, if the server can be reached.

## Push notifications

The server sends approval requests, decisions and the rest of its notifications
to the app over APNs, alongside web push and ntfy. On an approval request the
notification has **Approve** and **Deny…** buttons (Deny takes an optional
reason). Both need the phone unlocked first, so nobody can approve from a locked
screen.

Server setup, once:

1. developer.apple.com → Certificates, IDs & Profiles → **Keys** → new key with
   **Apple Push Notifications service (APNs)** enabled. Download the `.p8`
   (you only get one chance) and note its Key ID.
2. Set on the server: `APNS_KEY_ID`, `APNS_TEAM_ID`, and either `APNS_KEY_FILE`
   (a path, for example a Docker secret) or `APNS_KEY` (the contents; `\n` for
   newlines). `APNS_BUNDLE_ID` defaults to `sh.pvi.ledger`.

The app registers itself after sign-in. Debug builds use Apple's sandbox,
TestFlight builds use production, and the server sends each phone to the right
one. A phone only hears the notifications of the member it signed in as, and
stops when its token is revoked or it signs out. The web app's per-event
**Push** switch covers the iPhone too.

To try the buttons in the simulator without a key, push a payload by hand:

```bash
xcrun simctl push booted sh.pvi.ledger payload.json
```

## TestFlight

One-time setup:

1. `cp Config/Local.example.xcconfig Config/Local.xcconfig` and set your
   `DEVELOPMENT_TEAM` (developer.apple.com → Account → Membership details).
2. In App Store Connect, create an app with bundle ID `sh.pvi.ledger` (or set
   `LEDGER_BUNDLE_ID` in Local.xcconfig). The App Store name must be unique, so
   "Ledger" itself may be taken; the home-screen name stays "Ledger" either way.
3. Be signed in to that team in Xcode (Settings → Accounts). Signing is
   automatic: the first run registers the app and widget IDs, the App Group
   and the shared keychain group. On a machine with no Xcode account (CI),
   use an App Store Connect API key instead (Users and Access → Integrations,
   role App Manager) and export `ASC_KEY_ID`, `ASC_ISSUER_ID` and
   `ASC_KEY_PATH` before running the script.

Each build:

```bash
cd ios
scripts/testflight.sh
```

Internal testers (people on your developer team) can install it from the
TestFlight app as soon as processing finishes; no review is needed.

## Layout

```
Ledger/
  App/          entry point, session (who is signed in, where)
  Design/       palette, typography, shared components
  Model/        wire types for /api/v1, formatting
  Networking/   API client, Keychain, sign-in flow
  Features/     Ledger, Activity, Plan, Income, Purchase, NewPurchase, SignIn, Settings, Shared
  Resources/    fonts (SIL OFL), asset catalog
scripts/        icon and brand-mark generators, TestFlight upload
```

Known services (Netflix, Google One, Spotify…) show their own app icon in Plan,
the calendar and on requests, matched by name on the phone, so no logo service
learns what you pay for. The artwork belongs to its owners, so it is downloaded
on the Mac into a git-ignored catalog rather than committed. Before a build, from
the repo root:

```bash
bun ios/scripts/fetch-app-icons.ts
```

Apple throttles the lookups; if it says so, run it again later and it picks up
where it stopped. To add a service, add a line to `scripts/brands.txt`. Without
the artwork the app falls back to the glyphs `scripts/gen-brands.ts` bundles from
Simple Icons (CC0), then to the category's emoji.

Everything with weight in the app is rendered in Blender by `scripts/render/`, all in
one studio (`studio.py`: the same metal, walnut, gold and light), and kept in
`Resources/Objects.xcassets` (the widget's own coins are in `LedgerWidget/Widget.xcassets`).
Each set has its script: pails, coin stacks, Harmony (a magpie), the desk objects, and
one apiece for the Ledger, Activity, Plan, Settings and Reconcile screens. Paper, the
till's drums and the stamps' ink are drawn in SwiftUI, so they stay sharp at any size.

An object has to say something true: a pail's level, a stack's height, the tilt of the
scale, the sand in the hourglass. One that only decorates doesn't go in. To change one,
or after adding a colour to the picker (naming a set is much quicker than all of them):

```bash
uv venv --python 3.13 /tmp/render && uv pip install --python /tmp/render/bin/python bpy
ios/scripts/render/all.sh /tmp/render/bin/python            # or just: ... pails (see all.sh for the sets)
```

Plan, the calendar and Income are served by the web pages' own loads and form
actions (`src/lib/server/api/web-handlers.ts`), so their figures can't drift
from the web. Debug builds accept `-LedgerTab 2` (and `-LedgerPlan buckets` or
`-LedgerPlan charges` to scroll there, and `-LedgerSheet newRule|editRule|newBucket`) at launch to open straight onto a screen:

```bash
xcrun simctl launch <device> sh.pvi.ledger -LedgerTab 2 -LedgerPlan buckets
```

## Roadmap

- [x] Sign in, ledger with to-do sections, Safe to Spend, purchase detail, approve/deny, MapKit pin
- [x] Log a purchase or ask first: category, store, date, photo (camera or library), location pin
- [x] Push notifications over APNs, with Approve/Deny on the lock screen; "New purchase" home-screen quick action
- [x] Activity: Day/Week/Month/Year, swipe to step, ring and scrubbable bars (Swift Charts), by category/person/place with drill-through, budgets
- [x] Spending map on MapKit: bubbles sized by spend, re-clustered on zoom, tap for a sheet of purchases
- [x] Hold menus (preview, approve/deny, copy, share, "more like this"), haptics on every state change, tab and icon badge for requests waiting on you, full-screen photo viewer
- [x] Plan: recurring by cadence with the category ribbon and filter chips, pause/resume/end your own charges, ended charges with what they cost; buckets and allowances; the month calendar with a coming-up list (swipe to step months)
- [x] Income: monthly and one-off, by person; add, edit and remove your own entries
- [x] Create, edit, start again and delete recurring charges (schedule editor with weekdays, day of month, backfill); create, edit, pause, archive buckets and move money in or out; who can charge a bucket; owners set up and change allowances
- [x] Offline: every read is kept on the phone (encrypted when locked, wiped on sign-out); without the server the app shows what you last saw, says so, and reloads when the network returns
- [x] Face ID (or Touch ID, or the passcode) before Safe to Spend is shown, switched on in Settings; hidden again on leaving the app
- [x] Monthly statement from Activity (share as PDF); Harmony on every tab, and "Say it" on the new purchase form
- [x] Every setting the web has: members (roles, access, approval rules, invites), categories, notifications, Harmony (Safe to Spend display, features, the AI model), advanced, security log, API tokens, bank sync (connect, accounts, rules), appearance, help, deleting the workspace
- [x] Reconcile: import a CSV or PDF statement (a PDF is read on the phone by the web's own parser in JavaScriptCore; a scanned one can be read by the model with your say-so), match, check off, find, add or set aside lines, close a statement
- [x] Safe to Spend widget (home screen small and medium, lock screen): fetches the figure itself while the phone is unlocked, otherwise shows the app's last one and how old it is; masked when Face ID guards the figure

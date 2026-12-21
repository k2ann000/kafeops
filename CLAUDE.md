# KafeOps (working name)

Branch operations app for cafés. Replaces WhatsApp groups for shortage reports, waste, checklists.
Works next to the POS, never integrates with it (franchise POS is fixed by HQ).
Solo developer (Kaan). Goal: working product used daily in a pilot branch (Coffee dè Madrid, Antares, Ankara), then monthly per-branch subscription.

## Rules for Claude
- Keep scope tight. Build only what the current milestone lists. Propose, don't add, extra features.
- Simplest thing that works. No new packages, layers or abstractions without asking.
- Plan briefly before multi-file changes. Small, reviewable commits.
- Code, identifiers, commits, comments: English. UI text: Turkish. Chat with Kaan: Turkish.
- Never touch modules outside the task. Never break the core API contract silently.
- Ask when a decision is marked TBD below.
- Product name "KafeOps" is temporary: keep it in one config constant per app, never hardcode it.
- Speed over polish: ship the milestone, refactor later.

## Stack
- Backend: ASP.NET Core (.NET 10), EF Core, PostgreSQL (local dev via docker compose; hosting TBD)
- Online only. No offline mode.
- Mobile: Flutter (iOS + Android), state: Riverpod
- Push: Firebase Cloud Messaging
- Architecture: modular monolith. One deployable API, one Flutter app. No microservices.

## Builds and test server
- Test server: Render free plan (render.yaml), deployed automatically from `main` on GitHub. Push to `main` only when Kaan says so.
- Flutter 3.50.3. Build the app with `--dart-define=API_URL=https://branchops-api.onrender.com`.
  - Android: `flutter build apk --release --dart-define=...`, handed over as KafeOps-test-N.apk.
  - iOS: no Apple Developer account yet. On a Mac: Xcode, free Personal Team, `flutter run --release --dart-define=...` by cable; the install expires after 7 days.
  - Mac setup: Xcode 27.3 runs simulators on the iOS 27.3 runtime (`xcodebuild -downloadPlatform iOS`, about 9 GB). Flutter generates Podfile and Podfile.lock; they are not in the repo. If `pod install` says the specs repository is too out-of-date: `cd mobile/ios && pod install --repo-update`.
- iOS push: Firebase runs on iOS (ios/Runner/GoogleService-Info.plist). Pushes from the server do not reach iOS yet: see "iOS push: steps left" below.
  - The push entitlement (Runner.entitlements) is set for simulator builds only, because the free Personal Team cannot sign it for an iPhone.
  - Test on the simulator without Firebase: `xcrun simctl push booted com.kaanavdan.branchops payload.apns`. The payload needs `gcm.message_id` next to `aps`, or the open app ignores it.
- codemagic.yaml: cloud macOS builds, started by hand (personal account, 250 free minutes a month).

## iOS push: steps left
The app and the backend are ready (`FcmPushSender` already sends an APNs section; Android works). Only Apple and Firebase setup is missing. In order:
1. Merge the iOS push PR (branch `ios-push`) into `main`. Render redeploys; the backend needs no change.
2. Join the Apple Developer Program (paid, yearly) with the Apple ID that will own the app.
3. Apple Developer → Certificates, Identifiers & Profiles → Keys → new key with "Apple Push Notifications service (APNs)". Download the .p8 file (only possible once), keep it out of the repo, and note the Key ID and the Team ID.
4. Firebase Console, project `kafeops-436b2` → Project settings → Cloud Messaging → Apple app `com.kaanavdan.branchops` → APNs authentication key: upload the .p8 with the Key ID and Team ID. One key serves both development and production.
5. Xcode, `mobile/ios/Runner.xcworkspace` → Runner target → Signing & Capabilities: choose the paid team and add "Push Notifications". Then make `CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements` apply to every build: in project.pbxproj drop the `[sdk=iphonesimulator*]` condition in Debug, Release and Profile. Keep `aps-environment` at `development`; Xcode switches it to `production` when exporting for TestFlight or the App Store.
6. Test end to end on an iPhone (`flutter run --release --dart-define=...` by cable) and on the simulator: log in as Manager and allow notifications; from another phone, as Staff, report a product as Bitti → the iPhone gets the push. Approving or rejecting → the reporter gets one. Check foreground (in-app message) and background (banner). If nothing arrives, read the Render logs for FCM errors.
7. Update this file: the iOS lines above (free Personal Team, 7 days, simulator-only entitlement) and this section.

Later, ask first: with the paid account, pilot iPhones could get the app through TestFlight instead of cable installs (Codemagic can sign and upload with an App Store Connect API key).

## Repo layout
```
/backend
  src/Api              # endpoints, DI, auth setup
  src/Core             # tenancy, users, roles, catalog, suppliers, notifications
  src/Modules/Shortage # module 1
  src/Modules/Attendance # who worked on a day
  src/Modules/Waste    # what was thrown away
  tests/
/mobile
  lib/core             # auth, api client, tenant context, shared widgets
  lib/modules/shortage
  lib/modules/attendance
  lib/modules/waste
```
Each module: own folder, own EF configuration, registers itself via `AddXModule()`. Modules depend on Core, never on each other.

## Core domain
- Organization: café brand or owner business. Has many Branches.
- Branch: one physical café. All operational data is branch-scoped.
- User: person. Membership(User, Branch, Role) links them.
- Roles: Staff, Manager, Owner.
  - Manager = every Staff permission + approve/reject + staff management.
  - Owner = read-all, read-only in operations; approves managers.
- Multi-tenancy: every branch-scoped table has `BranchId`; EF global query filter from the authenticated membership. Never query without it.
  - Active branch: the app sends `X-Branch-Id`; the server validates it against the user's active membership on every request (DB check).
- Catalog, suppliers and join codes are managed by Owner and Manager.
- Product: name, category, unit (adet, paket, koli, kg, g, L, ml), active flag. Branch-level catalog, seeded from a template ("standard coffee shop").
- Supplier: name, type (HQ | External), WhatsApp phone (optional).
- Product source is per product: Product.DefaultSupplierId. (Some items come from HQ, some from local suppliers.)

## Auth
- Everyone: email + password. JWT access token + refresh token.
- Bootstrap: Owner registers → creates Organization + Branch → gets join codes.
- Join: user registers with a branch join code (+ requested role). Membership starts `Pending`.
  - Staff pending → approved by Manager. Manager pending → approved by Owner.
  - Pending users can log in but see only a "waiting for approval" screen.
- Manager has a staff list: pending/active members, approve, reject, remove.
- Removing a member revokes their access immediately (per-request membership check, not JWT expiry).
- Password reset via email (provider TBD).

## Module 1: Shortage (Eksik ürün)
Flow: Staff reports → Manager approves → added to order list → ordered → received.
- Report levels: `Low` (Azaldı) and `Out` (Bitti). Quantity is prefilled with 1, reporter may change it; optional note.
- Statuses: Reported → Approved → Ordered → Received | Rejected
- Manager approval is mandatory. Manager may edit quantity when approving; store both RequestedQty and ApprovedQty, plus ApprovedBy/At.
- Manager can report too; a manager's own report is auto-approved.
- Duplicate guard: if an open report exists for the product, show "zaten bildirildi (who, when)" instead of creating a new one.
  - Exception: reporting `Out` on an open `Low` report upgrades that report to `Out` and sends the push.
- Push: `Out` reports → managers immediately. Approve/reject → reporter.
- Order list: approved items grouped by supplier. "Kopyala" copies a ready text per supplier. (No WhatsApp button: decided against, 2026-12.)
- Received: manager marks, report closes.
- Owner view: open reports, history, monthly summary (most frequent shortages, avg hours to close).

UX target: staff report in ≤10 seconds. Home screen = big tiles of most-reported products, one tap + level.

### Out of scope (module 1)
Stock quantities, auto order suggestions, prices/costs, supplier or HQ integrations, multi-branch dashboard UI (data model supports it), offline mode.

## Module: Attendance (Çalışan listesi)
Simple record of who worked on a day. Not a schedule, no hours, not a basis for pay.
- Manager marks people for today or a past day; future days are refused. Owner reads.
- Shown per day, week (from Monday) and month, with the number of days each person worked.
- Members are tagged FullTime or PartTime (on Membership), set by whoever approves that role.
- People who left stay visible on the days they worked.

## Module 2: Waste (Zayi)
- Staff and Manager record product, quantity, reason and an optional note. No approval. Always dated now.
- The unit is picked per entry and starts with the one of the product. Units are never converted; each is added up separately.
- Reasons: Expired, Spoiled, Broken, Mistake, Unsold, Other.
- Report per day, week and month (Turkish time) for Manager and Owner: totals per unit and per product, search, filters by category and reason.
- Only the Manager can delete an entry made by mistake; there is no editing.
- No photo and no cost for now.

## Roadmap
1. Core + Shortage  ← current
2. Waste (Zayi)  ← built, without photo
3. Shift handover notes / announcements
4. Checklists (opening/closing/cleaning, photo), temperature & machine logs
Later / maybe: stock count, HQ comparison reports, training & recipes. Not planned: shift scheduling & payroll.

Setup (catalog, suppliers, join codes) is done inside the Flutter app. No web panel for now.

## Milestone 1 tasks
1. Backend skeleton: solution, Api/Core/Modules.Shortage, docker compose Postgres, EF migrations, health endpoint.
2. Auth: register, login, refresh, password reset stub; JWT.
3. Tenancy: Organization, Branch, Membership, join codes, BranchId query filter.
4. Membership approval + staff list endpoints.
5. Catalog: Product, Supplier, template seed, CRUD.
6. Shortage: report, duplicate guard, approve/reject, order list by supplier, mark ordered/received.
7. FCM push for Out reports and approval results.
8. Flutter: app shell, auth screens, pending screen, branch setup, catalog screens.
9. Flutter: staff 10-second report screen, manager approval + order list, owner summary.
10. Deploy to a test server; install on pilot devices.

## TBD (ask before deciding)
- Hosting for the pilot (until then: free test server on Render, Frankfurt, see render.yaml; later Kaan's own Linux server)
- Email provider for password reset

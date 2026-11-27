# FirebaseAdmin — Design

Date: 2026-11-27
Status: Draft, awaiting approval (reviewer check done)

## Intent

A personal admin console for Firebase, used on iPhone, on iPad, and on an Apple Silicon Mac (iPad app running on the Mac in "Designed for iPad" mode). The owner looks after many white-label client apps. Each app has its own Firebase project, spread across two Google accounts:

- Account 1 can see about 150 projects, mostly named like `northwind-notification-token`, plus a few shared projects.
- Account 2 can see 2 projects today.

The flow: **pick an account → pick a project → see Analytics, Performance and Crashes, and send Cloud Messaging pushes**, all from the app, without opening the Firebase console.

## Key constraint (agreed)

The Firebase iOS SDK *produces* analytics, crash and performance data and *receives* pushes. It can't read that data back, and it can't send messages. This app therefore uses Google's REST APIs with the user's own Google OAuth token, not the Firebase iOS SDK.

## Goals

1. Several Google accounts signed in at the same time, with one-tap switching.
2. A project list for the active account that copes with ~150 projects: search, favorites, recents.
3. Per project, four sections: **Analytics**, **Performance**, **Crashes**, **Messaging**.
4. Send FCM messages to a topic, a device token or a topic condition.
5. Runs on iPhone, on iPad, and on the Mac as an iPad app.
6. Tracks **the app's own** API usage and warns before that usage would cost money (added 2026-11-27 at the owner's request).

## Non-goals

- Cross-project dashboards or summaries across all 150 projects.
- Editing Firebase configuration (Remote Config, rules, app registration, etc.).
- Changing Crashlytics issue state (close/reopen), or Crashlytics notes. Read-only in v1.
- A backend server of any kind.
- A native Mac Catalyst build. Mac support is "Designed for iPad" only.
- Building the Firebase iOS SDK into this admin app for its own telemetry.
- App Store distribution. It's a personal tool, installed on the owner's devices from Xcode or TestFlight, and Google OAuth stays unverified.
- An in-app "Enable API" button (Service Usage API). Errors link to the Cloud console instead.

## Anti-goals (would count as failure even if it technically works)

- Sending a push to real users by accident. Sending must be deliberate and confirmed.
- Loading all ~150 projects' data up front. Nothing loads for a project until it's opened.
- Storing tokens anywhere other than the Keychain.
- Building a service account key or client secret into the app.

## Approaches considered

| | Crashes | Performance | Trade-off |
|---|---|---|---|
| **A (chosen)** | Crashlytics `v1alpha` API (the one the Firebase CLI uses) | BigQuery export | Crashes work on every project with no setup. The alpha API could change without notice. Performance needs BigQuery export turned on for each project. |
| B | BigQuery export | BigQuery export | Official and stable, but needs export turned on in every project, has no history from before it was turned on, has small query costs, and the app would have to group crashes itself. |
| C | Backend (Cloud Run) holding service accounts | — | Rejected: just another thing to host, and no benefit for a personal tool across two accounts. |

**The owner picked A.**

## Platform and tooling (builder's calls already made)

- SwiftUI, Swift 6 strict concurrency, `@Observable` models, async/await `URLSession`.
- Minimum deployment target: iOS/iPadOS 26.0. The owner's devices and simulators are on 26.x, and the Mac runs macOS 26.
- Targets: iPhone + iPad. "Designed for iPad" Mac availability enabled.
- **No third-party dependencies** if possible. OAuth uses `ASWebAuthenticationSession` with PKCE directly, not GoogleSignIn-iOS, because GoogleSignIn only keeps one current user and multi-account would mean working around it anyway.
- Charts: Swift Charts.
- **Sync across iPhone, iPad and Mac (owner decided: yes; paid Apple Developer account available).**
  - SwiftData backed by a CloudKit private database for favorites, recents, saved topics and the sent-message log. Because of CloudKit's rules, models have no `@Attribute(.unique)`, every property is optional or has a default, and every relationship is optional. Duplicates that come in from sync get removed in app code (e.g. favorites keyed by account email + project ID).
  - Google accounts sync through **iCloud Keychain** (`kSecAttrSynchronizable = true`). The refresh token and account profile sync, so signing in on one device signs in on all. Signing out removes the account everywhere. Access tokens never sync and stay in memory.
  - Capabilities: iCloud (CloudKit, container `iCloud.<bundle id>`), Keychain Sharing as needed, Background Modes → Remote notifications (for CloudKit push).
- Tests: Swift Testing. Run unit tests on the "iPhone 16e" simulator (iOS 26.2), per the owner's global instructions.

## Authentication and accounts

- One Google OAuth **iOS** client (created by the owner in a Google Cloud project of their choice). Redirect uses the reversed client ID scheme. No client secret.
- Scopes: `openid email profile`, `https://www.googleapis.com/auth/cloud-platform` (Firebase Management, Crashlytics, FCM, BigQuery), `https://www.googleapis.com/auth/analytics.readonly`.
- "Add account" runs the OAuth flow with `prompt=select_account consent` so Google always shows the account chooser and returns a refresh token.
- Per account, the Keychain stores the refresh token, plus email, name and avatar URL from the ID token. Access tokens are held in memory and refreshed on demand, or on a 401.
- An account switcher (avatar menu) sits in the sidebar toolbar: list of accounts, a check on the active one, "Add account", "Sign out of this account". The active account is remembered across launches.
- **OAuth consent screen: External, "In production", unverified** (builder's call). In "Testing" mode Google expires refresh tokens after 7 days for scopes like `cloud-platform`, which would sign both accounts out every week. In production but unverified, Google shows an "unverified app" warning once per sign-in (fine for one person) and tokens don't expire weekly. The 100-user cap for unverified apps doesn't matter here.
- **Which project gets billed** (builder's call): calls *do not* send `x-goog-user-project` by default, so quota and API enablement come from the **OAuth client's own Cloud project**. The owner turns each API on once there instead of in ~150 client projects. The exception is BigQuery: `jobs.query` runs in, and bills to, the *client* project in the URL, which is where the Performance export lives. The network layer must allow a quota-project override per API, so one API can be switched to `x-goog-user-project` if the spike shows it needs it.
- The OAuth client ID lives in a `Config.xcconfig` / Info.plist entry, not hard-coded in Swift, and the repo ships with a sample file.

## Navigation and layout

`NavigationSplitView`:

- **Sidebar:** account switcher, search field, then sections *Favorites*, *Recent*, *All projects*. A row shows the display name and project ID. Swipe or context menu to favorite. On iPhone this is the root list.
- **Detail:** the selected project, with four sections chosen by a segmented control/tab bar inside the detail view: Analytics · Performance · Crashes · Messaging. The last section used is remembered per project.
- Each section has an **app picker** when the project has more than one app. Crashlytics and Performance are per app (iOS or Android); Analytics can be "All streams" or one stream.
- Pull-to-refresh everywhere, with a date range picker (7 / 28 / 90 days) shared by Analytics, Performance and Crashes.

```
┌──────────────────────┬───────────────────────────────────────────┐
│ (●) account ▾    [+] │ Northwind Notification Token      [iOS app ▾]  │
│ 🔍 Search            │ [Analytics|Performance|Crashes|Messaging] │
│ ★ Favorites          │  Last 28 days ▾                           │
│   Northwind Notif. Token  │  ┌ Active users ┐┌ New users ┐┌ Sessions ┐ │
│   Contoso Notif. Token  │  └──────────────┘└───────────┘└──────────┘ │
│ Recent               │  ▁▂▃▅▇▆▅▃▂▃▅▇  daily active users        │
│ All projects (150)   │  Top events …                             │
└──────────────────────┴───────────────────────────────────────────┘
```

## Data sources per section

### Projects and apps — Firebase Management API (`firebase.googleapis.com/v1beta1`)
- `GET /projects` (paginated) → project list per account. Cached in memory, refreshed on pull-to-refresh and when the account changes.
- `GET /projects/{id}/iosApps`, `/androidApps` → app list (app ID, bundle ID/package, display name).
- `GET /projects/{id}/analyticsDetails` → the linked GA4 property ID and streams. If there's no link, Analytics shows "Analytics isn't linked for this project".

### Analytics — Google Analytics Data API (`analyticsdata.googleapis.com/v1beta`)
- `properties/{propertyId}:runReport` / `:batchRunReport`.
- Shown: KPI tiles (active users, new users, sessions, average engagement time, event count) with the change against the previous period; daily active users line chart; top events (name + count); breakdown by platform and by app version; top countries.
- Optional filter by stream (app).

### Crashes — Crashlytics API (`firebasecrashlytics.googleapis.com/v1alpha`)
Paths (taken from the installed Firebase CLI's `lib/crashlytics/*`):
- `GET /projects/{projectNumber}/apps/{appId}/reports/{reportName}`, with reportName in `topIssues`, `topVersions`, `topOperatingSystems`, `topAppleDevices`, `topAndroidDevices`, and filter query params for interval, version, OS, device and issue.
- `GET /projects/{projectNumber}/apps/{appId}/issues/{issueId}`.
- `GET /projects/{projectNumber}/apps/{appId}/events?filter...&page_size=N` → sample crash events, including the stack trace.

Shown: an issues list for the date range (title, subtitle, event count, users affected, fatal/non-fatal/ANR badge, first/last seen versions), plus top versions and devices. The issue detail shows the counts, affected versions, and the latest sample event's stack trace (monospaced, scrollable, copyable).

The exact response field names must be confirmed against live responses (see Risks).

### Performance — BigQuery (`bigquery.googleapis.com/bigquery/v2`)
- The Firebase Performance export dataset is `firebase_performance`, one table per app (e.g. `com_example_app_IOS`, `com_example_app_ANDROID`).
- Detection: `GET /projects/{id}/datasets/firebase_performance/tables`. If it's missing, show a setup card: "Performance data needs BigQuery export. Turn it on in Firebase console → Project settings → Integrations → BigQuery." The card includes a link to the console URL, and notes that data only starts from the day it's turned on.
- Queries go through `POST /projects/{id}/queries` (jobs.query) in the same project. Shown: app start time (p50/p90 trend), network requests grouped by URL pattern (count, p50/p90 response time, success rate), screen rendering (slow/frozen frame %), and custom traces (count, p50/p90 duration).
- Every query is limited to the selected date range on the partition column, to keep scanned bytes (cost) small.

### Messaging — FCM HTTP v1 (`fcm.googleapis.com/v1/projects/{id}/messages:send`)
- Compose form:
  - Target: **Topic** (with a list of topics saved for this project), **Device token**, or **Condition** (e.g. `'a' in topics && 'b' in topics`).
  - Notification: title, body, optional image URL.
  - Custom data: key/value rows.
  - iOS options (APNs): sound default on/off, badge number, content-available.
  - Android options: priority high/normal, channel ID.
- **Send safety:** a "Test (validate only)" button sends with `validate_only: true`. "Send" shows a confirmation sheet with project name, target and preview, and topic or condition sends need an extra explicit confirmation ("This goes to everyone subscribed to `<topic>`").
- The sent log (SwiftData, per project) stores the time, target, title/body and the returned message name, or the error.
- FCM can't list topics or subscriber counts, so saved topics are entered by the user.

## Cost and quota tracking (the app's own usage)

Scope (owner decided): only what *this app* spends. Not the project's whole Firebase bill, and not BigQuery usage from other tools.

What can cost money:
- Firebase Management, Crashlytics, FCM, Cloud Billing: free, rate-limited only.
- Analytics Data API: free, but each property has token quotas (daily and hourly).
- **BigQuery** (Performance tab): on-demand queries are free for the first **1 TiB per month per billing account**, then **$6.25 per TiB** (the US default; editable in Settings). Projects without billing run in the BigQuery sandbox. The sandbox can't charge, but stops queries at 1 TiB/month.

How it works:
- **Billing status per project:** Cloud Billing API `GET https://cloudbilling.googleapis.com/v1/projects/{projectId}/billingInfo` → `billingEnabled`, `billingAccountName`. Shown as "No billing (sandbox)", "Billing account `XXXXXX-…`" or "Unknown" (403). Unknown counts as billed, to be safe. Results are cached for the session.
- **Size check before every query:** every Performance query first runs as `dryRun: true` to get `totalBytesProcessed`. The billable estimate is `max(bytes, 10 MiB)` rounded up to the next MiB, which mirrors BigQuery on-demand billing.
- **Ledger:** after each real query, the app adds a usage entry (account key, month key, bytes billed, project ID, date) to SwiftData. Entries are append-only, so CloudKit sync between iPhone, iPad and Mac never conflicts: the monthly total is the sum of the entries. The ledger key is the billing account ID, or `sandbox:<projectId>` for projects without billing. The month runs on the US Pacific calendar, matching Google's billing month.
- **Thresholds:**
  - Usage after the query would be **≥ 80%** of the free 1 TiB → the Performance tab and the Usage screen show a warning banner.
  - Usage after the query would be **> 100%** on a billed account → a confirmation sheet shows the estimated cost of this query before it runs. Sandbox accounts are told the query will fail instead.
  - Every real query sets **`maximumBytesBilled`** (default **10 GB**, editable in Settings). If a size check comes back larger than the limit, the query doesn't run, and the tab explains why.
- **Analytics quota:** every `runReport` sends `returnPropertyQuota: true`. The latest `tokensPerDay` and `tokensPerHour` (consumed/remaining) for each property are kept in memory. If either has less than **20%** remaining, the Analytics tab warns.
- **Usage screen** (opened from a gauge button in the sidebar toolbar): this month's BigQuery bytes for each billing account, against 1 TiB, with % used and the estimated cost beyond the free tier; the billing status of each project the app has opened; and the last known Analytics quota for each property opened this session. Settings for the price per TiB and the per-query limit live here.
- Limitation, stated in the app: these totals only count this app's queries.

## Errors (shown in the section, never as a crash or a silent blank)
- `SERVICE_DISABLED` / API not enabled: the message names the API, with a link to enable it in the Cloud console for that project.
- 403 permission denied: "Your account `<email>` doesn't have access to `<feature>` on this project."
- 401 after a refresh attempt fails: mark the account "Needs sign-in" and offer to re-authenticate.
- Network/offline: an inline retry.

## Risks and the first task to de-risk them
Before building UI, a spike must prove with a real token from the owner's own OAuth client:
1. The Crashlytics `v1alpha` endpoints accept a token from the owner's OAuth client, with quota on the OAuth client's project (API enabled there). Fallback 1: send `x-goog-user-project` = target project. Fallback 2: if neither works, Crashes falls back to approach B (BigQuery) for that tab.
2. FCM send (`validate_only: true`) works with a user OAuth token on a project where the account is Owner/Editor, with quota on the OAuth client's project.
3. `analyticsDetails` returns a property ID for a typical `northwind-notification-token`-style project, and `runReport` works with quota on the OAuth client's project.
4. The refresh token survives past 7 days with the consent screen "In production" (checked a week after the spike; not blocking).

## Owner setup steps (to be documented in a README)
1. Create a Google Cloud project for the OAuth client (or reuse one). Set up the OAuth consent screen as External with the scopes above, then click **Publish app** ("In production"). Don't submit it for verification.
2. Create an OAuth client of type iOS with the app's bundle ID, and put the client ID into `Config.xcconfig`.
3. Turn these on once, in the OAuth client project: Firebase Management API, Google Analytics Data API, Firebase Crashlytics API, Firebase Cloud Messaging API, BigQuery API, Cloud Billing API.
4. In the Apple Developer account: the iCloud container `iCloud.<bundle id>`, with CloudKit enabled.
5. For each project where Performance matters: turn on BigQuery export for Performance Monitoring.

Both Google accounts can see the projects they can see because of their IAM roles. Sending FCM needs Owner/Editor (or `cloudmessaging.messages.create`), Crashlytics/Analytics need at least Viewer, and Performance needs BigQuery Data Viewer + Job User on the client project.

## Left to the builder
- Code structure, module boundaries, file layout, naming.
- Exact visual styling, icons, empty states (within Apple HIG, iOS 26 look).
- Which Analytics dimensions and metrics map to each tile, within the list above.
- Exact BigQuery SQL.
- Caching policy beyond "nothing loads until a project is opened".
- The app's bundle ID and display name (suggestion: "Firebase Admin").

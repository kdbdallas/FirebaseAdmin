# Firebase Admin

A SwiftUI app for iPhone and iPad (iOS 26+) for administering Firebase projects from your devices. It also runs on Apple Silicon Macs as "Designed for iPad". It talks directly to Google and Firebase REST APIs (Firebase Management, Google Analytics Data, Crashlytics, Cloud Messaging, Firebase Remote Config, BigQuery, Cloud Billing). It has no third-party dependencies.

## Screenshots

Sample data (launch a Debug build with `-PreviewData`).

| Projects | Performance | Crashes |
| --- | --- | --- |
| ![Project list](docs/screenshots/iphone-projects.png) | ![Performance](docs/screenshots/iphone-performance.png) | ![Crashes](docs/screenshots/iphone-crashes.png) |

<img src="docs/screenshots/ipad-landscape.png" alt="iPad split view" width="640">

<img src="docs/screenshots/iphone-usage.png" alt="Usage screen with BigQuery ledger" width="280">

## Drill-downs

- **Analytics:** tap an event, platform, app version or country to break it down by screen, version, platform or country, one at a time. Events also offer any event parameters registered as custom dimensions in Google Analytics.
- **Crashes:** filter the issue list by app version, device and OS version. Each filter row counts crashes under the other rows' selections.

## How cost tracking works

Performance reports run BigQuery queries against your Performance Monitoring export, so the app keeps its own ledger of the bytes those queries scan.

- Usage is counted per billing account, or per sandbox project when a project has no billing account.
- When a project's billing status can't be read (for example, no permission on the Cloud Billing API), its usage is shown as a "billing unknown" row and counted conservatively: that project is checked against every query recorded this month, and every billed account also counts the "billing unknown" usage.
- The month is the Pacific-time calendar month, which is when BigQuery's free tier resets.
- The free tier is 1 TiB of queries per month. The app warns at 80% of it, on the Performance tab and the Usage screen.
- Before a query that would take the month past the free tier on a billed project, the app asks you to confirm.
- A sandbox project (no billing) can't be billed, so the app stops running queries when the limit is reached.
- Every query is sent with a per-query maximum bytes billed, so a single query can't scan more than the cap.
- Analytics shows a quota warning when the remaining Google Analytics Data API quota drops below 20%.

## Apple setup

1. Copy `Config/Local.sample.xcconfig` to `Config/Local.xcconfig` (git-ignored).
2. Set `DEVELOPMENT_TEAM` to your Apple Developer Team ID and `BUNDLE_ID_PREFIX` to your reverse-DNS prefix. The bundle ID is `$(BUNDLE_ID_PREFIX).FirebaseAdmin`.
3. In your Apple Developer account, make sure the iCloud container `iCloud.<bundle id>` exists with CloudKit enabled. Automatic signing registers it on first build if your account allows.
4. Before the first TestFlight or App Store build, open the container in the CloudKit Console and deploy the schema to Production. Builds installed from Xcode use the Development environment and TestFlight/App Store builds use Production, so the two don't sync with each other.

Accounts sync between devices through iCloud Keychain. An account added on another device appears the next time the app becomes active (on a Mac, when you switch back to its window).

## Google setup

1. Create a Google Cloud project for the OAuth client (or reuse one). Set up the OAuth consent screen as External with the scopes the app uses, then click **Publish app** ("In production"). Don't submit it for verification. The scopes are:
   - `openid`, `email`, `profile`
   - `https://www.googleapis.com/auth/cloud-platform`
   - `https://www.googleapis.com/auth/analytics.readonly`
2. Create an OAuth client of type iOS with the app's bundle ID, and put the client ID into `GOOGLE_CLIENT_ID` in `Config/Local.xcconfig`.
3. Turn these on once, in the OAuth client project: Firebase Management API, Google Analytics Data API, Firebase Crashlytics API, Firebase Cloud Messaging API, Firebase Remote Config API, BigQuery API, Cloud Billing API.
4. For each project where Performance matters, turn on the BigQuery export: Firebase console, Project settings, Integrations, BigQuery. This works on the Spark plan through the BigQuery sandbox, so no billing account is required.

Also set `GOOGLE_REVERSED_CLIENT_ID` to the client ID with its parts reversed. For example, `123-abc.apps.googleusercontent.com` becomes `com.googleusercontent.apps.123-abc`.

### IAM roles

You can sign in with any number of Google accounts. Each account sees the projects its IAM roles allow. Sending FCM needs Owner/Editor (or `cloudmessaging.messages.create`), Crashlytics/Analytics need at least Viewer, and Performance needs BigQuery Data Viewer + Job User on the client project. Remote Config needs Viewer to read and Remote Config Admin (or Editor) to publish.

## Build and test

The generated `FirebaseAdmin.xcodeproj` is committed, so the project opens without XcodeGen. To regenerate it after editing `project.yml`:

```
xcodegen generate
```

Run the unit tests:

```
xcodebuild test -project FirebaseAdmin.xcodeproj -scheme FirebaseAdmin \
  -destination 'platform=iOS Simulator,name=iPhone 16e' | xcbeautify
```

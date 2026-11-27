# Firebase Admin

A SwiftUI app for iPhone and iPad (iOS 26+) for administering Firebase projects from your devices. It talks directly to Google and Firebase REST APIs (Firebase Management, Google Analytics Data, Crashlytics, Cloud Messaging, BigQuery, Cloud Billing). It has no third-party dependencies.

## Apple setup

1. Copy `Config/Local.sample.xcconfig` to `Config/Local.xcconfig` (git-ignored).
2. Set `DEVELOPMENT_TEAM` to your Apple Developer Team ID and `BUNDLE_ID_PREFIX` to your reverse-DNS prefix. The bundle ID is `$(BUNDLE_ID_PREFIX).FirebaseAdmin`.
3. In your Apple Developer account, make sure the iCloud container `iCloud.<bundle id>` exists with CloudKit enabled. Automatic signing registers it on first build if your account allows.

## Google setup

1. Create a Google Cloud project for the OAuth client (or reuse one). Set up the OAuth consent screen as External with the scopes the app uses, then click **Publish app** ("In production"). Don't submit it for verification.
2. Create an OAuth client of type iOS with the app's bundle ID, and put the client ID into `GOOGLE_CLIENT_ID` in `Config/Local.xcconfig`.
3. Turn these on once, in the OAuth client project: Firebase Management API, Google Analytics Data API, Firebase Crashlytics API, Firebase Cloud Messaging API, BigQuery API, Cloud Billing API.
4. In the Apple Developer account: the iCloud container `iCloud.<bundle id>`, with CloudKit enabled.
5. For each project where Performance matters: turn on BigQuery export for Performance Monitoring.

Set `GOOGLE_REVERSED_CLIENT_ID` to the client ID with its parts reversed. For example, `123-abc.apps.googleusercontent.com` becomes `com.googleusercontent.apps.123-abc`.

### IAM roles

Both Google accounts can see the projects they can see because of their IAM roles. Sending FCM needs Owner/Editor (or `cloudmessaging.messages.create`), Crashlytics/Analytics need at least Viewer, and Performance needs BigQuery Data Viewer + Job User on the client project.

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

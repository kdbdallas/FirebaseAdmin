import Foundation
import Testing
@testable import FirebaseAdmin

@Suite struct ErrorPresentationTests {
    @Test func serviceDisabled() {
        let p = ErrorPresentation(.serviceDisabled(service: "bigquery.googleapis.com", activationURL: URL(string: "https://e")), accountEmail: "a@b.co")
        #expect(p.title == "BigQuery API isn't turned on")
        #expect(p.actionTitle == "Turn on in Cloud Console")
        #expect(p.actionURL == URL(string: "https://e"))
    }

    @Test(arguments: [
        ("analyticsdata.googleapis.com", "Google Analytics Data API"),
        ("firebasecrashlytics.googleapis.com", "Firebase Crashlytics API"),
        ("fcm.googleapis.com", "Firebase Cloud Messaging API"),
        ("bigquery.googleapis.com", "BigQuery API"),
        ("firebase.googleapis.com", "Firebase Management API"),
        ("cloudbilling.googleapis.com", "Cloud Billing API"),
    ])
    func serviceNamesMapFromHosts(host: String, name: String) {
        let p = ErrorPresentation(.serviceDisabled(service: host, activationURL: nil), accountEmail: "a@b.co")
        #expect(p.title == "\(name) isn't turned on")
    }

    @Test func serviceDisabledWithoutURLFallsBackToAPILibrary() {
        let p = ErrorPresentation(.serviceDisabled(service: "fcm.googleapis.com", activationURL: nil), accountEmail: "a@b.co")
        #expect(p.actionTitle == "Turn on in Cloud Console")
        #expect(p.actionURL == URL(string: "https://console.cloud.google.com/apis/library/fcm.googleapis.com"))
    }

    @Test func unknownServiceUsesItsHostName() {
        let p = ErrorPresentation(.serviceDisabled(service: "example.googleapis.com", activationURL: nil), accountEmail: "a@b.co")
        #expect(p.title == "example.googleapis.com isn't turned on")
    }

    @Test func permissionDenied() {
        #expect(ErrorPresentation(.permissionDenied("x"), accountEmail: "a@b.co").message == "Your account a@b.co doesn't have access to this on this project.")
    }

    @Test(arguments: ["Analytics", "Performance", "Crashes", "Messaging"])
    func permissionDeniedNamesTheFeature(feature: String) {
        let p = ErrorPresentation(.permissionDenied("x"), accountEmail: "tester", feature: feature)
        #expect(p.message == "Your account tester doesn't have access to \(feature) on this project.")
        #expect(p.detail == "x")
    }

    @Test func analyticsPropertyAccessPointsToGoogleAnalytics() {
        let p = ErrorPresentation(.analyticsPropertyAccess(propertyID: "123", message: "x"), accountEmail: "a@b.co", feature: "Analytics")
        #expect(p.title == "No access in Google Analytics")
        #expect(p.message == "Firebase shows Analytics through your Firebase role, but this app reads it from Google Analytics, where a@b.co doesn't have access to property 123. Ask an admin of that property to add you as a Viewer under Admin > Property access management.")
        #expect(p.actionTitle == "Open Google Analytics")
        #expect(p.actionURL == URL(string: "https://analytics.google.com/analytics/web/"))
        #expect(p.detail == "x")
    }

    @Test func missingScopeAsksToSignInAgain() {
        let p = ErrorPresentation(.missingScope("x"), accountEmail: "a@b.co", feature: "Analytics")
        #expect(p.title == "Permission not given at sign-in")
        #expect(p.message == "When a@b.co signed in, this app wasn't allowed to read Analytics. Sign in again and tick every box Google shows.")
        #expect(p.actionTitle == "Sign in again")
        #expect(p.actionURL == nil)
        #expect(p.detail == "x")
        #expect(GoogleAPIError.missingScope("x").needsSignIn)
        #expect(GoogleAPIError.unauthenticated.needsSignIn)
        #expect(!GoogleAPIError.permissionDenied("x").needsSignIn)
    }

    @Test func unauthenticated() {
        let p = ErrorPresentation(.unauthenticated, accountEmail: "a@b.co")
        #expect(p.actionTitle == "Sign in again")
        #expect(p.actionURL == nil)
    }

    @Test func networkKeepsTheRawDetail() {
        let p = ErrorPresentation(.network("offline"), accountEmail: "a@b.co")
        #expect(p.actionTitle == nil)
        #expect(p.detail == "offline")
    }

    @Test func googleMessagesAreShown() {
        #expect(ErrorPresentation(.notFound("Project gone"), accountEmail: "a@b.co").message == "Project gone")
        #expect(ErrorPresentation(.server(status: 503, message: "Backend down"), accountEmail: "a@b.co").message == "Backend down")
    }

    @Test func conflictCopy() {
        let p = ErrorPresentation(.conflict("x"), accountEmail: "a@b.c")
        #expect(p.title == "Changed elsewhere")
        #expect(p.message == "Someone changed this since you loaded it. Reload and try again.")
        #expect(p.detail == "x")
    }

    @Test func remoteConfigServiceName() {
        #expect(ErrorPresentation.serviceName(for: "firebaseremoteconfig.googleapis.com") == "Firebase Remote Config API")
    }
}

import Foundation
import OSLog

struct BillingService: Sendable {
    let client: GoogleAPIClient

    private struct BillingInfo: Decodable {
        var billingAccountName: String?
        var billingEnabled: Bool?
    }

    /// Never throws: any failure maps to `.unknown` so callers fail safe.
    func status(projectID: String) async -> BillingStatus {
        let request = APIRequest(
            api: .cloudBilling,
            url: URL(string: "https://cloudbilling.googleapis.com/v1/projects/\(projectID)/billingInfo")!,
            targetProjectID: projectID)
        do {
            let info = try await client.decode(request, as: BillingInfo.self)
            let prefix = "billingAccounts/"
            guard info.billingEnabled == true,
                  let name = info.billingAccountName, name.hasPrefix(prefix), name.count > prefix.count
            else { return info.billingEnabled == false ? .noBilling : .unknown }
            return .billed(accountID: String(name.dropFirst(prefix.count)))
        } catch is CancellationError {
            return .unknown
        } catch {
            Logger(subsystem: "FirebaseAdmin", category: "Billing")
                .notice("Billing lookup failed for \(projectID, privacy: .public): \(String(describing: error), privacy: .public)")
            return .unknown
        }
    }
}

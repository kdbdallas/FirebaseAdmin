import Foundation

enum ProjectSearch {
    static func filter(_ projects: [FirebaseProject], query: String) -> [FirebaseProject] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = q.isEmpty ? projects : projects.filter {
            $0.displayName.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || $0.id.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return matches.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }
}

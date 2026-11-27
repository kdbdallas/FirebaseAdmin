import Foundation

private final class BundleToken {}

enum Fixture {
    static func data(_ name: String) -> Data {
        let bundle = Bundle(for: BundleToken.self)
        guard let url = bundle.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            fatalError("Missing fixture \(name).json in test bundle")
        }
        return data
    }
}

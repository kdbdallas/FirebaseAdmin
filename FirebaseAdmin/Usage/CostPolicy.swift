import Foundation

/// BigQuery on-demand pricing and the limits the app applies to its own queries.
struct CostPolicy: Sendable, Equatable {
    /// Free on-demand query bytes per billing account per month (1 TiB).
    var freeTierBytes: Int64 = 1_099_511_627_776
    /// US on-demand price; editable in Usage settings.
    var pricePerTiB: Decimal = 6.25
    /// Sent as `maximumBytesBilled` on every real query; editable in Usage settings.
    var maxBytesBilledPerQuery: Int64 = 10_000_000_000
    /// Share of the free tier at which the Performance tab starts warning.
    var warnFraction: Double = 0.8
}

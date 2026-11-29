import Foundation
import OSLog

/// Encodes the JSON blobs that models keep in a `Data` property (a 1RM table, a ride result, the
/// plan rows). A value JSON can't hold (NaN or an infinite number) makes the encoder throw; the
/// property then keeps what it had, and the failure is logged, instead of the setter storing nil
/// and so erasing the stored value without a trace.
nonisolated enum StoredJSON {
    /// `value` as JSON, or `current` when it can't be encoded.
    static func encode<Value: Encodable>(
        _ value: Value, keeping current: Data?, property: String = #function
    ) -> Data? {
        do {
            return try JSONEncoder().encode(value)
        } catch {
            let detail = error.localizedDescription
            Logger.persistence.error(
                "Encoding \(property, privacy: .public) failed, the stored value is kept: \(detail)"
            )
            return current
        }
    }
}

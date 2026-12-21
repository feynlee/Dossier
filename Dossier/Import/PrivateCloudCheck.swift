import Foundation

extension DocumentExtractor {
    /// `privateCloudStatus` away from the main actor. The answer comes from the system, so nothing on screen
    /// waits for it.
    @concurrent
    static func checkPrivateCloud() async -> String? { privateCloudStatus() }
}

// `Logger`, writing to nowhere. See LocalAuthentication.swift.

public struct LogMessage: ExpressibleByStringInterpolation, Sendable {
    public enum Privacy: Sendable { case `public`, `private`, auto }
    public struct StringInterpolation: StringInterpolationProtocol {
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) {}
        public mutating func appendInterpolation<T>(_ value: T, privacy: Privacy = .auto) {}
    }
    public init(stringLiteral value: String) {}
    public init(stringInterpolation: StringInterpolation) {}
}
public struct Logger: Sendable {
    public init(subsystem: String, category: String) {}
    public func error(_ message: LogMessage) {}
    public func info(_ message: LogMessage) {}
    public func debug(_ message: LogMessage) {}
    public func notice(_ message: LogMessage) {}
}

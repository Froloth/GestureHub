import Foundation

/// The single error type of this package. `message` is written for the person using the inspector.
public struct ViewInspectorError: Error, LocalizedError, CustomStringConvertible, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
    public var description: String { message }
}

func require(_ condition: Bool, _ reason: String) throws {
    if !condition { throw ViewInspectorError(reason) }
}

extension NSNumber {
    var isJSONBool: Bool { CFGetTypeID(self) == CFBooleanGetTypeID() }
    var isJSONFloat: Bool { ["f", "d"].contains(String(cString: objCType)) }
}

extension Dictionary where Key == String, Value == Any {
    func val<T>(_ key: String) -> T? { self[key] as? T }
    func isOptionalString(_ key: String) -> Bool { self[key] is String || self[key] is NSNull }
    func jsonUUID(_ key: String) -> UUID? { (self[key] as? String).flatMap(UUID.init(uuidString:)) }
}

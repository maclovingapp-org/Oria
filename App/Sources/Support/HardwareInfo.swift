import Foundation

/// Basic hardware facts for diagnostics and model recommendations.
enum HardwareInfo {
    static let chipName: String = sysctlString("machdep.cpu.brand_string") ?? "Unknown"

    static var modelIdentifier: String {
        sysctlString("hw.model") ?? "Unknown"
    }

    /// Oria is built for arm64 only.
    static let architecture = "arm64 (Apple Silicon)"

    static var physicalMemory: Int64 {
        Int64(ProcessInfo.processInfo.physicalMemory)
    }

    static var osVersion: String {
        ProcessInfo.processInfo.operatingSystemVersionString
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}

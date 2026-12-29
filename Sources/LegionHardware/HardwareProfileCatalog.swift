import Foundation

public struct HardwareProfileDefinition: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let generation: String
    public let cpuPlatform: String
    public let machineTypes: [String]
    public let biosFamilies: [String]
    public let iteKeyboardPIDs: [String]
    public let supportsCustomMode: Bool
    public let defaultSustainedMin: Int
    public let defaultSustainedMax: Int
    public let defaultBoostMin: Int
    public let defaultBoostMax: Int
    public let notes: String

    public var defaultSustainedRange: PowerLimitRange {
        PowerLimitRange(min: defaultSustainedMin, max: defaultSustainedMax, step: 1)
    }

    public var defaultBoostRange: PowerLimitRange {
        PowerLimitRange(min: defaultBoostMin, max: defaultBoostMax, step: 1)
    }

    public static let generic = HardwareProfileDefinition(
        id: "generic-legion",
        name: "Lenovo Legion (Generic)",
        generation: "Any",
        cpuPlatform: "any",
        machineTypes: [],
        biosFamilies: [],
        iteKeyboardPIDs: ["0xC102", "0xC955", "0xC963", "0xC965", "0xC973", "0xC975", "0xC983", "0xC984", "0xC985", "0xC993", "0xC994", "0xC995"],
        supportsCustomMode: false,
        defaultSustainedMin: 15,
        defaultSustainedMax: 85,
        defaultBoostMin: 25,
        defaultBoostMax: 95,
        notes: "Universal fallback profile."
    )
}

public final class HardwareProfileCatalog: @unchecked Sendable {
    public static let shared = HardwareProfileCatalog()

    public let profiles: [HardwareProfileDefinition]
    public let allSupportedITEProductIDs: Set<Int>

    private init() {
        var loaded: [HardwareProfileDefinition] = []
        if let dirURL = Bundle.main.resourceURL?.appendingPathComponent("HardwareProfiles", isDirectory: true),
           let items = try? FileManager.default.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil) {
            let decoder = JSONDecoder()
            for url in items where url.pathExtension.lowercased() == "json" {
                if let data = try? Data(contentsOf: url),
                   let def = try? decoder.decode(HardwareProfileDefinition.self, from: data) {
                    loaded.append(def)
                }
            }
        }
        if loaded.isEmpty {
            loaded = [.generic]
        }
        self.profiles = loaded.sorted { $0.id < $1.id }

        var pids: Set<Int> = [0xC102, 0xC955, 0xC963, 0xC965, 0xC973, 0xC975, 0xC983, 0xC984, 0xC985, 0xC993, 0xC994, 0xC995]
        for profile in loaded {
            for raw in profile.iteKeyboardPIDs {
                let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "0x", with: "")
                    .replacingOccurrences(of: "0X", with: "")
                if let val = Int(cleaned, radix: 16), val > 0 {
                    pids.insert(val)
                }
            }
        }
        self.allSupportedITEProductIDs = pids
    }

    public func match(machineType: String?, biosFamily: String?) -> HardwareProfileDefinition {
        let mt = machineType?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        let bf = biosFamily?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""

        if !mt.isEmpty {
            if let exact = profiles.first(where: { $0.machineTypes.contains(where: { $0.uppercased() == mt }) }) {
                return exact
            }
        }
        if !bf.isEmpty {
            if let byBIOS = profiles.first(where: { $0.biosFamilies.contains(where: { bf.hasPrefix($0.uppercased()) }) }) {
                return byBIOS
            }
        }
        return profiles.first(where: { $0.id == "generic-legion" }) ?? .generic
    }
}

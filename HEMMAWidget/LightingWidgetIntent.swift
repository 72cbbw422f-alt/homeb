import AppIntents
import Foundation
import HomeKit
import WidgetKit

enum LightingStatusStore {
    static let suiteName = "group.se.hemma.shared"
    static func key(kind: String, name: String) -> String { "\(kind):\(name)" }

    private static let snapshotKey = "widgetLightingStates"

    static func save(_ value: Bool, kind: String, name: String) {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        let statusKey = key(kind: kind, name: name)
        defaults.set(value, forKey: statusKey)
        var snapshot = defaults.dictionary(forKey: snapshotKey) as? [String: Bool] ?? [:]
        snapshot[statusKey] = value
        defaults.set(snapshot, forKey: snapshotKey)
    }

    static func value(kind: String, name: String) -> Bool? {
        UserDefaults(suiteName: suiteName)?.object(forKey: key(kind: kind, name: name)) as? Bool
    }

    static func remove(kind: String, name: String) {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        let statusKey = key(kind: kind, name: name)
        defaults.removeObject(forKey: statusKey)
        var snapshot = defaults.dictionary(forKey: snapshotKey) as? [String: Bool] ?? [:]
        snapshot.removeValue(forKey: statusKey)
        defaults.set(snapshot, forKey: snapshotKey)
    }

    static func replaceSnapshot(_ snapshot: [String: Bool]) {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        defaults.set(snapshot, forKey: snapshotKey)
        for (key, value) in snapshot {
            defaults.set(value, forKey: key)
        }
    }

    static func snapshot() -> [String: Bool] {
        UserDefaults(suiteName: suiteName)?.dictionary(forKey: snapshotKey) as? [String: Bool] ?? [:]
    }
}

struct ToggleWidgetLightIntent: AppIntent {
    static var title: LocalizedStringResource = "Växla belysning"
    static var description = IntentDescription("Tänder eller släcker en lampa eller all belysning i ett rum.")
    static var openAppWhenRun = false

    @Parameter(title: "Typ") var kind: String
    @Parameter(title: "Namn") var name: String

    init() {
        kind = "device"
        name = ""
    }

    init(kind: String, name: String) {
        self.kind = kind
        self.name = name
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await WidgetHomeKitController.shared.toggle(kind: kind, name: name)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

@MainActor
private final class WidgetHomeKitController: NSObject, @preconcurrency HMHomeManagerDelegate {
    static let shared = WidgetHomeKitController()
    private let manager = HMHomeManager()
    private var isReady = false
    private var readyWaiters: [UUID: CheckedContinuation<Void, Error>] = [:]

    private override init() {
        super.init()
        manager.delegate = self
    }

    func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        isReady = true
        let waiters = readyWaiters.values
        readyWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    func toggle(kind: String, name: String) async throws {
        try await waitUntilReady()
        guard manager.authorizationStatus.contains(.authorized) else {
            throw WidgetLightingError.notAuthorized
        }
        guard kind == "device" || kind == "room" else {
            throw WidgetLightingError.notFound(name)
        }

        let homes = manager.homes
        let allAccessories = homes.flatMap(\.accessories)
        let allRooms = homes.flatMap(\.rooms)
        let lightAccessories = allAccessories.filter {
            $0.services.contains { $0.serviceType == HMServiceTypeLightbulb }
        }

        // The widget stores snapshots by display name. Only publish names that
        // identify exactly one HomeKit object across all configured homes.
        for accessory in lightAccessories {
            let matches = lightAccessories.filter {
                $0.name.localizedCaseInsensitiveCompare(accessory.name) == .orderedSame
            }
            guard matches.count == 1 else {
                LightingStatusStore.remove(kind: "device", name: accessory.name)
                continue
            }
            if accessory.isReachable, let state = powerCharacteristic(for: accessory)?.value as? Bool {
                LightingStatusStore.save(state, kind: "device", name: accessory.name)
            } else {
                LightingStatusStore.remove(kind: "device", name: accessory.name)
            }
        }

        for room in allRooms {
            let matches = allRooms.filter {
                $0.name.localizedCaseInsensitiveCompare(room.name) == .orderedSame
            }
            guard matches.count == 1 else {
                LightingStatusStore.remove(kind: "room", name: room.name)
                continue
            }
            let lights = room.accessories.filter {
                $0.services.contains { $0.serviceType == HMServiceTypeLightbulb }
            }
            let states = lights.compactMap { powerCharacteristic(for: $0)?.value as? Bool }
            if !lights.isEmpty && lights.allSatisfy(\.isReachable) && states.count == lights.count {
                LightingStatusStore.save(states.allSatisfy { $0 }, kind: "room", name: room.name)
            } else {
                LightingStatusStore.remove(kind: "room", name: room.name)
            }
        }

        if kind == "device" {
            let matches = lightAccessories.filter {
                $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
            }
            guard matches.count == 1, let accessory = matches.first else {
                if matches.isEmpty { throw WidgetLightingError.notFound(name) }
                throw WidgetLightingError.ambiguous(name)
            }
            let newState = try await toggle(accessory)
            // Persist the confirmed target only after HomeKit acknowledges the write.
            LightingStatusStore.save(newState, kind: "device", name: accessory.name)
            return
        }

        guard kind == "room" else { throw WidgetLightingError.notFound(name) }
        let roomMatches = allRooms.filter {
            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
        guard roomMatches.count == 1, let room = roomMatches.first else {
            if roomMatches.isEmpty { throw WidgetLightingError.notFound(name) }
            throw WidgetLightingError.ambiguous(name)
        }

        let lights = room.accessories.filter {
            $0.services.contains { $0.serviceType == HMServiceTypeLightbulb }
        }
        guard !lights.isEmpty else { throw WidgetLightingError.noLights(name) }
        guard lights.allSatisfy(\.isReachable) else {
            throw WidgetLightingError.unavailable(room.name)
        }
        let currentStates = lights.compactMap { powerCharacteristic(for: $0)?.value as? Bool }
        guard currentStates.count == lights.count else {
            throw WidgetLightingError.unavailable(room.name)
        }

        let turnOn = !currentStates.allSatisfy { $0 }
        // Invalidate the room snapshot before a multi-device operation. If one
        // write fails, the widget must not keep showing an old or assumed state.
        LightingStatusStore.remove(kind: "room", name: room.name)
        for light in lights {
            try await write(turnOn, to: light)

            // A room may contain a light whose name is duplicated elsewhere.
            // The room command is safe because the room itself was uniquely
            // resolved, but its name-based device cache must remain unambiguous.
            let matchingLights = lightAccessories.filter {
                $0.name.localizedCaseInsensitiveCompare(light.name) == .orderedSame
            }
            if matchingLights.count == 1 {
                LightingStatusStore.save(turnOn, kind: "device", name: light.name)
            } else {
                LightingStatusStore.remove(kind: "device", name: light.name)
            }
        }
        // Publish the room state only after every light acknowledged its write.
        LightingStatusStore.save(turnOn, kind: "room", name: room.name)
    }

    private func waitUntilReady() async throws {
        if isReady { return }

        let waiterID = UUID()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            readyWaiters[waiterID] = continuation

            // Do not leave a widget action waiting forever if HomeKit never
            // completes its initial home load. Remove before resuming so a
            // late delegate callback cannot resume it a second time.
            Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(nanoseconds: 15_000_000_000)
                } catch {
                    return
                }
                guard let continuation = self?.readyWaiters.removeValue(forKey: waiterID) else { return }
                continuation.resume(throwing: WidgetLightingError.timedOut)
            }
        }
    }

    private func toggle(_ accessory: HMAccessory) async throws -> Bool {
        guard accessory.isReachable, let characteristic = powerCharacteristic(for: accessory),
              let current = characteristic.value as? Bool else {
            throw WidgetLightingError.unavailable(accessory.name)
        }
        let target = !current
        try await write(target, to: accessory)
        return target
    }

    private func powerCharacteristic(for accessory: HMAccessory) -> HMCharacteristic? {
        accessory.services
            .filter { $0.serviceType == HMServiceTypeLightbulb }
            .flatMap(\.characteristics)
            .first { $0.characteristicType == HMCharacteristicTypePowerState }
    }

    private func write(_ value: Bool, to accessory: HMAccessory) async throws {
        guard accessory.isReachable, let characteristic = powerCharacteristic(for: accessory) else {
            throw WidgetLightingError.unavailable(accessory.name)
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            characteristic.writeValue(value) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }
}

private enum WidgetLightingError: LocalizedError {
    case notAuthorized
    case notFound(String)
    case ambiguous(String)
    case noLights(String)
    case unavailable(String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .notAuthorized: return "HomeBoard saknar behörighet till Apple Hem. Öppna appen och kontrollera HomeKit-åtkomsten."
        case .notFound(let name): return "Hittar ingen lampa eller inget rum med namnet \(name)."
        case .ambiguous(let name): return "Namnet \(name) finns på flera ställen i Apple Hem. Genvägen är avstängd för att undvika att styra fel enhet."
        case .noLights(let name): return "Det finns inga lampor i rummet \(name)."
        case .unavailable(let name): return "\(name) kan inte nås eller saknar strömbrytare."
        case .timedOut: return "Apple Hem svarade inte i tid. Försök igen."
        }
    }
}

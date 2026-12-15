import Combine
import Foundation
import HomeKit
import WidgetKit

@MainActor
final class HomeKitStore: NSObject, ObservableObject, @preconcurrency HMHomeManagerDelegate, HMAccessoryDelegate {
    @Published private(set) var homes: [HMHome] = []
    @Published private(set) var isAuthorized = false
    @Published private(set) var isLoading = true
    @Published private(set) var errorMessage: String?
    @Published private(set) var revision = 0
    @Published private(set) var pendingPowerAccessoryIDs: Set<UUID> = []
    @Published private(set) var pendingSceneIDs: Set<UUID> = []
    @Published private(set) var pendingTriggerIDs: Set<UUID> = []
    @Published private(set) var pendingCharacteristicIDs: Set<String> = []
    @Published private(set) var temperatureReadErrors: [UUID: String] = [:]
    @Published private(set) var temperatureNotificationErrors: [UUID: String] = [:]
    @Published private(set) var favoriteRoomIDs: Set<String> = UserDefaults.standard.stringArray(forKey: "hemma.favoriteRoomIDs").map(Set.init) ?? []

    private let manager = HMHomeManager()
    private var notificationEnabledCharacteristicIDs: Set<UUID> = []
    private var queuedCharacteristicWrites: [String: (value: NSNumber, characteristic: HMCharacteristic, accessory: HMAccessory, feature: String)] = [:]

    override init() {
        super.init()
        manager.delegate = self
    }

    func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        homes = manager.homes
        homes.flatMap(\.accessories).forEach { accessory in
            accessory.delegate = self
            enableLightingStatusUpdates(for: accessory)
            enableTemperatureStatusUpdates(for: accessory)
        }
        pruneDeletedFavoriteRooms()
        isAuthorized = manager.authorizationStatus.contains(.authorized)
        isLoading = false
        errorMessage = isAuthorized ? nil : "HomeBoard saknar behörighet till Apple Hem. Kontrollera appens integritetsinställningar."
        // HomeKit characteristic values may still be nil on the first delegate
        // callback. Read them before publishing widget status, otherwise the
        // widget starts with every light marked unknown until a manual refresh.
        requestFreshLightingStates()
        revision += 1
    }

    func homeManager(_ manager: HMHomeManager, didAdd home: HMHome) {
        refreshHomes(manager)
    }

    func homeManager(_ manager: HMHomeManager, didRemove home: HMHome) {
        refreshHomes(manager)
    }

    nonisolated func accessory(_ accessory: HMAccessory, service: HMService, didUpdateValueFor characteristic: HMCharacteristic) {
        let isPowerState = characteristic.characteristicType == HMCharacteristicTypePowerState
        Task { @MainActor [weak self] in
            guard let self else { return }
            if isPowerState { self.persistWidgetLightingStates() }
            self.revision += 1
        }
    }

    func accessory(_ accessory: HMAccessory, didUpdateReachability reachable: Bool) {
        // Reachability changes invalidate cached widget state just as much as
        // a missing characteristic value; never leave an old on/off value visible.
        persistWidgetLightingStates()
        revision += 1
    }

    private func refreshHomes(_ manager: HMHomeManager) {
        homes = manager.homes
        homes.flatMap(\.accessories).forEach { accessory in
            accessory.delegate = self
            enableLightingStatusUpdates(for: accessory)
            enableTemperatureStatusUpdates(for: accessory)
        }
        pruneDeletedFavoriteRooms()
        isAuthorized = manager.authorizationStatus.contains(.authorized)
        errorMessage = isAuthorized ? nil : "HomeBoard saknar behörighet till Apple Hem. Kontrollera appens integritetsinställningar."
        requestFreshLightingStates()
        revision += 1
    }

    /// Subscribe to HomeKit temperature changes and request an initial reading.
    private func enableTemperatureStatusUpdates(for accessory: HMAccessory) {
        let characteristics = accessory.services
            .flatMap(\.characteristics)
            .filter { $0.characteristicType == HMCharacteristicTypeCurrentTemperature }
        for characteristic in characteristics where characteristic.properties.contains(HMCharacteristicPropertyReadable) {
            enableNotifications(for: characteristic)
            readTemperatureValue(characteristic)
        }
    }

    /// Read a temperature only when HomeKit marks it readable, and retain the
    /// completion error so diagnostics can distinguish missing data from failed reads.
    private func readTemperatureValue(_ characteristic: HMCharacteristic) {
        let id = characteristic.uniqueIdentifier
        characteristic.readValue { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.temperatureReadErrors[id] = error.localizedDescription
                } else {
                    self.temperatureReadErrors.removeValue(forKey: id)
                }
                self.revision += 1
            }
        }
    }

    /// Subscribe to HomeKit On-characteristic changes so external automations
    /// can refresh the shared widget snapshot while the app is active.
    private func enableLightingStatusUpdates(for accessory: HMAccessory) {
        guard isLight(accessory) else { return }
        for characteristic in accessory.services
            .filter({ $0.serviceType == HMServiceTypeLightbulb })
            .flatMap({ $0.characteristics })
            where characteristic.characteristicType == HMCharacteristicTypePowerState {
            enableNotifications(for: characteristic)
        }
    }

    /// Register each HomeKit characteristic once per store lifetime. HomeKit
    /// refresh callbacks can arrive repeatedly; duplicate registrations add
    /// needless requests and can make refresh cycles noisier than necessary.
    private func enableNotifications(for characteristic: HMCharacteristic) {
        let id = characteristic.uniqueIdentifier
        guard notificationEnabledCharacteristicIDs.insert(id).inserted else { return }
        characteristic.enableNotification(true) { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.notificationEnabledCharacteristicIDs.remove(id)
                    if characteristic.characteristicType == HMCharacteristicTypeCurrentTemperature {
                        self.temperatureNotificationErrors[id] = error.localizedDescription
                    }
                } else if characteristic.characteristicType == HMCharacteristicTypeCurrentTemperature {
                    self.temperatureNotificationErrors.removeValue(forKey: id)
                }
                self.revision += 1
            }
        }
    }

    private func persistWidgetLightingStates() {
        let allAccessories = homes.flatMap(\.accessories).filter(isLight)
        let allRooms = homes.flatMap(\.rooms)

        // Build name counts once. Re-filtering the full HomeKit inventory for
        // every item made each widget refresh quadratic as the home grew.
        let accessoryNameCounts = Dictionary(
            grouping: allAccessories,
            by: { $0.name.folding(options: [.caseInsensitive], locale: .current) }
        ).mapValues(\.count)
        let roomNameCounts = Dictionary(
            grouping: allRooms,
            by: { $0.name.folding(options: [.caseInsensitive], locale: .current) }
        ).mapValues(\.count)

        // Widget cache keys use display names, so only publish a value when
        // that name identifies exactly one object across all HomeKit homes.
        for accessory in allAccessories {
            let nameKey = accessory.name.folding(options: [.caseInsensitive], locale: .current)
            guard accessoryNameCounts[nameKey] == 1 else {
                LightingStatusStore.remove(kind: "device", name: accessory.name)
                continue
            }

            // Never retain a stale state when HomeKit cannot confirm it.
            if accessory.isReachable, let state = powerState(for: accessory) {
                LightingStatusStore.save(state, kind: "device", name: accessory.name)
            } else {
                LightingStatusStore.remove(kind: "device", name: accessory.name)
            }
        }

        for room in allRooms {
            let nameKey = room.name.folding(options: [.caseInsensitive], locale: .current)
            guard roomNameCounts[nameKey] == 1 else {
                LightingStatusStore.remove(kind: "room", name: room.name)
                continue
            }

            let lights = room.accessories.filter(isLight)
            let states = lights.compactMap(powerState(for:))
            if !lights.isEmpty && lights.allSatisfy(\.isReachable) && states.count == lights.count {
                LightingStatusStore.save(states.allSatisfy { $0 }, kind: "room", name: room.name)
            } else {
                LightingStatusStore.remove(kind: "room", name: room.name)
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    var scenes: [(home: HMHome, actionSet: HMActionSet)] {
        homes.flatMap { home in
            home.actionSets
                .filter { $0.actionSetType == HMActionSetTypeUserDefined }
                .map { (home: home, actionSet: $0) }
        }
    }

    func isScenePending(_ actionSet: HMActionSet) -> Bool {
        pendingSceneIDs.contains(actionSet.uniqueIdentifier)
    }

    var automations: [(home: HMHome, trigger: HMTrigger)] {
        homes.flatMap { home in
            home.triggers.map { (home: home, trigger: $0) }
        }
        .sorted { $0.trigger.name.localizedCaseInsensitiveCompare($1.trigger.name) == .orderedAscending }
    }

    func isTriggerPending(_ trigger: HMTrigger) -> Bool {
        pendingTriggerIDs.contains(trigger.uniqueIdentifier)
    }

    func setTriggerEnabled(_ enabled: Bool, trigger: HMTrigger) {
        let id = trigger.uniqueIdentifier
        guard !pendingTriggerIDs.contains(id), trigger.isEnabled != enabled else { return }
        pendingTriggerIDs.insert(id)
        errorMessage = nil
        revision += 1

        let completion: (Error?) -> Void = { [weak self] error in
            Task { @MainActor in
                self?.pendingTriggerIDs.remove(id)
                if let error {
                    self?.errorMessage = "Kunde inte \(enabled ? "aktivera" : "inaktivera") automatiseringen \(trigger.name): \(error.localizedDescription)"
                }
                self?.revision += 1
            }
        }
        trigger.enable(enabled, completionHandler: completion)
    }

    func activate(_ actionSet: HMActionSet, in home: HMHome) {
        guard !isScenePending(actionSet) else { return }
        pendingSceneIDs.insert(actionSet.uniqueIdentifier)
        errorMessage = nil
        revision += 1

        home.executeActionSet(actionSet) { [weak self] error in
            Task { @MainActor in
                self?.pendingSceneIDs.remove(actionSet.uniqueIdentifier)
                if let error {
                    self?.errorMessage = "Kunde inte starta \(actionSet.name): \(error.localizedDescription)"
                }
                self?.revision += 1
            }
        }
    }

    func clearErrorMessage() {
        errorMessage = nil
        revision += 1
    }

    func reportWidgetError(_ message: String) {
        errorMessage = message
        revision += 1
    }

    func refresh() {
        // HomeKit keeps HMHomeManager synchronized automatically; refresh the
        // published snapshot from its current state instead of calling a
        // nonexistent reload API.
        isLoading = true
        homes = manager.homes
        homes.flatMap(\.accessories).forEach { accessory in
            accessory.delegate = self
            enableLightingStatusUpdates(for: accessory)
            enableTemperatureStatusUpdates(for: accessory)
        }
        isAuthorized = manager.authorizationStatus.contains(.authorized)
        isLoading = false
        errorMessage = isAuthorized ? nil : "HomeBoard saknar behörighet till Apple Hem. Kontrollera appens integritetsinställningar."
        requestFreshLightingStates()
        revision += 1
    }

    /// Ask HomeKit for fresh characteristic values instead of relying only on
    /// the cached values held by HMHomeManager after an external automation.
    func requestFreshLightingStates() {
        let characteristics = homes
            .flatMap { $0.accessories }
            .filter(isLight)
            .compactMap(powerCharacteristic(for:))
        let temperatureCharacteristics = homes
            .flatMap { $0.accessories }
            .flatMap { $0.services }
            .flatMap { $0.characteristics }
            .filter { $0.characteristicType == HMCharacteristicTypeCurrentTemperature }
        guard !characteristics.isEmpty || !temperatureCharacteristics.isEmpty else {
            persistWidgetLightingStates()
            return
        }

        let group = DispatchGroup()
        for characteristic in characteristics + temperatureCharacteristics {
            group.enter()
            characteristic.readValue { [weak self] error in
                if characteristic.characteristicType == HMCharacteristicTypeCurrentTemperature {
                    let id = characteristic.uniqueIdentifier
                    Task { @MainActor in
                        guard let self else { return }
                        if let error { self.temperatureReadErrors[id] = error.localizedDescription }
                        else { self.temperatureReadErrors.removeValue(forKey: id) }
                        self.revision += 1
                    }
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.persistWidgetLightingStates()
                self.revision += 1
            }
        }
    }

    private func pruneDeletedFavoriteRooms() {
        let existingRoomIDs = Set(homes.flatMap(\.rooms).map { $0.uniqueIdentifier.uuidString })
        let retainedIDs = favoriteRoomIDs.intersection(existingRoomIDs)
        let favoritesChanged = retainedIDs != favoriteRoomIDs
        if favoritesChanged {
            favoriteRoomIDs = retainedIDs
            UserDefaults.standard.set(Array(retainedIDs), forKey: "hemma.favoriteRoomIDs")
        }

        // Always refresh the widget copy, including after an app update where
        // favorites already existed and the retained ID set did not change.
        let favoriteNames = uniqueFavoriteRoomNames()
        UserDefaults(suiteName: "group.se.hemma.shared")?.set(favoriteNames, forKey: "favoriteRoomNames")
        if favoritesChanged {
            revision += 1
        }
    }

    func isFavorite(_ room: HMRoom) -> Bool {
        favoriteRoomIDs.contains(room.uniqueIdentifier.uuidString)
    }

    func toggleFavorite(_ room: HMRoom) {
        let id = room.uniqueIdentifier.uuidString
        if favoriteRoomIDs.contains(id) {
            favoriteRoomIDs.remove(id)
        } else {
            favoriteRoomIDs.insert(id)
        }
        UserDefaults.standard.set(Array(favoriteRoomIDs), forKey: "hemma.favoriteRoomIDs")
        UserDefaults(suiteName: "group.se.hemma.shared")?.set(uniqueFavoriteRoomNames(), forKey: "favoriteRoomNames")
        WidgetCenter.shared.reloadTimelines(ofKind: "HEMMALightingWidget")
        revision += 1
    }

    /// Widget shortcuts resolve rooms by display name, so publish only favorite
    /// names that are unique across every HomeKit room, not merely among favorites.
    private func uniqueFavoriteRoomNames() -> [String] {
        let allRooms = homes.flatMap(\.rooms)
        let nameCounts = Dictionary(
            grouping: allRooms,
            by: { $0.name.folding(options: [.caseInsensitive], locale: .current) }
        ).mapValues(\.count)

        return allRooms
            .filter { favoriteRoomIDs.contains($0.uniqueIdentifier.uuidString) }
            .filter {
                nameCounts[$0.name.folding(options: [.caseInsensitive], locale: .current)] == 1
            }
            .map(\.name)
    }

    func lightsAreOn(in room: HMRoom) -> Bool? {
        let lights = room.accessories.filter(isLight)
        guard !lights.isEmpty, lights.allSatisfy(\.isReachable) else { return nil }
        let states = lights.compactMap(powerState(for:))
        guard states.count == lights.count else { return nil }
        return states.allSatisfy { $0 }
    }

    func setLights(in room: HMRoom, isOn: Bool) {
        let roomLights = room.accessories.filter(isLight)
        let availableLights = roomLights.filter {
            $0.isReachable &&
            !isPowerCommandPending(for: $0) &&
            powerCharacteristic(for: $0) != nil
        }
        guard !availableLights.isEmpty else {
            errorMessage = "Inga tillgängliga lampor kan styras i det här rummet just nu."
            revision += 1
            return
        }
        availableLights.forEach { setPower(isOn, for: $0) }
        let skippedCount = roomLights.count - availableLights.count
        if skippedCount > 0 {
            errorMessage = "\(skippedCount) av \(roomLights.count) lampor kunde inte styras. Kontrollera att de är nåbara och inte redan håller på att ändras."
            revision += 1
        }
    }

    var favoriteRooms: [HMRoom] {
        homes.flatMap(visibleRooms(in:)).filter(isFavorite)
    }

    /// The Apple TV hub is named "Hemmabio" in this HomeKit setup, not a physical room.
    func visibleRooms(in home: HMHome) -> [HMRoom] {
        home.rooms.filter {
            let name = $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.localizedCaseInsensitiveCompare("Hemmabio") != .orderedSame &&
                   name.localizedCaseInsensitiveCompare("Matsal") != .orderedSame
        }
    }

    var roomCount: Int {
        homes.reduce(0) { $0 + visibleRooms(in: $1).count }
    }

    var lightAccessories: [HMAccessory] {
        homes.flatMap(\.accessories).filter(isLight)
    }

    /// Current indoor readings exposed by HomeKit accessories.
    /// Search every service: thermostats and other accessories may expose CurrentTemperature too.
    /// Ignore invalid values and prefer reachable accessories so one stale sensor cannot mask a live reading.
    var temperatureReadings: [(accessory: HMAccessory, roomName: String, celsius: Double)] {
        homes.flatMap(\.accessories).compactMap { accessory in
            // An accessory can expose more than one temperature characteristic.
            // Do not let an empty first characteristic hide a later valid reading.
            let readings = accessory.services
                .flatMap(\.characteristics)
                .filter { $0.characteristicType == HMCharacteristicTypeCurrentTemperature }
                .compactMap { characteristic -> Double? in
                    if let number = characteristic.value as? NSNumber {
                        return number.doubleValue
                    }
                    if let value = characteristic.value as? Double {
                        return value
                    }
                    return nil
                }
                .filter { $0.isFinite && (-50.0...100.0).contains($0) }

            guard let celsius = readings.first else { return nil }
            return (accessory, accessory.room?.name ?? "Hela hemmet", celsius)
        }
        .sorted {
            if $0.accessory.isReachable != $1.accessory.isReachable {
                return $0.accessory.isReachable
            }
            return $0.roomName.localizedCaseInsensitiveCompare($1.roomName) == .orderedAscending
        }
    }

    /// Full accessory/service inventory for diagnosing sensors that don't publish CurrentTemperature.
    var homeKitInventoryDiagnostics: [String] {
        homes.flatMap(\.accessories).flatMap { accessory in
            accessory.services.map { service in
                let characteristics = service.characteristics.map { characteristic in
                    let value = characteristic.value.map { String(describing: $0) } ?? "nil"
                    let readable = characteristic.properties.contains(HMCharacteristicPropertyReadable) ? "R" : "-"
                    let writable = characteristic.properties.contains(HMCharacteristicPropertyWritable) ? "W" : "-"
                    return "\(characteristic.localizedDescription)[\(characteristic.characteristicType)]{\(readable)\(writable)}=\(value)"
                }.joined(separator: ", ")
                return "\(accessory.name) · \(accessory.room?.name ?? "Inget rum") · \(service.name) [\(service.serviceType)] · \(accessory.isReachable ? "Nås" : "Ej nåbar") · \(characteristics)"
            }
        }
    }

    /// Diagnostic snapshot for HomeKit temperature discovery.
    /// This deliberately reports what HomeKit exposes instead of guessing why a reading is missing.
    var temperatureDiagnostics: [String] {
        homes.flatMap(\.accessories).flatMap { accessory in
            accessory.services.flatMap { service in
                service.characteristics
                    .filter { $0.characteristicType == HMCharacteristicTypeCurrentTemperature }
                    .map { characteristic in
                        let value = characteristic.value.map { String(describing: $0) } ?? "nil"
                        let unit = characteristic.metadata?.units ?? "okänd enhet"
                        let format = characteristic.metadata?.format ?? "okänt format"
                        let room = accessory.room?.name ?? "Inget rum"
                        let readable = characteristic.properties.contains(HMCharacteristicPropertyReadable) ? "Läsbar" : "Ej läsbar"
                        let notifications = characteristic.isNotificationEnabled ? "Notiser på" : "Notiser av"
                        let readError = temperatureReadErrors[characteristic.uniqueIdentifier].map { "Läsfel: \($0)" }
                        let notificationError = temperatureNotificationErrors[characteristic.uniqueIdentifier].map { "Notisfel: \($0)" }
                        let details = [readError, notificationError].compactMap { $0 }.joined(separator: " · ")
                        return "\(accessory.name) · \(room) · \(service.serviceType) · \(accessory.isReachable ? "Nås" : "Ej nåbar") · \(readable) · \(notifications) · \(value) \(unit) · \(format)" + (details.isEmpty ? "" : " · \(details)")
                    }
            }
        }
    }

    var homeHubName: String {
        homes.flatMap(\.accessories).first(where: { $0.name.localizedCaseInsensitiveCompare("Hemmabio") == .orderedSame })?.name ?? "Apple TV"
    }

    var homeHubStatus: String {
        guard let home = homes.first else { return "Inväntar hem" }
        switch home.homeHubState {
        case .connected: return "Ansluten"
        case .disconnected: return "Frånkopplad"
        case .notAvailable: return "Ingen hemhubb"
        @unknown default: return "Okänd status"
        }
    }

    func isLight(_ accessory: HMAccessory) -> Bool {
        accessory.services.contains { $0.serviceType == HMServiceTypeLightbulb }
    }

    func powerCharacteristic(for accessory: HMAccessory) -> HMCharacteristic? {
        characteristic(for: accessory, type: HMCharacteristicTypePowerState)
    }

    func brightnessCharacteristic(for accessory: HMAccessory) -> HMCharacteristic? {
        characteristic(for: accessory, type: HMCharacteristicTypeBrightness)
    }

    func colorTemperatureCharacteristic(for accessory: HMAccessory) -> HMCharacteristic? {
        characteristic(for: accessory, type: HMCharacteristicTypeColorTemperature)
    }

    func hueCharacteristic(for accessory: HMAccessory) -> HMCharacteristic? {
        characteristic(for: accessory, type: HMCharacteristicTypeHue)
    }

    func saturationCharacteristic(for accessory: HMAccessory) -> HMCharacteristic? {
        characteristic(for: accessory, type: HMCharacteristicTypeSaturation)
    }

    func colorTemperatureKelvin(for accessory: HMAccessory) -> Double? {
        guard let value = colorTemperatureCharacteristic(for: accessory)?.value as? NSNumber else { return nil }
        let mireds = value.doubleValue
        guard mireds > 0 else { return nil }
        return 1_000_000 / mireds
    }

    func hue(for accessory: HMAccessory) -> Double? {
        (hueCharacteristic(for: accessory)?.value as? NSNumber)?.doubleValue
    }

    func saturation(for accessory: HMAccessory) -> Double? {
        (saturationCharacteristic(for: accessory)?.value as? NSNumber)?.doubleValue
    }

    func setColorTemperature(kelvin: Double, for accessory: HMAccessory) {
        let mireds = Int((1_000_000 / min(max(kelvin, 2000), 6500)).rounded())
        write(NSNumber(value: mireds), to: colorTemperatureCharacteristic(for: accessory), accessory: accessory, feature: "färgtemperatur")
    }

    func setHue(_ value: Double, for accessory: HMAccessory) {
        write(NSNumber(value: min(max(value, 0), 360)), to: hueCharacteristic(for: accessory), accessory: accessory, feature: "färg")
    }

    func setSaturation(_ value: Double, for accessory: HMAccessory) {
        write(NSNumber(value: min(max(value, 0), 100)), to: saturationCharacteristic(for: accessory), accessory: accessory, feature: "färgmättnad")
    }

    func isCharacteristicPending(for accessory: HMAccessory, type: String) -> Bool {
        pendingCharacteristicIDs.contains("\(accessory.uniqueIdentifier.uuidString):\(type)")
    }

    private func write(_ value: NSNumber, to characteristic: HMCharacteristic?, accessory: HMAccessory, feature: String) {
        guard accessory.isReachable, let characteristic else {
            errorMessage = "\(accessory.name) saknar stöd för \(feature) eller kan inte nås."
            revision += 1
            return
        }
        let commandID = "\(accessory.uniqueIdentifier.uuidString):\(characteristic.characteristicType)"
        if pendingCharacteristicIDs.contains(commandID) {
            // Preserve the newest slider value while HomeKit acknowledges the previous write.
            queuedCharacteristicWrites[commandID] = (value, characteristic, accessory, feature)
            return
        }
        errorMessage = nil
        pendingCharacteristicIDs.insert(commandID)
        revision += 1
        characteristic.writeValue(value) { [weak self] error in
            Task { @MainActor in
                self?.pendingCharacteristicIDs.remove(commandID)
                if let error {
                    self?.errorMessage = "Kunde inte ändra \(feature) på \(accessory.name): \(error.localizedDescription)"
                    self?.queuedCharacteristicWrites.removeValue(forKey: commandID)
                } else if let queued = self?.queuedCharacteristicWrites.removeValue(forKey: commandID) {
                    self?.write(queued.value, to: queued.characteristic, accessory: queued.accessory, feature: queued.feature)
                }
                self?.revision += 1
            }
        }
    }

    func powerState(for accessory: HMAccessory) -> Bool? {
        guard let value = powerCharacteristic(for: accessory)?.value else { return nil }
        return value as? Bool
    }

    func brightness(for accessory: HMAccessory) -> Double? {
        guard let value = brightnessCharacteristic(for: accessory)?.value else { return nil }
        return (value as? NSNumber)?.doubleValue
    }

    var allLightsAreOn: Bool? {
        let lights = lightAccessories
        guard !lights.isEmpty, lights.allSatisfy(\.isReachable) else { return nil }
        let states = lights.compactMap(powerState(for:))
        guard states.count == lights.count else { return nil }
        return states.allSatisfy { $0 }
    }

    func setAllLights(_ isOn: Bool) {
        let lights = lightAccessories
        let availableLights = lights.filter {
            $0.isReachable &&
            !isPowerCommandPending(for: $0) &&
            powerCharacteristic(for: $0) != nil
        }

        guard !availableLights.isEmpty else {
            errorMessage = "Inga tillgängliga lampor kan styras just nu."
            revision += 1
            return
        }

        availableLights.forEach { setPower(isOn, for: $0) }
        let skippedCount = lights.count - availableLights.count
        if skippedCount > 0 {
            errorMessage = "\(skippedCount) av \(lights.count) lampor kunde inte styras. Kontrollera att de är nåbara och inte redan håller på att ändras."
            revision += 1
        }
    }

    func isPowerCommandPending(for accessory: HMAccessory) -> Bool {
        pendingPowerAccessoryIDs.contains(accessory.uniqueIdentifier)
    }

    func toggleLight(named name: String) {
        let matches = lightAccessories.filter {
            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
        guard matches.count == 1, let accessory = matches.first else {
            errorMessage = matches.isEmpty
                ? "Hittar ingen lampa med namnet \(name)."
                : "Flera lampor heter \(name). Widgetkommandot är avstängt för att undvika att fel lampa styrs."
            revision += 1
            return
        }
        guard accessory.isReachable else {
            errorMessage = "\(accessory.name) kan inte nås just nu."
            revision += 1
            return
        }
        guard let currentState = powerState(for: accessory) else {
            errorMessage = "Kan inte läsa status för \(accessory.name)."
            revision += 1
            return
        }
        setPower(!currentState, for: accessory)
    }

    func toggleRoom(named name: String) {
        let matches = homes.flatMap(\.rooms).filter {
            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
        guard matches.count == 1, let room = matches.first else {
            errorMessage = matches.isEmpty
                ? "Hittar inget rum med namnet \(name)."
                : "Flera rum heter \(name). Widgetkommandot är avstängt för att undvika att fel rum styrs."
            revision += 1
            return
        }
        let lights = room.accessories.filter(isLight)
        guard !lights.isEmpty else {
            errorMessage = "Det finns inga lampor i rummet \(room.name)."
            revision += 1
            return
        }
        let targetState = !lights.allSatisfy { powerState(for: $0) == true }
        setLights(in: room, isOn: targetState)
    }

    func setPower(_ isOn: Bool, for accessory: HMAccessory) {
        guard !isPowerCommandPending(for: accessory) else { return }
        guard accessory.isReachable, let characteristic = powerCharacteristic(for: accessory) else {
            errorMessage = "\(accessory.name) kan inte nås just nu."
            revision += 1
            return
        }
        errorMessage = nil
        pendingPowerAccessoryIDs.insert(accessory.uniqueIdentifier)
        revision += 1
        characteristic.writeValue(isOn) { [weak self] error in
            Task { @MainActor in
                self?.pendingPowerAccessoryIDs.remove(accessory.uniqueIdentifier)
                if let error {
                    self?.errorMessage = "Kunde inte styra \(accessory.name): \(error.localizedDescription)"
                }
                self?.revision += 1
            }
        }
    }

    func setBrightness(_ value: Double, for accessory: HMAccessory) {
        guard accessory.isReachable, let characteristic = brightnessCharacteristic(for: accessory) else {
            errorMessage = "\(accessory.name) saknar stöd för dimring eller kan inte nås."
            revision += 1
            return
        }
        write(NSNumber(value: Int(min(max(value, 0), 100).rounded())), to: characteristic, accessory: accessory, feature: "ljusstyrka")
    }

    private func characteristic(for accessory: HMAccessory, type: String) -> HMCharacteristic? {
        accessory.services
            .flatMap(\.characteristics)
            .first { $0.characteristicType == type }
    }
}

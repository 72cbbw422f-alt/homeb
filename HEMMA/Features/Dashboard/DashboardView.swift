import SwiftUI
import HomeKit

struct DashboardView: View {
    @EnvironmentObject private var homeStore: HomeKitStore
    @StateObject private var weatherService = HemmaWeatherService()

    private var lights: [HMAccessory] { homeStore.lightAccessories }
    private var lightsOn: Int { lights.filter { homeStore.powerState(for: $0) == true }.count }
    private var activeAutomations: [(home: HMHome, trigger: HMTrigger)] {
        homeStore.automations.filter { $0.trigger.isEnabled }
    }
    private var temperatureText: String {
        guard let reading = homeStore.temperatureReadings.first else { return "—" }
        return String(format: "%.1f°", reading.celsius)
    }
    private var rooms: [HMRoom] {
        homeStore.homes.flatMap(homeStore.visibleRooms(in:))
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        header
                        statusGrid
                        heroControl
                        quickActions(proxy: proxy)
                        automationsSection
                            .id("automations")
                        roomsSection
                            .id("rooms")
                        if let error = homeStore.errorMessage {
                            errorCard(error)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 38)
                    .frame(maxWidth: 700)
                    .frame(maxWidth: .infinity)
                }
                .background(HEMMATheme.background.ignoresSafeArea())
                .toolbar(.hidden, for: .navigationBar)
                .refreshable {
                    homeStore.refresh()
                    await weatherService.refresh()
                }
            }
        }
        .background(HEMMATheme.background.ignoresSafeArea())
        .task { await weatherService.refresh() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center) {
                Label("HomeBoard", systemImage: "house.fill")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(HEMMATheme.amber)
                Spacer()
                NavigationLink {
                    SettingsView()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(HEMMATheme.secondaryText)
                        .padding(8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Inställningar")
            }
            .padding(.bottom, 13)

            Text(Date.now.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "sv_SE"))).capitalized)
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .tracking(-0.7)
                .foregroundStyle(HEMMATheme.warmWhite)
            Text(Date.now.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "sv_SE"))).capitalized)
                .font(.system(size: 21, weight: .semibold, design: .rounded))
                .foregroundStyle(HEMMATheme.warmWhite.opacity(0.9))
            HStack(spacing: 9) {
                Image(systemName: weatherService.snapshot?.symbol ?? "cloud.sun.fill")
                    .foregroundStyle(HEMMATheme.amber)
                if let weather = weatherService.snapshot {
                    Text(String(format: "%.0f°", weather.temperature))
                        .foregroundStyle(HEMMATheme.warmWhite)
                    Text(weather.description)
                        .foregroundStyle(HEMMATheme.secondaryText)
                    Text("·")
                        .foregroundStyle(HEMMATheme.secondaryText)
                    Image(systemName: "wind")
                        .foregroundStyle(HEMMATheme.secondaryText)
                    Text(String(format: "%.0f m/s", weather.windSpeed))
                        .foregroundStyle(HEMMATheme.secondaryText)
                } else {
                    Text(weatherService.isLoading ? "Hämtar väder…" : "Väder ej tillgängligt")
                        .foregroundStyle(HEMMATheme.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .font(.caption.weight(.medium))
            .padding(.top, 3)
        }
    }

    private var statusGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            statusCard(symbol: "lightbulb.fill", value: homeStore.isAuthorized ? "\(lightsOn)" : "—", title: "Lampor tända", detail: homeStore.isAuthorized ? "Av \(lights.count) lampor" : "Inväntar åtkomst", highlighted: true)
            statusCard(symbol: "square.stack.3d.up.fill", value: homeStore.isAuthorized ? "\(activeAutomations.count)" : "—", title: "Automatiseringar", detail: "Aktiva")
            statusCard(symbol: "thermometer.medium", value: homeStore.isAuthorized ? temperatureText : "—", title: "Inomhus", detail: homeStore.temperatureReadings.first?.roomName ?? "Ingen temperaturdata")
            statusCard(symbol: "house.fill", value: homeStore.isAuthorized ? homeStore.homeHubStatus : "—", title: "Hemstatus", detail: homeStore.isAuthorized ? homeStore.homeHubName : "Ej ansluten")
        }
    }

    private func statusCard(symbol: String, value: String, title: String, detail: String, highlighted: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(HEMMATheme.amber)
            Text(value)
                .font(.system(size: 27, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(HEMMATheme.warmWhite)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(HEMMATheme.warmWhite)
            Text(detail)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(HEMMATheme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        .padding(13)
        .background(highlighted ? HEMMATheme.amber.opacity(0.11) : HEMMATheme.surface,
                    in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .strokeBorder(highlighted ? HEMMATheme.amber.opacity(0.35) : .white.opacity(0.045), lineWidth: 1)
        }
    }

    private var heroControl: some View {
        HStack(spacing: 18) {
            Button {
                guard homeStore.isAuthorized else { return }
                homeStore.setAllLights(homeStore.allLightsAreOn != true)
            } label: {
                ZStack {
                    Circle()
                        .stroke(HEMMATheme.elevatedSurface, lineWidth: 8)
                    Circle()
                        .trim(from: 0, to: lights.isEmpty ? 0 : CGFloat(lightsOn) / CGFloat(lights.count))
                        .stroke(AngularGradient(colors: [HEMMATheme.amber.opacity(0.35), HEMMATheme.amber, Color.orange], center: .center), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 5) {
                        Image(systemName: "house.fill")
                            .font(.system(size: 31, weight: .medium))
                            .foregroundStyle(HEMMATheme.amber)
                        Text("Hemmet")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(HEMMATheme.warmWhite)
                        Text(homeStore.isAuthorized ? "Aktivt" : "Frånkopplat")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(HEMMATheme.secondaryText)
                    }
                }
                .frame(width: 142, height: 142)
                .shadow(color: HEMMATheme.amber.opacity(0.12), radius: 20)
            }
            .buttonStyle(.plain)
            .disabled(!homeStore.isAuthorized || lights.isEmpty || !homeStore.pendingPowerAccessoryIDs.isEmpty)

            VStack(alignment: .leading, spacing: 9) {
                Text("HEMMET JUST NU")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(HEMMATheme.amber)
                Text(homeStore.isAuthorized ? "\(lightsOn) av \(lights.count) lampor lyser" : "Anslut till Apple Hem")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(HEMMATheme.warmWhite)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Tryck på huset för att växla belysningen i hela hemmet.")
                    .font(.caption)
                    .foregroundStyle(HEMMATheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(HEMMATheme.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(HEMMATheme.amber.opacity(0.12), lineWidth: 1)
        }
    }

    private func quickActions(proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 10) {
            quickAction("Belysning", symbol: "lightbulb.fill") {
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("rooms", anchor: .top) }
            }
            quickAction("Automationer", symbol: "square.stack.3d.up.fill") {
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("automations", anchor: .top) }
            }
            quickAction("Rum", symbol: "square.grid.2x2.fill") {
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("rooms", anchor: .top) }
            }
        }
    }

    private func quickAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(HEMMATheme.amber)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(HEMMATheme.warmWhite)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(HEMMATheme.surface, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var automationsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("Aktiva automatiseringar", count: activeAutomations.count)
            if activeAutomations.isEmpty {
                emptyCard("Inga aktiva automatiseringar just nu.", symbol: "bolt")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(activeAutomations.prefix(5)), id: \.trigger.uniqueIdentifier) { item in
                        HStack(spacing: 11) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(HEMMATheme.amber)
                                .frame(width: 34, height: 34)
                                .background(HEMMATheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 11))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.trigger.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(HEMMATheme.warmWhite)
                                    .lineLimit(1)
                                Text(item.home.name)
                                    .font(.caption2)
                                    .foregroundStyle(HEMMATheme.secondaryText)
                            }
                            Spacer()
                            Circle().fill(Color.green).frame(width: 7, height: 7)
                            if homeStore.isTriggerPending(item.trigger) {
                                ProgressView().tint(HEMMATheme.amber)
                            } else {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.green)
                            }
                        }
                        .padding(.vertical, 11)
                        if item.trigger.uniqueIdentifier != activeAutomations.prefix(5).last?.trigger.uniqueIdentifier {
                            Divider().overlay(.white.opacity(0.05))
                        }
                    }
                }
                .padding(.horizontal, 14)
                .background(HEMMATheme.surface, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            }
        }
    }

    private var roomsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("Lampor just nu", count: lightsOn)
            if rooms.isEmpty {
                emptyCard(homeStore.isAuthorized ? "Inga rum hittades i Apple Hem." : "Anslut till Apple Hem för att visa rum.", symbol: "lightbulb")
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(rooms, id: \.uniqueIdentifier) { room in
                        roomCard(room)
                    }
                }
            }
        }
    }

    private func roomCard(_ room: HMRoom) -> some View {
        let roomLights = room.accessories.filter(homeStore.isLight)
        let onCount = roomLights.filter { homeStore.powerState(for: $0) == true }.count
        let isOn = onCount > 0
        return NavigationLink {
            RoomDetailView(room: room, store: homeStore)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isOn ? HEMMATheme.amber : HEMMATheme.secondaryText)
                    .frame(width: 38, height: 38)
                    .background(isOn ? HEMMATheme.amber.opacity(0.13) : HEMMATheme.elevatedSurface, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(room.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HEMMATheme.warmWhite)
                        .lineLimit(1)
                    Text(roomLights.isEmpty ? "Inga lampor" : "\(onCount) av \(roomLights.count) tända")
                        .font(.caption2)
                        .foregroundStyle(HEMMATheme.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(HEMMATheme.surface, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .strokeBorder(isOn ? HEMMATheme.amber.opacity(0.14) : .white.opacity(0.035), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }

    private func sectionHeading(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(HEMMATheme.warmWhite)
            Spacer()
            Text("\(count)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(HEMMATheme.secondaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(HEMMATheme.elevatedSurface, in: Capsule())
        }
    }

    private func emptyCard(_ message: String, symbol: String) -> some View {
        Label(message, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(HEMMATheme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(HEMMATheme.surface, in: RoundedRectangle(cornerRadius: 17))
    }

    private func errorCard(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(HEMMATheme.surface, in: RoundedRectangle(cornerRadius: 16))
    }
}

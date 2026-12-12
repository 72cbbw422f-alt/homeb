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
                        heroControl(proxy: proxy)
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
        HStack(spacing: 8) {
            compactStatusCard(symbol: "lightbulb.fill", value: homeStore.isAuthorized ? "\(lightsOn)" : "—", title: "Lampor")
            compactStatusCard(symbol: "square.stack.3d.up.fill", value: homeStore.isAuthorized ? "\(activeAutomations.count)" : "—", title: "Automationer")
            compactStatusCard(symbol: "thermometer.medium", value: homeStore.isAuthorized ? temperatureText : "—", title: "Inomhus")
            compactStatusCard(symbol: "house.fill", value: homeStore.isAuthorized ? homeStore.homeHubStatus : "—", title: "Hemstatus")
        }
    }

    private func compactStatusCard(symbol: String, value: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(HEMMATheme.amber)
            Text(value).font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(HEMMATheme.warmWhite).lineLimit(1).minimumScaleFactor(0.65)
            Text(title).font(.system(size: 9, weight: .semibold)).foregroundStyle(HEMMATheme.secondaryText).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, minHeight: 91, alignment: .leading)
        .padding(.horizontal, 9).padding(.vertical, 11)
        .background(HEMMATheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.045), lineWidth: 1) }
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

    private func heroControl(proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 7) {
            VStack(spacing: 15) {
                dashboardAction("Belysning", symbol: "lamp.floor") { withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("rooms", anchor: .top) } }
                NavigationLink { ScenesView() } label: { dashboardActionLabel("Scener", symbol: "square.stack.3d.up.fill") }.buttonStyle(.plain)
            }.frame(maxWidth: .infinity)
            Button {
                guard homeStore.isAuthorized else { return }
                homeStore.setAllLights(homeStore.allLightsAreOn != true)
            } label: {
                ZStack {
                    Circle().stroke(HEMMATheme.elevatedSurface, lineWidth: 8)
                    Circle().trim(from: 0, to: lights.isEmpty ? 0 : CGFloat(lightsOn) / CGFloat(lights.count))
                        .stroke(AngularGradient(colors: [HEMMATheme.amber.opacity(0.25), HEMMATheme.amber, Color.orange], center: .center), style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
                    VStack(spacing: 5) {
                        Image(systemName: "house.fill").font(.system(size: 31, weight: .medium)).foregroundStyle(HEMMATheme.amber)
                        Text("Hemmet").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(HEMMATheme.warmWhite)
                        Text(homeStore.isAuthorized ? "Aktivt" : "Frånkopplat").font(.caption2.weight(.medium)).foregroundStyle(HEMMATheme.secondaryText)
                    }
                }.frame(width: 142, height: 142).shadow(color: HEMMATheme.amber.opacity(0.18), radius: 22)
            }
            .buttonStyle(.plain).disabled(!homeStore.isAuthorized || lights.isEmpty || !homeStore.pendingPowerAccessoryIDs.isEmpty)
            VStack(spacing: 15) {
                dashboardAction("Automationer", symbol: "cpu") { withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("automations", anchor: .top) } }
                dashboardAction("Rum", symbol: "house") { withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("rooms", anchor: .top) } }
            }.frame(maxWidth: .infinity)
        }.padding(.vertical, 2)
    }

    private func dashboardAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { dashboardActionLabel(title, symbol: symbol) }.buttonStyle(.plain)
    }

    private func dashboardActionLabel(_ title: String, symbol: String) -> some View {
        VStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(HEMMATheme.warmWhite)
                .frame(width: 54, height: 54).background(HEMMATheme.surface, in: Circle()).overlay(Circle().strokeBorder(.white.opacity(0.08), lineWidth: 1))
            Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(HEMMATheme.warmWhite).lineLimit(1).minimumScaleFactor(0.72)
        }.frame(maxWidth: .infinity)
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
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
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
            VStack(spacing: 7) {
                Image(systemName: roomSymbol(room.name))
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(isOn ? HEMMATheme.amber : HEMMATheme.secondaryText)
                    .frame(height: 27)
                Text(room.name)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(HEMMATheme.warmWhite)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                Text(roomLights.isEmpty ? "Inga lampor" : "\(onCount) tända")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(HEMMATheme.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 82)
            .padding(.horizontal, 4)
            .padding(.vertical, 10)
            .background(isOn ? HEMMATheme.amber.opacity(0.09) : HEMMATheme.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func roomSymbol(_ name: String) -> String {
        let key = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        if key.contains("kok") { return "fork.knife" }
        if key.contains("sov") { return "bed.double.fill" }
        if key.contains("vardag") { return "sofa.fill" }
        if key.contains("ute") || key.contains("tradgard") { return "tree.fill" }
        return "lightbulb.fill"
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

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
                .background {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        atmosphericBackground(for: context.date)
                    }
                }
                .toolbar(.hidden, for: .navigationBar)
                .refreshable {
                    homeStore.refresh()
                    await weatherService.refresh()
                }
            }
        }
        .background {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                atmosphericBackground(for: context.date)
            }
        }
        .task { await weatherService.refresh() }
    }


    private func atmosphericBackground(for date: Date) -> some View {
        let phase: HemmaWeatherService.DayPhase
        if let weather = weatherService.snapshot {
            phase = HemmaWeatherService.dayPhase(at: date, sunrise: weather.sunrise, sunset: weather.sunset)
        } else {
            let hour = Calendar.current.component(.hour, from: date)
            phase = hour < 6 || hour >= 21 ? .night : (hour < 10 ? .morning : (hour < 17 ? .day : .evening))
        }
        let colors: [Color]
        switch phase {
        case .morning:
            colors = [Color(red: 0.19, green: 0.20, blue: 0.34), Color(red: 0.72, green: 0.39, blue: 0.30).opacity(0.72), HEMMATheme.background]
        case .day:
            colors = [Color(red: 0.15, green: 0.29, blue: 0.48), Color(red: 0.20, green: 0.38, blue: 0.54).opacity(0.62), HEMMATheme.background]
        case .evening:
            colors = [Color(red: 0.22, green: 0.16, blue: 0.32), Color(red: 0.86, green: 0.36, blue: 0.20).opacity(0.78), Color(red: 0.12, green: 0.16, blue: 0.29)]
        case .night:
            colors = [Color(red: 0.025, green: 0.045, blue: 0.105), Color(red: 0.07, green: 0.10, blue: 0.20), HEMMATheme.background]
        }
        return ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [HEMMATheme.amber.opacity(phase == .evening || phase == .morning ? 0.19 : 0.07), .clear], center: .topTrailing, startRadius: 12, endRadius: 390)
            LinearGradient(colors: [.clear, HEMMATheme.background.opacity(0.48)], startPoint: .center, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 1.4), value: Calendar.current.component(.hour, from: date))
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
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(HEMMATheme.warmWhite)
                    Text(weather.description)
                        .foregroundStyle(HEMMATheme.warmWhite.opacity(0.82))
                    Text("·")
                        .foregroundStyle(HEMMATheme.secondaryText)
                    Image(systemName: "sunset.fill")
                        .foregroundStyle(HEMMATheme.amber)
                    Text("Solnedgång")
                        .foregroundStyle(HEMMATheme.secondaryText)
                    Text(weather.sunset.formatted(date: .omitted, time: .shortened))
                        .foregroundStyle(HEMMATheme.warmWhite)
                } else {
                    Text(weatherService.isLoading ? "Hämtar väder…" : "Väder ej tillgängligt")
                        .foregroundStyle(HEMMATheme.warmWhite.opacity(0.78))
                }
                Spacer(minLength: 0)
            }
            .font(.caption.weight(.medium))
            .padding(.top, 7)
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
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .background(HEMMATheme.surface.opacity(0.38), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(LinearGradient(colors: [HEMMATheme.amber.opacity(0.10), .white.opacity(0.025), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)).allowsHitTesting(false) }
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1) }
        .shadow(color: HEMMATheme.amber.opacity(0.07), radius: 16, y: 5)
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
                    Circle().fill(RadialGradient(colors: [HEMMATheme.amber.opacity(0.16), .clear], center: .center, startRadius: 38, endRadius: 94))
                    Circle().trim(from: 0, to: lights.isEmpty ? 0 : CGFloat(lightsOn) / CGFloat(lights.count))
                        .stroke(AngularGradient(colors: [Color.orange, Color(red: 1.0, green: 0.78, blue: 0.28), HEMMATheme.amber, Color.orange], center: .center), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .shadow(color: Color.orange.opacity(0.95), radius: 5)
                        .shadow(color: HEMMATheme.amber.opacity(0.75), radius: 15)
                        .overlay {
                            Circle().trim(from: 0, to: lights.isEmpty ? 0 : CGFloat(lightsOn) / CGFloat(lights.count))
                                .stroke(Color.orange.opacity(0.55), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .blur(radius: 8)
                        }
                    VStack(spacing: 5) {
                        Image(systemName: "house.fill").font(.system(size: 31, weight: .medium)).foregroundStyle(HEMMATheme.amber)
                        Text("Hemmet").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(HEMMATheme.warmWhite)
                        Text(homeStore.isAuthorized ? "Aktivt" : "Frånkopplat").font(.caption2.weight(.medium)).foregroundStyle(HEMMATheme.secondaryText)
                    }
                }.frame(width: 142, height: 142).shadow(color: Color.orange.opacity(0.30), radius: 28).shadow(color: HEMMATheme.amber.opacity(0.22), radius: 42)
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
                .frame(width: 54, height: 54).background(.ultraThinMaterial, in: Circle()).overlay(Circle().fill(.white.opacity(0.045))).overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1)).shadow(color: HEMMATheme.amber.opacity(0.08), radius: 12, y: 4)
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
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 11)).overlay { RoundedRectangle(cornerRadius: 11).fill(HEMMATheme.amber.opacity(0.07)) }.overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.10), lineWidth: 1) }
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
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(.white.opacity(0.11), lineWidth: 1) }
                .shadow(color: HEMMATheme.amber.opacity(0.045), radius: 15, y: 5)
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
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).fill(isOn ? HEMMATheme.amber.opacity(0.13) : .white.opacity(0.025)) }
            .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(isOn ? HEMMATheme.amber.opacity(0.24) : .white.opacity(0.09), lineWidth: 1) }
            .shadow(color: isOn ? HEMMATheme.amber.opacity(0.12) : .black.opacity(0.10), radius: 13, y: 4)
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

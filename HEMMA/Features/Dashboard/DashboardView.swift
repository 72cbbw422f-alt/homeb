import SwiftUI
import HomeKit
import UIKit

struct DashboardView: View {
    @EnvironmentObject private var homeStore: HomeKitStore

    private var lights: [HMAccessory] { homeStore.lightAccessories }
    private var lightsOn: Int { lights.filter { homeStore.powerState(for: $0) == true }.count }
    private var activeAutomations: [(home: HMHome, trigger: HMTrigger)] {
        homeStore.automations.filter { $0.trigger.isEnabled }
    }
    private var temperatureText: String {
        guard let reading = homeStore.temperatureReadings.first else { return "Ej installerad" }
        return String(format: "%.1f°", reading.celsius)
    }
    private var temperatureSourceText: String {
        guard let reading = homeStore.temperatureReadings.first else { return "Temperaturgivare saknas" }
        return reading.roomName
    }
    private var rooms: [HMRoom] {
        homeStore.homes.flatMap(homeStore.visibleRooms(in:))
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        statusGrid(proxy: proxy)
                        heroControl(proxy: proxy)
                        favoritesSection
                        automationsSection
                            .id("automations")
                        roomsSection
                            .id("rooms")
                        if let error = homeStore.errorMessage {
                            errorCard(error)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 28)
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
                }
            }
        }
    }


    private func atmosphericBackground(for date: Date) -> some View {

        return GeometryReader { geometry in
            ZStack {
                HEMMATheme.background

                // Keep the full-width sunset visible in the header. The
                // supplied portrait asset fades naturally to navy below the
                // tree line, so it can sit behind the dashboard without a crop.
                Image("DuskBackground")
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height * 1.30, alignment: .top)
                    .clipped()
                    // Move the bright horizon into the status-card region, not just the header.
                    .offset(y: 112)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .opacity(1.0)

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: HEMMATheme.background.opacity(0.015), location: 0.52),
                        .init(color: HEMMATheme.background.opacity(0.10), location: 0.70),
                        .init(color: HEMMATheme.background.opacity(0.58), location: 0.94),
                        .init(color: HEMMATheme.background, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .animation(.easeInOut(duration: 1.4), value: Calendar.current.component(.hour, from: date))
            .ignoresSafeArea()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center) {
                Label("HomeBoard", systemImage: "house.fill")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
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
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .tracking(-0.7)
                .foregroundStyle(HEMMATheme.warmWhite)
            Text(Date.now.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "sv_SE"))).capitalized)
                .font(.system(size: 23, weight: .semibold, design: .rounded))
                .foregroundStyle(HEMMATheme.warmWhite.opacity(0.9))
            // Weather is intentionally removed from the dashboard; only local sunset time remains.
            HStack(spacing: 8) {
                Spacer(minLength: 4)
                let fallbackSolar = HemmaWeatherService.solarEvents(for: .now, latitude: 61.728, longitude: 17.105)
                let sunset = fallbackSolar.sunset
                Image(systemName: "sunset.fill").foregroundStyle(HEMMATheme.amber)
                Text(sunset.formatted(date: .omitted, time: .shortened))
                    .foregroundStyle(HEMMATheme.warmWhite)
            }
            .font(.caption.weight(.medium))
            .padding(.top, 7)

        }
    }

    private func statusGrid(proxy: ScrollViewProxy) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            Button { withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("rooms", anchor: .top) } } label: {
                compactStatusCard(symbol: "lightbulb.fill", value: homeStore.isAuthorized ? "\(lightsOn)" : "—", title: "Lampor tända", highlighted: lightsOn > 0)
            }.buttonStyle(.plain)
            Button { withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("automations", anchor: .top) } } label: {
                compactStatusCard(symbol: "square.stack.3d.up.fill", value: homeStore.isAuthorized ? "\(activeAutomations.count)" : "—", title: "Automationer aktiva")
            }.buttonStyle(.plain)
            Button { homeStore.requestFreshLightingStates() } label: {
                compactStatusCard(symbol: "thermometer.medium", value: homeStore.isAuthorized ? temperatureText : "—", title: "Inomhus")
            }.buttonStyle(.plain)
            NavigationLink { SettingsView() } label: {
                let hubConnected = homeStore.isAuthorized && homeStore.homeHubStatus == "Ansluten"
                compactStatusCard(
                    symbol: hubConnected ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                    value: homeStore.isAuthorized ? homeStore.homeHubStatus : "—",
                    title: "Hemstatus",
                    symbolColor: hubConnected ? .green : HEMMATheme.amber
                )
            }.buttonStyle(.plain)
        }
    }

    private func compactStatusCard(symbol: String, value: String, title: String, highlighted: Bool = false, symbolColor: Color = HEMMATheme.amber) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: symbol).font(.system(size: 21, weight: .semibold)).foregroundStyle(symbolColor).shadow(color: highlighted ? Color.orange.opacity(0.55) : .clear, radius: 7)
            Text(value)
                .font(.system(size: 25, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(HEMMATheme.warmWhite)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(HEMMATheme.secondaryText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
        .padding(.horizontal, 15).padding(.vertical, 14)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(red: 0.035, green: 0.050, blue: 0.085).opacity(0.58))
                HomeBoardGlassBlur()
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(0.105), .white.opacity(0.025), .black.opacity(0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.34), .white.opacity(0.10), .white.opacity(0.22)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
            }
        }
        .overlay(alignment: .top) {
            Capsule()
                .fill(.white.opacity(0.14))
                .frame(height: 1)
                .padding(.horizontal, 20)
        }
        .shadow(color: highlighted ? Color.orange.opacity(0.20) : HEMMATheme.amber.opacity(0.07), radius: highlighted ? 18 : 12, y: 6)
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
        ZStack {
            Button {
                guard homeStore.isAuthorized else { return }
                homeStore.setAllLights(homeStore.allLightsAreOn != true)
            } label: {
                ZStack {
                    Circle().stroke(.white.opacity(0.075), lineWidth: 10)
                    Circle().fill(.ultraThinMaterial).opacity(0.58)
                    Circle().fill(RadialGradient(colors: [HEMMATheme.amber.opacity(0.12), .white.opacity(0.025), .clear], center: .center, startRadius: 28, endRadius: 92))
                    // Keep the short orange accent arc from the approved reference.
                    Circle().trim(from: 0.025, to: 0.345)
                        .stroke(AngularGradient(colors: [Color(red: 1.0, green: 0.62, blue: 0.19), Color(red: 1.0, green: 0.82, blue: 0.39), Color(red: 1.0, green: 0.48, blue: 0.12)], center: .center), style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .shadow(color: Color.orange.opacity(0.72), radius: 4)
                        .shadow(color: Color.orange.opacity(0.36), radius: 9)
                    Circle().trim(from: 0.025, to: 0.345)
                        .stroke(Color.orange.opacity(0.34), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .blur(radius: 7)
                    VStack(spacing: 5) {
                        Image(systemName: "house.fill").font(.system(size: 31, weight: .medium)).foregroundStyle(HEMMATheme.amber)
                        Text("Hemmet").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(HEMMATheme.warmWhite)
                        Text(homeStore.isAuthorized ? "Aktivt" : "Frånkopplat").font(.caption2.weight(.medium)).foregroundStyle(HEMMATheme.secondaryText)
                    }
                }
                .frame(width: 154, height: 154)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.12), lineWidth: 1))
                .shadow(color: Color.orange.opacity(0.12), radius: 18, y: 5)
            }
            .buttonStyle(.plain)
            .disabled(!homeStore.isAuthorized || lights.isEmpty || !homeStore.pendingPowerAccessoryIDs.isEmpty)
            .accessibilityLabel("Växla all belysning")

            Button {
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo("rooms", anchor: .top)
                }
            } label: {
                dashboardActionIcon("lamp.floor", label: "Belysning")
            }
            .buttonStyle(.plain)
            .offset(x: -112, y: -65)

            NavigationLink { ScenesView(usesNavigationStack: false) } label: {
                dashboardActionIcon("square.stack.3d.up.fill", label: "Scener")
            }
            .buttonStyle(.plain)
            .offset(x: 112, y: -65)

            Button {
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo("automations", anchor: .top)
                }
            } label: {
                dashboardActionIcon("cpu", label: "Automationer")
            }
            .buttonStyle(.plain)
            .offset(x: -112, y: 65)

            NavigationLink { RoomsView(usesNavigationStack: false) } label: {
                dashboardActionIcon("house", label: "Rum")
            }
            .buttonStyle(.plain)
            .offset(x: 112, y: 65)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 218)
        .padding(.vertical, 3)
    }

    private func dashboardActionIcon(_ symbol: String, label: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(HEMMATheme.warmWhite)
                .frame(width: 48, height: 48)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().fill(.white.opacity(0.045)))
                .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                .shadow(color: HEMMATheme.amber.opacity(0.13), radius: 11, y: 4)
            Text(label)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(HEMMATheme.secondaryText)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
    }


    private var favoritesSection: some View {
        let favorites = homeStore.favoriteRooms
        return VStack(alignment: .leading, spacing: 12) {
            sectionHeading("Favoriter", count: favorites.count)
            if favorites.isEmpty {
                emptyCard("Markera stjärnan på ett rum under Belysning för att lägga till en favorit här.", symbol: "star")
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(favorites, id: \.uniqueIdentifier) { room in
                        favoriteRoomCard(room)
                    }
                }
            }
        }
    }

    private func favoriteRoomCard(_ room: HMRoom) -> some View {
        let roomLights = room.accessories.filter(homeStore.isLight)
        let onCount = roomLights.filter { homeStore.powerState(for: $0) == true }.count
        let allOn = !roomLights.isEmpty && onCount == roomLights.count
        let mixed = onCount > 0 && !allOn
        let canControl = roomLights.contains {
            $0.isReachable && homeStore.powerCharacteristic(for: $0) != nil
        }
        return HStack(spacing: 10) {
            NavigationLink {
                RoomDetailView(room: room, store: homeStore)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: roomSymbol(room.name))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(onCount > 0 ? HEMMATheme.amber : HEMMATheme.secondaryText)
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(room.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HEMMATheme.warmWhite)
                            .lineLimit(1)
                        Text(roomLights.isEmpty ? "Inga lampor" : "\(onCount) av \(roomLights.count) tända")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(HEMMATheme.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                homeStore.setLights(in: room, isOn: !allOn)
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: allOn ? "lightbulb.fill" : (mixed ? "lightbulb.2.fill" : "power"))
                        .font(.system(size: 17, weight: .semibold))
                    Text(allOn ? "Släck" : (mixed ? "Blandat" : "Tänd"))
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(allOn ? HEMMATheme.background : (mixed ? HEMMATheme.amber : HEMMATheme.secondaryText))
                .frame(width: 54, height: 48)
                .background(allOn ? HEMMATheme.amber : (mixed ? HEMMATheme.amber.opacity(0.16) : .white.opacity(0.07)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(mixed ? HEMMATheme.amber.opacity(0.48) : .clear, lineWidth: 1)
                }
            }
            .buttonStyle(.plain)
            .disabled(!canControl)
            .accessibilityLabel(allOn ? "Släck alla lampor i \(room.name)" : "Tänd alla lampor i \(room.name)")
        }
        .padding(11)
        .background {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.075), .white.opacity(0.018)], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .strokeBorder(.white.opacity(0.11), lineWidth: 0.8)
        }
    }

    private var automationsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(HEMMATheme.amber)
                    .shadow(color: HEMMATheme.amber.opacity(0.55), radius: 7)
                Text("Aktiva automatiseringar")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(HEMMATheme.warmWhite)
                Spacer()
                Text("\(activeAutomations.count)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(HEMMATheme.warmWhite.opacity(0.9))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.10), lineWidth: 1))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            Rectangle()
                .fill(.white.opacity(0.09))
                .frame(height: 1)

            if activeAutomations.isEmpty {
                Label("Inga aktiva automatiseringar just nu.", systemImage: "bolt")
                    .font(.caption)
                    .foregroundStyle(HEMMATheme.secondaryText)
                    .padding(14)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(activeAutomations.prefix(5)), id: \.trigger.uniqueIdentifier) { item in
                        Button {
                            homeStore.setTriggerEnabled(!item.trigger.isEnabled, trigger: item.trigger)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: automationSymbol(item.trigger.name))
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(HEMMATheme.amber)
                                    .shadow(color: HEMMATheme.amber.opacity(0.5), radius: 6)
                                    .frame(width: 30, height: 30)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.trigger.name)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(HEMMATheme.warmWhite)
                                        .lineLimit(1)
                                    Text(item.home.name)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(HEMMATheme.secondaryText)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 7, height: 7)
                                if homeStore.isTriggerPending(item.trigger) {
                                    ProgressView().tint(HEMMATheme.amber)
                                } else {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(HEMMATheme.secondaryText)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(homeStore.isTriggerPending(item.trigger))

                        if item.trigger.uniqueIdentifier != activeAutomations.prefix(5).last?.trigger.uniqueIdentifier {
                            Rectangle()
                                .fill(.white.opacity(0.07))
                                .frame(height: 1)
                                .padding(.leading, 54)
                                .padding(.trailing, 14)
                        }
                    }
                }
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(LinearGradient(
                            colors: [.white.opacity(0.12), .white.opacity(0.025), .black.opacity(0.035)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.12), .white.opacity(0.24)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1
                )
        }
        .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.white.opacity(0.16))
                .frame(height: 1)
                .padding(.horizontal, 20)
        }
        .shadow(color: HEMMATheme.amber.opacity(0.07), radius: 15, y: 5)
    }

    private var roomsSection: some View {
        let roomsWithLights = rooms.filter { room in room.accessories.contains(where: homeStore.isLight) }
        return VStack(alignment: .leading, spacing: 12) {
            sectionHeading("Lampor just nu", count: lightsOn)
            if !homeStore.isAuthorized {
                emptyCard("Anslut till Apple Hem för att visa lampor.", symbol: "lightbulb")
            } else if roomsWithLights.isEmpty {
                emptyCard("Inga lampor hittades i Apple Hem.", symbol: "lightbulb")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(roomsWithLights, id: \.uniqueIdentifier) { room in
                            let roomLights = room.accessories.filter(homeStore.isLight)
                            let onCount = roomLights.filter { homeStore.powerState(for: $0) == true }.count
                            NavigationLink {
                                RoomDetailView(room: room, store: homeStore)
                            } label: {
                                VStack(spacing: 7) {
                                    Image(systemName: roomSymbol(room.name))
                                        .font(.system(size: 25, weight: .medium))
                                        .foregroundStyle(onCount > 0 ? HEMMATheme.amber : HEMMATheme.secondaryText)
                                        .shadow(color: onCount > 0 ? HEMMATheme.amber.opacity(0.75) : .clear, radius: 9)
                                    Text(room.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(HEMMATheme.warmWhite)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                    Text("\(onCount) tända")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(HEMMATheme.secondaryText)
                                }
                                .frame(width: 92, height: 92)
                                .padding(8)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .background(
                                    LinearGradient(
                                        colors: onCount > 0
                                            ? [Color.orange.opacity(0.25), HEMMATheme.amber.opacity(0.12), .white.opacity(0.035)]
                                            : [.white.opacity(0.075), .white.opacity(0.02)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(onCount > 0 ? HEMMATheme.amber.opacity(0.52) : .white.opacity(0.12), lineWidth: 1)
                                }
                                .shadow(color: onCount > 0 ? Color.orange.opacity(0.20) : .black.opacity(0.10), radius: 12, y: 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.vertical, 6)
                    .padding(.horizontal, 2)
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollClipDisabled()
                .contentMargins(.trailing, 18)
                .accessibilityLabel("Lampor just nu. Svep åt sidan för att visa rummens belysning.")
            }
        }
    }

    private var roomOverviewSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("Rum i hemmet", count: rooms.count)
            if rooms.isEmpty {
                emptyCard("Inga rum hittades i Apple Hem.", symbol: "house")
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(rooms, id: \.uniqueIdentifier) { room in
                        roomCard(room)
                    }
                }
            }
        }
    }

    private func lightCarouselCard(_ accessory: HMAccessory) -> some View {
        let isOn = homeStore.powerState(for: accessory) == true
        let isPending = homeStore.isPowerCommandPending(for: accessory)
        return Button {
            guard accessory.isReachable, homeStore.powerState(for: accessory) != nil, !isPending else { return }
            homeStore.setPower(!isOn, for: accessory)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "lightbulb.fill")
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(isOn ? Color(red: 1, green: 0.72, blue: 0.25) : HEMMATheme.secondaryText)
                        .shadow(color: isOn ? HEMMATheme.amber.opacity(0.9) : .clear, radius: 12)
                    Spacer(minLength: 0)
                    if isPending { ProgressView().tint(HEMMATheme.amber) }
                    else { Circle().fill(isOn ? Color.green : HEMMATheme.secondaryText.opacity(0.55)).frame(width: 8, height: 8) }
                }
                Spacer(minLength: 0)
                Text(accessory.name)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(HEMMATheme.warmWhite)
                    .lineLimit(1)
                Text(accessory.room?.name ?? "Hela hemmet")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(HEMMATheme.secondaryText)
                    .lineLimit(1)
                Text(isOn ? "● Tänd" : "○ Släckt")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(isOn ? HEMMATheme.amber : HEMMATheme.secondaryText)
            }
            .padding(10)
            .frame(width: 132, height: 132, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: 19, style: .continuous)
                            .fill(isOn ? LinearGradient(colors: [HEMMATheme.amber.opacity(0.30), Color.orange.opacity(0.13), .white.opacity(0.035)], startPoint: .topLeading, endPoint: .bottomTrailing) : LinearGradient(colors: [.white.opacity(0.08), .white.opacity(0.025)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .strokeBorder(isOn ? HEMMATheme.amber.opacity(0.62) : .white.opacity(0.13), lineWidth: 1)
            }
            .shadow(color: isOn ? Color.orange.opacity(0.27) : .black.opacity(0.12), radius: isOn ? 18 : 8, y: 5)
            .contentShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!accessory.isReachable || homeStore.powerState(for: accessory) == nil || isPending)
        .accessibilityLabel("\(accessory.name), \(isOn ? "tänd" : "släckt"). Tryck för att växla.")
    }

    private func roomCard(_ room: HMRoom) -> some View {
        let roomLights = room.accessories.filter(homeStore.isLight)
        let onCount = roomLights.filter { homeStore.powerState(for: $0) == true }.count
        let isOn = onCount > 0
        return NavigationLink {
            RoomDetailView(room: room, store: homeStore)
        } label: {
            VStack(spacing: 9) {
                Image(systemName: roomSymbol(room.name))
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(isOn ? HEMMATheme.amber : HEMMATheme.secondaryText)
                    .frame(height: 30)
                Text(room.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(HEMMATheme.warmWhite)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(roomLights.isEmpty ? "Inga lampor" : "\(onCount) av \(roomLights.count) tända")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(HEMMATheme.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 96)
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(isOn
                        ? LinearGradient(colors: [Color.orange.opacity(0.26), HEMMATheme.amber.opacity(0.13), .white.opacity(0.035)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        : LinearGradient(colors: [.white.opacity(0.075), .white.opacity(0.02)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(isOn ? HEMMATheme.amber.opacity(0.62) : .white.opacity(0.11), lineWidth: 1) }
            .shadow(color: isOn ? Color.orange.opacity(0.24) : .black.opacity(0.12), radius: isOn ? 19 : 9, y: 5)
        }
        .buttonStyle(.plain)
    }

    private func automationSymbol(_ name: String) -> String {
        let key = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        if key.contains("morgon") { return "sun.max.fill" }
        if key.contains("kvall") { return "sunset.fill" }
        if key.contains("natt") || key.contains("godnatt") { return "moon.stars.fill" }
        if key.contains("hem") { return "house.fill" }
        return "bolt.fill"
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

private struct HomeBoardGlassBlur: UIViewRepresentable {
    func makeUIView(context: Context) -> UIVisualEffectView {
        UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    }

    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {
        if uiView.effect == nil {
            uiView.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        }
    }
}

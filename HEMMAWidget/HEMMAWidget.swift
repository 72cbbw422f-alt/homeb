import SwiftUI
import WidgetKit

private enum HEMMAWidgetStyle {
    static let background = Color(red: 0.035, green: 0.055, blue: 0.085)
    static let surface = Color(red: 0.075, green: 0.105, blue: 0.150)
    static let amber = Color(red: 1.0, green: 0.69, blue: 0.31)
    static let muted = Color(red: 0.390, green: 0.520, blue: 0.820)
    static let secondary = Color(red: 0.635, green: 0.690, blue: 0.765)
}

struct HEMMAWidgetEntry: TimelineEntry {
    let date: Date
    let states: [String: Bool]
    let favoriteRoomNames: [String]
}

struct HEMMAWidgetProvider: TimelineProvider {
    private func snapshot() -> HEMMAWidgetEntry {
        let defaults = UserDefaults(suiteName: LightingStatusStore.suiteName)
        let names = [
            "device:Hall", "device:Niklas", "device:Villemo", "device:Sovrum",
            "room:Hall", "room:Sovrum"
        ]
        var states: [String: Bool] = [:]
        let favoriteRoomNames = defaults?.stringArray(forKey: "favoriteRoomNames") ?? []
        let roomStatusKeys = favoriteRoomNames.map { "room:\($0)" }
        for key in names + roomStatusKeys {
            if let value = defaults?.object(forKey: key) as? Bool {
                states[key] = value
            }
        }
        return HEMMAWidgetEntry(date: .now, states: states, favoriteRoomNames: favoriteRoomNames)
    }

    func placeholder(in context: Context) -> HEMMAWidgetEntry {
        HEMMAWidgetEntry(date: .now, states: [:], favoriteRoomNames: [])
    }

    func getSnapshot(in context: Context, completion: @escaping (HEMMAWidgetEntry) -> Void) {
        completion(snapshot())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HEMMAWidgetEntry>) -> Void) {
        completion(Timeline(entries: [snapshot()], policy: .never))
    }
}

struct HEMMALightingWidget: Widget {
    let kind = "HEMMALightingWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HEMMAWidgetProvider()) { entry in
            HEMMALightingWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [HEMMAWidgetStyle.surface, HEMMAWidgetStyle.background],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
        }
        .configurationDisplayName("HomeBoard – Belysning")
        .description("Snabbkontroller för lampor och dina favoritrum.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct HEMMALightingWidgetView: View {
    let entry: HEMMAWidgetEntry
    @Environment(\.widgetFamily) private var family

    private var isCompact: Bool { family == .systemMedium }
    private var tileHeight: CGFloat { isCompact ? 52 : 66 }
    private var tilePadding: CGFloat { isCompact ? 7 : 10 }
    private var tileSpacing: CGFloat { isCompact ? 4 : 7 }

    private var controls: [LightingShortcut] {
        let devices = [
            LightingShortcut(title: "Hall", subtitle: "En lampa", symbol: "door.left.hand.open", kind: "device", name: "Hall"),
            LightingShortcut(title: "Niklas", subtitle: "Din lampa", symbol: "person.fill", kind: "device", name: "Niklas"),
            LightingShortcut(title: "Villemo", subtitle: "Lampa", symbol: "person.fill", kind: "device", name: "Villemo"),
            LightingShortcut(title: "Sovrum", subtitle: "En lampa", symbol: "bed.double.fill", kind: "device", name: "Sovrum")
        ]
        // Widget intents currently resolve rooms by name. Hide ambiguous names
        // across multiple HomeKit homes rather than risk controlling the wrong room.
        let nameCounts = Dictionary(grouping: entry.favoriteRoomNames, by: { $0.lowercased() })
            .mapValues(\.count)
        let favorites = entry.favoriteRoomNames
            .filter { nameCounts[$0.lowercased()] == 1 }
            .map { name in
                LightingShortcut(title: name, subtitle: "Favoritrum", symbol: "star.fill", kind: "room", name: name)
            }
        let capacity = family == .systemLarge ? 8 : 4
        let favoriteCapacity = max(0, capacity - devices.count)
        return Array(devices.prefix(capacity)) + Array(favorites.prefix(favoriteCapacity))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 5 : 9) {
            HStack(spacing: 6) {
                Image(systemName: "lightbulb.2.fill")
                    .foregroundStyle(HEMMAWidgetStyle.amber)
                Text("HOMEBOARD")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.3)
                    .foregroundStyle(.white)
                Spacer()
                Text("BELYSNING")
                    .font(.system(size: 8, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(HEMMAWidgetStyle.secondary)
            }
            .frame(height: isCompact ? 11 : 13)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: isCompact ? 7 : 10), GridItem(.flexible(), spacing: isCompact ? 7 : 10)], spacing: isCompact ? 7 : 10) {
                ForEach(controls) { control in
                    let isOn = entry.states[control.statusKey]
                    Button(intent: ToggleWidgetLightIntent(kind: control.kind, name: control.name)) {
                        VStack(alignment: .leading, spacing: tileSpacing) {
                            HStack(spacing: isCompact ? 6 : 8) {
                                Image(systemName: control.symbol)
                                    .font(.system(size: isCompact ? 13 : 15, weight: .semibold))
                                    .foregroundStyle(isOn == true ? HEMMAWidgetStyle.amber : HEMMAWidgetStyle.muted)
                                    .frame(width: isCompact ? 24 : 29, height: isCompact ? 24 : 29)
                                    .background((isOn == true ? HEMMAWidgetStyle.amber : HEMMAWidgetStyle.muted).opacity(0.14),
                                                in: RoundedRectangle(cornerRadius: 9))
                                Text(control.title)
                                    .font(.system(size: isCompact ? 12 : 13, weight: .bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Spacer(minLength: 0)
                            }

                            HStack(spacing: 6) {
                                Circle()
                                    .fill(isOn == true ? HEMMAWidgetStyle.amber : (isOn == false ? HEMMAWidgetStyle.secondary : HEMMAWidgetStyle.muted))
                                    .frame(width: 7, height: 7)
                                Text(isOn == true ? "TÄND" : (isOn == false ? "SLÄCKT" : "OKÄND"))
                                    .font(.system(size: isCompact ? 8 : 10, weight: .heavy))
                                    .tracking(0.4)
                                    .foregroundStyle(isOn == true ? HEMMAWidgetStyle.amber : HEMMAWidgetStyle.secondary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                Image(systemName: "power")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(HEMMAWidgetStyle.secondary)
                            }
                            .padding(.horizontal, isCompact ? 6 : 8)
                            .padding(.vertical, isCompact ? 4 : 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(isOn == true ? HEMMAWidgetStyle.amber.opacity(0.13) : .white.opacity(0.055),
                                        in: Capsule())
                        }
                        .padding(tilePadding)
                        .frame(maxWidth: .infinity, minHeight: tileHeight, maxHeight: tileHeight)
                        .background(.white.opacity(isOn == true ? 0.085 : 0.045),
                                    in: RoundedRectangle(cornerRadius: 13))
                        .overlay {
                            RoundedRectangle(cornerRadius: 13)
                                .strokeBorder((isOn == true ? HEMMAWidgetStyle.amber : .white).opacity(isOn == true ? 0.30 : 0.08),
                                              lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            if controls.isEmpty {
                Text("Markera rum som favoriter i HomeBoard för att lägga till genvägar här.")
                    .font(.caption2)
                    .foregroundStyle(HEMMAWidgetStyle.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, isCompact ? 10 : 12)
        .padding(.vertical, isCompact ? 5 : 8)
    }
}

private struct LightingShortcut: Identifiable {
    let title: String
    let subtitle: String
    let symbol: String
    let kind: String
    let name: String

    var id: String { "\(kind)-\(name)" }
    var statusKey: String { "\(kind):\(name)" }
}

@main
struct HEMMAWidgetBundle: WidgetBundle {
    var body: some Widget { HEMMALightingWidget() }
}

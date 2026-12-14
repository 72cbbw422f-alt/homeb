import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: HomeKitStore
    @State private var diagnosticsExpanded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("HomeBoard")
                    .font(.largeTitle.bold())
                    .foregroundStyle(HEMMATheme.warmWhite)

                VStack(alignment: .leading, spacing: 14) {
                    Label("Anslutning till Apple Hem", systemImage: "house")
                        .font(.headline)
                        .foregroundStyle(HEMMATheme.warmWhite)
                    HStack {
                        Circle()
                            .fill(store.isAuthorized ? Color.green : Color.orange)
                            .frame(width: 9, height: 9)
                        Text(store.isLoading ? "Ansluter…" : (store.isAuthorized ? "Ansluten" : "Åtkomst saknas eller inväntas"))
                            .font(.subheadline)
                            .foregroundStyle(HEMMATheme.secondaryText)
                        Spacer()
                        Button {
                            store.refresh()
                        } label: {
                            Label("Uppdatera", systemImage: "arrow.clockwise")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(HEMMATheme.amber)
                        }
                        .disabled(store.isLoading)
                    }
                    Divider().overlay(HEMMATheme.secondaryText.opacity(0.25))
                    settingRow("Hem", value: store.isAuthorized ? "\(store.homes.count)" : "—")
                    settingRow("Rum", value: store.isAuthorized ? "\(store.roomCount)" : "—")
                    settingRow("Lampor", value: store.isAuthorized ? "\(store.lightAccessories.count)" : "—")
                    settingRow("Övriga tillbehör", value: store.isAuthorized ? "\(store.homes.flatMap(\.accessories).filter { !store.isLight($0) }.count)" : "—")
                }
                .padding(18)
                .background(HEMMATheme.surface, in: RoundedRectangle(cornerRadius: HEMMATheme.cardRadius))

                DisclosureGroup(isExpanded: $diagnosticsExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
                                        Label("Temperaturdiagnostik", systemImage: "thermometer.medium")
                                            .font(.headline)
                                            .foregroundStyle(HEMMATheme.warmWhite)
                                        Text("HomeKit exponerar \(store.temperatureDiagnostics.count) CurrentTemperature-värde(n).")
                                            .font(.subheadline)
                                            .foregroundStyle(HEMMATheme.secondaryText)
                                        if store.temperatureDiagnostics.isEmpty {
                                            Text("Ingen CurrentTemperature-egenskap hittades bland hemmets tillbehör.")
                                                .font(.footnote)
                                                .foregroundStyle(HEMMATheme.secondaryText)
                                        } else {
                                            ForEach(Array(store.temperatureDiagnostics.prefix(8).enumerated()), id: \.offset) { _, item in
                                                Text(item)
                                                    .font(.footnote.monospaced())
                                                    .foregroundStyle(HEMMATheme.secondaryText)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                        }
                                        Button {
                                            store.requestFreshLightingStates()
                                        } label: {
                                            Label("Läs av temperatur igen", systemImage: "arrow.clockwise")
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(HEMMATheme.amber)
                                        }
                    
                                        Divider().overlay(HEMMATheme.secondaryText.opacity(0.25))
                                        Text("HomeKit-inventering · \(store.homeKitInventoryDiagnostics.count) tjänster")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(HEMMATheme.warmWhite)
                                        Text("Här visas vilka egenskaper varje tillbehör faktiskt delar med HomeBoard. Leta särskilt efter temperatur, sensor eller Climate.")
                                            .font(.footnote)
                                            .foregroundStyle(HEMMATheme.secondaryText)
                                        ForEach(Array(store.homeKitInventoryDiagnostics.prefix(30).enumerated()), id: \.offset) { _, item in
                                            Text(item)
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(HEMMATheme.secondaryText)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    .padding(18)
                                    .background(HEMMATheme.surface, in: RoundedRectangle(cornerRadius: HEMMATheme.cardRadius))
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "wrench.and.screwdriver")
                            .foregroundStyle(HEMMATheme.amber)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Avancerad diagnostik")
                                .font(.headline)
                                .foregroundStyle(HEMMATheme.warmWhite)
                            Text("Temperaturvärden och HomeKit-inventering")
                                .font(.caption)
                                .foregroundStyle(HEMMATheme.secondaryText)
                        }
                    }
                }
                .tint(HEMMATheme.amber)
                .padding(18)
                .background(HEMMATheme.surface, in: RoundedRectangle(cornerRadius: HEMMATheme.cardRadius))

                VStack(alignment: .leading, spacing: 10) {
                    Label("Så fungerar HomeBoard", systemImage: "info.circle")
                        .font(.headline)
                        .foregroundStyle(HEMMATheme.warmWhite)
                    Text("HomeBoard använder Apple Hem som källa för enheter och status. Dina Matter-tillbehör fortsätter att vara parkopplade via Apples Hem-app. HomeBoard skapar ingen separat kopia av ditt smarta hem.")
                        .font(.subheadline)
                        .foregroundStyle(HEMMATheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(18)
                .background(HEMMATheme.surface, in: RoundedRectangle(cornerRadius: HEMMATheme.cardRadius))

                if let error = store.errorMessage {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 4)
                }

                Text("HOMEBOARD · VERSION 1.0")
                    .font(.caption)
                    .foregroundStyle(HEMMATheme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
            }
            .padding(20)
        }
        .background(HEMMATheme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private func settingRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(HEMMATheme.secondaryText)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(HEMMATheme.warmWhite)
        }
    }
}

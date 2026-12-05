import AppKit
import HeadroomCore
import ServiceManagement
import SwiftUI

struct SettingsSheetView: View {
    let model: HeadroomModel
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.regularMaterial)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Settings")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("Done") {
                        model.showingSettings = false
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .focusEffectDisabled()
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("ALWAYS-ON MENU BAR ICON")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    ForEach(MenuBarIconMode.allCases) { mode in
                        iconModeRow(mode)
                    }
                }

                Divider()

                HStack {
                    Toggle("Semantic colors in menu bar", isOn: semanticBinding)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.system(size: 12))
                }

                HStack {
                    Text("Background refresh")
                        .font(.system(size: 12))
                    Spacer()
                    Picker("", selection: cadenceBinding) {
                        ForEach(RefreshCadence.allCases) { cadence in
                            Text(cadence.label).tag(cadence)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(width: 116)
                }

                HStack {
                    Toggle("Launch at login", isOn: launchBinding)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.system(size: 12))
                    Spacer()
                    Button("Policy Config…") {
                        openConfigFile()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(14)
        }
    }

    private func iconModeRow(_ mode: MenuBarIconMode) -> some View {
        let selected = model.preferences.iconMode == mode
        let previewPrefs = HeadroomPreferences(
            iconMode: mode,
            useSemanticColors: model.preferences.useSemanticColors,
            refreshCadence: model.preferences.refreshCadence
        )
        let preview = MenuBarIconRenderer.render(snapshot: model.snapshot, preferences: previewPrefs)

        return Button {
            model.preferences.iconMode = mode
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(mode.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(mode.subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(nsImage: preview)
                    .frame(minWidth: 48, alignment: .trailing)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.03))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    private var semanticBinding: Binding<Bool> {
        Binding(
            get: { model.preferences.useSemanticColors },
            set: { model.preferences.useSemanticColors = $0 }
        )
    }

    private var cadenceBinding: Binding<RefreshCadence> {
        Binding(
            get: { model.preferences.refreshCadence },
            set: { model.preferences.refreshCadence = $0 }
        )
    }

    private var launchBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin },
            set: { enabled in
                do {
                    if enabled {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                    launchAtLogin = SMAppService.mainApp.status == .enabled
                } catch {
                    launchAtLogin = SMAppService.mainApp.status == .enabled
                }
            }
        )
    }

    private func openConfigFile() {
        let url = model.configFileURL
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let starter = """
            {
              "dailyPacePct": 14,
              "floorPct": 5,
              "staleAfterSeconds": 600,
              "vendorBonus": {},
              "seats": {}
            }
            """
            try? starter.data(using: .utf8)?.write(to: url, options: .atomic)
        }
        NSWorkspace.shared.open(url)
    }
}

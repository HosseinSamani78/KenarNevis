import AppKit
import SwiftUI
import KenarNevisCoreBindings

public struct SettingsPopoverView: View {
    @ObservedObject var store: WorkspaceStore

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        let settings = store.snapshot.settings
        let strings = store.snapshot.strings
        let fontFamilies = FontCascadeManager.shared.availableFontFamilies()

        VStack(alignment: .leading, spacing: 12) {
            Text(strings.settingsLabel)
                .font(.system(size: KenarTypographyMetrics.settingsHeadingFontSize, weight: .semibold))

            // Screen Edge & OpenBar
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Picker(
                        strings.settingsEdgeLabel,
                        selection: Binding(
                            get: { settings.edgeSide },
                            set: { side in store.updateSettings { $0.edgeSide = side } }
                        )
                    ) {
                        Text(strings.settingsEdgeRight).tag(EdgeSide.right)
                        Text(strings.settingsEdgeLeft).tag(EdgeSide.left)
                    }
                    .pickerStyle(.segmented)

                    Toggle(
                        strings.settingsOpenBarLabel,
                        isOn: Binding(
                            get: { settings.showOpenBar },
                            set: { flag in store.updateSettings { $0.showOpenBar = flag } }
                        )
                    )

                    Toggle(
                        strings.settingsEdgeHoverRevealLabel,
                        isOn: Binding(
                            get: { settings.edgeHoverReveal },
                            set: { flag in store.updateSettings { $0.edgeHoverReveal = flag } }
                        )
                    )

                    Toggle(
                        strings.keepOpenLabel,
                        isOn: Binding(
                            get: { settings.keepSidebarOpen },
                            set: { flag in store.updateSettings { $0.keepSidebarOpen = flag } }
                        )
                    )

                    Picker(
                        strings.settingsHotkeyLabel,
                        selection: Binding(
                            get: { settings.globalHotkey },
                            set: { spec in store.updateSettings { $0.globalHotkey = spec } }
                        )
                    ) {
                        ForEach(GlobalHotkeyRegistrar.presetSpecs, id: \.spec) { preset in
                            Text(preset.label).tag(preset.spec)
                        }
                    }
                }
                .padding(4)
            }

            // Bilingual Language, Calendar, Numerals
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Picker(
                        strings.settingsLanguageLabel,
                        selection: Binding(
                            get: { settings.uiLocale },
                            set: { loc in store.setInterfaceLocale(loc) }
                        )
                    ) {
                        Text("فارسی (RTL)").tag(UiLocale.fa)
                        Text("English (LTR)").tag(UiLocale.en)
                    }
                    .pickerStyle(.segmented)

                    Picker(
                        strings.settingsCalendarLabel,
                        selection: Binding(
                            get: { settings.calendarKind },
                            set: { cal in store.updateSettings { $0.calendarKind = cal } }
                        )
                    ) {
                        Text("شمسی / Jalali").tag(CalendarKind.jalali)
                        Text("میلادی / Gregorian").tag(CalendarKind.gregorian)
                    }

                    Picker(
                        strings.settingsNumeralsLabel,
                        selection: Binding(
                            get: { settings.numeralKind },
                            set: { num in store.updateSettings { $0.numeralKind = num } }
                        )
                    ) {
                        Text("۱۲۳ (فارسی)").tag(NumeralKind.persian)
                        Text("123 (Latin)").tag(NumeralKind.latin)
                    }
                }
                .padding(4)
            }

            // Persian + Latin Local FontPairing
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Picker(
                        strings.settingsPersianFontLabel,
                        selection: Binding(
                            get: { settings.fontPairing.persianFamily },
                            set: { fam in
                                store.updateSettings { $0.fontPairing.persianFamily = fam }
                            }
                        )
                    ) {
                        ForEach(fontFamilies, id: \.self) { fam in
                            Text(fam).tag(fam)
                        }
                    }

                    Picker(
                        strings.settingsLatinFontLabel,
                        selection: Binding(
                            get: { settings.fontPairing.latinFamily },
                            set: { fam in
                                store.updateSettings { $0.fontPairing.latinFamily = fam }
                            }
                        )
                    ) {
                        ForEach(fontFamilies, id: \.self) { fam in
                            Text(fam).tag(fam)
                        }
                    }

                    HStack {
                        Text(strings.settingsFontSizeLabel)
                            .font(.system(size: KenarTypographyMetrics.settingsBodyFontSize))
                        Slider(
                            value: Binding(
                                get: { Double(settings.fontPairing.fontSize) },
                                set: { v in
                                    store.updateSettings { $0.fontPairing.fontSize = Float(v) }
                                }
                            ),
                            in: 11...22,
                            step: 0.5
                        )
                    }

                    HStack {
                        Text(strings.settingsLineSpacingLabel)
                            .font(.system(size: KenarTypographyMetrics.settingsBodyFontSize))
                        Slider(
                            value: Binding(
                                get: { Double(settings.fontPairing.lineSpacing) },
                                set: { v in
                                    store.updateSettings { $0.fontPairing.lineSpacing = Float(v) }
                                }
                            ),
                            in: 0...14,
                            step: 0.5
                        )
                    }
                }
                .padding(4)
            }

            // Vault Folder Picker
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(strings.settingsVaultLabel)
                        .font(.system(size: KenarTypographyMetrics.settingsBodyFontSize, weight: .medium))
                    Text(settings.vaultPath)
                        .font(.system(size: KenarTypographyMetrics.settingsCaptionFontSize, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Button("Choose…") {
                    chooseVaultDirectory()
                }
                .controlSize(.small)
                Button("Finder") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: settings.vaultPath))
                }
                .controlSize(.small)
            }
        }
        .font(.system(size: KenarTypographyMetrics.settingsBodyFontSize))
        .padding(14)
        .frame(width: 340)
        .environment(\.layoutDirection, store.uiLayoutDirection)
    }

    private func chooseVaultDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: store.snapshot.settings.vaultPath)
        if panel.runModal() == .OK, let url = panel.url {
            store.updateSettings { settings in
                settings.vaultPath = url.path
            }
        }
    }
}

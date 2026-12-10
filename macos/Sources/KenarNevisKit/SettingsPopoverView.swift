import AppKit
import SwiftUI
import KenarNevisCoreBindings

public struct SettingsPopoverView: View {
    @ObservedObject var store: WorkspaceStore
    @Environment(\.colorSchemeContrast) private var contrast

    private static let controlColumnWidth: CGFloat = 172

    public init(store: WorkspaceStore) {
        self.store = store
    }

    public var body: some View {
        let settings = store.snapshot.settings
        let strings = store.snapshot.strings
        let fontFamilies = FontCascadeManager.shared.availableFontFamilies()
        let formattedFontSize = formatNumerals(
            text: String(format: "%.1f", settings.fontPairing.fontSize),
            kind: settings.numeralKind
        )
        let formattedLineSpacing = formatNumerals(
            text: String(format: "%.1f", settings.fontPairing.lineSpacing),
            kind: settings.numeralKind
        )

        VStack(alignment: .leading, spacing: 10) {
            Text(strings.settingsLabel)
                .font(.kenar(size: 16, weight: .semibold))
                .foregroundStyle(.primary)

            // 1. Screen Edge, OpenBar & Shortcut
            sectionCard {
                settingsRow(label: strings.settingsEdgeLabel) {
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
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: Self.controlColumnWidth, alignment: .trailing)
                }

                settingsRow(label: strings.settingsHotkeyLabel) {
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
                    .labelsHidden()
                    .frame(width: Self.controlColumnWidth, alignment: .trailing)
                }

                Divider()
                    .opacity(0.5)

                settingsToggleRow(
                    label: strings.settingsOpenBarLabel,
                    isOn: Binding(
                        get: { settings.showOpenBar },
                        set: { flag in store.updateSettings { $0.showOpenBar = flag } }
                    )
                )

                settingsToggleRow(
                    label: strings.settingsEdgeHoverRevealLabel,
                    isOn: Binding(
                        get: { settings.edgeHoverReveal },
                        set: { flag in store.updateSettings { $0.edgeHoverReveal = flag } }
                    )
                )

                settingsToggleRow(
                    label: strings.keepOpenLabel,
                    isOn: Binding(
                        get: { settings.keepSidebarOpen },
                        set: { flag in store.updateSettings { $0.keepSidebarOpen = flag } }
                    )
                )
            }

            // 2. Bilingual Language, Calendar & Numerals
            sectionCard {
                settingsRow(label: strings.settingsLanguageLabel) {
                    Picker(
                        strings.settingsLanguageLabel,
                        selection: Binding(
                            get: { settings.uiLocale },
                            set: { loc in store.setInterfaceLocale(loc) }
                        )
                    ) {
                        Text("فارسی").tag(UiLocale.fa)
                        Text("English").tag(UiLocale.en)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: Self.controlColumnWidth, alignment: .trailing)
                }

                settingsRow(label: strings.settingsCalendarLabel) {
                    Picker(
                        strings.settingsCalendarLabel,
                        selection: Binding(
                            get: { settings.calendarKind },
                            set: { cal in store.updateSettings { $0.calendarKind = cal } }
                        )
                    ) {
                        Text("شمسی · Jalali").tag(CalendarKind.jalali)
                        Text("میلادی · Gregorian").tag(CalendarKind.gregorian)
                    }
                    .labelsHidden()
                    .frame(width: Self.controlColumnWidth, alignment: .trailing)
                }

                settingsRow(label: strings.settingsNumeralsLabel) {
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
                    .labelsHidden()
                    .frame(width: Self.controlColumnWidth, alignment: .trailing)
                }
            }

            // 3. Typography (FontPairing)
            sectionCard {
                settingsRow(label: strings.settingsPersianFontLabel) {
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
                    .labelsHidden()
                    .frame(width: Self.controlColumnWidth, alignment: .trailing)
                }

                settingsRow(label: strings.settingsLatinFontLabel) {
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
                    .labelsHidden()
                    .frame(width: Self.controlColumnWidth, alignment: .trailing)
                }

                Divider()
                    .opacity(0.5)

                sliderRow(
                    label: strings.settingsFontSizeLabel,
                    valueLabel: "\(formattedFontSize) pt",
                    value: Binding(
                        get: { Double(settings.fontPairing.fontSize) },
                        set: { v in
                            store.updateSettings { $0.fontPairing.fontSize = Float(v) }
                        }
                    ),
                    range: 11...22
                )

                sliderRow(
                    label: strings.settingsLineSpacingLabel,
                    valueLabel: "\(formattedLineSpacing) pt",
                    value: Binding(
                        get: { Double(settings.fontPairing.lineSpacing) },
                        set: { v in
                            store.updateSettings { $0.fontPairing.lineSpacing = Float(v) }
                        }
                    ),
                    range: 0...14
                )
            }

            // 4. Vault Directory
            sectionCard {
                HStack(spacing: 8) {
                    Text(strings.settingsVaultLabel)
                        .font(.kenar(size: KenarTypographyMetrics.settingsBodyFontSize, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Button(strings.chooseLabel) {
                        chooseVaultDirectory()
                    }
                    .controlSize(.small)
                    Button(strings.finderLabel) {
                        NSWorkspace.shared.open(URL(fileURLWithPath: settings.vaultPath))
                    }
                    .controlSize(.small)
                }

                Text(settings.vaultPath)
                    .font(.kenarMono(size: KenarTypographyMetrics.settingsCaptionFontSize, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.kenar(size: KenarTypographyMetrics.settingsBodyFontSize, weight: .regular))
        .padding(16)
        .frame(width: 364)
        .background {
            KenarAppKitLayoutDirectionSync(layoutDirection: store.uiLayoutDirection)
        }
        .environment(\.layoutDirection, store.uiLayoutDirection)
    }

    @ViewBuilder
    private func sectionCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            shape.fill(Color.primary.opacity(contrast == .increased ? 0.08 : 0.04))
        }
        .overlay {
            shape.strokeBorder(
                Color.primary.opacity(contrast == .increased ? 0.28 : 0.08),
                lineWidth: contrast == .increased ? 1.0 : 0.75
            )
        }
    }

    @ViewBuilder
    private func settingsRow<Control: View>(
        label: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.kenar(size: KenarTypographyMetrics.settingsBodyFontSize, weight: .regular))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 8)
            control()
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func settingsToggleRow(
        label: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.kenar(size: KenarTypographyMetrics.settingsBodyFontSize, weight: .regular))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel(label)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func sliderRow(
        label: String,
        valueLabel: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(label)
                    .font(.kenar(size: KenarTypographyMetrics.settingsBodyFontSize, weight: .regular))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(valueLabel)
                    .font(.kenarMono(size: KenarTypographyMetrics.settingsCaptionFontSize, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: 0.5)
                .controlSize(.small)
        }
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

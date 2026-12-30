import AppKit
import UniformTypeIdentifiers
import BlinkCore
import SwiftUI

struct SettingsDraft: Equatable {
    var settings: AppSettings
    var shortInterval: String
    var shortDuration: String
    var longInterval: String
    var longDuration: String
    var movementInterval: String
    var movementDuration: String
    var blinkInterval: String

    init(_ settings: AppSettings) {
        self.settings = settings
        shortInterval = String(format: "%g", settings.shortInterval / 60)
        shortDuration = String(format: "%g", settings.shortDuration)
        longInterval = String(format: "%g", settings.longInterval / 60)
        longDuration = String(format: "%g", settings.longDuration / 60)
        movementInterval = String(format: "%g", settings.movementInterval / 60)
        movementDuration = String(format: "%g", settings.movementDuration / 60)
        blinkInterval = String(format: "%g", settings.blinkInterval)
    }

    func validated() throws -> AppSettings {
        var result = settings
        func number(_ value: String, _ field: String) throws -> Double {
            guard let parsed = Double(value.trimmingCharacters(in: .whitespacesAndNewlines)), parsed.isFinite, parsed > 0 else {
                throw DraftError(message: "\(field) must be a number greater than zero.")
            }
            return parsed
        }
        result.shortInterval = try number(shortInterval, "Eye break interval") * 60
        result.shortDuration = try number(shortDuration, "Eye break duration")
        result.longInterval = try number(longInterval, "Long break interval") * 60
        result.longDuration = try number(longDuration, "Long break duration") * 60
        result.movementInterval = try number(movementInterval, "Movement break interval") * 60
        result.movementDuration = try number(movementDuration, "Movement break duration") * 60
        result.blinkInterval = try number(blinkInterval, "Blink cue interval")
        return try result.validated()
    }
}

struct DraftError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var editor: SettingsEditor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if model.needsStorageReset {
                        Card(padding: 17) {
                            VStack(alignment: .leading, spacing: 9) {
                                Label("Saved data needs attention", systemImage: "exclamationmark.triangle")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("Your unreadable saved file is unchanged. Blink is using temporary defaults and cannot save changes until you explicitly reset that file.")
                                    .font(.system(size: 12)).foregroundStyle(.secondary)
                                Button { model.resetUnreadableStorage() } label: {
                                    Text("Reset unreadable saved data").actionTarget()
                                }.buttonStyle(.bordered).controlSize(.large)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        SectionEyebrow(text: "Make it your rhythm")
                        Text("Gentle by default.").font(.system(size: 27, weight: .semibold, design: .rounded))
                        Text("Adjust the reminders to fit your day. They count screen time and pause while you’re away or on a break. Breaks due within a few minutes of each other become one: long first, then movement, then eye.")
                            .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(.bottom, 6)
                    Card(padding: 17) {
                        VStack(alignment: .leading, spacing: 15) {
                            reminderToggle("Eye breaks", subtitle: "A distant view, every so often.", isOn: $editor.draft.settings.shortEnabled)
                            HStack(spacing: 20) {
                                HStack(spacing: 20) {
                                    timingField("Every", text: $editor.draft.shortInterval, unit: "minutes", label: "Eye break interval in minutes")
                                    timingField("For", text: $editor.draft.shortDuration, unit: "seconds", label: "Eye break duration in seconds")
                                }.disabled(!editor.draft.settings.shortEnabled)
                                Spacer(minLength: 0)
                                previewButton("Eye breaks") { model.preview(.short) }
                            }
                            Text("Recommended: 20 minutes → 20 seconds, about 20 feet / 6 metres away.").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    Card(padding: 17) {
                        VStack(alignment: .leading, spacing: 15) {
                            reminderToggle("Movement breaks", subtitle: "A little time away to move.", isOn: $editor.draft.settings.movementEnabled)
                            HStack(spacing: 20) {
                                HStack(spacing: 20) {
                                    timingField("Every", text: $editor.draft.movementInterval, unit: "minutes", label: "Movement break interval in minutes")
                                    timingField("For", text: $editor.draft.movementDuration, unit: "minutes", label: "Movement break duration in minutes")
                                }.disabled(!editor.draft.settings.movementEnabled)
                                Spacer(minLength: 0)
                                previewButton("Movement breaks") { model.preview(.movement, settings: editor.draft.settings) }
                            }
                            Divider()
                            VStack(alignment: .leading, spacing: 12) {
                                Toggle("Choose a random movement for each break", isOn: $editor.draft.settings.randomizeMovement)
                                    .toggleStyle(.checkbox)
                                Picker("My movement", selection: Binding(
                                    get: { editor.draft.settings.movementActivity.rawValue },
                                    set: { if let activity = MovementActivity(rawValue: $0) { editor.draft.settings.movementActivity = activity } }
                                )) {
                                    ForEach(MovementActivity.allCases, id: \.rawValue) { activity in
                                        Text(activity.label).tag(activity.rawValue)
                                    }
                                }.pickerStyle(.menu).controlSize(.large).frame(maxWidth: 420, alignment: .leading)
                                    .disabled(editor.draft.settings.randomizeMovement)
                                    .accessibilityLabel("Movement suggestion")
                                Text("Choose what feels comfortable. Repetitions aren’t tracked.")
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }.disabled(!editor.draft.settings.movementEnabled)
                        }
                    }
                    Card(padding: 17) {
                        VStack(alignment: .leading, spacing: 15) {
                            reminderToggle("Long breaks", subtitle: "Leave your screens behind for a while.", isOn: $editor.draft.settings.longEnabled)
                            HStack(spacing: 20) {
                                HStack(spacing: 20) {
                                    timingField("Every", text: $editor.draft.longInterval, unit: "minutes", label: "Long break interval in minutes")
                                    timingField("For", text: $editor.draft.longDuration, unit: "minutes", label: "Long break duration in minutes")
                                }.disabled(!editor.draft.settings.longEnabled)
                                Spacer(minLength: 0)
                                previewButton("Long breaks") { model.preview(.long) }
                            }
                            Text("Default: 120 minutes → 1 minute away.").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    Card(padding: 17) {
                        VStack(alignment: .leading, spacing: 15) {
                            reminderToggle("Blink cues", subtitle: "A small, silent reminder to blink completely.", isOn: $editor.draft.settings.blinkEnabled)
                            HStack(spacing: 20) {
                                timingField("Every", text: $editor.draft.blinkInterval, unit: "seconds", label: "Blink cue interval in seconds")
                                    .disabled(!editor.draft.settings.blinkEnabled)
                                Spacer(minLength: 0)
                                previewButton("Blink cues", allowed: model.snapshot.pendingBreak == nil) { model.previewBlink() }
                            }
                            Text("This is a reminder interval, not a prescribed blink rate.").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    sectionTitle("Pausing and sound")
                    Card(padding: 17) {
                        VStack(alignment: .leading, spacing: 17) {
                            settingToggle("Notice when I’m away",
                                          detail: "Pause after 5 minutes without keyboard or pointer activity. Quiet reading can look like absence; turn this off when you prefer awake screen time.",
                                          isOn: $editor.draft.settings.idleDetectionEnabled)
                                .accessibilityHint("Pause after five minutes of input inactivity. Turn off for quiet reading.")
                            Divider()
                            settingToggle("Play a chime when a break finishes", isOn: $editor.draft.settings.completionSoundEnabled)
                        }
                    }
                    sectionTitle("General")
                    Card(padding: 17) {
                        VStack(alignment: .leading, spacing: 17) {
                            settingToggle("Launch Blink at login",
                                          detail: "Applies immediately. Other settings apply when you save.",
                                          isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                                .accessibilityHint("Applies immediately. Other settings apply when you save.")
                            if model.loginNeedsApproval {
                                HStack(spacing: 20) {
                                    Text("Allow Blink in Login Items to finish enabling this.").font(.system(size: 11)).foregroundStyle(.secondary)
                                    Spacer(minLength: 0)
                                    Button { model.openLoginSettings() } label: {
                                        Text("Open System Settings").actionTarget()
                                    }.buttonStyle(.bordered).controlSize(.large)
                                }
                            }
                            Divider()
                            Text(model.globalShortcutAvailable
                                ? "Open Blink from any app with \(model.globalShortcutDescription.label)."
                                : "The \(model.globalShortcutDescription.label) shortcut is unavailable. Open Blink using its menu bar icon.")
                                .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel(model.globalShortcutAvailable
                                    ? "Open Blink from any app with \(model.globalShortcutDescription.spoken)."
                                    : "The \(model.globalShortcutDescription.spoken) shortcut is unavailable. Open Blink using its menu bar icon.")
                            if Bundle.main.object(forInfoDictionaryKey: "BlinkStoreBuild") as? Bool == true {
                                Divider()
                                HStack(spacing: 20) {
                                    Text("Choose state.json from a previous Blink installation. Review your preferences here, then save to apply them.")
                                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                    Button { importSettings() } label: { Text("Import settings…").actionTarget() }
                                        .buttonStyle(.bordered).controlSize(.large)
                                        .disabled(editor.hasUnsavedChanges || model.needsStorageReset)
                                }
                            }
                        }
                    }
                    Text("Settings, today’s summary, and your break day count stay on this Mac. No camera, microphone, screen recording, account, or telemetry.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineSpacing(3)
                }
                .padding(.horizontal, 26).padding(.top, 26).padding(.bottom, 20)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 16) {
                    Button {
                        apply(AppSettings())
                    } label: { Text("Restore recommended defaults").actionTarget() }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button(action: save) {
                        ZStack {
                            Text("Save settings").opacity(editor.saved ? 0 : 1)
                            Label("Saved", systemImage: "checkmark").opacity(editor.saved ? 1 : 0)
                        }
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: editor.saved)
                        .actionTarget()
                    }
                    .accessibilityLabel("Save settings")
                    .buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
                }.controlSize(.large).font(.system(size: 12))
                Text(editor.hasUnsavedChanges
                     ? "Unsaved changes · kept until Blink quits."
                     : "Timing changes restart affected timers.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }.padding(.horizontal, 26).padding(.vertical, 17)
        }
        .onChange(of: model.snapshot.settings) { _, settings in editor.synchronize(settings) }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "For a direct download, press ⇧⌘G and enter ~/Library/Application Support/Blink/ to find state.json."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var settings = try StateStore.importedSettings(from: url)
            settings.onboardingComplete = model.snapshot.settings.onboardingComplete
            editor.draft = SettingsDraft(settings)
        } catch {
            model.errorMessage = "Couldn’t import preferences. Choose a valid Blink state.json file."
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        SectionEyebrow(text: text).padding(.top, 10).padding(.bottom, -6).accessibilityAddTraits(.isHeader)
    }

    /// Labels fill the row so every switch on the page shares the trailing edge.
    private func reminderToggle(_ title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch).controlSize(.large).accessibilityLabel(title)
            .accessibilityHint(subtitle)
    }

    private func settingToggle(_ title: String, detail: String? = nil, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch).controlSize(.large).accessibilityLabel(title)
    }

    /// Stays available while its reminder is off, so it can be tried before enabling it.
    private func previewButton(_ title: String, allowed: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text("Preview").actionTarget() }.buttonStyle(.bordered).controlSize(.large)
            .accessibilityLabel("Preview \(title.lowercased())")
            .disabled(model.snapshot.activeBreak != nil || !allowed)
    }

    private func timingField(_ title: String, text: Binding<String>, unit: String, label: String) -> some View {
        HStack(spacing: 7) {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            TextField("", text: text).textFieldStyle(.roundedBorder).controlSize(.large).frame(width: 72)
                .multilineTextAlignment(.trailing).accessibilityLabel(label)
            Text(unit).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func save() {
        do {
            apply(try editor.draft.validated())
        } catch { model.errorMessage = error.localizedDescription }
    }

    private func apply(_ settings: AppSettings) {
        if model.saveSettings(settings) {
            editor.didSave(model.snapshot.settings)
        } else {
            editor.clearConfirmation()
        }
    }
}

struct SidebarNavigation: View {
    @Binding var selection: AppPage
    @State private var hoveredPage: AppPage?
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(AppPage.allCases) { page in
                Button { selection = page } label: {
                    Label(page.rawValue, systemImage: page.symbol).font(.system(size: 12, weight: selection == page ? .semibold : .regular))
                        .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(selection == page ? BlinkStyle.accent.opacity(0.10) : .primary.opacity(hoveredPage == page ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 9))
                        .foregroundStyle(selection == page ? BlinkStyle.accent : .primary)
                        .contentShape(.interaction, RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain)
                .onHover { hovering in hoveredPage = hovering ? page : nil }
                .accessibilityAddTraits(selection == page ? [.isSelected] : [])
            }
        }
    }
}

struct AppWindowView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: AppWindowSession

    init(model: AppModel, session: AppWindowSession) {
        self.model = model
        self.session = session
    }

    init(model: AppModel, selection: AppPage) {
        self.init(model: model, session: AppWindowSession(settings: model.snapshot.settings, selection: selection))
    }
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 9) {
                    EyeMark(size: 33)
                    Text("Blink").font(.system(size: 21, weight: .semibold, design: .rounded))
                }.padding(.bottom, 30).padding(.top, 12)
                SidebarNavigation(selection: $session.selection)
                Spacer()
                Text("A little space\nbetween screens.").font(.system(size: 11)).foregroundStyle(.tertiary).lineSpacing(3).padding(.leading, 7)
            }.padding(17).frame(width: 170)
            Divider()
            Group {
                switch session.selection {
                case .settings: SettingsView(model: model, editor: session.settings)
                case .today: TodayView(model: model).padding(28)
                case .guide: ScrollView { ScreenGuide().padding(28) }
                case .feedback: ScrollView { FeedbackView().padding(28) }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 850, minHeight: 680)
        .background(BlinkStyle.canvas).tint(BlinkStyle.accent)
        .alert("Blink", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }
}

struct OnboardingView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            ScrollView { ScreenGuide().padding(30) }
            Divider()
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Ready when you are.").font(.system(size: 13, weight: .medium))
                    Text("Reminders begin after you start. Find Blink in your menu bar.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { model.finishOnboarding() } label: { Text("Start using Blink").actionTarget() }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.return, modifiers: [])
            }.padding(25)
        }
        .frame(width: 650, height: 705).background(BlinkStyle.canvas).tint(BlinkStyle.accent)
        .alert("Blink", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }
}

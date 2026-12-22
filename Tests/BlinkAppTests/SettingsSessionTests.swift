import BlinkCore
import SwiftUI
import Testing
@testable import Blink

@Suite("Settings draft lifetime")
@MainActor
struct SettingsSessionTests {
    @Test("The window session retains invalid edits while changing pages")
    func draftSurvivesNavigation() {
        let session = AppWindowSession(settings: AppSettings())
        session.settings.draft.shortInterval = "not a number yet"
        session.settings.draft.settings.completionSoundEnabled = false
        session.selection = .today
        session.selection = .guide
        session.selection = .settings
        #expect(session.settings.draft.shortInterval == "not a number yet")
        #expect(!session.settings.draft.settings.completionSoundEnabled)
        #expect(session.settings.hasUnsavedChanges)
    }

    @Test("Saving establishes a new baseline and the next edit becomes unsaved")
    func savedBaseline() throws {
        let editor = SettingsEditor(settings: AppSettings())
        editor.draft.shortInterval = "30"
        editor.didSave(try editor.draft.validated())
        #expect(!editor.hasUnsavedChanges)
        #expect(editor.saved)
        // A delayed snapshot notification for this save must not erase Saved.
        editor.synchronize(try editor.draft.validated())
        #expect(editor.saved)
        let unchanged = editor.draft
        editor.draft = unchanged
        #expect(editor.saved)
        editor.draft.shortInterval = "31"
        #expect(editor.hasUnsavedChanges)
        #expect(!editor.saved)
    }

    @Test("Save feedback fades without changing the saved baseline")
    func confirmationExpires() async throws {
        let editor = SettingsEditor(settings: AppSettings())
        editor.didSave(AppSettings(shortInterval: 1800))
        #expect(editor.saved)
        // The two seconds start once the main actor is free, which other tests can delay,
        // so wait for the change instead of checking at a fixed time.
        let deadline = ContinuousClock.now + .seconds(15)
        while editor.saved, .now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!editor.saved)
        #expect(!editor.hasUnsavedChanges)
    }

    @Test("Only a successful write applies settings and announces the save")
    func saveFeedbackRequiresWrite() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = StateStore(directory: directory)
        var spoken: [String] = []
        let model = AppModel(store: store, announcements: ReminderAnnouncer { spoken.append($0) })
        defer { model.stop() }
        let original = model.snapshot.settings
        var edited = original
        edited.shortInterval = 1800
        // Block directory creation with a regular file.
        try Data().write(to: directory)
        #expect(!model.saveSettings(edited))
        #expect(model.errorMessage != nil)
        #expect(model.snapshot.settings == original)
        #expect(spoken.isEmpty)
        try FileManager.default.removeItem(at: directory)
        model.errorMessage = nil
        #expect(model.saveSettings(edited))
        #expect(try store.load() != nil)
        #expect(model.snapshot.settings == edited)
        #expect(spoken == ["Settings saved."])
    }

    @Test("External settings updates refresh clean drafts and preserve dirty drafts")
    func synchronizeWithoutDataLoss() {
        let editor = SettingsEditor(settings: AppSettings())
        var settings = AppSettings()
        settings.shortInterval = 1800
        editor.synchronize(settings)
        #expect(editor.draft.shortInterval == "30")
        #expect(!editor.hasUnsavedChanges)
        editor.draft.shortInterval = "unfinished"
        settings.shortInterval = 2400
        editor.synchronize(settings)
        #expect(editor.draft.shortInterval == "unfinished")
        #expect(editor.hasUnsavedChanges)
    }
}

import BlinkCore
import Foundation
import Testing
@testable import Blink

@Test func importingPreferencesLeavesOriginalIntact() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = StateStore(directory: dir)
    let now = Date()
    var engine = ReminderEngine(now: now)
    engine.completeOnboarding(now: now)
    var settings = engine.snapshot.settings
    settings.shortInterval = 1800
    try engine.updateSettings(settings, now: now)
    try store.save(engine.state)
    let original = try Data(contentsOf: store.file)
    #expect(try StateStore.importedSettings(from: store.file) == settings)
    #expect(try Data(contentsOf: store.file) == original)
    var record = try #require(JSONSerialization.jsonObject(with: original) as? [String: Any])
    record["version"] = 2
    try JSONSerialization.data(withJSONObject: record).write(to: store.file)
    #expect(throws: CocoaError.self) { try StateStore.importedSettings(from: store.file) }
    try Data(repeating: 0, count: 1_048_577).write(to: store.file)
    #expect(throws: CocoaError.self) { try StateStore.importedSettings(from: store.file) }
}

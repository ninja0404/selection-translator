import Foundation
import ApplicationServices
import Testing
@testable import Huayi

@Test func systemPermissionScope() {
    #expect(Access.scope { _ in false } == .none)
    #expect(Access.scope { _ in true } == .all)
    if #available(macOS 27.3, *) {
        #expect(Access.scope { $0 == nil } == .limited)
        #expect(Access.scope { $0 == kAXTrustedCheckTargetAllApplications as String } == .all)
    }
}

@Test @MainActor func permissionScreenHasNoDefaultBrowser() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(Preferences(defaults: defaults).target == nil)
    defaults.set("com.google.Chrome", forKey: "accessTarget")
    #expect(Preferences(defaults: defaults).target == nil)
}

@Test(.enabled(if: Weights.installed)) @MainActor func localTranslationDoesNotRequireAppSelection() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("com.google.Chrome", forKey: "accessTarget")
    let prefs = Preferences(defaults: defaults)
    let lark = "com.larksuite.larkApp"
    for id in ["com.google.Chrome", lark, "com.apple.Safari", "org.example.reader"] {
        #expect(prefs.permits(id, manual: false))
        #expect(prefs.permits(id, manual: true))
    }
    #expect(prefs.cloudApps.isEmpty)
    #expect(!prefs.permits("com.apple.Passwords", manual: true))
    #expect(!prefs.permits("com.apple.Terminal", manual: false))
    #expect(prefs.permits("com.apple.Terminal", manual: true))
    prefs.excluded[lark] = "Lark"
    let restored = Preferences(defaults: defaults)
    #expect(!restored.permits(lark, manual: false))
    #expect(!restored.permits(lark, manual: true))
    #expect(restored.permits("com.google.Chrome", manual: false))
    restored.enabled = false
    #expect(!restored.permits("com.google.Chrome", manual: true))
}

@Test @MainActor func localAccessDoesNotAuthorizeCloudTranslation() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: "hasKey")
    defaults.set("com.google.Chrome", forKey: "accessTarget")
    let prefs = Preferences(defaults: defaults)
    prefs.engine = .router
    let chrome = "com.google.Chrome"
    let lark = "com.larksuite.larkApp"
    #expect(!prefs.permits(chrome, manual: true))
    prefs.cloudApps[chrome] = "Google Chrome"
    #expect(prefs.permits(chrome, manual: false))
    #expect(!prefs.permits(lark, manual: true))
    #expect(!prefs.permits(lark, manual: false))
    prefs.excluded[chrome] = "Google Chrome"
    #expect(!prefs.permits(chrome, manual: true))
}

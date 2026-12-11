// Actions for the Shortcuts app. "Send to Galaxy Fit3" is what shows the iPhone's messages on the
// band: an automation that runs when a message arrives passes it the sender and the text.
import AppIntents
import Fit3Kit

struct SendToBandIntent: AppIntent {
    static var title: LocalizedStringResource = "Send to Galaxy Fit3"
    static var description = IntentDescription(
        "Shows a message on your Galaxy Fit3. Use it in an automation that runs when you get a message.")

    @Parameter(title: "Message")
    var message: String

    @Parameter(title: "From")
    var sender: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Show \(\.$message) from \(\.$sender) on Galaxy Fit3")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let from = (sender ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        _ = await BandManager.shared.deliver(title: from.isEmpty ? "Message" : from, text: message, app: .messages)
        return .result()
    }
}

struct SyncBandIntent: AppIntent {
    static var title: LocalizedStringResource = "Sync Galaxy Fit3"
    static var description = IntentDescription(
        "Gets the latest steps, heart rate, sleep, blood oxygen and stress from your band.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if await BandManager.shared.syncAndWait(timeout: 40) {
            return .result(dialog: "Your band is synced.")
        }
        return .result(dialog: "Couldn't reach your band. Keep it close with its screen on.")
    }
}

struct FindBandIntent: AppIntent {
    static var title: LocalizedStringResource = "Find my Galaxy Fit3"
    static var description = IntentDescription("Rings your band for 30 seconds.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if await BandManager.shared.findBand() {
            return .result(dialog: "Your band is ringing.")
        }
        return .result(dialog: "Couldn't reach your band.")
    }
}

struct TetherShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SyncBandIntent(),
                    phrases: ["Sync my band with \(.applicationName)", "Sync \(.applicationName)"],
                    shortTitle: "Sync band", systemImageName: "arrow.triangle.2.circlepath")
        AppShortcut(intent: FindBandIntent(),
                    phrases: ["Find my band with \(.applicationName)"],
                    shortTitle: "Find my band", systemImageName: "dot.radiowaves.left.and.right")
    }
}

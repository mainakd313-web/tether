// Actions for the Shortcuts app. "Send to Galaxy Fit3" is what shows the iPhone's messages and notifications
// on the band: an automation that runs when a message or a notification arrives passes it the text, who it's
// from and which app it came from. Automations made with earlier versions keep working: `message` and
// `sender` keep their names, and the new App parameter defaults to Messages.
import AppIntents
import Fit3Kit

struct SendToBandIntent: AppIntent {
    static var title: LocalizedStringResource = "Send to Galaxy Fit3"
    static var description = IntentDescription(
        "Shows a message or a notification on your Galaxy Fit3. Use it in an automation that runs when you get a message or a notification.")
    static let openAppWhenRun = false

    @Parameter(title: "Message", default: "")
    var message: String

    @Parameter(title: "From")
    var sender: String?

    @Parameter(title: "App", default: .messages)
    var app: BandApp

    static var parameterSummary: some ParameterSummary {
        Summary("Show \(\.$message) from \(\.$sender) on Galaxy Fit3") {
            \.$app
        }
    }

    /// Keeps within Shortcuts' 15 seconds: BandManager stops waiting for the band before then.
    @MainActor
    func perform() async throws -> some IntentResult {
        await BandManager.shared.showFromShortcut(message: message, sender: sender, app: app.forwardedApp)
        return .result()
    }
}

/// The app a message came from, as the band shows it: its name and its icon. "Any app" is for one automation
/// that covers several apps, since iOS doesn't tell the shortcut which app a notification came from.
enum BandApp: String, AppEnum {
    case messages, whatsapp, whatsappBusiness, instagram, facebook, messenger, snapchat, x, linkedin,
         telegram, signal, discord, slack, teams, gmail, mail, outlook, phone, anyApp

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "App"
    static var caseDisplayRepresentations: [BandApp: DisplayRepresentation] = [
        .messages: "Messages",
        .whatsapp: "WhatsApp",
        .whatsappBusiness: "WhatsApp Business",
        .instagram: "Instagram",
        .facebook: "Facebook",
        .messenger: "Messenger",
        .snapchat: "Snapchat",
        .x: "X",
        .linkedin: "LinkedIn",
        .telegram: "Telegram",
        .signal: "Signal",
        .discord: "Discord",
        .slack: "Slack",
        .teams: "Teams",
        .gmail: "Gmail",
        .mail: "Mail",
        .outlook: "Outlook",
        .phone: "Phone",
        .anyApp: "Any app",
    ]

    var forwardedApp: ForwardedApp {
        switch self {
        case .messages: return .messages
        case .whatsapp: return .whatsapp
        case .whatsappBusiness: return .whatsappBusiness
        case .instagram: return .instagram
        case .facebook: return .facebook
        case .messenger: return .messenger
        case .snapchat: return .snapchat
        case .x: return .x
        case .linkedin: return .linkedin
        case .telegram: return .telegram
        case .signal: return .signal
        case .discord: return .discord
        case .slack: return .slack
        case .teams: return .teams
        case .gmail: return .gmail
        case .mail: return .mail
        case .outlook: return .outlook
        case .phone: return .phone
        case .anyApp: return .other
        }
    }
}

struct SyncBandIntent: AppIntent {
    static var title: LocalizedStringResource = "Sync Galaxy Fit3"
    static var description = IntentDescription(
        "Gets the latest steps, heart rate, sleep, blood oxygen and stress from your band.")

    /// At most about 24 seconds, connecting included. A long sync carries on after the action ends.
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let band = BandManager.shared
        guard band.hasBand else { return .result(dialog: "Choose your band in Tether first.") }
        if await band.syncAndWait(timeout: 24) {
            return .result(dialog: "Your band is synced.")
        }
        if band.syncing {
            return .result(dialog: "Your band is still syncing. Tether finishes in the background.")
        }
        // While the band is connected it was the sync that went wrong, and syncText says how.
        let reason = band.isReady ? band.syncText ?? "The sync didn't finish. Try again." : band.unreachableText
        return .result(dialog: "\(reason)")
    }
}

struct FindBandIntent: AppIntent {
    static var title: LocalizedStringResource = "Find my Galaxy Fit3"
    static var description = IntentDescription("Rings your band for about 25 seconds.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let band = BandManager.shared
        guard band.hasBand else { return .result(dialog: "Choose your band in Tether first.") }
        if await band.findBand() {
            return .result(dialog: "Your band is ringing.")
        }
        return .result(dialog: "\(band.unreachableText)")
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

// How to show the iPhone's messages on the band: a Shortcuts automation that runs when a message
// arrives and passes it to Tether's "Send to Galaxy Fit3" action. iOS 27 moved automations into the
// shortcuts themselves, so the steps depend on the iOS version.
import SwiftUI

struct MessagesSetupView: View {
    private static let isIOS27 = ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))

    private static let iOS27Steps = [
        "Open the Shortcuts app and tap + to make a new shortcut.",
        "Tap Edit, then Automation, and choose Message.",
        "Leave Sender empty, so messages from anyone count. If Shortcuts needs something filled in, set Message Contains to a single space. Texts of one word are then skipped.",
        "Search the actions for Tether and add Send to Galaxy Fit3.",
        "In that action, tap Message and choose Shortcut Input. Then tap From, choose Shortcut Input, tap it again and choose Sender.",
        "Tap Edit, then the Info button. Tap Privacy and turn on Allow Running When Locked, so it runs by itself without asking.",
        "Name the shortcut, for example Messages to band, and tap Done.",
        "Send yourself a text to try it. If iOS asks whether the shortcut may use Tether, tap Always Allow.",
    ]

    private static let olderSteps = [
        "Open the Shortcuts app and tap Automation at the bottom.",
        "Tap New Automation (or +) and choose Message.",
        "Leave Sender empty, so messages from anyone count. If Shortcuts needs something filled in, set Message Contains to a single space. Texts of one word are then skipped.",
        "Choose Run Immediately and turn off Notify When Run. Tap Next.",
        "Tap New Blank Automation. Search the actions for Tether and add Send to Galaxy Fit3.",
        "In that action, tap Message and choose Shortcut Input. Then tap From, choose Shortcut Input, tap it again and choose Sender.",
        "Tap Done. Send yourself a text to try it. If iOS asks whether the automation may use Tether, tap Always Allow.",
    ]

    var body: some View {
        List {
            Section {
                ForEach(Array((Self.isIOS27 ? Self.iOS27Steps : Self.olderSteps).enumerated()), id: \.offset) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(item.offset + 1)")
                            .font(.subheadline.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(Palette.sleep)
                            .frame(width: 20, alignment: .trailing)
                        Text(item.element).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Messages, set up once")
            } footer: {
                Text("Make the shortcut by hand rather than importing one: iOS may keep asking before running an imported shortcut. Tether has to be connected to the band, and it reconnects by itself in the background.")
            }
            Section("Calls") {
                Text("The band rings for incoming calls, including calls from apps that use the iPhone's call screen. iOS doesn't tell apps who is calling, so the band shows Incoming call. iOS only reports calls while Tether is running, so a call can be missed when Tether has been idle in the background for a while.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Other apps") {
                Text(Self.isIOS27
                     ? "Tether can't read other apps' notifications. On iOS 27, Shortcuts can run when a notification arrives: make another shortcut the same way, but choose Notification instead of Message and pick the app, such as WhatsApp, then pass Shortcut Input to Message. Apple added this in iOS 27, and it may not catch every notification."
                     : "Notifications from other apps, such as WhatsApp or Instagram, can't reach the band. iOS doesn't let one app read another app's notifications.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .navigationTitle("Messages and calls")
        .navigationBarTitleDisplayMode(.inline)
    }
}

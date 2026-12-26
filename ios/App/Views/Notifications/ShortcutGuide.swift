// The two shortcuts that bring notifications and texts to the band, as numbered steps. Buttons do the fiddly
// parts: open Shortcuts, copy the name, and open the finished shortcut later to change it.
import SwiftUI
import UIKit

/// One of the two shortcuts the person makes once.
enum ShortcutGuide {
    case notifications
    case texts

    /// The name the shortcut gets. The Open button looks for it by this name.
    var name: String {
        switch self {
        case .notifications: return "Band notifications"
        case .texts: return "Band texts"
        }
    }

    var purpose: String {
        switch self {
        case .notifications:
            return "For WhatsApp, Instagram, Gmail, Mail and other apps."
        case .texts:
            return "For Messages and iMessage. If you set up texts in an earlier version of Tether, you already have this. It may be called Messages to band."
        }
    }

    var systemName: String {
        switch self {
        case .notifications: return "app.badge"
        case .texts: return "message"
        }
    }

    /// Opens the finished shortcut in Shortcuts, to change it later.
    var openAddress: String {
        switch self {
        case .notifications: return "shortcuts://open-shortcut?name=Band%20notifications"
        case .texts: return "shortcuts://open-shortcut?name=Band%20texts"
        }
    }

    // Matches what iOS 27 showed on the owner's iPhone (2026-12-13): the trigger comes first, or Shortcut Input
    // has no parts; its panel opens on Type: Text, which has to become Notification before Body and Title show;
    // the trigger takes more apps with +; an empty filter switches the automation off. Text in ** shows bold.
    var steps: [ShortcutStep] {
        switch self {
        case .notifications:
            return [
                ShortcutStep(number: 1, text: "Tap **Open Shortcuts** below. Shortcuts opens with a new, empty shortcut.",
                             extra: .openShortcuts),
                ShortcutStep(number: 2, text: "Name it: tap **New Shortcut** at the top of the screen, choose **Rename**, type **Band notifications** and tap **Done** on the keyboard. **Copy name** below copies the name, so you can paste it instead.",
                             extra: .copyName),
                ShortcutStep(number: 3, text: "Add the trigger before anything else, so Shortcuts knows the shortcut runs on notifications. Tap the **Search** bar at the bottom, type **notification** and tap **When I receive a notification**. A box with that sentence appears at the top. Not in the list? Tap **Edit**, then **Automation**, and choose **Notifications**."),
                ShortcutStep(number: 4, text: "Pick the apps: in that box, tap the light-blue word **App** and choose **WhatsApp**. Tap the **+** after it to add the next app, and repeat for each app you want. WhatsApp Business is called **WA Business** in that list. Leave **Messages** out: **Band texts**, the other shortcut, brings your texts. Add **Tether** too: **Send a test** uses it.",
                             extra: .apps),
                ShortcutStep(number: 5, text: "Leave **Add Filter** alone. An empty filter switches the shortcut off: the box gets a dashed outline and says **Configure \"Title\" to enable this automation**. If you see that, tap the **⊖** at the right end of the filter row to remove it."),
                ShortcutStep(number: 6, text: "Tap the round arrow **›** at the end of the **When I receive a notification** line. If **Confirm Before Run** is on, turn it off, so the shortcut runs by itself instead of asking each time."),
                ShortcutStep(number: 7, text: "Add Tether's action: tap the **Search** bar at the bottom, type **Galaxy Fit3** and tap **Send to Galaxy Fit3**. A box appears under the trigger that reads **Show Message from From on Galaxy Fit3**."),
                ShortcutStep(number: 8, text: "Tap the light-blue word **Message** in that box. A strip of buttons appears above the keyboard: tap **Shortcut Input** in it (swipe the strip left if you can't see it). A blue **Shortcut Input** bubble now stands where Message was. Shortcuts also adds a box at the top, **Receive … from Nowhere**: leave it as it is."),
                ShortcutStep(number: 9, text: "Tap the blue **Shortcut Input** bubble. A panel opens that says **Type: Text**. Tap **Type** and choose **Notification**. The list under **Get** changes: tap **Body**, then swipe the panel down. The box now reads **Show Body from From**."),
                ShortcutStep(number: 10, text: "Tap the light-blue word **From**, then **Shortcut Input** in the strip above the keyboard. Tap the new bubble, set **Type** to **Notification** and tap **Title**: for WhatsApp, that's the person's or group's name. The box now reads **Show Body from Title on Galaxy Fit3**."),
                ShortcutStep(number: 11, text: "Tap the round arrow **›** at the end of the **Show Body from Title on Galaxy Fit3** box. Tap the word next to **App** (it says Messages) and choose **Any app**."),
                ShortcutStep(number: 12, text: "Tap **ⓘ** in the bar at the bottom of the screen, then **Privacy**, and turn on **Allow Running When Locked**. Tap **Done**. This lets the shortcut run while the iPhone is locked."),
                ShortcutStep(number: 13, text: "Check it: the **When I receive a notification** box lists your apps and has no dashed outline, and the last box reads **Show Body from Title on Galaxy Fit3**. Then tap the back arrow at the top left to save the shortcut."),
                ShortcutStep(number: 14, text: "Come back here and tap **Send a test**. If iOS asks whether Band notifications may use Tether, tap **Always Allow**. The test appears on your band within a few seconds."),
            ]
        case .texts:
            return [
                ShortcutStep(number: 1, text: "Tap **Open Shortcuts** below. Shortcuts opens with a new, empty shortcut.",
                             extra: .openShortcuts),
                ShortcutStep(number: 2, text: "Name it: tap **New Shortcut** at the top of the screen, choose **Rename**, type **Band texts** and tap **Done** on the keyboard. **Copy name** below copies the name, so you can paste it instead.",
                             extra: .copyName),
                ShortcutStep(number: 3, text: "Add the trigger before anything else. Tap the **Search** bar at the bottom, type **message** and tap the **Message** trigger (**When I get a message**). Not in the list? Tap **Edit**, then **Automation**, and choose **Message**."),
                ShortcutStep(number: 4, text: "Leave the sender empty, so texts from anyone count, and leave **Add Filter** alone. If Shortcuts insists on something, set **Message Contains** to a single space: texts of one word are then skipped."),
                ShortcutStep(number: 5, text: "Tap the round arrow **›** at the end of the trigger's line. If **Confirm Before Run** is on, turn it off, so the shortcut runs by itself instead of asking each time."),
                ShortcutStep(number: 6, text: "Add Tether's action: tap the **Search** bar at the bottom, type **Galaxy Fit3** and tap **Send to Galaxy Fit3**. A box appears that reads **Show Message from From on Galaxy Fit3**."),
                ShortcutStep(number: 7, text: "Tap the light-blue word **Message**, then **Shortcut Input** in the strip above the keyboard (swipe the strip left if you can't see it). Tap the blue bubble, set **Type** to **Message** and tap **Content**, the text of the message. Shortcuts also adds a **Receive … from Nowhere** box at the top: leave it as it is."),
                ShortcutStep(number: 8, text: "Tap the light-blue word **From**, then **Shortcut Input**. Tap the new bubble, set **Type** to **Message** and tap **Sender**. Leave **App** on Messages."),
                ShortcutStep(number: 9, text: "Tap **ⓘ** in the bar at the bottom of the screen, then **Privacy**, and turn on **Allow Running When Locked**. Tap **Done**."),
                ShortcutStep(number: 10, text: "Tap the back arrow at the top left to save it, then send yourself a text to try it. If iOS asks whether Band texts may use Tether, tap **Always Allow**."),
            ]
        }
    }
}

/// A numbered step of a shortcut's guide, and the help that comes with it.
struct ShortcutStep: Identifiable {
    enum Extra {
        case plain, openShortcuts, copyName, apps
    }

    let number: Int
    let text: String
    var extra = Extra.plain

    var id: Int { number }
}

/// A shortcut's guide: its heading card, then each step on its own card. The steps fold away. They start
/// open until notifications have worked once, and stay as they are until the person taps.
struct ShortcutGuideSection: View {
    let guide: ShortcutGuide
    /// The heading's place in the screen's first reveal; nil when it starts further down.
    let revealIndex: Int?
    let startsOpen: Bool
    @State private var choice: Bool? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let open = choice ?? startsOpen
        VStack(alignment: .leading, spacing: Spacing.cards) {
            header(open: open)
            if open {
                ForEach(guide.steps) { step in
                    ShortcutStepCard(number: step.number, text: step.text) {
                        ShortcutStepExtra(extra: step.extra, name: guide.name)
                    }
                    .scrollReveal()
                    .transition(.opacity)
                }
            }
        }
        .animation(reduceMotion ? Motion.reduced : Motion.smooth, value: open)
        .onAppear {
            if choice == nil { choice = startsOpen }
        }
    }

    @ViewBuilder
    private func header(open: Bool) -> some View {
        if let index = revealIndex {
            ShortcutGuideHeader(guide: guide, open: open, onToggle: { choice = !open })
                .appearReveal(index)
        } else {
            ShortcutGuideHeader(guide: guide, open: open, onToggle: { choice = !open })
                .scrollReveal()
        }
    }
}

/// The heading card of a shortcut's guide: what the shortcut is for, a button that shows or hides the steps
/// and one that opens the finished shortcut.
struct ShortcutGuideHeader: View {
    let guide: ShortcutGuide
    let open: Bool
    let onToggle: () -> Void

    var body: some View {
        let toggleTitle = open ? "Hide steps" : "Show steps"
        let toggleSymbol = open ? "chevron.up" : "list.number"
        Card {
            CardTitle(title: guide.name, systemName: guide.systemName, tint: Palette.accent)
            Text(guide.purpose)
                .font(.subheadline)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                onToggle()
            } label: {
                Label(toggleTitle, systemImage: toggleSymbol)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            ShortcutLinkButton(title: "Open \(guide.name)", systemName: "arrow.up.forward.app",
                               address: guide.openAddress)
        }
    }
}

/// A numbered step on its own card, with room for a button under the words.
struct ShortcutStepCard<Extra: View>: View {
    let number: Int
    let text: String
    private let extra: Extra
    @ScaledMetric(relativeTo: .subheadline) private var badge: CGFloat = 28
    @Environment(\.dynamicTypeSize) private var typeSize

    init(number: Int, text: String, @ViewBuilder extra: () -> Extra) {
        self.number = number
        self.text = text
        self.extra = extra()
    }

    var body: some View {
        let spoken = "Step \(number). \(text.replacingOccurrences(of: "**", with: ""))"
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        layout {
            Text("\(number)")
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .frame(width: badge, height: badge)
                .background(Palette.accent.opacity(0.22), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                Text(Self.styled(text))
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(spoken)
                extra
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { CardBackground(tint: nil) }
    }
}

extension ShortcutStepCard {
    /// The step's words with **bold** for the names of buttons, read as inline Markdown only.
    static func styled(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

extension ShortcutStepCard where Extra == EmptyView {
    init(number: Int, text: String) {
        self.init(number: number, text: text) { EmptyView() }
    }
}

/// The help under a step, if it has any.
struct ShortcutStepExtra: View {
    let extra: ShortcutStep.Extra
    let name: String

    var body: some View {
        switch extra {
        case .plain:
            EmptyView()
        case .openShortcuts:
            ShortcutLinkButton(title: "Open Shortcuts", systemName: "arrow.up.forward.app",
                               address: "shortcuts://create-shortcut")
        case .copyName:
            ShortcutCopyButton(name: name)
        case .apps:
            NotificationAppChips()
        }
    }
}

/// Opens the Shortcuts app at a given place. If Shortcuts has been deleted, says where to get it.
struct ShortcutLinkButton: View {
    let title: String
    let systemName: String
    let address: String
    @EnvironmentObject private var band: BandManager

    var body: some View {
        Button {
            open()
        } label: {
            Label(title, systemImage: systemName)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
    }

    private func open() {
        guard let url = URL(string: address) else { return }
        let manager = band
        Task {
            let opened = await UIApplication.shared.open(url)
            if !opened {
                manager.notice = "Shortcuts isn't on this iPhone. Get it free from the App Store."
            }
        }
    }
}

/// Copies the shortcut's name, to paste when renaming it.
struct ShortcutCopyButton: View {
    let name: String
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = name
            copied = true
        } label: {
            let title = copied ? "Copied" : "Copy name"
            let symbol = copied ? "checkmark" : "doc.on.doc"
            Label(title, systemImage: symbol)
                .contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = false }
        }
    }
}

/// An app most people add a trigger for, with the colour of its dot.
struct NotificationAppName: Identifiable {
    let name: String
    let color: Color

    var id: String { name }
}

/// The apps most people add a trigger for, as small chips with a dot of colour. No logos.
struct NotificationAppChips: View {
    private static let apps = [
        NotificationAppName(name: "WhatsApp", color: Palette.steps),
        NotificationAppName(name: "WA Business", color: Palette.active),
        NotificationAppName(name: "Instagram", color: Palette.heart),
        NotificationAppName(name: "Gmail", color: Palette.calories),
        NotificationAppName(name: "Mail", color: Palette.oxygen),
        NotificationAppName(name: "Outlook", color: Palette.oxygen),
        NotificationAppName(name: "Telegram", color: Palette.active),
        NotificationAppName(name: "Messenger", color: Palette.sleep),
        NotificationAppName(name: "Snapchat", color: Palette.stress),
        NotificationAppName(name: "Signal", color: Palette.oxygen),
        NotificationAppName(name: "Slack", color: Palette.sleep),
        NotificationAppName(name: "Teams", color: Palette.sleep),
        NotificationAppName(name: "Tether", color: Palette.accent),
    ]

    var body: some View {
        let names: [String] = Self.apps.map { $0.name }
        let spoken = "Apps to add: \(names.formatted(.list(type: .and)))."
        NotificationChipFlow(spacing: 8).callAsFunction {
            ForEach(Self.apps) { app in
                HStack(spacing: 6) {
                    Circle()
                        .fill(app.color)
                        .frame(width: 8, height: 8)
                    Text(app.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Palette.surfaceRaised, in: Capsule())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

/// Lays chips out in rows, starting a new row when one is full.
struct NotificationChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let widest = rows.map { $0.width }.max() ?? 0
        return CGSize(width: proposal.width ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), anchor: .topLeading,
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row {
        var indices: [Int] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if !current.indices.isEmpty && needed > width {
                rows.append(current)
                current = Row(indices: [index], y: current.y + current.height + spacing,
                              width: size.width, height: size.height)
            } else {
                current.indices.append(index)
                current.width = needed
                current.height = max(current.height, size.height)
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

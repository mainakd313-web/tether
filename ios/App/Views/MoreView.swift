// Settings: the band, the data kept on the iPhone, help and the log.
import Fit3Kit
import SwiftUI

struct MoreView: View {
    @EnvironmentObject private var band: BandManager
    @State private var confirmForget = false
    @State private var confirmDelete = false

    var body: some View {
        List {
            if band.hasBand {
                Section("Band") {
                    LabeledContent("Name", value: band.displayName)
                    if let firmware = band.firmware { LabeledContent("Software", value: firmware) }
                    if let battery = band.battery {
                        LabeledContent("Battery", value: "\(battery.percent)%\(battery.charging ? ", charging" : "")")
                    }
                    Button("Set the band's time from the iPhone") {
                        band.notice = band.syncBandClock() ? "The band's time is set." : "Connect the band first."
                    }
                    .disabled(!band.isReady)
                    Button("Forget this band", role: .destructive) { confirmForget = true }
                }
            }
            Section {
                if let last = band.store.lastSync {
                    LabeledContent("Last sync", value: last.formatted(date: .abbreviated, time: .shortened))
                }
                Button("Delete health data on this iPhone", role: .destructive) { confirmDelete = true }
            } header: {
                Text("Your data")
            } footer: {
                Text("Steps, heart rate, sleep, blood oxygen and stress stay on this iPhone. Nothing is uploaded.")
            }
            Section("Help") {
                NavigationLink("Messages and calls") { MessagesSetupView() }
                NavigationLink("If it won't connect") { ConnectHelpView() }
                NavigationLink("Log") { LogView() }
            }
            Section {
                LabeledContent("Version", value: BandManager.appVersion)
            } footer: {
                Text("Tether is free software under the GPL-3.0 license. It isn't made or endorsed by Samsung. Galaxy and Galaxy Fit are trademarks of Samsung Electronics.")
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Forget this band?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget band", role: .destructive) { band.forgetBand() }
        } message: {
            Text("Tether disconnects from the band and stops syncing it. Your health data stays on this iPhone.")
        }
        .confirmationDialog("Delete health data?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete health data", role: .destructive) { band.deleteData() }
        } message: {
            Text("This removes the steps, heart rate, sleep, blood oxygen and stress kept on this iPhone. It can't be undone.")
        }
    }
}

struct ConnectHelpView: View {
    var body: some View {
        List {
            Section {
                Text("Wake the band's screen and keep it next to the iPhone, then tap Try again.")
                Text("If that doesn't help, open Settings on the iPhone, then Bluetooth. If Galaxy Fit3 is listed, tap the info button next to it and choose Forget This Device. Then search for the band again in Tether. An old pairing saved on the iPhone is the usual cause.")
                Text("The band talks to one app at a time. If the Tether page is open in Bluefy, close it.")
                Text("Resetting the band (on the band: Settings, then Reset) is the last resort, because it erases data the band hasn't synced yet.")
            }
        }
        .navigationTitle("If it won't connect")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LogView: View {
    @ObservedObject private var logbook = Logbook.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(Array(logbook.lines.enumerated().reversed()), id: \.offset) { entry in
                    Text(entry.element)
                        .font(.caption2.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .textSelection(.enabled)
            .padding()
        }
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: logbook.fileURL) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Share the log")
            }
        }
    }
}

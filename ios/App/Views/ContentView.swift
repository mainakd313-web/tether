// Tether's root. The first time Tether opens (and once after the update that added it) it shows the guide:
// welcome, permissions, the band, notifications. After that, three tabs: Today, Health and Band. One notice at
// a time floats down from the top, for the whole app. Apple Health's page comes up over everything when Tether is
// waiting to ask for Apple Health, and the Version pop-up when the reminder that this install ends is tapped.
import SwiftUI
import UIKit

struct ContentView: View {
    @AppStorage("onboarding.done") private var onboardingDone = false
    @ObservedObject private var appleHealth = AppleHealth.shared
    @ObservedObject private var installer = UpdateInstaller.shared

    var body: some View {
        ZStack {
            if onboardingDone {
                RootTabs()
                    .transition(.opacity)
            } else {
                OnboardingView(onFinish: {
                    withMotion { onboardingDone = true }
                })
                .transition(.opacity)
            }
        }
        .overlay(alignment: .top) { NoticeToast() }
        .tint(Palette.accent)
        // A sheet doesn't take the tint of the page under it: without its own, its buttons are iOS's blue.
        .sheet(isPresented: $appleHealth.showSheet) {
            AppleHealthSheet().tint(Palette.accent)
        }
        .sheet(isPresented: $installer.showVersion) {
            VersionSheet().tint(Palette.accent)
        }
        .onOpenURL { url in
            UpdateInstaller.shared.opened(url)
            AppleHealth.shared.opened(url)
        }
    }
}

enum RootTab: Hashable {
    case today
    case health
    case band
}

/// Today, Health and Band, each with its own navigation. Today's band status opens the Band tab.
struct RootTabs: View {
    @State private var tab = RootTab.today

    var body: some View {
        TabView(selection: $tab) {
            Tab("Today", systemImage: "heart.text.square", value: RootTab.today) {
                TodayView(onOpenBand: { tab = .band })
            }
            Tab("Health", systemImage: "waveform.path.ecg", value: RootTab.health) {
                HealthTabView()
            }
            Tab("Band", systemImage: "applewatch.side.right", value: RootTab.band) {
                BandView()
            }
        }
    }
}

/// `band.notice` as a glass capsule that slides down from the top, is read out by VoiceOver and goes away
/// after 4 seconds (longer for a long one) or when tapped. Under Reduce Motion it only fades.
struct NoticeToast: View {
    @EnvironmentObject private var band: BandManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack {
            if let notice = band.notice {
                Button {
                    dismiss(notice)
                } label: {
                    Text(notice)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .glassEffect(.regular, in: .capsule)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 24)
                .padding(.top, 6)
                .id(notice)
                .transition(toastTransition)
                .task(id: notice) {
                    UIAccessibility.post(notification: .announcement, argument: notice)
                    let words = notice.split(separator: " ").count
                    try? await Task.sleep(for: .seconds(max(4, Double(words) * 0.5)))
                    if !Task.isCancelled { dismiss(notice) }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? Motion.reduced : Motion.smooth, value: band.notice)
    }

    private var toastTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .move(edge: .top).combined(with: .opacity)
    }

    /// Clears the notice, unless a newer one has replaced it meanwhile.
    private func dismiss(_ notice: String) {
        if band.notice == notice { band.notice = nil }
    }
}

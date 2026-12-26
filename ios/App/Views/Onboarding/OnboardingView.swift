// The guide Tether shows the first time it opens: welcome, permissions (iOS asks right away, no tap
// needed), the band, the notifications set-up and a summary. Steps that are already done show as done, so
// it also suits someone updating from an earlier version of Tether.
import SwiftUI

enum OnboardingStep: Int, CaseIterable {
    case welcome, permissions, band, notifications, done
}

struct OnboardingView: View {
    let onFinish: () -> Void

    @State private var step = OnboardingStep.welcome
    /// Keeps the place if iOS closes Tether while the person is away in Shortcuts.
    @SceneStorage("onboarding.step") private var savedStep = 0
    @State private var restored = false
    /// Which way the pages are moving, so each one slides in from the side it comes from.
    @State private var forward = true
    @State private var pending: OnboardingStep? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ZStack {
                page
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if step != .welcome {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            back()
                        } label: {
                            Label("Back", systemImage: "chevron.left")
                        }
                    }
                }
                ToolbarItem(placement: .principal) {
                    OnboardingDots(current: step.rawValue, count: OnboardingStep.allCases.count)
                }
            }
        }
        .onAppear {
            guard !restored else { return }
            restored = true
            step = OnboardingStep(rawValue: savedStep) ?? .welcome
        }
        .onChange(of: step) { _, new in
            savedStep = new.rawValue
        }
        .onChange(of: forward) { _, _ in
            // The page on screen has now been drawn with its new exit side: move.
            guard let next = pending else { return }
            pending = nil
            withMotion { step = next }
        }
    }

    @ViewBuilder
    private var page: some View {
        switch step {
        case .welcome:
            OnboardingWelcomePage(onNext: { go(to: .permissions) })
                .transition(pageTransition)
        case .permissions:
            OnboardingPermissionsPage(onNext: { go(to: .band) })
                .transition(pageTransition)
        case .band:
            OnboardingBandPage(onNext: { go(to: .notifications) })
                .transition(pageTransition)
        case .notifications:
            NotificationsSetupView(onboarding: true, onDone: { go(to: .done) })
                .transition(pageTransition)
        case .done:
            OnboardingDonePage(onFinish: onFinish)
                .transition(pageTransition)
        }
    }

    /// Pages slide in from the side they come from and out the other way; under Reduce Motion they fade.
    private var pageTransition: AnyTransition {
        if reduceMotion { return .opacity }
        let insertion: Edge = forward ? .trailing : .leading
        let removal: Edge = forward ? .leading : .trailing
        return .asymmetric(insertion: .move(edge: insertion).combined(with: .opacity),
                           removal: .move(edge: removal).combined(with: .opacity))
    }

    private func go(to next: OnboardingStep) {
        let ahead = next.rawValue > step.rawValue
        if ahead == forward {
            withMotion { step = next }
        } else {
            // A page leaves by the side it learned when it was last drawn, so turn round first and move
            // once that has been drawn (see onChange of forward).
            pending = next
            forward = ahead
        }
    }

    private func back() {
        guard let previous = OnboardingStep(rawValue: step.rawValue - 1) else { return }
        go(to: previous)
    }
}

/// Where the guide is: a dot per step, the current one longer and in Tether's green.
struct OnboardingDots: View {
    let current: Int
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? Palette.accent : Color.secondary.opacity(0.35))
                    .frame(width: index == current ? 18 : 7, height: 7)
            }
        }
        .animation(reduceMotion ? Motion.reduced : Motion.snappy, value: current)
        .accessibilityElement()
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}

/// A guide page's title and the line under it.
struct OnboardingHeader: View {
    let title: String
    var line: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.largeTitle.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let line {
                Text(line)
                    .font(.body)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }
}

/// The buttons at the bottom of a guide page, over a fade into the page colour.
struct OnboardingFooter<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 10) {
            content
        }
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(colors: [Palette.background.opacity(0), Palette.background],
                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.4))
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

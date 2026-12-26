// Backup, opened from Help and data: a copy of Tether's data in a folder picked in Files, once a day and again after a
// night or a workout, backing up now, and restoring a backup on this iPhone or a new one.
import Fit3Kit
import SwiftUI
import UniformTypeIdentifiers

struct BackupView: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var backups = BackupManager.shared
    @State private var importerShown = false
    @State private var importing = Picking.folder
    /// A backup that passed every check, waiting for the person to confirm the restore.
    @State private var opened: TetherBackup?
    @State private var confirmRestore = false
    @State private var confirmStop = false
    @State private var reading = false

    private enum Picking {
        case folder, backup
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.cards) {
                dailyCard
                    .appearReveal(0)
                restoreCard
                    .appearReveal(1)
                Text("Backups go only to the folder you choose. Tether doesn't upload them anywhere.")
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .appearReveal(2)
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 24)
        }
        .screenBackground()
        .navigationTitle("Backup")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importerShown,
                      allowedContentTypes: importing == .folder ? [UTType.folder] : [UTType.json]) { result in
            picked(result)
        }
        .confirmationDialog("Restore this backup?", isPresented: $confirmRestore, titleVisibility: .visible,
                            presenting: opened) { backup in
            Button("Restore", role: .destructive) {
                Task {
                    band.notice = await backups.restore(backup)
                    opened = nil
                }
            }
            Button("Cancel", role: .cancel) {
                opened = nil
            }
        } message: { backup in
            Text(restoreText(backup))
        }
        .confirmationDialog("Stop daily backups?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop daily backups", role: .destructive) {
                backups.stop()
            }
        } message: {
            Text("Tether stops saving to \(backups.folderName ?? "the folder"). The backups already there stay.")
        }
    }

    // MARK: Daily backup

    private var dailyCard: some View {
        Card(tint: Palette.accent) {
            CardTitle(title: "Daily backup", systemName: "externaldrive.fill", tint: Palette.accent)
            if let folder = backups.folderName {
                Text("Once a day, and again after a night or a workout, Tether saves your health data, profile, goals and picture to \(folder). It keeps one backup a day, the newest \(BackupManager.keep).")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                status
                Button {
                    Task { announce(await backups.backUpNow()) }
                } label: {
                    Label("Back up now", systemImage: "arrow.down.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(backups.working)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        changeButton
                        stopButton.fixedSize()
                    }
                    VStack(spacing: 10) {
                        changeButton
                        stopButton
                    }
                }
                .buttonStyle(.glass)
                .disabled(backups.working)
            } else {
                Text("Choose a folder in Files, and once a day Tether saves a copy of your health data, profile, goals and picture there. A folder in iCloud Drive keeps the copy safe if you change or lose your iPhone.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem = backups.problem {
                    problemLabel(problem)
                }
                Button {
                    choose(.folder)
                } label: {
                    Label("Choose a folder", systemImage: "folder.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            }
        }
    }

    private var changeButton: some View {
        Button {
            choose(.folder)
        } label: {
            Label("Change folder", systemImage: "folder")
                .frame(maxWidth: .infinity)
        }
    }

    private var stopButton: some View {
        Button(role: .destructive) {
            confirmStop = true
        } label: {
            Label("Stop", systemImage: "stop.circle")
                .frame(maxWidth: .infinity)
        }
    }

    /// How the last backup went.
    @ViewBuilder
    private var status: some View {
        if backups.working {
            HStack(spacing: 8) {
                ProgressView()
                Text("Working…")
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
            }
        } else if let problem = backups.problem {
            problemLabel(problem)
        } else if let last = backups.lastBackup {
            Label("The last backup was \(BackupManager.when(last)).", systemImage: "checkmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("No backup yet. Tether makes the first one once your band's data is here.")
                .font(.subheadline)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Says how a backup the person asked for went, and, in a folder just chosen, that an earlier one waits there to be
    /// restored. What went wrong is on the page (`status`).
    private func announce(_ written: Bool, chosen: Bool = false) {
        if written, let folder = backups.folderName {
            let more = " An earlier backup there has data this iPhone doesn't have. See Restore below."
            band.notice = "Backed up to \(folder)." + (chosen && !backups.earlier.isEmpty ? more : "")
        } else if !written, backups.isOn, !backups.working, backups.problem == nil {
            band.notice = "There's nothing to back up yet. Sync your band first, or restore a backup."
        }
    }

    private func problemLabel(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(Palette.statusFair.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Restore

    private var restoreCard: some View {
        Card {
            CardTitle(title: "Restore", systemName: "clock.arrow.circlepath", tint: Palette.sleep)
            Text("Adds a backup's health data to what's on this iPhone: the nights and workouts here stay. Its profile, goals and picture replace the ones here. Use it on a new iPhone, or after deleting Tether.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if let earlier = backups.earlier.first, let folder = backups.folderName {
                Label("The folder \(folder) has a backup made \(BackupManager.when(earlier)), with data this iPhone doesn't have. To add it, choose the file with that day and \"earlier\" in its name.", systemImage: "info.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if reading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Checking the backup…")
                        .font(.subheadline)
                        .foregroundStyle(Palette.quiet)
                }
            }
            Button {
                choose(.backup)
            } label: {
                Label("Choose a backup", systemImage: "doc.badge.clock")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .disabled(reading || backups.working)
        }
    }

    /// What the restore dialog says: when the backup was made, what comes with it and what happens to what's on this
    /// iPhone.
    private func restoreText(_ backup: TetherBackup) -> String {
        let now = Date()
        let counts = backup.health.counts(calendar: .current, now: now)
        let parts = [Self.count(counts.stepDays, "day", "days") + " of steps",
                     Self.count(counts.nights, "night", "nights") + " of sleep",
                     Self.count(counts.workouts, "workout", "workouts")]
        var text = "Made \(BackupManager.when(backup.created)), with \(parts.formatted(.list(type: .and))). "
        if backup.health.hasOnlyOldNights(calendar: .current, now: now) {
            text += "Its nights are from more than 30 days ago, so they show only in the weekly reports. "
        }
        text += "Its health data is added to what's on this iPhone: the nights and workouts here stay. "
            + "The profile, goals and picture here are replaced."
        if let folder = backups.folderName {
            text += " If there's data here now, it's saved to \(folder) first."
        }
        return text
    }

    private static func count(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n.formatted()) \(n == 1 ? one : many)"
    }

    // MARK: Picking

    private func choose(_ picking: Picking) {
        importing = picking
        importerShown = true
    }

    private func picked(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        switch importing {
        case .folder:
            Task { announce(await backups.useFolder(url), chosen: true) }
        case .backup:
            reading = true
            Task {
                let outcome = await backups.open(url)
                reading = false
                switch outcome {
                case .ready(let backup):
                    opened = backup
                    confirmRestore = true
                case .refused(let why):
                    band.notice = why
                }
            }
        }
    }
}

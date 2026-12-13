// Backup, opened from Help and data: a copy of Tether's data once a day in a folder picked in Files, backing
// up now, and restoring a backup on this iPhone or a new one.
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
                    .foregroundStyle(.secondary)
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
                Text("Once a day Tether saves your health data, profile, goals and picture to \(folder), and keeps the newest \(BackupManager.keep).")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                status
                Button {
                    Task {
                        if await backups.backUpNow() { band.notice = "Backed up to \(folder)." }
                    }
                } label: {
                    Label("Back up now", systemImage: "arrow.down.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(backups.working)
                HStack(spacing: 10) {
                    Button {
                        choose(.folder)
                    } label: {
                        Label("Change folder", systemImage: "folder")
                            .frame(maxWidth: .infinity)
                    }
                    Button(role: .destructive) {
                        confirmStop = true
                    } label: {
                        Label("Stop", systemImage: "stop.circle")
                            .frame(maxWidth: .infinity)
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

    /// How the last backup went.
    @ViewBuilder
    private var status: some View {
        if backups.working {
            HStack(spacing: 8) {
                ProgressView()
                Text("Working…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } else if let problem = backups.problem {
            problemLabel(problem)
        } else if let last = backups.lastBackup {
            Label("The last backup was \(BackupManager.when(last)).", systemImage: "checkmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("No backup yet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func problemLabel(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(Palette.statusFair)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Restore

    private var restoreCard: some View {
        Card {
            CardTitle(title: "Restore", systemName: "clock.arrow.circlepath", tint: Palette.sleep)
            Text("Put a backup's health data, profile, goals and picture on this iPhone, in place of what's here. Use it on a new iPhone, or after deleting Tether.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if reading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Checking the backup…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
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

    /// What the restore dialog says: when the backup was made, what it holds and what happens to this iPhone's data.
    private func restoreText(_ backup: TetherBackup) -> String {
        let counts = backup.health.counts(calendar: .current)
        let parts = [Self.count(counts.stepDays, "day", "days") + " of steps",
                     Self.count(counts.nights, "night", "nights") + " of sleep",
                     Self.count(counts.workouts, "workout", "workouts")]
        var text = "Made \(BackupManager.when(backup.created)), with \(parts.formatted(.list(type: .and))). "
            + "It replaces the health data, profile, goals and picture on this iPhone."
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
            Task {
                await backups.useFolder(url)
                if backups.problem == nil, let folder = backups.folderName { band.notice = "Backed up to \(folder)." }
            }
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

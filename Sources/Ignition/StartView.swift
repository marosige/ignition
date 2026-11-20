import SwiftUI
import IgnitionCore

/// The first launch, before there is any setup: one question, in the whole window.
struct StartView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 10) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 44)).foregroundStyle(.orange)
                        .frame(width: 92, height: 92)
                        .glassEffect(.regular, in: .rect(cornerRadius: 26))
                    Text("Welcome to Ignition").font(.largeTitle.bold())
                    Text("Ignition keeps your Mac's setup: apps, settings, Dock, Finder favorites, login items and configuration files. Back it up, and set up any Mac the same way later.")
                        .font(.title3).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 620)
                }
                HStack(alignment: .top, spacing: 16) {
                    StartCard(symbol: "externaldrive.badge.plus", color: .accentColor, title: "Back Up This Mac",
                              text: "You have no backup yet. Ignition lists what is on this Mac and you decide what to keep, one part at a time.") {
                        Button("Get Started") {
                            state.setSyncMode("local")
                            state.createProfile("base")
                            state.reloadProfiles()
                            state.navigate(to: .overview)
                        }
                        .buttonStyle(.glassProminent).controlSize(.large)
                    }
                    StartCard(symbol: "arrow.down.doc", color: .green, title: "Restore a Backup",
                              text: "You already have a backup, for example on a new Mac or after reinstalling. Nothing changes until you review and apply it.") {
                        HStack(spacing: 10) {
                            Button("From a File…") {
                                state.setSyncMode("local")
                                state.restoreBackupInteractively()
                            }
                            .buttonStyle(.glassProminent).controlSize(.large)
                            Button("From GitHub…") {
                                state.setSyncMode("github")
                                state.afterConnect = .apply
                                state.showConnection = true
                            }
                            .buttonStyle(.glass).controlSize(.large)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 760)
                Text("Profiles and GitHub sync can be switched on later in Settings.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(40)
            .frame(maxWidth: .infinity)
        }
    }
}

/// One of the two choices on the start screen: a big icon, what it is for, and its button(s).
private struct StartCard<Buttons: View>: View {
    let symbol: String
    let color: Color
    let title: String
    let text: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 34)).foregroundStyle(color)
                .frame(width: 64, height: 64)
                .glassEffect(.regular.tint(color.opacity(0.18)), in: .rect(cornerRadius: 18))
            Text(title).font(.title2.bold())
            Text(text).font(.body).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            buttons
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
}

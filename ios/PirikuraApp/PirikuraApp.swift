import PirikuraCore
import SwiftUI

@main
struct PirikuraApp: App {
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var push
    @State private var booth: BoothModel?
    @State private var destination: BoothRoute?
    @State private var profile = ProfileModel()
    @AppStorage("PirikuraWelcomed") private var welcomed = false
    @Environment(\.scenePhase) private var scenePhase

    private var presenceProject: UUID? {
        guard scenePhase == .active, destination != nil else { return nil }
        return booth?.project?.id
    }

    var body: some Scene {
        WindowGroup {
            Group {
                // The approved purikura journey. The earlier strip/room app (AppShell) stays compiled behind the
                // debug flag -PirikuraLegacyShell YES until its reusable parts are moved over.
                if UserDefaults.standard.bool(forKey: "PirikuraLegacyShell"), let booth {
                    AppShell(booth: booth, profile: profile, destination: $destination)
                } else {
                    PurikuraRoot(profile: profile)
                }
            }
            .tint(Color.pirikuraAccent)
            .modifier(AppSurface())
            .fullScreenCover(isPresented: Binding(get: { profile.needsSetup }, set: { _ in })) {
                Group {
                    if welcomed {
                        ProfileSetupView(model: profile) { profile.finishSetup() }
                    } else {
                        if UserDefaults.standard.bool(forKey: "PirikuraLegacyShell") {
                            WelcomeView { withAnimation { welcomed = true } }
                        } else {
                            PurikuraWelcome { withAnimation { welcomed = true } }
                        }
                    }
                }
                .tint(Color.pirikuraAccent)
                .modifier(AppSurface())
            }
            .task(id: scenePhase) {
                if scenePhase == .active { await profile.claimPendingName() }
            }
            .task {
                guard booth == nil else { return }
                let storeURL = URL.applicationSupportDirectory.appendingPathComponent("Pirikura-Drafts", isDirectory: true)
                if let store = try? DraftStore(root: storeURL) { booth = BoothModel(store: store) }
            }
            .task(id: presenceProject) {
                guard let project = presenceProject else { return }
                let client = RoomClient(origin: PirikuraEndpoint.origin)
                while !Task.isCancelled {
                    if let access = RoomKeychain.load(project), access.expires > Int(Date.now.timeIntervalSince1970) {
                        try? await client.sendPresence(access)
                    }
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
            }
        }
    }
}

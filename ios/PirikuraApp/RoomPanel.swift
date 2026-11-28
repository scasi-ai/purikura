import PirikuraCore
import SwiftUI

/// Who is in the room while the host shoots together: joined, waiting and how many frames are shared.
/// Shown beside the camera on iPad and under it on iPhone. Refreshes every few seconds while visible.
struct RoomPanel: View {
    let projectID: UUID
    @State private var snapshot: RoomSnapshot?
    @State private var offline = false
    private let client = RoomClient(origin: PirikuraEndpoint.origin)

    var body: some View {
        Group {
            if let snapshot {
                VStack(alignment: .leading, spacing: 8) {
                    let people = snapshot.members.filter { ["host", "approved", "pending"].contains($0.status) }
                    Label { Text("room.panelTitle \(people.filter { $0.status != "pending" }.count)") } icon: { Image(systemName: "person.2.fill") }
                        .font(.headline)
                    ForEach(people) { member in
                        HStack {
                            Text(verbatim: member.name).lineLimit(1)
                            Spacer()
                            if member.status == "pending" { StatusBadge(kind: .waiting) }
                            else if member.status == "host" { Text("room.hostLabel").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    Text("room.framesShared \(snapshot.admittedPreviews.count)").font(.footnote).foregroundStyle(.secondary)
                    if offline { StatusBadge(kind: .notSynced) }
                }
                .padding(14)
                .modifier(StudioPanel(cornerRadius: 18))
            }
        }
        .task {
            while !Task.isCancelled {
                guard let access = RoomKeychain.load(projectID), access.expires > Int(Date.now.timeIntervalSince1970) else {
                    snapshot = nil
                    return
                }
                do {
                    snapshot = try await client.snapshot(access)
                    offline = false
                } catch { offline = true }
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
    }
}

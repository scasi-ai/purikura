import PirikuraCore
import SwiftUI

struct MotionCameraView: View {
    let recipe: LookRecipe
    var passProp = false
    let accept: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var camera = CameraController()
    @State private var recording = false
    @State private var recordingStarted: Date?
    @State private var countdown: Int?
    @State private var issue = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let preview = camera.preview {
                    Image(decorative: preview, scale: 1).resizable().scaledToFit()
                        .accessibilityLabel(Text("media.filmPreview"))
                        .overlay {
                            if passProp {
                                HStack {
                                    handoffOutline
                                    Spacer()
                                    Image(systemName: "arrow.right.circle")
                                        .font(.largeTitle)
                                        .padding(8)
                                        .modifier(StudioPanel(cornerRadius: 999))
                                    Spacer()
                                    handoffOutline
                                }
                                .padding(.horizontal, 24)
                                .accessibilityHidden(true)
                            }
                        }
                }
                if passProp { Text("media.handoffCue").font(.headline) }
                if let countdown { Text(countdown, format: .number).font(.largeTitle.monospacedDigit()) }
                else if recording {
                    TimelineView(.periodic(from: .now, by: 0.25)) { context in
                        let elapsed = min(4, max(0, context.date.timeIntervalSince(recordingStarted ?? context.date)))
                        VStack(spacing: 6) {
                            Label("media.recordingVideo", systemImage: "record.circle").foregroundStyle(.red)
                            Text("media.clipTimer \(elapsed.formatted(.number.precision(.fractionLength(1))))")
                                .font(.title3.monospacedDigit())
                            ProgressView(value: elapsed, total: 4).frame(maxWidth: 220)
                        }
                    }
                }
                else {
                    Button("media.recordClip") { recording = true }
                        .buttonStyle(.pirikuraGlassProminent).disabled(!camera.isReady)
                }
                if issue || camera.isDenied { Text("camera.denied").foregroundStyle(.secondary) }
            }.padding()
            .navigationTitle("media.recordClip")
            .toolbar { Button("scan.cancel") { dismiss() } }
            .task {
                await camera.start()
                camera.matchInterface()
                camera.look(recipe)
            }
            .task(id: recording) {
                guard recording else { return }
                defer { recording = false; countdown = nil }
                do {
                    if passProp {
                        for count in stride(from: 3, through: 1, by: -1) {
                            countdown = count
                            try await Task.sleep(for: .seconds(1))
                        }
                        countdown = nil
                    }
                    recordingStarted = .now
                    defer { recordingStarted = nil }
                    let take = try await camera.recordClip()
                    try Task.checkCancellation()
                    accept(take)
                    dismiss()
                } catch is CancellationError {} catch { issue = true }
            }
            .onDisappear { camera.stop() }
        }
    }

    private var handoffOutline: some View {
        Circle()
            .strokeBorder(.white, style: StrokeStyle(lineWidth: 3, dash: [7, 5]))
            .modifier(StudioPanel(cornerRadius: 999))
            .frame(width: 52, height: 52)
    }
}

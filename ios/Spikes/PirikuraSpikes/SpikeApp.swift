import SwiftUI

/// Measurement app for the purikura spec's step 3 (single-phone spikes). It is not the product: it runs a fixed
/// suite on launch, shows a live preview of the composite, and prints the numbers for the UI test to collect.
@main
struct PirikuraSpikesApp: App {
    var body: some Scene {
        WindowGroup { SpikeView() }
    }
}

struct SpikeView: View {
    @State private var suite = SpikeSuite()
    @State private var forceMetal = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let frame = suite.preview {
                Image(decorative: frame, scale: 1).resizable().scaledToFit().ignoresSafeArea()
            }
            VStack {
                HStack(spacing: 12) {
                    GlassSample(label: "Liquid Glass", metal: false)
                    GlassSample(label: "Metal fallback", metal: true)
                }
                .padding(.top, 60)
                Spacer()
                ScrollView {
                    Text(suite.report)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("spike.results")
                }
                .frame(maxHeight: 280)
                .padding(10)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
                .padding()
            }
        }
        .task { await suite.run() }
    }
}

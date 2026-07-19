import SwiftUI

@main
struct M0LocalAIProbeApp: App {
    var body: some Scene {
        WindowGroup {
            M0ProbeView()
        }
    }
}

private struct M0ProbeView: View {
    @StateObject private var runner = M0ProbeRunner()

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text(runner.status)
                    .font(.title2.bold())

                ProgressView(value: runner.progress)

                Text(runner.detail)
                    .font(.body.monospaced())
                    .textSelection(.enabled)

                if let reportURL = runner.reportURL {
                    Text(reportURL.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                Spacer()
            }
            .padding(24)
            .navigationTitle("M0.1 2B Probe")
        }
        .task {
            await runner.run()
        }
    }
}

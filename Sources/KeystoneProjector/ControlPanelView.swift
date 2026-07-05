import SwiftUI

struct ControlPanelView: View {
    @ObservedObject var controller: AppController

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            displayPickers

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Keystone corners")
                    .font(.headline)
                Text("Drag a handle to move that corner of the desktop. Select one and use the arrow keys for fine adjustment.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                QuadEditorView(controller: controller)
            }

            calibrationControls

            HStack {
                Button("Reset corners") { controller.resetCorners() }
                Spacer()
                Button("Screen Recording settings…") {
                    controller.openScreenRecordingSettings()
                }
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Keystone Projector")
                .font(.title2).bold()
            HStack(spacing: 6) {
                Circle()
                    .fill(controller.status == "Projecting." ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                Text(controller.status)
                    .font(.callout)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var displayPickers: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Desktop (source)", selection: Binding(
                get: { controller.sourceID },
                set: { controller.setSource($0) }
            )) {
                ForEach(controller.screens) { screen in
                    Text(screenLabel(screen)).tag(screen.id)
                }
            }

            Picker("Projector (output)", selection: Binding(
                get: { controller.outputID },
                set: { controller.setOutput($0) }
            )) {
                ForEach(controller.screens) { screen in
                    Text(screenLabel(screen)).tag(screen.id)
                }
            }

            if controller.sourceID == controller.outputID && controller.screens.count > 1 {
                Label("Source and output are the same display.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(.orange)
            }

            Picker("Aspect ratio", selection: $controller.aspectMode) {
                ForEach(AspectMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Text(aspectHint)
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private var aspectHint: String {
        switch controller.aspectMode {
        case .fit: return "Whole desktop shown; black bars fill any leftover space."
        case .fill: return "Desktop fills the projector; overflowing edges are cropped."
        case .stretch: return "Desktop is stretched to fill; proportions may distort."
        }
    }

    private var calibrationControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Show calibration grid", isOn: $controller.showGrid)
            if controller.showGrid {
                HStack {
                    Text("Grid density")
                        .font(.caption)
                    Slider(value: $controller.gridDensity, in: 4...40, step: 1)
                    Text("\(Int(controller.gridDensity))")
                        .font(.caption.monospacedDigit())
                        .frame(width: 24, alignment: .trailing)
                }
            }
        }
    }

    private func screenLabel(_ screen: ScreenInfo) -> String {
        "\(screen.name) — \(screen.pixelWidth)×\(screen.pixelHeight)"
    }
}

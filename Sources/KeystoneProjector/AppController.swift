import AppKit
import MetalKit
import Combine
import simd

struct ScreenInfo: Identifiable, Hashable {
    let id: CGDirectDisplayID
    let name: String
    let pixelWidth: Int
    let pixelHeight: Int
}

/// How to reconcile a source/output aspect-ratio mismatch.
enum AspectMode: String, CaseIterable, Identifiable, Codable {
    case fit      // Preserve aspect, letterbox/pillarbox with black bars.
    case fill     // Preserve aspect, crop the overflowing edges.
    case stretch  // Ignore aspect, stretch to fill (fastest, may distort).

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fit: return "Fit (black bars)"
        case .fill: return "Fill (crop)"
        case .stretch: return "Stretch"
        }
    }
}

/// Central, observable state for the app. Owns the capture pipeline, the
/// renderer, and the fullscreen projector window, and is the single source of
/// truth the SwiftUI control panel binds to.
final class AppController: ObservableObject {

    // Keystone geometry: 4 corners in projector space [0,1],
    // ordered top-left, top-right, bottom-right, bottom-left.
    @Published var corners: [SIMD2<Float>] = AppController.defaultCorners

    @Published var showGrid: Bool = false { didSet { save() } }
    @Published var gridDensity: Float = 12 { didSet { save() } }
    @Published var aspectMode: AspectMode = .fit { didSet { save() } }

    @Published private(set) var screens: [ScreenInfo] = []
    @Published var sourceID: CGDirectDisplayID = 0
    @Published var outputID: CGDirectDisplayID = 0
    @Published private(set) var status: String = "Idle"

    private let capture = ScreenCaptureManager()
    private(set) var renderer: MetalRenderer!
    private var projectorWindow: NSWindow?

    static var defaultCorners: [SIMD2<Float>] {
        [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
    }

    init() {
        renderer = MetalRenderer(controller: self)
        capture.onFrame = { [weak self] pixelBuffer in
            self?.renderer.enqueue(pixelBuffer: pixelBuffer)
        }
        capture.onStatus = { [weak self] message in
            self?.status = message
        }

        load()
        refreshScreens()
        pickInitialDisplays()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    // MARK: - Lifecycle

    /// Begin projecting with the currently selected source & output displays.
    func start() {
        guard renderer != nil else {
            status = "Metal is unavailable on this Mac."
            return
        }
        rebuildProjectorWindow()
        restartCapture()
    }

    func stop() {
        capture.stop()
        projectorWindow?.orderOut(nil)
        projectorWindow = nil
    }

    // MARK: - Display selection

    @objc private func screensChanged() {
        refreshScreens()
        // If a chosen display disappeared, fall back to sensible defaults.
        if !screens.contains(where: { $0.id == sourceID }) ||
            !screens.contains(where: { $0.id == outputID }) {
            pickInitialDisplays()
        }
        start()
    }

    func refreshScreens() {
        screens = NSScreen.screens.map { screen in
            let size = screen.pixelSize
            return ScreenInfo(
                id: screen.displayID,
                name: screen.localizedNameOrFallback,
                pixelWidth: Int(size.width),
                pixelHeight: Int(size.height)
            )
        }
    }

    private func pickInitialDisplays() {
        guard !screens.isEmpty else { return }
        let mainID = NSScreen.main?.displayID ?? screens[0].id
        if !screens.contains(where: { $0.id == sourceID }) {
            sourceID = mainID
        }
        if !screens.contains(where: { $0.id == outputID }) {
            // Prefer an external display distinct from the source.
            outputID = screens.first(where: { $0.id != sourceID })?.id ?? sourceID
        }
    }

    func setSource(_ id: CGDirectDisplayID) {
        guard id != sourceID else { return }
        sourceID = id
        restartCapture()
    }

    func setOutput(_ id: CGDirectDisplayID) {
        guard id != outputID else { return }
        outputID = id
        rebuildProjectorWindow()
    }

    // MARK: - Capture / window plumbing

    private func restartCapture() {
        guard let source = screens.first(where: { $0.id == sourceID }) else {
            status = "Select a source display."
            return
        }
        status = "Requesting screen recording…"
        capture.start(displayID: sourceID,
                      pixelWidth: source.pixelWidth,
                      pixelHeight: source.pixelHeight)
    }

    private func rebuildProjectorWindow() {
        projectorWindow?.orderOut(nil)
        projectorWindow = nil

        // Refuse to blanket the source display with the fullscreen output — it
        // would sit above (and hide) the control panel and lock the operator out.
        guard outputID != sourceID else {
            status = "Connect a projector as a second display and pick it as the output."
            return
        }

        guard let screen = NSScreen.screens.first(where: { $0.displayID == outputID }) else {
            status = "Select an output display."
            return
        }
        projectorWindow = makeProjectorWindow(on: screen)
    }

    private func makeProjectorWindow(on screen: NSScreen) -> NSWindow {
        let window = NSWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false,
            screen: screen
        )
        // Float above the menu bar / dock so the projector shows only our output.
        window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.backgroundColor = .black
        window.isOpaque = true
        window.ignoresMouseEvents = true
        window.setFrame(screen.frame, display: true)

        let metalView = MTKView(frame: CGRect(origin: .zero, size: screen.frame.size),
                                device: renderer.device)
        metalView.delegate = renderer
        metalView.colorPixelFormat = .bgra8Unorm
        metalView.framebufferOnly = true
        metalView.preferredFramesPerSecond = 60
        metalView.isPaused = false
        metalView.enableSetNeedsDisplay = false
        metalView.autoResizeDrawable = true

        window.contentView = metalView
        window.orderFrontRegardless()
        return window
    }

    /// The source desktop's pixel aspect ratio (width / height).
    var sourceAspect: Float {
        guard let source = screens.first(where: { $0.id == sourceID }),
              source.pixelHeight > 0 else {
            return 16.0 / 9.0
        }
        return Float(source.pixelWidth) / Float(source.pixelHeight)
    }

    /// Grid cell frequency (cells across width, cells across height) chosen so
    /// that every cell is square in the source desktop's real proportions.
    /// `gridDensity` sets the number of cells across the width.
    var gridFrequency: SIMD2<Float> {
        let aspect = sourceAspect
        guard aspect > 0, aspect.isFinite else { return SIMD2(gridDensity, gridDensity) }
        return SIMD2(gridDensity, gridDensity / aspect)
    }

    // MARK: - Aspect ratio

    /// Per-axis scale applied to the source sampling coordinates so that content
    /// keeps its proportions when the source and output displays differ in shape.
    ///
    /// The scale is applied around the centre of the source: values > 1 sample
    /// beyond the image (black bars), values < 1 sample a sub-region (crop).
    var aspectScale: SIMD2<Float> {
        guard aspectMode != .stretch,
              let source = screens.first(where: { $0.id == sourceID }),
              let output = screens.first(where: { $0.id == outputID }),
              source.pixelHeight > 0, output.pixelHeight > 0 else {
            return SIMD2(1, 1)
        }
        let sourceAspect = Float(source.pixelWidth) / Float(source.pixelHeight)
        let outputAspect = Float(output.pixelWidth) / Float(output.pixelHeight)
        let r = sourceAspect / outputAspect
        guard r.isFinite, r > 0 else { return SIMD2(1, 1) }

        switch aspectMode {
        case .fit:
            return SIMD2(max(1, 1 / r), max(1, r))
        case .fill:
            return SIMD2(min(1, 1 / r), min(1, r))
        case .stretch:
            return SIMD2(1, 1)
        }
    }

    // MARK: - Corner editing

    func resetCorners() {
        corners = AppController.defaultCorners
        save()
    }

    /// Nudge a single corner by a small amount (used by keyboard fine-tuning).
    func nudge(corner index: Int, dx: Float, dy: Float) {
        guard corners.indices.contains(index) else { return }
        var updated = corners
        let p = updated[index]
        updated[index] = SIMD2(clampCoord(p.x + dx), clampCoord(p.y + dy))
        corners = updated
        save()
    }

    func clampCoord(_ value: Float) -> Float {
        min(max(value, -0.25), 1.25)
    }

    // MARK: - Persistence

    private struct Preset: Codable {
        var corners: [[Float]]
        var showGrid: Bool
        var gridDensity: Float
        var aspectMode: AspectMode?
    }

    private static let defaultsKey = "com.keystoneprojector.preset"

    func save() {
        let preset = Preset(
            corners: corners.map { [$0.x, $0.y] },
            showGrid: showGrid,
            gridDensity: gridDensity,
            aspectMode: aspectMode
        )
        if let data = try? JSONEncoder().encode(preset) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
              let preset = try? JSONDecoder().decode(Preset.self, from: data) else {
            return
        }
        if preset.corners.count == 4 {
            corners = preset.corners.map { SIMD2($0[0], $0[1]) }
        }
        showGrid = preset.showGrid
        gridDensity = preset.gridDensity
        aspectMode = preset.aspectMode ?? .fit
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

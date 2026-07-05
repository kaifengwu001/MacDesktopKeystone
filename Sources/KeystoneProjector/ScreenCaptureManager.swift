import ScreenCaptureKit
import CoreMedia
import CoreVideo
import AppKit

/// Captures a single display in real time via ScreenCaptureKit and forwards
/// each frame's pixel buffer to the renderer.
final class ScreenCaptureManager: NSObject, SCStreamOutput, SCStreamDelegate {

    private var stream: SCStream?
    private let sampleQueue = DispatchQueue(label: "com.keystoneprojector.capture")

    /// Called on the capture queue for every completed frame.
    var onFrame: ((CVPixelBuffer) -> Void)?
    /// Called on the main queue with a human-readable error / status.
    var onStatus: ((String) -> Void)?

    /// Starts (or restarts) capture of the given display at the given pixel size.
    func start(displayID: CGDirectDisplayID, pixelWidth: Int, pixelHeight: Int) {
        stop()

        Task { [weak self] in
            guard let self else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(
                    false,
                    onScreenWindowsOnly: true
                )

                guard let display = content.displays.first(where: { $0.displayID == displayID })
                    ?? content.displays.first else {
                    await self.report("No capturable display was found.")
                    return
                }

                // Exclude our own windows so the control panel (and any overlay)
                // is never fed into the projected image.
                let myApp = content.applications.first {
                    $0.processID == ProcessInfo.processInfo.processIdentifier
                }
                let filter: SCContentFilter
                if let myApp {
                    filter = SCContentFilter(display: display,
                                             excludingApplications: [myApp],
                                             exceptingWindows: [])
                } else {
                    filter = SCContentFilter(display: display, excludingWindows: [])
                }

                let config = SCStreamConfiguration()
                config.width = max(pixelWidth, Int(display.width))
                config.height = max(pixelHeight, Int(display.height))
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
                config.queueDepth = 5
                config.showsCursor = true
                config.colorSpaceName = CGColorSpace.sRGB

                let stream = SCStream(filter: filter, configuration: config, delegate: self)
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.sampleQueue)
                try await stream.startCapture()
                self.stream = stream
                await self.report("Projecting.")
            } catch {
                await self.report(Self.friendlyError(error))
            }
        }
    }

    func stop() {
        stream?.stopCapture(completionHandler: { _ in })
        stream = nil
    }

    @MainActor
    private func report(_ message: String) {
        onStatus?(message)
    }

    private static func friendlyError(_ error: Error) -> String {
        let ns = error as NSError
        // TCC / permission denials surface as SCStream errors.
        if ns.domain == SCStreamError.errorDomain {
            return "Screen Recording permission is required. Enable it in System Settings › Privacy & Security › Screen Recording, then relaunch."
        }
        return "Capture error: \(error.localizedDescription)"
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream,
                didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }

        // Only forward frames whose content actually changed / is complete.
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(
                sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first,
              let rawStatus = info[.status] as? Int,
              let status = SCFrameStatus(rawValue: rawStatus),
              status == .complete else {
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(pixelBuffer)
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            self?.onStatus?(Self.friendlyError(error))
        }
    }
}

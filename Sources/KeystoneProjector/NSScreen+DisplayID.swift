import AppKit

extension NSScreen {
    /// The CoreGraphics display ID backing this screen, used to line NSScreen
    /// up with ScreenCaptureKit's `SCDisplay`.
    var displayID: CGDirectDisplayID {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return (deviceDescription[key] as? NSNumber)?.uint32Value ?? 0
    }

    /// Full backing (pixel) size of the screen.
    var pixelSize: CGSize {
        CGSize(width: frame.width * backingScaleFactor,
               height: frame.height * backingScaleFactor)
    }

    var localizedNameOrFallback: String {
        let name = localizedName
        return name.isEmpty ? "Display \(displayID)" : name
    }
}

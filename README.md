# Keystone Projector

A tiny macOS app that applies a software **4-point keystone** (perspective /
projective) correction to your desktop and sends the warped image to a
projector connected as a second display. Useful when the projector itself has
little or no keystone adjustment.

It works by capturing your main display in real time with **ScreenCaptureKit**,
warping every frame on the GPU with **Metal** using a projective homography, and
presenting the result fullscreen on the projector display. You keep working on
your Mac normally; the projector shows a pre-distorted copy that lands square on
the wall.

## Requirements

- macOS 13 (Ventura) or newer
- A projector / second display connected (extended, not mirrored)
- Screen Recording permission (macOS will prompt on first launch)

## Build & run

```bash
# Build a proper .app bundle (needed so the Screen Recording permission sticks)
./scripts/build_app.sh
open build/KeystoneProjector.app
```

For quick development you can also run it straight from SwiftPM, though the
permission prompt will attach to the terminal binary:

```bash
swift run
```

## Using it

1. Launch the app. A small control panel appears on your Mac's display.
2. Grant **Screen Recording** permission when prompted
   (System Settings › Privacy & Security › Screen Recording), then relaunch.
3. Pick your **Desktop (source)** display and your **Projector (output)**
   display in the two menus. A black fullscreen window takes over the projector.
4. Choose an **Aspect ratio** mode if the two displays are shaped differently:
   - **Fit (black bars)** — show the whole desktop, padding leftover space.
   - **Fill (crop)** — fill the projector, cropping the overflowing edges.
   - **Stretch** — fill by stretching (may distort proportions).
5. Turn on **Show calibration grid** so you can see the edges clearly.
6. Drag the four corner handles (TL / TR / BR / BL) in the control panel until
   the projected picture is a perfect rectangle on the wall. Click a handle and
   use the **arrow keys** for pixel-fine adjustment.
7. Turn the grid off. Your settings are saved automatically and restored next
   launch.

The aspect correction is applied to the source *before* the keystone warp, so
any black bars or cropping follow the warp along with the content.

Press **⌘Q** to quit.

## How it works

| File | Responsibility |
|------|----------------|
| `Homography.swift` | Heckbert square→quad projective mapping + inverse |
| `MetalShaders.swift` | Full-screen shader that inverse-maps each output pixel to the source (artefact-free perspective) plus the calibration grid |
| `MetalRenderer.swift` | Turns captured `CVPixelBuffer`s into textures and draws the warp |
| `ScreenCaptureManager.swift` | Real-time display capture via ScreenCaptureKit |
| `AppController.swift` | State, display selection, persistence, projector window |
| `ControlPanelView.swift` / `QuadEditorView.swift` | SwiftUI UI + draggable corner editor |

The perspective warp is done as an **inverse homography per output pixel** in
the fragment shader rather than by drawing a textured quad, which avoids the
diagonal seam you get from naive two-triangle texturing.

## Notes / limitations

- Source and output must be **different** displays. If they're the same, the app
  declines to cover the screen (it would hide its own controls).
- Capture excludes this app's own windows, so the control panel is never fed
  back into the projected image.
- This borrows the public-domain Heckbert projective-mapping algorithm and the
  standard ScreenCaptureKit + Metal texture-cache capture pattern.

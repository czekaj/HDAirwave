import AppKit

// Writes the README's screenshots from sample channels and local sample video.
// scripts/make-screenshots.py runs it:
//   HDAirwave --screenshots <folder> --sample <file.ts, or a folder of 4.1.ts, 9.1.ts, 2.1.ts>
// Nothing here contacts a tuner or the guide service. Only this app's own windows
// are captured, which needs no screen recording permission.
@MainActor
final class ScreenshotMaker {
    private let model: AppModel
    private let folder: URL
    private var timer: Timer?
    private var step = 0, ticks = 0, total = 0

    init(model: AppModel, folder: URL) { self.model = model; self.folder = folder }

    func start() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.advance() }
        }
    }

    private func advance() {
        ticks += 1; total += 1
        if total > 120 { finish("Screenshots timed out at step \(step)"); return }
        guard let main = model.mainWindow else { return }
        switch step {
        case 0:
            guard model.player.ready, model.channels.count > 1 else { return }
            main.setContentSize(NSSize(width: 1280, height: 800))
            if let screen = main.screen?.visibleFrame {
                // Away from the pointer, so nothing looks pointed at.
                main.setFrameOrigin(NSPoint(x: NSEvent.mouseLocation.x < screen.midX ? screen.maxX - main.frame.width : screen.minX, y: screen.midY - main.frame.height / 2))
            }
            next()
        case 1:   // time for the program pictures to load
            guard ticks >= 5 else { return }
            save([main], as: "on-now"); watch("4.1"); next()
        case 2:
            guard model.player.state == .playing, ticks >= 10 else { return }
            model.showControls(); next()
        case 3:
            guard ticks >= 2 else { return }
            save([main], as: "player"); watch("9.1"); next()
        case 4:   // let the picture settle and a signal reading arrive
            guard model.player.state == .playing, ticks >= 12 else { return }
            model.showControls(); model.showingSignal = true; next()
        case 5:
            guard ticks >= 3 else { return }
            let popover = NSApp.windows.filter { $0.isVisible && $0 !== main && $0.className.contains("Popover") }
            save([main] + popover, as: "signal"); model.showingSignal = false; model.screen = .guide; next()
        case 6:
            guard ticks >= 4 else { return }
            save([main], as: "guide"); model.screen = .watch; model.showingSettings = true; next()
        case 7:
            guard ticks >= 4, let sheet = main.attachedSheet else { return }
            save([sheet], as: "settings"); model.showingSettings = false; watch("2.1"); next()
        case 8:   // the full screen layout, shown in the window so the display is left alone
            guard model.player.state == .playing, ticks >= 8 else { return }
            model.isFullScreen = true; next()
        case 9:
            guard ticks >= 3 else { return }
            save([main], as: "full-screen-controls"); model.hideControls(); next()
        case 10:
            guard ticks >= 2 else { return }
            save([main], as: "full-screen"); model.isFullScreen = false; next()
        case 11:
            guard ticks >= 3 else { return }
            model.miniPlayer.show(); next()
        case 12:
            guard ticks >= 5, let mini = model.miniPlayer.window else { return }
            save([mini], as: "mini-player"); finish(nil)
        default: break
        }
    }

    private func watch(_ number: String) {
        if let channel = model.channels.first(where: { $0.number == number }) ?? model.channels.first { model.watch(channel) }
    }

    private func next() { step += 1; ticks = 0 }

    private func save(_ windows: [NSWindow], as name: String) {
        // Each window is captured on its own and drawn where it sits on screen.
        let captures = windows.compactMap { window -> (CGImage, NSRect)? in
            CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.bestResolution, .boundsIgnoreFraming]).map { ($0, window.frame) }
        }
        let bounds = captures.reduce(NSRect.null) { $0.union($1.1) }
        let scale = captures.first.map { CGFloat($0.0.width) / $0.1.width } ?? 2
        var image: CGImage?
        if captures.count == windows.count, !bounds.isNull,
           let context = CGContext(data: nil, width: Int(bounds.width * scale), height: Int(bounds.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            for (capture, frame) in captures {
                context.draw(capture, in: CGRect(x: (frame.minX - bounds.minX) * scale, y: (frame.minY - bounds.minY) * scale, width: frame.width * scale, height: frame.height * scale))
            }
            image = context.makeImage()
        }
        guard let image, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            print("Screenshot \(name) could not be captured"); return
        }
        try? data.write(to: folder.appendingPathComponent("\(name).png"))
        print("Saved \(name).png \(image.width)x\(image.height)")
    }

    private func finish(_ error: String?) {
        timer?.invalidate(); timer = nil
        if let error { print(error) }
        NSApp.terminate(nil)
    }
}

import AppKit

/// Read only public presentation flags and window geometry, not window titles,
/// pixels, or Accessibility attributes. All comparisons use Quartz coordinates.
enum FullScreenDetector {
    struct Window {
        let pid: pid_t
        let level: Int
        let rect: CGRect
        var alpha: Double = 1
    }

    static func isFullScreen(on screen: NSScreen?, space: SpaceEvidence = .unknown,
                             readLevel: (NSScreen, SpaceEvidence) -> Int? = {
                                 FullScreenDetector.coveringWindowLevel(on: $0, space: $1)
                             }) -> Bool {
        guard let screen else { return false }
        // Display-local evidence guarantees at least the native level. A shared
        // Space or a borderless player still needs fresh window geometry.
        return space == .fullScreenOnDisplay || readLevel(screen, space) != nil
    }

    enum SpaceEvidence: Equatable { case unknown, fullScreenOnDisplay, sharedFullScreenSpace }

    static func coveringWindowLevel(on screen: NSScreen?, space: SpaceEvidence = .unknown) -> Int? {
        guard let screen else { return nil }
        guard let primary = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID),
              let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            return space == .fullScreenOnDisplay ? 0 : nil
        }
        func quartz(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        let windows = relevantWindows(in: list as NSArray, frontmostPID: frontmostPID,
                                      ownPID: ProcessInfo.processInfo.processIdentifier)
        return coveringWindowLevel(windows: windows, frontmostPID: frontmostPID,
                                   display: quartz(screen.frame), workArea: quartz(screen.visibleFrame),
                                   topInset: screen.safeAreaInsets.top, options: NSApp.currentSystemPresentationOptions, space: space)
    }

    // Avoid bridging the full list (including unrelated metadata) to Swift
    // dictionaries. Only the foreground owner's windows and the system menu
    // bar can affect the decision. Preserve front-to-back order across both.
    static func relevantWindows(in list: NSArray, frontmostPID: pid_t, ownPID: pid_t) -> [Window] {
        let menuLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        var result: [Window] = []
        for case let info as NSDictionary in list {
            guard let pid = info[kCGWindowOwnerPID] as? pid_t, pid != ownPID,
                  let layer = info[kCGWindowLayer] as? Int, layer >= 0,
                  pid == frontmostPID || layer == menuLevel,
                  let bounds = info[kCGWindowBounds] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), !rect.isEmpty else { continue }
            result.append(Window(pid: pid, level: layer, rect: rect, alpha: info[kCGWindowAlpha] as? Double ?? 1))
        }
        return result
    }

    /// Quartz returns windows front to back. A global presentation flag belongs
    /// to the active application, not to every screen with a display-sized window.
    static func coveringWindowLevel(windows: [Window], frontmostPID: pid_t?, display: CGRect, workArea: CGRect,
                                    topInset: CGFloat, options: NSApplication.PresentationOptions,
                                    space: SpaceEvidence = .unknown) -> Int? {
        // A display-local Space reading is stronger than global presentation
        // flags, which some native fullscreen apps never set (or briefly unset).
        let ownsFullScreenSpace = space == .fullScreenOnDisplay
        let nativeLevel: Int? = ownsFullScreenSpace ? 0 : nil
        guard let frontmostPID else { return nativeLevel }
        let front = windows.filter { $0.pid == frontmostPID && $0.alpha > 0.9 }
        let menuLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        let menuOnDisplay = windows.contains { w in
            w.level == menuLevel && w.alpha > 0.05 && coversWidth(w.rect, display: display) &&
                abs(w.rect.minY - display.minY) <= 2 && w.rect.height > 2 && w.rect.height <= max(64, topInset + 2)
        }
        // Hide + auto-hide are also possible without a native fullscreen Space.
        // Two auto-hide flags alone are desktop preferences, not positive evidence.
        let immersive = !options.intersection([.hideMenuBar, .hideDock]).isEmpty &&
            !options.intersection([.hideMenuBar, .autoHideMenuBar]).isEmpty &&
            !options.intersection([.hideDock, .autoHideDock]).isEmpty
        let activeWindow = front.first { $0.level == 0 }
        let onActiveDisplay = activeWindow.map { display.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) } ?? false
        let confirmed = ownsFullScreenSpace ||
            (onActiveDisplay && (space == .sharedFullScreenSpace || options.contains(.fullScreen) || immersive))

        // With positive system evidence, a fullscreen surface can begin below a
        // physical camera; briefly revealing the menu must not reclassify the Space.
        // Without it, a menubar or the desktop work area explains ordinary Fill.
        guard confirmed || !menuOnDisplay else { return nil }
        let desktopCanFillScreen = coversDisplay(workArea, display: display, topInset: 0)
        let candidates = front.filter { w in
            w.level != menuLevel && coversWidth(w.rect, display: display) &&
                w.rect.minY >= display.minY - 2 && w.rect.maxY <= display.maxY + 2 && w.rect.intersects(display) &&
                (confirmed || !desktopCanFillScreen || w.level > 0)
        }
        // Elevated players cannot be ordinary Fill. Browsers may instead split
        // their presentation into toolbar/content bands. Use the highest level
        // touching the top reveal region, not an unrelated bottom control strip.
        let elevated = candidates.filter { $0.level > 0 }
        guard coversDisplay(candidates.map(\.rect), display: display, topInset: confirmed ? topInset : 0) ||
                coversDisplay(elevated.map(\.rect), display: display, topInset: topInset) else { return nativeLevel }
        return candidates.filter { $0.rect.minY <= display.minY + topInset + 2 }.map(\.level).max() ?? nativeLevel
    }

    private static func coversWidth(_ window: CGRect, display: CGRect) -> Bool {
        abs(window.minX - display.minX) <= 2 && abs(window.maxX - display.maxX) <= 2
    }

    static func coversDisplay(_ windows: [CGRect], display: CGRect, topInset: CGFloat) -> Bool {
        let bands = windows.filter {
            coversWidth($0, display: display) && $0.minY >= display.minY - 2 && $0.maxY <= display.maxY + 2 && $0.intersects(display)
        }.sorted { $0.minY < $1.minY }
        var coveredEnd = display.minY + max(0, topInset)
        for band in bands {
            guard band.minY <= coveredEnd + 2 else { return false }
            coveredEnd = max(coveredEnd, band.maxY)
            if coveredEnd >= display.maxY - 2 { return true }
        }
        return false
    }

    static func coversDisplay(_ window: CGRect, display: CGRect, topInset: CGFloat) -> Bool {
        coversWidth(window, display: display) && abs(window.maxY - display.maxY) <= 2 &&
            window.minY <= display.minY + max(0, topInset) + 2 && window.minY >= display.minY - 2
    }
}

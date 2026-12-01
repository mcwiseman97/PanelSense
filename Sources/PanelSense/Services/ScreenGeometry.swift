import AppKit

extension NSScreen {
    var displayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    var displayName: String { localizedName }
}

enum ScreenGeometry {
    static func screen(withCursor p: CGPoint = NSEvent.mouseLocation) -> NSScreen? {
        NSScreen.screens.first { $0.frame.insetBy(dx: -2, dy: -2).contains(p) } ?? NSScreen.main
    }

    /// Whether the given edge of this screen touches no other display (so the cursor can pin against it).
    static func edgeIsExposed(_ edge: EdgeSide, of s: NSScreen) -> Bool {
        let f = s.frame
        for o in NSScreen.screens where o !== s {
            let of = o.frame
            guard of.minY < f.maxY, of.maxY > f.minY else { continue }
            if edge == .right, abs(of.minX - f.maxX) < 2 { return false }
            if edge == .left, abs(of.maxX - f.minX) < 2 { return false }
        }
        return true
    }

    /// True when some other app's window covers this whole screen (a full-screen app).
    static func hasFullScreenApp(on s: NSScreen) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        let mainH = NSScreen.screens.first?.frame.height ?? s.frame.height
        let cg = CGRect(x: s.frame.minX, y: mainH - s.frame.maxY, width: s.frame.width, height: s.frame.height)
        let me = ProcessInfo.processInfo.processIdentifier
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? Int32) != me,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            if abs(r.minX - cg.minX) < 2, abs(r.minY - cg.minY) < 2, abs(r.width - cg.width) < 2, abs(r.height - cg.height) < 2 { return true }
        }
        return false
    }
}

import CoreGraphics
import Foundation

struct WindowTarget {
    let windowID: CGWindowID
    let rect: CGRect
    let title: String
    let ownerName: String

    static func onScreenWindows() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
    }

    static func onDisplay(_ displayBounds: CGRect, from windows: [[String: Any]],
                          excluding ownPID: pid_t) -> [WindowTarget] {
        windows.compactMap { window in
            guard let id = window[kCGWindowNumber as String] as? NSNumber,
                  let pid = window[kCGWindowOwnerPID as String] as? NSNumber, pid.int32Value != ownPID,
                  let layer = window[kCGWindowLayer as String] as? NSNumber, layer.intValue == 0,
                  let alpha = window[kCGWindowAlpha as String] as? NSNumber, alpha.doubleValue > 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let globalRect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  globalRect.width >= 16, globalRect.height >= 16 else { return nil }

            let visible = globalRect.intersection(displayBounds)
            guard !visible.isEmpty else { return nil }
            return WindowTarget(windowID: id.uint32Value,
                                rect: visible.offsetBy(dx: -displayBounds.minX, dy: -displayBounds.minY),
                                title: window[kCGWindowName as String] as? String ?? "",
                                ownerName: window[kCGWindowOwnerName as String] as? String ?? "")
        }
    }
}

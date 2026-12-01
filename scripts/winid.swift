import CoreGraphics
import Foundation
let owner = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "PanelSense"
let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
for w in l where (w["kCGWindowOwnerName"] as? String) == owner && (w["kCGWindowLayer"] as? Int ?? 0) >= 0 {
    let b = w["kCGWindowBounds"] as! [String: CGFloat]
    if b["Width"]! > 100 { print(w["kCGWindowNumber"]!); break }
}

// Dev helper: move the cursor. usage: warp x y   (global coords, origin top-left of main display)
import CoreGraphics
import Foundation
let a = CommandLine.arguments
CGWarpMouseCursorPosition(CGPoint(x: Double(a[1])!, y: Double(a[2])!))
CGAssociateMouseAndMouseCursorPosition(1)

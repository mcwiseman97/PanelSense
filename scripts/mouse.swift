// Dev helper: post synthetic mouse events (global coords, origin top-left of the main display).
//   mouse move x y
//   mouse path x1 y1 x2 y2 steps ms [drag]      (moves, or drags with the left button held)
//   mouse click x y [holdMs]
//   mouse wiggle cx cy radius loops ms [drag]
import CoreGraphics
import Foundation

let a = CommandLine.arguments
func d(_ i: Int) -> Double { Double(a[i])! }
func post(_ type: CGEventType, _ p: CGPoint, _ button: CGMouseButton = .left) {
    let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: button)!
    e.post(tap: .cghidEventTap)
}
func pause(_ ms: Double) { usleep(UInt32(ms * 1000)) }

switch a[1] {
case "move": post(.mouseMoved, CGPoint(x: d(2), y: d(3)))
case "click":
    let p = CGPoint(x: d(2), y: d(3))
    post(.mouseMoved, p); pause(30); post(.leftMouseDown, p); pause(a.count > 4 ? d(4) : 60); post(.leftMouseUp, p)
case "path":
    let (x1, y1, x2, y2, n, ms) = (d(2), d(3), d(4), d(5), Int(d(6)), d(7))
    let drag = a.count > 8
    var p = CGPoint(x: x1, y: y1)
    post(.mouseMoved, p); pause(20)
    if drag { post(.leftMouseDown, p); pause(20) }
    for i in 1...n {
        let t = Double(i) / Double(n)
        p = CGPoint(x: x1 + (x2 - x1) * t, y: y1 + (y2 - y1) * t)
        post(drag ? .leftMouseDragged : .mouseMoved, p); pause(ms / Double(n))
    }
    if drag { post(.leftMouseUp, p) }
case "wiggle":
    let (cx, cy, r, loops, ms) = (d(2), d(3), d(4), d(5), d(6))
    let drag = a.count > 7
    let n = Int(loops * 60)
    var p = CGPoint(x: cx + r, y: cy)
    post(.mouseMoved, p); pause(20)
    if drag { post(.leftMouseDown, p); pause(20) }
    for i in 1...n {
        let t = Double(i) / Double(n) * loops * 2 * .pi
        p = CGPoint(x: cx + r * cos(t) * (1 + 0.3 * Double(i) / Double(n)), y: cy + r * 1.6 * sin(t * 0.5 + 0.4))
        post(drag ? .leftMouseDragged : .mouseMoved, p); pause(ms / Double(n))
    }
    if drag { post(.leftMouseUp, p) }
default: break
}

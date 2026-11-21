// Posts synthetic keyboard and mouse events through the macOS HID event tap,
// and reports window geometry, for the CI smoke test.
//
//   macos-input key KEYCODE [MODIFIER...]      MODIFIER: lopt ropt ctrl cmd shift
//   macos-input click X Y [MODIFIER...]
//   macos-input drag X1 Y1 X2 Y2 [MODIFIER...]
//   macos-input window PID                     prints {"x":..,"y":..,"w":..,"h":..}
//   macos-input screen                         prints the main display bounds
//   macos-input frontmost                      prints the frontmost app's PID
//
// Coordinates are global display points with the origin at the top left.

import AppKit
import CoreGraphics
import Foundation

struct Modifier {
  let keyCode: CGKeyCode
  let flags: UInt64  // CGEventFlags mask plus the IOKit device-dependent bit.
}

let modifiers: [String: Modifier] = [
  // NX_DEVICELALTKEYMASK / NX_DEVICERALTKEYMASK distinguish left/right Option.
  "lopt": Modifier(keyCode: 58, flags: CGEventFlags.maskAlternate.rawValue | 0x20),
  "ropt": Modifier(keyCode: 61, flags: CGEventFlags.maskAlternate.rawValue | 0x40),
  "ctrl": Modifier(keyCode: 59, flags: CGEventFlags.maskControl.rawValue | 0x01),
  "cmd": Modifier(keyCode: 55, flags: CGEventFlags.maskCommand.rawValue | 0x08),
  "shift": Modifier(keyCode: 56, flags: CGEventFlags.maskShift.rawValue | 0x02),
]

let source = CGEventSource(stateID: .hidSystemState)

func settle() {
  usleep(40_000)
}

func post(_ event: CGEvent?, flags: UInt64) {
  guard let event else {
    fputs("could not create event\n", stderr)
    exit(1)
  }
  event.flags = CGEventFlags(rawValue: flags)
  event.post(tap: .cghidEventTap)
  settle()
}

func parseModifiers(_ names: ArraySlice<String>) -> [Modifier] {
  names.map { name in
    guard let modifier = modifiers[name] else {
      fputs("unknown modifier \(name)\n", stderr)
      exit(2)
    }
    return modifier
  }
}

// Presses the modifiers in order, runs |body| with the combined flags, then
// releases them in reverse order.
func withModifiers(_ held: [Modifier], _ body: (UInt64) -> Void) {
  var flags: UInt64 = 0
  for modifier in held {
    flags |= modifier.flags
    post(CGEvent(keyboardEventSource: source, virtualKey: modifier.keyCode, keyDown: true), flags: flags)
  }
  body(flags)
  for (index, modifier) in held.enumerated().reversed() {
    flags = held[..<index].reduce(0) { $0 | $1.flags }
    post(CGEvent(keyboardEventSource: source, virtualKey: modifier.keyCode, keyDown: false), flags: flags)
  }
}

func mouse(_ type: CGEventType, _ point: CGPoint, _ flags: UInt64) {
  post(CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left), flags: flags)
}

func number(_ text: String) -> Double {
  guard let value = Double(text) else {
    fputs("not a number: \(text)\n", stderr)
    exit(2)
  }
  return value
}

func printJSON(_ object: Any) {
  let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
  print(String(data: data, encoding: .utf8)!)
}

let args = CommandLine.arguments
guard args.count >= 2 else {
  fputs("usage: see the comment at the top of macos-input.swift\n", stderr)
  exit(2)
}

switch args[1] {
case "key":
  let keyCode = CGKeyCode(number(args[2]))
  withModifiers(parseModifiers(args[3...])) { flags in
    post(CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true), flags: flags)
    post(CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false), flags: flags)
  }
case "click":
  let point = CGPoint(x: number(args[2]), y: number(args[3]))
  withModifiers(parseModifiers(args[4...])) { flags in
    mouse(.mouseMoved, point, flags)
    mouse(.leftMouseDown, point, flags)
    mouse(.leftMouseUp, point, flags)
  }
case "drag":
  let start = CGPoint(x: number(args[2]), y: number(args[3]))
  let end = CGPoint(x: number(args[4]), y: number(args[5]))
  withModifiers(parseModifiers(args[6...])) { flags in
    mouse(.mouseMoved, start, flags)
    mouse(.leftMouseDown, start, flags)
    let steps = 12
    for step in 1...steps {
      let t = Double(step) / Double(steps)
      let point = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
      mouse(.leftMouseDragged, point, flags)
    }
    mouse(.leftMouseUp, end, flags)
  }
case "window":
  let pid = Int32(number(args[2]))
  let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
  var best: CGRect?
  for window in windows {
    guard (window[kCGWindowOwnerPID as String] as? Int32) == pid,
          (window[kCGWindowLayer as String] as? Int) == 0,
          let boundsDictionary = window[kCGWindowBounds as String] as? NSDictionary,
          let bounds = CGRect(dictionaryRepresentation: boundsDictionary as CFDictionary)
    else { continue }
    if best == nil || bounds.width * bounds.height > best!.width * best!.height {
      best = bounds
    }
  }
  if let best {
    printJSON(["x": best.origin.x, "y": best.origin.y, "w": best.width, "h": best.height])
  } else {
    print("null")
  }
case "screen":
  let bounds = CGDisplayBounds(CGMainDisplayID())
  printJSON(["x": bounds.origin.x, "y": bounds.origin.y, "w": bounds.width, "h": bounds.height])
case "frontmost":
  print(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1)
default:
  fputs("unknown command \(args[1])\n", stderr)
  exit(2)
}

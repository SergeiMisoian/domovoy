import AppKit

// Preserve NSScreen order (the menu-bar display is first). Report only local
// point coordinates, so a monitor to the left of the primary works as well.
let displays = NSScreen.screens.map { screen -> [String: Any] in
    let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    let frame = screen.frame
    var display: [String: Any] = [
        "builtIn": CGDisplayIsBuiltin(number?.uint32Value ?? 0) != 0,
        "w": frame.width, "h": frame.height, "scale": screen.backingScaleFactor,
        "visibleTop": max(0, frame.maxY - screen.visibleFrame.maxY),
        "safeTop": screen.safeAreaInsets.top,
    ]
    if let left = screen.auxiliaryTopLeftArea, !left.isEmpty,
       let right = screen.auxiliaryTopRightArea, !right.isEmpty {
        display["leftEnd"] = left.maxX - frame.minX
        display["rightStart"] = right.minX - frame.minX
    }
    return display
}
FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: displays))

import AppKit
import ScreenCaptureKit
import Vision

enum HandOCR {
    enum Failure: Error { case moved, unavailable, noText, tooMuch }

    /// One explicit crop, one window, one display. Exclude other windows and our own UI by construction.
    static func capture(area: CGRect, from window: HandWindow, screen: ScreenInfo) async throws -> CGImage {
        try Task.checkCancellation()
        let rect = area.intersection(window.frame).intersection(screen.frame)
        // The drag threshold is enforced for manual selections. An outlined icon may be smaller.
        guard !rect.isEmpty else { throw Failure.unavailable }
        let available = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let display = available.displays.first(where: { $0.displayID == screen.displayID }),
              let target = available.windows.first(where: {
                  $0.windowID == window.number && $0.owningApplication?.processID == window.pid
              }) else { throw Failure.moved }
        try Task.checkCancellation()
        let filter = SCContentFilter(display: display, including: [target])
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY,
                                   width: rect.width, height: rect.height)
        let scale = min(2, screen.backingScale, 3600 / max(rect.width, rect.height))
        config.width = Int((rect.width * scale).rounded(.up))
        config.height = Int((rect.height * scale).rounded(.up))
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        try Task.checkCancellation()
        return image
    }

    static func recognize(_ image: CGImage) throws -> String {
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = true
        text.recognitionLanguages = ["ru-RU", "en-US"]
        text.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([text])
        let result = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        guard !result.isEmpty else { throw Failure.noText }
        guard result.count <= HandRequest.contextLimit else { throw Failure.tooMuch }
        return result
    }
}

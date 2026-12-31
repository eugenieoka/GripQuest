import CoreGraphics
import CoreText
import CoreVideo
import Foundation

/// Draws the dark top bar, code, and timer directly into a 32BGRA pixel buffer.
/// The static bar is cached per code; the timer image is re-rendered once per second.
/// Not thread-safe: use only from the recorder's serial queue.
final class OverlayRenderer: @unchecked Sendable {
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue
        | CGImageAlphaInfo.premultipliedFirst.rawValue

    private var cachedCode: String?
    private var cachedBarImage: CGImage?
    private var cachedTimerText: String?
    private var cachedTimerImage: CGImage?

    func render(code: String, elapsedSeconds: TimeInterval, into pixelBuffer: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetWidth(pixelBuffer) == RecordingConfig.videoWidth,
              CVPixelBufferGetHeight(pixelBuffer) == RecordingConfig.videoHeight
        else {
            return false
        }
        guard let barImage = barImage(for: code), let timerImage = timerImage(for: elapsedSeconds) else {
            return false
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer),
              let context = CGContext(
                  data: baseAddress,
                  width: RecordingConfig.videoWidth,
                  height: RecordingConfig.videoHeight,
                  bitsPerComponent: 8,
                  bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                  space: colorSpace,
                  bitmapInfo: bitmapInfo
              )
        else {
            return false
        }

        context.interpolationQuality = .none
        let frameHeight = CGFloat(RecordingConfig.videoHeight)
        let barRect = CGRect(
            x: 0,
            y: frameHeight - RecordingConfig.Overlay.barHeight,
            width: CGFloat(RecordingConfig.videoWidth),
            height: RecordingConfig.Overlay.barHeight
        )
        context.draw(barImage, in: barRect)

        let timerRect = RecordingConfig.Overlay.timerRect
        let timerDrawRect = CGRect(
            x: timerRect.minX,
            y: frameHeight - timerRect.maxY,
            width: timerRect.width,
            height: timerRect.height
        )
        context.draw(timerImage, in: timerDrawRect)
        context.flush()
        return true
    }

    private func barImage(for code: String) -> CGImage? {
        if cachedCode == code, let cachedBarImage {
            return cachedBarImage
        }
        guard let image = makeBarImage(code: code) else { return nil }
        cachedCode = code
        cachedBarImage = image
        return image
    }

    private func timerImage(for elapsedSeconds: TimeInterval) -> CGImage? {
        let totalSeconds = max(0, Int(elapsedSeconds.rounded(.down)))
        let text = String(format: "%02d:%02d", totalSeconds / 60, totalSeconds % 60)
        if cachedTimerText == text, let cachedTimerImage {
            return cachedTimerImage
        }
        guard let image = makeTimerImage(text: text) else { return nil }
        cachedTimerText = text
        cachedTimerImage = image
        return image
    }

    private func makeBarImage(code: String) -> CGImage? {
        let width = RecordingConfig.videoWidth
        let height = Int(RecordingConfig.Overlay.barHeight)
        guard let context = makeContext(width: width, height: height) else { return nil }

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(gray: RecordingConfig.Overlay.barGray, alpha: RecordingConfig.Overlay.barAlpha))
        context.fill(bounds)

        let line = makeFittedCodeLine(text: code)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        CTLineGetTypographicBounds(line, &ascent, &descent, &leading)

        let codeRect = RecordingConfig.Overlay.codeRect
        // CoreText uses y-up coordinates; convert the top-left layout rect to a baseline.
        let baseline = CGFloat(height) - codeRect.minY - ascent
        context.textPosition = CGPoint(x: codeRect.minX, y: baseline)
        CTLineDraw(line, context)
        return context.makeImage()
    }

    private func makeTimerImage(text: String) -> CGImage? {
        let size = RecordingConfig.Overlay.timerRect.size
        let width = Int(size.width)
        let height = Int(size.height)
        guard let context = makeContext(width: width, height: height) else { return nil }

        let line = makeLine(text: text, fontSize: RecordingConfig.Overlay.timerFontSize)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

        let baseline = (CGFloat(height) - (ascent + descent)) / 2 + descent
        let x = max(0, CGFloat(width) - lineWidth)
        context.textPosition = CGPoint(x: x, y: baseline)
        CTLineDraw(line, context)
        return context.makeImage()
    }

    private func makeContext(width: Int, height: Int) -> CGContext? {
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    /// Shrinks wide codes (for example "WWWW") so they stay inside the OCR crop
    /// and never collide with the timer. Four wide glyphs stay above 48 px cap height.
    private func makeFittedCodeLine(text: String) -> CTLine {
        var fontSize = RecordingConfig.Overlay.codeFontSize
        var line = makeLine(text: text, fontSize: fontSize)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0

        for _ in 0..<3 {
            let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            guard width > RecordingConfig.Overlay.codeMaxWidth else { break }
            fontSize *= (RecordingConfig.Overlay.codeMaxWidth / width) * 0.99
            line = makeLine(text: text, fontSize: fontSize)
        }
        return line
    }

    private func makeLine(text: String, fontSize: CGFloat) -> CTLine {
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil)
            ?? CTFontCreateWithName("HelveticaNeue-Bold" as CFString, fontSize, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        return CTLineCreateWithAttributedString(attributed as CFAttributedString)
    }
}

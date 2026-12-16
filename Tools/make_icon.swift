import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

// Render an installed Adobe Clean font into outlined artwork; the font file is not bundled.
let assets = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
guard CommandLine.arguments.count >= 3,
  let provider = CGDataProvider(url: URL(fileURLWithPath: CommandLine.arguments[2]) as CFURL),
  let graphicsFont = CGFont(provider)
else { fatalError("Pass the path to your installed AdobeClean-Bold.otf as the second argument.") }
let font = CTFontCreateWithGraphicsFont(graphicsFont, 470, nil, nil)
guard (CTFontCopyPostScriptName(font) as String) == "AdobeClean-Bold" else { fatalError("Expected Adobe Clean Bold; no font substitution is allowed.") }
print("Typeface: \(CTFontCopyPostScriptName(font))")
let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Fa", attributes: [
  .font: font, .kern: 0,
]))
let outline = CGMutablePath()
for run in CTLineGetGlyphRuns(line) as! [CTRun] {
  let count = CTRunGetGlyphCount(run)
  var glyphs = [CGGlyph](repeating: 0, count: count)
  var positions = [CGPoint](repeating: .zero, count: count)
  CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
  CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
  for index in 0..<count {
    if let glyph = CTFontCreatePathForGlyph(font, glyphs[index], nil) {
      outline.addPath(glyph, transform: CGAffineTransform(translationX: positions[index].x, y: positions[index].y))
    }
  }
}
let bounds = outline.boundingBoxOfPath
let centered = CGMutablePath()
centered.addPath(outline, transform: CGAffineTransform(translationX: 512 - bounds.midX - 4, y: 512 - bounds.midY + 4))
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 4096, space: space,
  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.setAllowsAntialiasing(true)
ctx.setFillColor(CGColor(srgbRed: 30/255, green: 18/255, blue: 7/255, alpha: 1))
ctx.addPath(CGPath(roundedRect: CGRect(x: 96, y: 96, width: 832, height: 832), cornerWidth: 144, cornerHeight: 144, transform: nil))
ctx.fillPath()
ctx.setFillColor(CGColor(srgbRed: 1, green: 154/255, blue: 46/255, alpha: 1))
ctx.addPath(centered); ctx.fillPath()
let image = ctx.makeImage()!
let destination = CGImageDestinationCreateWithURL(assets.appendingPathComponent("AppIcon.png") as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("PNG write failed") }
var path = ""
func point(_ p: CGPoint) -> String { String(format: "%.3f %.3f", Double(p.x), Double(p.y)) }
centered.applyWithBlock { p in
  let e = p.pointee
  switch e.type {
  case .moveToPoint: path += "M" + point(e.points[0])
  case .addLineToPoint: path += "L" + point(e.points[0])
  case .addQuadCurveToPoint: path += "Q" + point(e.points[0]) + " " + point(e.points[1])
  case .addCurveToPoint: path += "C" + point(e.points[0]) + " " + point(e.points[1]) + " " + point(e.points[2])
  case .closeSubpath: path += "Z"
  @unknown default: break
  }
}
let svg = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
  <rect x="96" y="96" width="832" height="832" rx="144" fill="#1e1207"/>
  <path transform="translate(0 1024) scale(1 -1)" fill="#ff9a2e" d="\(path)"/>
</svg>
"""
try svg.write(to: assets.appendingPathComponent("AppIcon.svg"), atomically: true, encoding: .utf8)
print("Icon: \(assets.path)/AppIcon.png (1024 × 1024, alpha), editable outlined SVG")

import AppKit

// Draw in a 608-point square with its origin at the top left. The same paper
// edges meet at the tip and the stem, even when rendered for the small Dock.
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
  CGColor(
    colorSpace: space,
    components: [
      CGFloat(rgb >> 16) / 255, CGFloat((rgb >> 8) & 255) / 255, CGFloat(rgb & 255) / 255, alpha,
    ])!
}
func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
func bitmap(_ size: Int) -> CGContext {
  CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func artwork(compact: Bool) -> CGImage {
  let ctx = bitmap(1024)
  let inset: CGFloat = compact ? 84 : 100
  ctx.translateBy(x: inset, y: 1024 - inset)
  ctx.scaleBy(x: (1024 - 2 * inset) / 608, y: -(1024 - 2 * inset) / 608)

  func shade(_ path: CGPath, _ colors: [CGColor], _ start: CGPoint, _ end: CGPoint) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
    ctx.drawLinearGradient(
      gradient, start: start, end: end,
      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
  }
  func edge(_ path: CGPath, _ width: CGFloat, _ ink: CGColor) {
    ctx.addPath(path)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(width)
    ctx.setStrokeColor(ink)
    ctx.strokePath()
  }
  func shadow(_ path: CGPath, _ y: CGFloat, _ blur: CGFloat, _ opacity: CGFloat) {
    ctx.saveGState()
    // Bitmap-context shadow offsets are in device coordinates.
    ctx.setShadow(offset: CGSize(width: 0, height: -y), blur: blur, color: color(0x001544, opacity))
    ctx.addPath(path)
    ctx.setFillColor(color(0x092996))
    ctx.fillPath()
    ctx.restoreGState()
  }

  let tile = CGMutablePath()
  tile.move(to: point(166, 0))
  for n in 0..<4 {
    func turn(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      switch n {
      case 0: point(x, y)
      case 1: point(608 - y, x)
      case 2: point(608 - x, 608 - y)
      default: point(y, 608 - x)
      }
    }
    tile.addLine(to: turn(442, 0))
    tile.addCurve(to: turn(576, 39), control1: turn(511, 0), control2: turn(548, 6))
    tile.addCurve(to: turn(608, 166), control1: turn(604, 71), control2: turn(608, 104))
  }
  tile.closeSubpath()
  shadow(tile, 10, 19, 0.28)
  ctx.addPath(tile)
  ctx.clip()
  shade(
    tile, [color(0x00adfa), color(0x007cfc), color(0x0751f1), color(0x0d2cdd), color(0x0a18be)],
    point(372, 0), point(238, 615))
  shade(tile, [color(0x00eaff, 0.3), color(0x15bcff, 0)], point(24, 0), point(181, 194))
  shade(tile, [color(0x002098, 0), color(0x091077, 0.24)], point(125, 470), point(40, 600))
  if !compact {
    edge(tile, 4, color(0x000c72, 0.26))
    ctx.saveGState()
    ctx.translateBy(x: 0, y: 2)
    ctx.addPath(tile)
    ctx.setLineWidth(5)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    shade(
      tile, [color(0xffffff, 0.48), color(0xffffff, 0.08), color(0xc2eeff, 0.14)], point(304, 0),
      point(304, 598))
    ctx.restoreGState()
  }

  let tip = point(557, 119)
  let fold = point(319, 206)
  let wing = CGMutablePath()
  wing.move(to: point(64, 271))
  wing.addLine(to: point(119, 169))
  wing.addQuadCurve(to: point(132, 160), control: point(123, 161))
  wing.addLine(to: tip)
  wing.addLine(to: fold)
  wing.addCurve(to: point(66, 274), control1: point(229, 240), control2: point(154, 260))
  wing.addQuadCurve(to: point(64, 271), control: point(62, 275))
  wing.closeSubpath()

  let stem = CGMutablePath()
  stem.move(to: point(200, 215))
  stem.addLine(to: point(323, 185))
  stem.addLine(to: point(269, 462))
  stem.addQuadCurve(to: point(257, 476), control: point(267, 473))
  stem.addLine(to: point(145, 509))
  stem.closeSubpath()

  let underside = CGMutablePath()
  underside.move(to: point(307, 205))
  underside.addLine(to: tip)
  underside.addLine(to: point(289, 330))
  underside.closeSubpath()
  shadow(stem, 16, 32, 0.26)
  shadow(underside, 14, 26, 0.21)
  shade(
    underside, [color(0x2989e5), color(0x82ceff), color(0xd1efff)], point(374, 186), point(397, 248)
  )
  shade(underside, [color(0x0061ce, 0.46), color(0x2695ff, 0)], point(302, 251), point(406, 270))
  edge(underside, 1, color(0xd4f7ff, 0.6))
  shade(
    stem, [color(0xb2c1dc), color(0xf1f2f8), color(0xfffefe)], point(228, 219), point(263, 336))
  shade(stem, [color(0xeaeaf4, 0), color(0xd5d8eb, 0.48)], point(160, 432), point(191, 503))
  edge(stem, 1.25, color(0xffffff, 0.66))
  shadow(wing, 10, 25, compact ? 0.15 : 0.29)
  shade(wing, [color(0xf5f6fb), color(0xffffff), color(0xffffff)], point(85, 243), point(518, 125))
  edge(wing, 1.4, color(0xffffff, 0.9))
  return ctx.makeImage()!
}
let regular = artwork(compact: false)
let small = artwork(compact: true)
for points in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let pixels = points * scale
    let target = bitmap(pixels)
    target.interpolationQuality = .high
    target.draw(
      pixels <= 32 ? small : regular, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    let rep = NSBitmapImageRep(cgImage: target.makeImage()!)
    let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
    try rep.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
  }
}

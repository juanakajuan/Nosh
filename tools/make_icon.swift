// swiftc tools/make_icon.swift -o /tmp/i && /tmp/i <out.png>   Draws the app icon: a bitten disc on near-black.
import CoreGraphics
import Foundation
import ImageIO
let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func disc(_ x: Double, _ y: Double, _ r: Double, _ g: Double) {
  c.setFillColor(CGColor(srgbRed: g, green: g, blue: g, alpha: 1))
  c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
}
c.setFillColor(CGColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
disc(500, 500, 300, 0.96)
disc(735, 735, 118, 0.05); disc(640, 830, 96, 0.05); disc(832, 628, 96, 0.05)
let out = CGImageDestinationCreateWithURL(URL(filePath: CommandLine.arguments[1]) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(out, c.makeImage()!, nil)
guard CGImageDestinationFinalize(out) else { fputs("Failed to write icon\n", stderr); exit(1) }

// Makes the iPad's icons from make-icon.swift's 1024 preview (run that first):
//   swift scripts/make-ipad-icon.swift
// AppIcon.png: the icon body (100...924 of the canvas) as an opaque square, since
// iPadOS rounds the corners itself. Icon.png (the setup screen's picture): the preview as is.
import CoreGraphics
import Foundation
import ImageIO

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let preview = root.appending(path: "build/AppIcon-preview.png")
let assets = root.appending(path: "iPad/Resources/Assets.xcassets")

let source = CGImageSourceCreateWithURL(preview as CFURL, nil)!
let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.setFillColor(red: 0x2F / 255, green: 0x7F / 255, blue: 0xE6 / 255, alpha: 1)
ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
let scale = 1024.0 / 824.0
ctx.draw(image, in: CGRect(x: -100 * scale, y: -100 * scale, width: 1024 * scale, height: 1024 * scale))
let out = assets.appending(path: "AppIcon.appiconset/AppIcon.png")
let dest = CGImageDestinationCreateWithURL(out as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)

let icon = assets.appending(path: "Icon.imageset/Icon.png")
try? FileManager.default.removeItem(at: icon)
try FileManager.default.copyItem(at: preview, to: icon)
print(out.path)

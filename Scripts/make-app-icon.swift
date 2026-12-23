#!/usr/bin/env swift
// Renders Oria's layered app icon in Icon Composer's `.icon` format from the source artwork
// in Design/AppIcon.svg: the voice line — one continuous white stroke looping as it speaks —
// on a black field.
//
// macOS 26+ applies Liquid Glass to the stroke layer (specular edges, depth, translucency),
// plus the squircle mask and the dark, clear and tinted appearances. actool also emits
// AppIcon.icns for older systems.
//
// Usage: swift Scripts/make-app-icon.swift [Design/AppIcon.svg] [App/Resources]
// Writes <resources>/AppIcon.icon/{icon.json, Assets/line.png} and a flattened preview to
// build/AppIcon-preview.png.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
let svgURL = URL(fileURLWithPath: arguments.count > 1 ? arguments[1] : "Design/AppIcon.svg")
let root = URL(fileURLWithPath: arguments.count > 2 ? arguments[2] : "App/Resources")
let iconDir = root.appendingPathComponent("AppIcon.icon")
let assets = iconDir.appendingPathComponent("Assets")

// MARK: - SVG (the subset the artwork uses: one viewBox, stroked paths with M/L/C/Z)

struct StrokedPath {
    var path: CGPath
    var width: CGFloat
    var opacity: CGFloat
}

func attribute(_ name: String, in tag: String) -> String? {
    guard let range = tag.range(of: "\(name)=\"([^\"]*)\"", options: .regularExpression) else { return nil }
    return String(tag[range].dropFirst(name.count + 2).dropLast())
}

func parsePathData(_ data: String) -> CGPath {
    let path = CGMutablePath()
    let scanner = Scanner(string: data)
    scanner.charactersToBeSkipped = CharacterSet(charactersIn: " ,\n\t")
    var command: Character = "M"
    func number() -> CGFloat { CGFloat(scanner.scanDouble() ?? 0) }
    while !scanner.isAtEnd {
        if let letter = scanner.scanCharacter(), letter.isLetter {
            command = letter
            if letter == "Z" || letter == "z" { path.closeSubpath(); continue }
        } else {
            scanner.currentIndex = scanner.string.index(before: scanner.currentIndex)
        }
        switch command {
        case "M": path.move(to: CGPoint(x: number(), y: number())); command = "L"
        case "L": path.addLine(to: CGPoint(x: number(), y: number()))
        case "C":
            let c1 = CGPoint(x: number(), y: number()), c2 = CGPoint(x: number(), y: number())
            path.addCurve(to: CGPoint(x: number(), y: number()), control1: c1, control2: c2)
        default: fatalError("Unsupported SVG path command \(command); use absolute M, L, C, Z.")
        }
    }
    return path
}

let svg = try String(contentsOf: svgURL, encoding: .utf8)
let viewBox = (attribute("viewBox", in: svg) ?? "0 0 1024 1024").split(separator: " ").compactMap { Double($0) }
let artboard = CGFloat(viewBox[2])
var paths: [StrokedPath] = []
var searchRange = svg.startIndex..<svg.endIndex
while let tagRange = svg.range(of: "<path[^>]*>", options: .regularExpression, range: searchRange) {
    let tag = String(svg[tagRange])
    if let data = attribute("d", in: tag) {
        paths.append(StrokedPath(
            path: parsePathData(data),
            width: CGFloat(Double(attribute("stroke-width", in: tag) ?? "1") ?? 1),
            opacity: CGFloat(Double(attribute("stroke-opacity", in: tag) ?? "1") ?? 1)))
    }
    searchRange = tagRange.upperBound..<svg.endIndex
}
guard !paths.isEmpty else { fatalError("No <path> in \(svgURL.path)") }

// MARK: - Rendering

let side = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func canvas() -> CGContext {
    let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    return ctx
}

func write(_ ctx: CGContext, to url: URL) throws {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    guard CGImageDestinationFinalize(dest) else { throw NSError(domain: "icon", code: 1) }
}

/// Draws the artwork scaled from its artboard to the full 1024 icon canvas (SVG is y-down).
func drawArtwork(_ ctx: CGContext) {
    let scale = CGFloat(side) / artboard
    ctx.saveGState()
    ctx.translateBy(x: 0, y: CGFloat(side))
    ctx.scaleBy(x: scale, y: -scale)
    for stroked in paths {
        ctx.addPath(stroked.path)
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: stroked.opacity))
        ctx.setLineWidth(stroked.width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
    }
    ctx.restoreGState()
}

try? FileManager.default.removeItem(at: iconDir)
try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

let line = canvas()
drawArtwork(line)
try write(line, to: assets.appendingPathComponent("line.png"))

let json = """
{
  "fill" : {
    "solid" : "extended-srgb:0.02000,0.02000,0.02300,1.00000"
  },
  "groups" : [
    {
      "layers" : [
        { "glass" : true, "image-name" : "line.png", "name" : "voice line" }
      ],
      "shadow" : { "kind" : "neutral", "opacity" : 0.55 },
      "translucency" : { "enabled" : true, "value" : 0.5 }
    }
  ],
  "supported-platforms" : {
    "squares" : [ "macOS" ]
  }
}
"""
try json.write(to: iconDir.appendingPathComponent("icon.json"), atomically: true, encoding: .utf8)

// Flattened preview (no glass) for quick review.
let preview = canvas()
let inset: CGFloat = 100
let body = CGRect(x: inset, y: inset, width: CGFloat(side) - inset * 2, height: CGFloat(side) - inset * 2)
preview.addPath(CGPath(roundedRect: body, cornerWidth: body.width * 0.225, cornerHeight: body.width * 0.225, transform: nil))
preview.setFillColor(CGColor(srgbRed: 0.02, green: 0.02, blue: 0.023, alpha: 1))
preview.fillPath()
preview.saveGState()
preview.translateBy(x: body.minX, y: body.minY)
preview.scaleBy(x: body.width / CGFloat(side), y: body.height / CGFloat(side))
drawArtwork(preview)
preview.restoreGState()
let previewURL = URL(fileURLWithPath: "build/AppIcon-preview.png")
try? FileManager.default.createDirectory(at: previewURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try write(preview, to: previewURL)
print("Wrote \(iconDir.path) and \(previewURL.path)")

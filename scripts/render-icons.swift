// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

// Renders every icon asset from the 1024x1024 PNG master in assets/icon/ (macOS 14+).
//   swift scripts/render-icons.swift
// Outputs: assets/app.ico (Windows), assets/AppIcon.icns (macOS),
//          assets/logo.png and site/assets/logo*.png (README / website).

import AppKit

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
func path(_ p: String) -> URL { root.appendingPathComponent(p) }

let master = NSImage(contentsOf: path("assets/icon/app-icon.png"))!

enum Layout {
    /// Windows / web: tile fills the canvas, keeping a hairline margin at larger sizes.
    case fullBleed
    /// macOS Big Sur+ grid: 824/1024 tile centred on the canvas with a soft drop shadow.
    case macGrid
}

func render(_ pixels: Int, _ layout: Layout) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high
    let s = CGFloat(pixels)
    switch layout {
    case .fullBleed:
        let inset = CGFloat(pixels / 32)
        master.draw(in: NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2))
    case .macGrid:
        let tile = s * 824 / 1024
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -s * 10 / 1024)
        shadow.shadowBlurRadius = s * 28 / 1024
        shadow.shadowColor = NSColor(white: 0, alpha: 0.32)
        shadow.set()
        master.draw(in: NSRect(x: (s - tile) / 2, y: (s - tile) / 2 + s * 8 / 1024, width: tile, height: tile))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func png(_ rep: NSBitmapImageRep) -> Data { rep.representation(using: .png, properties: [:])! }

func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
func le32(_ v: Int) -> [UInt8] { le16(v & 0xFFFF) + le16(v >> 16) }

/// 32-bit DIB entry (BGRA bottom-up + AND mask) for the classic shell paths; PNG for 256 px.
func icoEntry(_ rep: NSBitmapImageRep) -> [UInt8] {
    let n = rep.pixelsWide
    if n >= 256 { return [UInt8](png(rep)) }
    let maskStride = (n + 31) / 32 * 4
    var out = le32(40) + le32(n) + le32(n * 2) + le16(1) + le16(32) + le32(0)
        + le32(n * n * 4 + maskStride * n) + le32(0) + le32(0) + le32(0) + le32(0)
    let data = rep.bitmapData!
    for y in (0..<n).reversed() {
        for x in 0..<n {
            let p = data + y * rep.bytesPerRow + x * 4
            let a = Int(p[3])
            // The bitmap holds premultiplied RGBA; ICO DIBs expect straight BGRA.
            func ch(_ v: UInt8) -> UInt8 { a == 0 ? 0 : UInt8(min(255, (Int(v) * 255 + a / 2) / a)) }
            out += [ch(p[2]), ch(p[1]), ch(p[0]), UInt8(a)]
        }
    }
    out += [UInt8](repeating: 0, count: maskStride * n)
    return out
}

func writeIco(_ sizes: [Int], to url: URL) throws {
    let entries = sizes.map { icoEntry(render($0, .fullBleed)) }
    var header = le16(0) + le16(1) + le16(sizes.count)
    var offset = 6 + 16 * sizes.count
    for (size, data) in zip(sizes, entries) {
        header += [UInt8(size & 0xFF), UInt8(size & 0xFF), 0, 0] + le16(1) + le16(32) + le32(data.count) + le32(offset)
        offset += data.count
    }
    try Data(header + entries.flatMap { $0 }).write(to: url)
}

func be32(_ v: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8(v >> $0 & 0xFF) } }

/// ICNS container with PNG payloads (supported for every type since OS X 10.7).
func writeIcns(to url: URL) throws {
    let types: [(String, Int)] = [
        ("icp4", 16), ("ic11", 32), ("icp5", 32), ("ic12", 64), ("ic07", 128),
        ("ic13", 256), ("ic08", 256), ("ic14", 512), ("ic09", 512), ("ic10", 1024),
    ]
    let body = types.flatMap { type, pixels -> [UInt8] in
        let data = [UInt8](png(render(pixels, .macGrid)))
        return [UInt8](type.utf8) + be32(data.count + 8) + data
    }
    try Data([UInt8]("icns".utf8) + be32(body.count + 8) + body).write(to: url)
}

try writeIco([16, 20, 24, 32, 40, 48, 64, 96, 128, 256], to: path("assets/app.ico"))
try writeIcns(to: path("assets/AppIcon.icns"))
try png(render(512, .fullBleed)).write(to: path("assets/logo.png"))
for (size, name) in [(32, "logo-32"), (64, "logo-64"), (192, "logo-192"), (512, "logo")] {
    try png(render(size, .fullBleed)).write(to: path("site/assets/\(name).png"))
}
print("icons written")

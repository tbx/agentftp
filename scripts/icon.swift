// Turns an icon drawing into all sizes. Usage: swift scripts/icon.swift <output.iconset>
import AppKit

let folder = CommandLine.arguments[1]
func read(_ drawing: String) -> NSImage {
    guard let image = NSImage(contentsOfFile: drawing) else { fatalError("Cannot read \(drawing)") }
    return image
}
// The thin line would vanish in small sizes.
let fine = read("icons/icon.svg"), small = read("icons/icon-klein.svg")
try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)

func draw(_ pixels: Int, _ image: NSImage) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size, size < 128 ? small : fine).write(to: URL(fileURLWithPath: "\(folder)/icon_\(size)x\(size).png"))
    try draw(size * 2, size < 128 ? small : fine).write(to: URL(fileURLWithPath: "\(folder)/icon_\(size)x\(size)@2x.png"))
}

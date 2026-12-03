// Clipboard and file helper for Tests/e2e/screenshots.py.
//   show                      JSON: change count, types, file link (and whether it exists), PNG size
//   save <file> / restore <file>   keep the user's clipboard across a test run
//   put <png> [file]          copy a picture (PNG + TIFF), with a file link if given, like screenshot apps
//   text <string>             copy plain text
//   make <png> <w> <h> <seed> write a PNG whose pixels depend on the seed
//   tag <file>                mark a file as a screenshot (kMDItemIsScreenCapture), as macOS does
//   age <file>                set the file's creation date an hour back
import AppKit

let args = CommandLine.arguments
let pb = NSPasteboard.general

func image(_ w: Int, _ h: Int, _ seed: Int) -> Data {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: CGFloat(seed % 255) / 255, green: 0.5, blue: CGFloat((seed * 7) % 255) / 255, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setFillColor(.white)
    ctx.fill(CGRect(x: seed % max(1, w / 2), y: 10, width: w / 4, height: h / 4))
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

switch args[1] {
case "show":
    var out: [String: Any] = ["change": pb.changeCount, "types": (pb.types ?? []).map(\.rawValue)]
    if let link = pb.pasteboardItems?.first?.string(forType: .fileURL), let url = URL(string: link) {
        out["file"] = url.path
        out["fileExists"] = FileManager.default.fileExists(atPath: url.path)
    }
    if let png = pb.data(forType: .png), let rep = NSBitmapImageRep(data: png) {
        out["png"] = [rep.pixelsWide, rep.pixelsHigh]
    }
    if let text = pb.string(forType: .string) { out["text"] = text }
    print(String(decoding: try! JSONSerialization.data(withJSONObject: out), as: UTF8.self))
case "save":
    let items = (pb.pasteboardItems ?? []).map { item in
        Dictionary(uniqueKeysWithValues: item.types.compactMap { t in item.data(forType: t).map { (t.rawValue, $0) } })
    }
    try! PropertyListSerialization.data(fromPropertyList: items, format: .binary, options: 0).write(to: URL(fileURLWithPath: args[2]))
case "restore":
    let data = try! Data(contentsOf: URL(fileURLWithPath: args[2]))
    let items = try! PropertyListSerialization.propertyList(from: data, format: nil) as! [[String: Data]]
    pb.clearContents()
    pb.writeObjects(items.map { fields in
        let item = NSPasteboardItem()
        fields.forEach { item.setData($1, forType: .init($0)) }
        return item
    })
case "put":
    let png = try! Data(contentsOf: URL(fileURLWithPath: args[2]))
    pb.clearContents()
    let item = NSPasteboardItem()
    item.setData(png, forType: .png)
    item.setData(NSBitmapImageRep(data: png)!.tiffRepresentation!, forType: .tiff)
    if args.count > 3 { item.setString(URL(fileURLWithPath: args[3]).absoluteString, forType: .fileURL) }
    pb.writeObjects([item])
    // This tool exits at once, which can lose the file link (see ImageWorker.runChild). The test
    // script checks the clipboard from outside afterwards and copies again if it's missing.
case "text":
    pb.clearContents()
    pb.setString(args[2], forType: .string)
case "make":
    try! image(Int(args[3])!, Int(args[4])!, Int(args[5])!).write(to: URL(fileURLWithPath: args[2]))
case "tag":
    let value = try! PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
    _ = value.withUnsafeBytes { setxattr(args[2], "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, value.count, 0, 0) }
case "age":
    try! FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: args[2])
default:
    exit(2)
}

#if DEBUG
import AppKit
import Metal

/// Pictures and measurements of the animation. `--fin-sheets <folder>` with `--ui fins` draws every
/// kind at three moments, `--at <seconds>` holds the ones on screen at one moment.
@MainActor enum DebugFins {
    /// How often the display's clock has drawn, to tell that the animation was running.
    static var framesDrawn = 0

    static func note(_ line: String) {
        FileHandle.standardError.write(Data("\(line)\n".utf8))
    }

    static func noteState(_ label: String) {
        let isSeen = NSApp.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) }
        note("\(label) seen=\(isSeen) frames=\(framesDrawn)")
    }

    /// The window's picture does not include what Metal draws, so each ring is drawn over it.
    static func draw(into picture: NSBitmapImageRep, of view: NSView) {
        var queue = [view]
        while let next = queue.popLast() {
            queue += next.subviews
            guard let canvas = next as? FinCanvas, let context = NSGraphicsContext(bitmapImageRep: picture),
                  let ring = image(canvas.shownKind, time: canvas.time, size: canvas.bounds.size) else { continue }
            var place = canvas.convert(canvas.bounds, to: view)
            if view.isFlipped { place.origin.y = view.bounds.height - place.maxY }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            ring.draw(in: place)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// One picture at twice `size`, clear around the ring.
    static func image(_ kind: FinKind, time: Double, size: CGSize) -> NSImage? {
        let (width, height) = (Int(size.width * 2), Int(size.height * 2))
        guard width > 0, height > 0, let renderer = FinRenderer.shared else { return nil }
        let target = texture(renderer, FinRenderer.colorFormat, width, height, samples: 1)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture(renderer, FinRenderer.colorFormat, width, height,
                                                   samples: FinRenderer.samples)
        pass.colorAttachments[0].resolveTexture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = texture(renderer, FinRenderer.depthFormat, width, height,
                                               samples: FinRenderer.samples)
        guard let target, let commands = renderer.commands(kind, time: time, width: size.width,
                                                           height: size.height, pass: pass) else { return nil }
        commands.commit()
        commands.waitUntilCompleted()
        return image(of: target, size: size)
    }

    private static func texture(_ renderer: FinRenderer, _ format: MTLPixelFormat, _ width: Int, _ height: Int,
                                samples: Int) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width,
                                                                  height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.sampleCount = samples
        descriptor.textureType = samples > 1 ? .type2DMultisample : .type2D
        descriptor.storageMode = samples > 1 || format == FinRenderer.depthFormat ? .private : .shared
        return renderer.device.makeTexture(descriptor: descriptor)
    }

    private static func image(of texture: MTLTexture, size: CGSize) -> NSImage? {
        let row = texture.width * 4
        var bytes = [UInt8](repeating: 0, count: row * texture.height)
        texture.getBytes(&bytes, bytesPerRow: row, from: MTLRegionMake2D(0, 0, texture.width, texture.height),
                         mipmapLevel: 0)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: texture.width, height: texture.height, bitsPerComponent: 8,
                                  bitsPerPixel: 32, bytesPerRow: row, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil,
                                  shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return NSImage(cgImage: image, size: size)
    }

    // MARK: Sheets

    static func writeSheets(to folder: String) {
        let tile = CGSize(width: 276, height: 266)
        for time in [1.5, 3.1, 5.2] {
            let tiles = FinKind.allCases.map { image($0, time: time, size: tile) }
            for (kind, picture) in zip(FinKind.allCases, tiles) {
                save([picture], columns: 1, tile: tile, to: "\(folder)/\(kind)-\(time).png")
            }
            save(tiles, columns: 4, tile: tile, to: "\(folder)/sheet-\(time).png")
        }
        let big = CGSize(width: 1128, height: 390)
        save([image(.scan, time: 3.1, size: big)], columns: 1, tile: big, to: "\(folder)/scan-big-3.1.png")
    }

    /// The tiles on the window's colour, row by row from the top.
    private static func save(_ tiles: [NSImage?], columns: Int, tile: CGSize, to path: String) {
        let rows = (tiles.count + columns - 1) / columns
        let (width, height) = (Int(tile.width) * columns, Int(tile.height) * rows)
        guard let picture = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width * 2, pixelsHigh: height * 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0)?.retagging(with: .sRGB) else { return }
        picture.size = CGSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
        NSColor(Palette.window).setFill()
        CGRect(x: 0, y: 0, width: width, height: height).fill()
        for (index, image) in tiles.enumerated() {
            image?.draw(in: CGRect(x: CGFloat(index % columns) * tile.width,
                                   y: CGFloat(rows - 1 - index / columns) * tile.height,
                                   width: tile.width, height: tile.height))
        }
        NSGraphicsContext.restoreGraphicsState()
        try? picture.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif

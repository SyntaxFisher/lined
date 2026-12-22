import CoreGraphics

public enum PageRasterizer {
    /// Renders `region` of a page, given in page points, onto its paper at `scale` pixels per point.
    ///
    /// The image holds exactly the pixels of the region, so a region aligned to the pixel grid of `scale`
    /// maps one to one onto the screen.
    public static func image(
        of renderer: any PageBackgroundRenderer,
        pageSize: CGSize,
        region: CGRect,
        scale: CGFloat
    ) -> CGImage? {
        let pixelWidth = Int((region.width * scale).rounded())
        let pixelHeight = Int((region.height * scale).rounded())
        guard pixelWidth > 0, pixelHeight > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: opaqueBitmapInfo
              )
        else { return nil }

        let paper = renderer.paperAppearance
        let recolors = renderer.drawsBlackOnWhite && paper != .light
        let picture = CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
        context.setFillColor((recolors ? .light : paper).paperColor)
        context.fill(picture)

        context.saveGState()
        // Bitmap space has its origin at the bottom-left corner; page space at the top-left.
        context.translateBy(x: 0, y: CGFloat(pixelHeight))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -region.minX, y: -region.minY)
        context.clip(to: CGRect(origin: .zero, size: pageSize))
        renderer.draw(in: context, pageSize: pageSize)
        context.restoreGState()
        if recolors {
            recolor(picture, for: paper, in: context)
        }
        return context.makeImage()
    }

    /// Turns white into the colour of the paper, black into that of black on it, and every grey into
    /// what lies between the two.
    private static func recolor(_ picture: CGRect, for paper: PaperAppearance, in context: CGContext) {
        guard let white = paper.paperColor.components, let black = paper.blackColor.components else { return }
        let range = zip(black, white).map { $0 - $1 }
        let steps: [(CGBlendMode, CGColor)] = [
            (.difference, PaperAppearance.light.paperColor),
            (.multiply, CGColor(srgbRed: range[0], green: range[1], blue: range[2], alpha: 1)),
            (.plusLighter, paper.paperColor),
        ]
        for (mode, color) in steps {
            context.setBlendMode(mode)
            context.setFillColor(color)
            context.fill(picture)
        }
    }

    private static let opaqueBitmapInfo = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
}

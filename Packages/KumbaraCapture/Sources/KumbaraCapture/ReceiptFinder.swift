import CoreGraphics
import CoreImage
import Vision

/// Fotoğraftaki fişi bulur, perspektifini düzeltir ve yazılar okunacak boya büyütür. Her şey cihazda (C2).
enum ReceiptFinder {
    /// Fişin kısa kenarı en az bu kadar piksel olsun (yazarkasa yazısı ~48 karakter/satır).
    private static let targetShortSide: CGFloat = 1400
    private static let maxLongSide: CGFloat = 5000

    static func crop(_ image: CGImage) async -> CGImage? {
        guard let found = try? await DetectDocumentSegmentationRequest().perform(on: image), found.confidence > 0.6 else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        // Vision ve Core Image aynı orijini (sol alt) kullanır; yalnız piksele çevrilir.
        func pixel(_ point: NormalizedPoint) -> CGPoint { CGPoint(x: point.x * size.width, y: point.y * size.height) }
        let (tl, tr, bl, br) = (pixel(found.topLeft), pixel(found.topRight), pixel(found.bottomLeft), pixel(found.bottomRight))
        let width = max(hypot(tr.x - tl.x, tr.y - tl.y), hypot(br.x - bl.x, br.y - bl.y))
        let height = max(hypot(tl.x - bl.x, tl.y - bl.y), hypot(tr.x - br.x, tr.y - br.y))
        // Çok küçük bölge gürültüdür.
        guard width > 40, height > 80, width * height > size.width * size.height * 0.02 else { return nil }

        let filter = CIFilter(name: "CIPerspectiveCorrection", parameters: [
            kCIInputImageKey: CIImage(cgImage: image),
            "inputTopLeft": CIVector(cgPoint: tl), "inputTopRight": CIVector(cgPoint: tr),
            "inputBottomLeft": CIVector(cgPoint: bl), "inputBottomRight": CIVector(cgPoint: br),
        ])
        guard var output = filter?.outputImage, output.extent.width > 0 else { return nil }
        let short = min(output.extent.width, output.extent.height), long = max(output.extent.width, output.extent.height)
        let scale = min(max(1, targetShortSide / short), 4, maxLongSide / long)
        if scale > 1 {
            output = output.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
        }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

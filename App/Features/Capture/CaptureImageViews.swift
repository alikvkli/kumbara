import KumbaraCore
import SwiftUI

/// Yakalanan görüntü tam ekran: iki parmakla ya da çift dokunuşla büyür, kaydırılır.
struct CaptureImageViewer: View {
    let image: CGImage
    let highlights: [ReceiptPreview.Highlight]
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @State private var pinchStart: CGFloat?

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                // Genişliğe sığdırılır: uzun ekran görüntüsü küçücük kalmaz, dikey kaydırılır.
                let width = geometry.size.width * zoom
                let height = width * CGFloat(image.height) / CGFloat(max(image.width, 1))
                ScrollView([.horizontal, .vertical]) {
                    ReceiptPreview(image: image, highlights: highlights, fillsSides: false)
                        .frame(width: width, height: height)
                }
                .defaultScrollAnchor(.top)
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            if pinchStart == nil { pinchStart = zoom }
                            zoom = min(max((pinchStart ?? 1) * value.magnification, 1), 5)
                        }
                        .onEnded { _ in pinchStart = nil })
                .onTapGesture(count: 2) { withAnimation { zoom = zoom > 1.2 ? 1 : 2.5 } }
            }
            .navigationTitle("Görüntü")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Bitti") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 620, minHeight: 700)
        #endif
    }
}

/// Görüntünün yalnız okunan bölümü, genişliğe sığdırılmış: yazı gerçekten okunur boyda. Dokununca tam ekran.
struct CaptureRegionView: View {
    let image: CGImage
    /// Gösterilecek kutular; boşsa görüntünün tamamı.
    let boxes: [TextBox]
    /// Kutunun üst ve altına eklenecek pay (görüntü yüksekliğine oranla).
    var margin: Double = 0.02
    var maxHeight: CGFloat = 260
    /// Küçük görüntüde simge yazının üstüne biner; dokunma yine büyütür.
    var showsZoomIcon = true

    @State private var isZoomed = false

    private var region: CGImage {
        guard let union = boxes.dropFirst().reduce(boxes.first, { $0?.union($1) }) else { return image }
        let top = max(0, union.y - margin), bottom = min(1, union.y + union.height + margin)
        let rect = CGRect(x: 0, y: top * Double(image.height), width: Double(image.width), height: (bottom - top) * Double(image.height))
        return image.cropping(to: rect.integral) ?? image
    }

    var body: some View {
        let region = region
        Button { isZoomed = true } label: {
            ScrollView(.vertical) {
                Image(decorative: region, scale: 1)
                    .resizable()
                    .aspectRatio(CGFloat(region.width) / CGFloat(max(region.height, 1)), contentMode: .fit)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: maxHeight)
            .overlay(alignment: .bottomTrailing) {
                if showsZoomIcon {
                    Image(systemName: "plus.magnifyingglass")
                        .padding(8)
                        .glassEffect(.regular, in: .circle)
                        .padding(8)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Görüntüyü büyüt"))
        .sheet(isPresented: $isZoomed) {
            CaptureImageViewer(image: image, highlights: boxes.map { .init(box: $0, lowConfidence: false) })
        }
    }
}

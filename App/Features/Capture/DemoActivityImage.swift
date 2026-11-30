#if DEBUG
import SwiftUI
import UniformTypeIdentifiers

/// UI testi: uydurma kart hareketleri ekranı, gerçek OCR'dan geçsin diye çalışırken çizilir.
enum DemoActivityImage {
    @MainActor
    static func png() -> Data? {
        let renderer = ImageRenderer(content: content)
        renderer.scale = 3
        guard let image = renderer.cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "KART HAREKETLERİ").frame(maxWidth: .infinity).padding(.vertical, 24)
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: "Bekleyen İşlemler")
                Text(verbatim: "1.249,50 TL")
            }
            .padding(.leading, 90).padding(.vertical, 20)
            item("TOPLU TASIMA UCRETI", "42,00", "28 Kasım 2026")
            item("ORNEK PASTA FIRIN", "365,00", "27 Kasım 2026")
            item("DENEME KITABEVI", "842,50", "26 Kasım 2026")
        }
        .font(.system(size: 17))
        .foregroundStyle(.black)
        .frame(width: 402)
        .background(.white)
    }

    private static func item(_ name: String, _ amount: String, _ date: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(verbatim: name)
                Spacer()
                Text(verbatim: amount + " TL").bold()
            }
            Text(verbatim: date).foregroundStyle(.gray)
            Divider().padding(.top, 50)
        }
        .padding(.horizontal, 16).padding(.top, 20)
    }
}
#endif

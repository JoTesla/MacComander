import AppKit
import AVKit
import PDFKit
import SwiftUI

/// Просмотр изображений с масштабированием (`Zoom - / 100% / Zoom + / Fit`).
public struct ListerImageView: View {
    let url: URL
    @StateObject private var zoomState = ImageZoomState()

    public init(url: URL) {
        self.url = url
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("−") { zoomState.zoomOut() }.buttonStyle(.bordered)
                Button("100%") { zoomState.reset() }.buttonStyle(.bordered)
                Button("+") { zoomState.zoomIn() }.buttonStyle(.bordered)
                Button(zoomState.fitToWindow ? "Fit ✓" : "Fit") { zoomState.fitToWindow.toggle() }
                    .buttonStyle(.bordered)
                Spacer()
                Text("\(Int(zoomState.scale * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.secondary)
            }
            .padding(8)

            Divider()

            if let image = NSImage(contentsOf: url) {
                if zoomState.fitToWindow {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(8)
                } else {
                    ScrollView([.horizontal, .vertical]) {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: max(60, image.size.width * zoomState.scale))
                            .padding(12)
                    }
                }
            } else {
                Text("Не удалось загрузить изображение")
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

@MainActor
private final class ImageZoomState: ObservableObject {
    @Published var scale: CGFloat = 1.0
    @Published var fitToWindow: Bool = true

    func zoomIn() {
        fitToWindow = false
        scale = min(4.0, scale + 0.25)
    }

    func zoomOut() {
        fitToWindow = false
        scale = max(0.25, scale - 0.25)
    }

    func reset() {
        fitToWindow = false
        scale = 1.0
    }
}

/// Встроенный просмотрщик PDF на базе `PDFKit`.
public struct ListerPDFView: NSViewRepresentable {
    let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(url: url)
        return view
    }

    public func updateNSView(_ nsView: PDFView, context: Context) {
        if nsView.document?.documentURL != url {
            nsView.document = PDFDocument(url: url)
        }
    }
}

/// Аудио/видео плеер на базе `AVKit` с гарантированной остановкой при закрытии.
public struct ListerMediaView: NSViewRepresentable {
    let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.player = AVPlayer(url: url)
        return view
    }

    public func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if let currentAsset = nsView.player?.currentItem?.asset as? AVURLAsset,
           currentAsset.url == url {
            return
        }
        nsView.player?.pause()
        nsView.player = AVPlayer(url: url)
    }

    public static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player?.pause()
        nsView.player = nil
    }
}

import AppKit
import AVKit
import CoreFileSystem
import CoreModels
import ImageIO
import PDFKit
import SwiftUI

private struct LoadedImageBox: @unchecked Sendable {
    let image: NSImage?
}

/// Просмотр изображений с фоновой загрузкой и даунсэмплингом (`Zoom - / 100% / Zoom + / Fit`).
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

            if let image = zoomState.loadedImage {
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
            } else if zoomState.isLoading {
                ProgressView(L10n.t("viewer.image_loading", "Загрузка изображения..."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(L10n.t("viewer.image_error", "Не удалось загрузить изображение"))
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) {
            await zoomState.loadImage(from: url)
        }
    }
}

@MainActor
private final class ImageZoomState: ObservableObject {
    @Published var scale: CGFloat = 1.0
    @Published var fitToWindow: Bool = true
    @Published var loadedImage: NSImage?
    @Published var isLoading = false

    func loadImage(from url: URL) async {
        loadedImage = nil
        isLoading = true
        let box = try? await BlockingIOExecutor.run(
            label: "com.maccomander.lister.image",
            qos: .userInitiated
        ) { _ in
            LoadedImageBox(image: Self.loadDownsampledImage(at: url, maxPixelSize: 4096))
        }
        guard !Task.isCancelled else { return }
        loadedImage = box?.image
        isLoading = false
    }

    private nonisolated static func loadDownsampledImage(at url: URL, maxPixelSize: Int) -> NSImage? {
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            }
        }
        return NSImage(contentsOf: url)
    }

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

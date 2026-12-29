import Photos
import SwiftUI
import UIKit

struct AssetThumbnail: View {
    let asset: PHAsset
    var contentMode: PHImageContentMode = .aspectFill
    var cornerRadius: CGFloat = 12
    var diagnosticContext: String? = nil
    @Environment(\.displayScale) private var scale
    let onReady: (() -> Void)?
    @StateObject private var loader: AssetImageLoader

    init(asset: PHAsset, contentMode: PHImageContentMode = .aspectFill, cornerRadius: CGFloat = 12, diagnosticContext: String? = nil, onReady: (() -> Void)? = nil) {
        self.onReady = onReady
        self.asset = asset
        self.contentMode = contentMode
        self.cornerRadius = cornerRadius
        self.diagnosticContext = diagnosticContext
        _loader = StateObject(wrappedValue: AssetImageLoader())
    }

    var body: some View {
        GeometryReader { proxy in
            let size = CGSize(width: min(2400, ceil(proxy.size.width * scale)),
                              height: min(2400, ceil(proxy.size.height * scale)))
            ZStack {
                Color.white.opacity(0.045)
                if let image = loader.image, loader.loadedAssetID == asset.localIdentifier {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode == .aspectFit ? .fit : .fill)
                        .onAppear { onReady?() }
                } else if loader.failed {
                    Image(systemName: "icloud.slash").foregroundStyle(.secondary)
                } else {
                    ProgressView().tint(.secondary)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onAppear { load(size) }
            .onChange(of: size) { load($0) }
            .onChange(of: asset.localIdentifier) { _ in load(size) }
            .onDisappear { loader.cancel() }
        }
    }

    private func load(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        loader.load(asset: asset, size: size, mode: contentMode, context: diagnosticContext)
    }
}

@MainActor
final class AssetImageLoader: ObservableObject {
    @Published var image: UIImage?
    private var requestID: PHImageRequestID = PHInvalidImageRequestID
    @Published var failed = false
    private(set) var loadedAssetID: String?
    private var loadedSize: CGSize = .zero
    private var generation = 0

    func cancel() {
        generation += 1
        if requestID != PHInvalidImageRequestID { PHImageManager.default().cancelImageRequest(requestID) }
        requestID = PHInvalidImageRequestID
        loadedSize = .zero
    }

    private let loaderTag = UUID().uuidString

    func load(asset: PHAsset, size: CGSize, mode: PHImageContentMode, context: String? = nil) {
        let assetID = asset.localIdentifier
        guard loadedAssetID != assetID || loadedSize != size else { return }
        cancel()
        let token = generation
        if loadedAssetID != assetID { image = nil }
        failed = false
        loadedAssetID = assetID
        loadedSize = size
        if let context {
            DiagnosticLog.shared.record("thumbnail.request", details: [
                "asset": DiagnosticLog.shared.assetTag(for: assetID),
                "context": context,
                "loader": String(loaderTag.prefix(8))
            ])
        }

        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        requestID = PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: mode, options: options) { [weak self] image, info in
            let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            let wasCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
            let hadError = info?[PHImageErrorKey] != nil
            Task { @MainActor in
                guard let self else { return }
                let isCurrent = self.loadedAssetID == assetID && self.generation == token
                if context != nil {
                    DiagnosticLog.shared.record("thumbnail.callback", details: [
                        "asset": DiagnosticLog.shared.assetTag(for: assetID),
                        "context": context ?? "",
                        "current": String(isCurrent),
                        "degraded": String(isDegraded),
                        "cancelled": String(wasCancelled),
                        "error": String(hadError),
                        "image": String(image != nil),
                        "loader": String(self.loaderTag.prefix(8))
                    ])
                }
                guard isCurrent, !wasCancelled else { return }
                guard let image else {
                    self.failed = hadError || !isDegraded
                    return
                }
                self.image = image
            }
        }
    }

    deinit {
        if requestID != PHInvalidImageRequestID { PHImageManager.default().cancelImageRequest(requestID) }
    }
}

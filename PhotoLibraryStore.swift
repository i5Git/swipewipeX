import Foundation
import Photos
import SwiftUI

enum PhotoDecision: String, Codable {
    case keep
    case delete
}

struct PhotoMonth: Identifiable {
    let id: String
    let date: Date
    let assets: [PHAsset]
    var displayName: String? = nil

    var title: String { displayName ?? date.formatted(.dateTime.month(.wide).year()) }
}

@MainActor
final class PhotoLibraryStore: ObservableObject {
    @Published private(set) var authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var months: [PhotoMonth] = []
    @Published private(set) var allAssets: [PHAsset] = []
    @Published private(set) var isLoading = false
    @Published var alertMessage: String?
    @Published private(set) var activeMonth: PhotoMonth?
    @Published private(set) var swipeQueue: [String] = []
    @Published private(set) var swipeAssets: [PHAsset] = []
    @Published private(set) var swipeIndex = 0
    @Published private(set) var isDeleting = false
    @Published private(set) var lastResult: CleanupResult?
    @Published private(set) var bookmarkedIDs: Set<String>
    @Published private(set) var completedMonthIDs: Set<String>

    private var decisions: [String: [String: PhotoDecision]]
    private var undoStack: [(assetID: String, decision: PhotoDecision?)] = []
    private let defaults = UserDefaults.standard

    @Published private(set) var deletedCount: Int
    @Published private(set) var savedBytes: Int64

    private let bookmarksKey = "swipewipe.bookmarks.v1"
    private let decisionsKey = "swipewipe.decisions.v2"
    private let completedMonthsKey = "swipewipe.completed-months.v2"
    private let deletedCountKey = "swipewipe.deleted-count.v1"
    private let savedBytesKey = "swipewipe.saved-bytes.v1"

    init() {
        bookmarkedIDs = Set(defaults.stringArray(forKey: bookmarksKey) ?? [])
        completedMonthIDs = Set(defaults.stringArray(forKey: completedMonthsKey) ?? [])
        if let data = defaults.data(forKey: decisionsKey),
           let saved = try? JSONDecoder().decode([String: [String: PhotoDecision]].self, from: data) {
            decisions = saved
        } else {
            decisions = [:]
        }
        deletedCount = defaults.integer(forKey: deletedCountKey)
        savedBytes = Int64(defaults.object(forKey: savedBytesKey) as? Int ?? 0)
        DiagnosticLog.shared.record("app.launch", details: [
            "authorization": String(describing: authorizationStatus),
            "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
            "build": Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
        ])
        refreshAuthorizationAndLibrary()
    }

    var currentSwipeAsset: PHAsset? {
        guard swipeIndex < swipeAssets.count else { return nil }
        return swipeAssets[swipeIndex]
    }

    var currentDeletionAssets: [PHAsset] {
        guard let activeMonth else { return [] }
        let queuedIDs = Set(swipeQueue)
        return activeMonth.assets.filter { asset in
            queuedIDs.contains(asset.localIdentifier)
                && decisions[activeMonth.id]?[asset.localIdentifier] == .delete
        }
    }

    var currentMonthProgress: (done: Int, total: Int) {
        guard let activeMonth else { return (0, 0) }
        return (activeMonth.assets.count - swipeAssets.count + swipeIndex, activeMonth.assets.count)
    }

    var canUndo: Bool { !undoStack.isEmpty }
    @Published private(set) var onThisDayAssets: [PHAsset] = []
    private var assetsByID: [String: PHAsset] = [:]
    private var reviewedCounts: [String: Int] = [:]
    private var reloadPending = false
    private let saveQueue = DispatchQueue(label: "app.swipewipe.decisions", qos: .utility)

    var bookmarkedAssets: [PHAsset] {
        bookmarkedIDs.compactMap { assetsByID[$0] }.sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
    }

    func requestAccess() {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
            Task { @MainActor in
                self?.authorizationStatus = status
                if status == .authorized || status == .limited {
                    self?.loadLibrary()
                }
            }
        }
    }

    func refreshAuthorizationAndLibrary() {
        authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if authorizationStatus == .authorized || authorizationStatus == .limited {
            loadLibrary()
        }
    }

    func loadLibrary() {
        guard !isLoading else { reloadPending = true; return }
        isLoading = true
        let snapshot = decisions
        Task {
            let index = await Task.detached(priority: .userInitiated) {
                Self.indexLibrary(decisions: snapshot)
            }.value
            isLoading = false
            if reloadPending {
                reloadPending = false
                loadLibrary()
                return
            }
            guard authorizationStatus == .authorized || authorizationStatus == .limited else { return }
            apply(index)
        }
    }

    private struct LibraryIndex {
        var photos: [PHAsset] = []
        var byID: [String: PHAsset] = [:]
        var memories: [PHAsset] = []
        var months: [PhotoMonth] = []
        var reviewed: [String: Int] = [:]
        var complete: Set<String> = []
    }

    nonisolated private static func indexLibrary(decisions: [String: [String: PhotoDecision]]) -> LibraryIndex {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: options)
        let calendar = Calendar.current
        let today = calendar.dateComponents([.month, .day], from: Date())
        var index = LibraryIndex()
        var groups: [String: [PHAsset]] = [:]
        result.enumerateObjects { asset, _, _ in
            index.photos.append(asset)
            index.byID[asset.localIdentifier] = asset
            guard let date = asset.creationDate else { return }
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            if parts.month == today.month && parts.day == today.day { index.memories.append(asset) }
            let key = String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
            groups[key, default: []].append(asset)
            if decisions[key]?[asset.localIdentifier] != nil { index.reviewed[key, default: 0] += 1 }
        }
        index.memories.reverse()
        for (key, photos) in groups {
            guard let date = photos.first?.creationDate else { continue }
            index.months.append(PhotoMonth(id: key, date: date, assets: photos))
            if index.reviewed[key] == photos.count && photos.allSatisfy({ decisions[key]?[$0.localIdentifier] == .keep }) {
                index.complete.insert(key)
            }
        }
        index.months.sort { $0.date > $1.date }
        return index
    }

    private func apply(_ index: LibraryIndex) {
        let fetched = index.photos
        let newMonths = index.months
        assetsByID = index.byID
        onThisDayAssets = index.memories
        reviewedCounts = index.reviewed
        completedMonthIDs = index.complete
        allAssets = fetched
        months = newMonths
        defaults.set(Array(completedMonthIDs), forKey: completedMonthsKey)
        DiagnosticLog.shared.record("library.loaded", details: [
            "photos": String(fetched.count),
            "months": String(newMonths.count),
            "authorization": String(describing: authorizationStatus)
        ])
    }

    func progress(for month: PhotoMonth) -> (done: Int, total: Int) {
        return (reviewedCounts[month.id, default: 0], month.assets.count)
    }

    func begin(_ month: PhotoMonth) {
        guard !isLoading, activeMonth == nil else { return }
        if completedMonthIDs.contains(month.id) {
            reviewedCounts[month.id] = 0
            decisions[month.id] = [:]
            completedMonthIDs.remove(month.id)
            persistDecisions()
            defaults.set(Array(completedMonthIDs), forKey: completedMonthsKey)
        }
        activeMonth = month
        lastResult = nil
        undoStack.removeAll()
        let monthDecisions = decisions[month.id] ?? [:]
        swipeQueue = month.assets.filter { monthDecisions[$0.localIdentifier] == .delete }.map(\.localIdentifier)
        swipeAssets = month.assets.filter { monthDecisions[$0.localIdentifier] == nil }
        swipeIndex = 0
        DiagnosticLog.shared.record("session.begin", details: [
            "month": month.id,
            "mode": month.displayName ?? "month",
            "total": String(month.assets.count),
            "savedKeepDecisions": String(monthDecisions.values.filter { $0 == .keep }.count),
            "queuedDeleteDecisions": String(swipeQueue.count),
            "undecided": String(swipeAssets.count)
        ])
        if swipeAssets.isEmpty && swipeQueue.isEmpty {
            markMonthComplete(month.id)
        }
    }

    func beginRandomForty() {
        guard !isLoading, activeMonth == nil, !allAssets.isEmpty else { return }
        var indices = Set<Int>()
        while indices.count < min(40, allAssets.count) {
            indices.insert(Int.random(in: allAssets.indices))
        }
        let selection = indices.shuffled().map { allAssets[$0] }
        let randomMonth = PhotoMonth(id: "random-40", date: Date(), assets: selection, displayName: "Random 40")
        decisions[randomMonth.id] = [:]
        completedMonthIDs.remove(randomMonth.id)
        persistDecisions()
        defaults.set(Array(completedMonthIDs), forKey: completedMonthsKey)
        begin(randomMonth)
    }

    func decideCurrent(_ decision: PhotoDecision, input: String) {
        guard let month = activeMonth, let asset = currentSwipeAsset else { return }
        let position = currentMonthProgress.done + 1
        let assetTag = DiagnosticLog.shared.assetTag(for: asset.localIdentifier)
        let old = decisions[month.id]?[asset.localIdentifier]
        undoStack.append((asset.localIdentifier, old))
        decisions[month.id, default: [:]][asset.localIdentifier] = decision
        switch decision {
        case .keep:
            swipeQueue.removeAll { $0 == asset.localIdentifier }
        case .delete:
            if !swipeQueue.contains(asset.localIdentifier) { swipeQueue.append(asset.localIdentifier) }
        }
        persistDecisions()
        DiagnosticLog.shared.record("photo.decision", details: [
            "asset": assetTag,
            "action": decision.rawValue,
            "input": input,
            "replaced": old?.rawValue ?? "none",
            "month": month.id,
            "position": "\(position)/\(month.assets.count)",
            "queueCount": String(swipeQueue.count),
            "queued": String(swipeQueue.contains(asset.localIdentifier))
        ])
        swipeIndex += 1
        updateCompletionIfNeeded()
    }

    func logCurrentPhotoPresentation(source: String) {
        guard let month = activeMonth, let asset = currentSwipeAsset else { return }
        DiagnosticLog.shared.record("photo.presented", details: [
            "asset": DiagnosticLog.shared.assetTag(for: asset.localIdentifier),
            "month": month.id,
            "position": "\(currentMonthProgress.done + 1)/\(month.assets.count)",
            "source": source
        ])
    }

    func undoLastDecision() {
        guard let month = activeMonth, let last = undoStack.popLast() else { return }
        let undoneAssetTag = DiagnosticLog.shared.assetTag(for: last.assetID)
        if decisions[month.id]?[last.assetID] == .delete {
            swipeQueue.removeAll { $0 == last.assetID }
        }
        if let old = last.decision {
            decisions[month.id, default: [:]][last.assetID] = old
            if old == .delete && !swipeQueue.contains(last.assetID) { swipeQueue.append(last.assetID) }
        } else {
            decisions[month.id]?.removeValue(forKey: last.assetID)
        }
        swipeIndex = max(0, swipeIndex - 1)
        persistDecisions()
        DiagnosticLog.shared.record("photo.undo", details: [
            "asset": undoneAssetTag,
            "restored": last.decision?.rawValue ?? "undecided",
            "month": month.id,
            "queueCount": String(swipeQueue.count)
        ])
        updateCompletionIfNeeded()
    }

    func toggleBookmark(_ asset: PHAsset) {
        if bookmarkedIDs.contains(asset.localIdentifier) {
            bookmarkedIDs.remove(asset.localIdentifier)
        } else {
            bookmarkedIDs.insert(asset.localIdentifier)
        }
        defaults.set(Array(bookmarkedIDs), forKey: bookmarksKey)
    }

    func isBookmarked(_ asset: PHAsset) -> Bool {
        bookmarkedIDs.contains(asset.localIdentifier)
    }

    func removeFromQueue(_ asset: PHAsset) {
        guard let month = activeMonth else { return }
        let assetTag = DiagnosticLog.shared.assetTag(for: asset.localIdentifier)
        let wasQueued = swipeQueue.contains(asset.localIdentifier)
        swipeQueue.removeAll { $0 == asset.localIdentifier }
        decisions[month.id, default: [:]][asset.localIdentifier] = .keep
        persistDecisions()
        DiagnosticLog.shared.record("review.keep", details: [
            "asset": assetTag,
            "wasQueued": String(wasQueued),
            "queueCount": String(swipeQueue.count),
            "month": month.id
        ])
        updateCompletionIfNeeded()
    }

    func confirmDeletion() {
        let assetsToDelete = currentDeletionAssets
        guard !assetsToDelete.isEmpty else {
            DiagnosticLog.shared.record("deletion.confirm.empty", details: [
                "queueCount": String(swipeQueue.count),
                "month": activeMonth?.id ?? "none"
            ])
            finishSessionWithoutDeletion()
            return
        }
        isDeleting = true
        let ids = assetsToDelete.map(\.localIdentifier)
        let assetTags = ids.map { DiagnosticLog.shared.assetTag(for: $0) }
        DiagnosticLog.shared.record("deletion.request", details: [
            "assets": assetTags.joined(separator: ","),
            "eligibleCount": String(assetsToDelete.count),
            "queueCount": String(swipeQueue.count),
            "allExplicitlyDelete": String(assetsToDelete.allSatisfy { decisions[activeMonth?.id ?? ""]?[$0.localIdentifier] == .delete }),
            "month": activeMonth?.id ?? "none"
        ])
        let bytes = assetsToDelete.reduce(Int64(0)) { $0 + Self.estimatedBytes(for: $1) }
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assetsToDelete as NSArray)
        } completionHandler: { [weak self] success, error in
            Task { @MainActor in
                guard let self else { return }
                self.isDeleting = false
                if success {
                    DiagnosticLog.shared.record("deletion.success", details: [
                        "assets": assetTags.joined(separator: ","),
                        "count": String(ids.count),
                        "month": self.activeMonth?.id ?? "none"
                    ])
                    self.deletedCount += ids.count
                    self.savedBytes += bytes
                    self.defaults.set(self.deletedCount, forKey: self.deletedCountKey)
                    self.defaults.set(Int(self.savedBytes), forKey: self.savedBytesKey)
                    let monthID = self.activeMonth?.id
                    let deleted = Set(ids)
                    self.bookmarkedIDs.subtract(deleted)
                    self.defaults.set(Array(self.bookmarkedIDs), forKey: self.bookmarksKey)
                    let remainingAssets = (self.activeMonth?.assets ?? []).filter { !deleted.contains($0.localIdentifier) }
                    if let monthID {
                        for id in ids { self.decisions[monthID]?.removeValue(forKey: id) }
                        let allRemainingKept = !remainingAssets.isEmpty && remainingAssets.allSatisfy {
                            self.decisions[monthID]?[$0.localIdentifier] == .keep
                        }
                        if allRemainingKept && self.activeMonth?.displayName == nil { self.markMonthComplete(monthID) }
                    }
                    self.persistDecisions()
                    self.lastResult = CleanupResult(count: ids.count, bytes: bytes, monthTitle: self.activeMonth?.title ?? "your library")
                    self.activeMonth = nil
                    self.swipeAssets = []
                    self.swipeQueue = []
                    self.loadLibrary()
                } else {
                    DiagnosticLog.shared.record("deletion.failure", details: [
                        "assets": assetTags.joined(separator: ","),
                        "errorDomain": error.map { ($0 as NSError).domain } ?? "unknown",
                        "errorCode": error.map { String(($0 as NSError).code) } ?? "unknown",
                        "month": self.activeMonth?.id ?? "none"
                    ])
                    self.alertMessage = error?.localizedDescription ?? "Photos couldn’t delete those images. Try again."
                }
            }
        }
    }

    func finishSessionWithoutDeletion() {
        if let month = activeMonth {
            DiagnosticLog.shared.record("session.return_to_months", details: [
                "month": month.id,
                "progress": "\(currentMonthProgress.done)/\(currentMonthProgress.total)",
                "queueCount": String(swipeQueue.count)
            ])
        }
        updateCompletionIfNeeded()
        activeMonth = nil
        swipeAssets = []
        swipeQueue = []
    }

    func dismissResult() {
        lastResult = nil
    }

    func clearAlert() {
        alertMessage = nil
    }

    static func estimatedBytes(for asset: PHAsset) -> Int64 {
        PHAssetResource.assetResources(for: asset).reduce(Int64(0)) { sum, resource in
            sum + (resource.value(forKey: "fileSize") as? Int64 ?? 0)
        }
    }

    static func byteString(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func updateCompletionIfNeeded() {
        guard let month = activeMonth else { return }
        guard month.displayName == nil else { return }
        let progress = currentMonthProgress
        reviewedCounts[month.id] = progress.done
        if progress.total > 0 && progress.done == progress.total && swipeQueue.isEmpty {
            markMonthComplete(month.id)
        } else if completedMonthIDs.contains(month.id) {
            completedMonthIDs.remove(month.id)
            defaults.set(Array(completedMonthIDs), forKey: completedMonthsKey)
        }
    }

    private func markMonthComplete(_ id: String) {
        completedMonthIDs.insert(id)
        defaults.set(Array(completedMonthIDs), forKey: completedMonthsKey)
    }

    private func persistDecisions() {
        saveQueue.async { [decisions, decisionsKey] in
            if let data = try? JSONEncoder().encode(decisions) {
                UserDefaults.standard.set(data, forKey: decisionsKey)
            }
        }
    }
}

struct CleanupResult: Identifiable {
    let id = UUID()
    let count: Int
    let bytes: Int64
    let monthTitle: String
}
